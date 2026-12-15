// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// switch_fabric_test.dart
// Tests address and ID routing with independent protocol attachments.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart'
    show checkPackedIcarusVectors;
import 'package:test/test.dart';

class _Command extends LogicStructure {
  Logic get address => elements[0];
  Logic get word => elements[1];

  _Command({String name = 'command'})
      : super([
          Logic(name: 'address', width: 8),
          Logic(name: 'word', width: 8),
        ], name: name);

  @override
  _Command clone({String? name}) => _Command(name: name ?? this.name);
}

class _Fabric extends Module {
  _Fabric() : super(name: 'address_id_fabric') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final credit = CreditInterface(
      Tagged(_Command(), tagWidth: 1),
      contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
    );
    final readyValid = ReadyAndValidInterface(Tagged(_Command(), tagWidth: 1));
    void driveCommand(String prefix, Tagged<_Command> payload) {
      payload.tag <= addInput('${prefix}Tag', Logic());
      payload.data.address <=
          addInput('${prefix}Address', Logic(width: 8), width: 8);
      payload.data.word <= addInput('${prefix}Word', Logic(width: 8), width: 8);
    }

    credit.valid <= addInput('creditValid', Logic());
    readyValid.valid <= addInput('requestValid', Logic());
    driveCommand('credit', credit.data);
    driveCommand('request', readyValid.data);
    final push = Logic();
    final pop = Logic();
    final bufferedData = credit.data.cloneTyped();
    final queue = StorageQueue(
      clk: clk,
      reset: reset,
      enqueue: push,
      enqueueData: bufferedData,
      dequeue: pop,
      storageDepth: 1,
      outputBufferDepth: 0,
    );
    final overflow = addOutput('creditOverflow');
    CreditIngressAttachmentPolicy<Tagged<_Command>>(capacity: queue.capacity)
        .attach(
      upstream: credit,
      canAccept: queue.canEnqueue,
      slotReleased: pop,
      accept: push,
      payload: bufferedData,
      overflow: overflow,
      name: 'command_credit_ingress',
    );
    addOutput('creditReturn') <= credit.creditReturn;

    final clientOneAccept = Logic();
    final clientOneData = readyValid.data.cloneTyped();
    final namespaced = [
      for (final (client, command) in [queue.head, clientOneData].indexed)
        Tagged(_Command(), tagWidth: 2)
          ..tag.gets([Const(client, width: 1), command.tag].concat())
          ..data.gets(command.data),
    ];
    final manager = [
      for (var port = 0; port < 2; port++)
        ReadyAndValidInterface(namespaced.first.cloneTyped()),
    ];
    final requestServices = [for (final _ in manager) Logic()];
    Logic destination(_Command command) {
      final region = command.address.getRange(4, 8);
      return mux(
        region.eq(1),
        Const(0, width: 2),
        mux(region.eq(2), Const(1, width: 2), Const(2, width: 2)),
      );
    }

    final requests = Switch(
      clk: clk,
      reset: reset,
      inputData: namespaced,
      inputOffers: [queue.headValid, clientOneAccept].rconcat(),
      destinations: [
        for (final command in namespaced) destination(command.data),
      ],
      outputServices: requestServices.rconcat(),
      name: 'requests',
    );
    pop <= requests.inputAccepted[0];
    ReadyValidIngressAttachmentPolicy<Tagged<_Command>>(
      supportsSameCycleReplacement: false,
      coreGatesAccept: true,
    ).attach(
      upstream: readyValid,
      canAccept: requests.inputCanAccept[1],
      accept: clientOneAccept,
      payload: clientOneData,
    );
    addOutput('requestReady') <= readyValid.ready;
    addOutput('invalidRoute', width: 2) <= requests.invalidRoute;
    final requestEgress = ReadyValidEgressAttachmentPolicy<Tagged<_Command>>(
      requiresRetention: false,
      coreGatesTransfer: true,
    );
    for (final (port, sink) in manager.indexed) {
      sink.ready <= addInput('manager${port}Ready', Logic());
      requestEgress.attach(
        downstream: sink,
        offerValid: requests.outputOffered[port],
        payload: requests.outputData[port],
        transfer: requestServices[port],
      );
      addOutput('manager${port}Valid') <= sink.valid;
      addOutput('manager${port}Taken') <= sink.accepted;
      addOutput('manager${port}Tag', width: 2) <= sink.data.tag;
      addOutput('manager${port}Address', width: 8) <= sink.data.data.address;
      addOutput('manager${port}Word', width: 8) <= sink.data.data.word;
    }

    final replyOffers = [
      for (var port = 0; port < 2; port++)
        addInput('reply${port}Valid', Logic()),
    ];
    final replies = [
      for (var port = 0; port < 2; port++)
        Tagged(Logic(name: 'reply_word', width: 8), tagWidth: 2)
          ..tag.gets(addInput('reply${port}Tag', Logic(width: 2), width: 2))
          ..data.gets(addInput('reply${port}Word', Logic(width: 8), width: 8)),
    ];
    final replyServices = [
      for (var client = 0; client < 2; client++)
        addInput('client${client}Ready', Logic()),
    ];
    final response = Switch(
      clk: clk,
      reset: reset,
      inputData: replies,
      inputOffers: replyOffers.rconcat(),
      destinations: [for (final reply in replies) reply.tag[1]],
      outputServices: replyServices.rconcat(),
      name: 'replies',
    );
    for (var port = 0; port < 2; port++) {
      addOutput('reply${port}Ready') <= response.inputCanAccept[port];
      addOutput('client${port}Valid') <= response.outputOffered[port];
      addOutput('client${port}Taken') <= response.outputAccepted[port];
      addOutput('client${port}Tag') <= response.outputData[port].tag[0];
      addOutput('client${port}Word', width: 8) <=
          response.outputData[port].data;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('the default switch changes its grant only after service', () async {
    final dut = Switch<Logic>(
      clk: Logic(),
      reset: Logic(),
      inputData: [Const(0x33, width: 8), Const(0x44, width: 8)],
      inputOffers: Const(3, width: 2),
      destinations: [Const(0), Const(0)],
      outputServices: Logic(),
    );
    await dut.build();
    await SimCompare.checkFunctionalVector(dut, [
      Vector({'clk': 0, 'reset': 1, 'outputServices': 0}, {}),
      Vector({'clk': 1}, {'grant': 1}),
      Vector({'clk': 0, 'reset': 0}, {'grant': 1, 'inputAccepted': 0}),
      Vector({'clk': 1}, {'grant': 1, 'inputAccepted': 0}),
      Vector({'clk': 0, 'outputServices': 1}, {'grant': 1, 'inputAccepted': 1}),
      Vector({'clk': 1}, {'grant': 2, 'inputAccepted': 2}),
      Vector({'clk': 0, 'outputServices': 0}, {'grant': 2, 'inputAccepted': 0}),
      Vector({'clk': 1}, {'grant': 2, 'inputAccepted': 0}),
    ]);
  });

  test(
    'mixed fabric routes by address and restores IDs on overtaking replies',
    () async {
      final dut = _Fabric();
      await dut.build();
      final vectors = <Vector>[];
      void cycle(
        Map<String, int> inputs,
        Map<String, int> before, {
        Map<String, int> after = const {},
      }) {
        vectors
          ..add(Vector({'clk': 0, ...inputs}, before))
          ..add(Vector({'clk': 1}, after));
      }

      cycle(
        {
          'reset': 1,
          'creditValid': 0,
          'creditTag': 0,
          'creditAddress': 0x14,
          'creditWord': 0xa0,
          'requestValid': 0,
          'requestTag': 0,
          'requestAddress': 0x24,
          'requestWord': 0xb0,
          'manager0Ready': 0,
          'manager1Ready': 0,
          'reply0Valid': 0,
          'reply0Tag': 0,
          'reply0Word': 0x55,
          'reply1Valid': 0,
          'reply1Tag': 2,
          'reply1Word': 0x66,
          'client0Ready': 0,
          'client1Ready': 1,
        },
        {},
        after: {'creditReturn': 0, 'manager0Valid': 0},
      );

      cycle(
        {'reset': 0, 'creditValid': 1},
        {'creditOverflow': 0, 'creditReturn': 0, 'manager0Valid': 0},
      );
      cycle(
        {'creditValid': 0},
        {
          'manager0Valid': 1,
          'manager0Taken': 0,
          'manager0Tag': 0,
          'manager0Address': 0x14,
          'manager0Word': 0xa0,
          'creditReturn': 0,
        },
      );
      cycle(
        {'manager0Ready': 1},
        {
          'manager0Taken': 1,
          'manager0Tag': 0,
          'manager0Word': 0xa0,
          'creditReturn': 1,
        },
        after: {'creditReturn': 0, 'manager0Valid': 0},
      );

      cycle(
        {'requestValid': 1},
        {
          'requestReady': 0,
          'manager1Valid': 1,
          'manager1Tag': 2,
          'manager1Address': 0x24,
          'manager1Word': 0xb0,
        },
      );
      cycle(
        {
          'manager1Ready': 1,
          'creditValid': 1,
          'creditTag': 1,
          'creditAddress': 0x28,
          'creditWord': 0xa1,
        },
        {
          'requestReady': 1,
          'manager1Taken': 1,
          'manager1Tag': 2,
          'manager1Word': 0xb0,
          'creditOverflow': 0,
          'creditReturn': 0,
        },
      );
      cycle(
        {'requestValid': 0, 'creditValid': 0},
        {
          'manager1Taken': 1,
          'manager1Tag': 1,
          'manager1Address': 0x28,
          'manager1Word': 0xa1,
          'creditReturn': 1,
        },
        after: {'creditReturn': 0, 'manager1Valid': 0},
      );

      cycle(
        {'reply0Valid': 1, 'reply1Valid': 1},
        {
          'client0Valid': 1,
          'client0Taken': 0,
          'client0Tag': 0,
          'client0Word': 0x55,
          'client1Taken': 1,
          'client1Tag': 0,
          'client1Word': 0x66,
          'reply0Ready': 0,
          'reply1Ready': 1,
          'creditReturn': 0,
        },
      );
      cycle(
        {'reply1Tag': 1, 'reply1Word': 0x77},
        {
          'client0Valid': 1,
          'client0Taken': 0,
          'client0Word': 0x55,
          'reply0Ready': 0,
          'reply1Ready': 0,
          'client1Valid': 0,
        },
      );
      cycle(
        {'client0Ready': 1},
        {
          'client0Taken': 1,
          'client0Tag': 0,
          'client0Word': 0x55,
          'reply0Ready': 1,
          'reply1Ready': 0,
        },
      );
      cycle(
        {'reply0Valid': 0},
        {
          'client0Taken': 1,
          'client0Tag': 1,
          'client0Word': 0x77,
          'reply1Ready': 1,
        },
      );
      cycle(
        {'reply1Valid': 0, 'requestValid': 1, 'requestAddress': 0x44},
        {
          'client0Valid': 0,
          'client1Valid': 0,
          'requestReady': 0,
          'manager0Valid': 0,
          'manager1Valid': 0,
          'invalidRoute': 2,
          'creditReturn': 0,
        },
      );

      await SimCompare.checkFunctionalVector(dut, vectors);
      await checkPackedIcarusVectors(dut, vectors);
    },
  );
}
