// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// request_response_fabric_test.dart
// Qualifies tagged request/response routing and ownership in a parent module.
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
  final int addressWidth;

  Logic get address => elements[0];
  Logic get word => elements[1];
  Logic get write => elements[2];

  _Command({this.addressWidth = 8, String name = 'command'})
      : super([
          Logic(name: 'address', width: addressWidth),
          Logic(name: 'word', width: 16 - addressWidth),
          Logic(name: 'write'),
        ], name: name);

  @override
  _Command clone({String? name}) =>
      _Command(addressWidth: addressWidth, name: name ?? this.name);
}

class _Result extends LogicStructure {
  Logic get word => elements[0];
  Logic get fault => elements[1];

  _Result({String name = 'result'})
      : super([Logic(name: 'word', width: 8), Logic(name: 'fault')],
            name: name);

  @override
  _Result clone({String? name}) => _Result(name: name ?? this.name);
}

class _FabricFixture extends Module {
  _FabricFixture({
    int clients = 2,
    int managers = 2,
    int managerAddressWidth = 8,
    bool packedManagerRequests = false,
    List<RouteTableEntry>? addressMap,
  }) : super(name: 'fabric_fixture') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final clientRequests = [
      for (var client = 0; client < clients; client++)
        IrrevocableReadyValidInterface(Tagged(_Command(), tagWidth: 1)),
    ];
    final clientResponses = [
      for (var client = 0; client < clients; client++)
        IrrevocableReadyValidInterface(
          Tagged(FabricResponse(_Result()), tagWidth: 1),
        ),
    ];
    final managerCommand = _Command(addressWidth: managerAddressWidth);
    final managerRequests = [
      for (var manager = 0; manager < managers; manager++)
        IrrevocableReadyValidInterface(
          ResourceTransaction<Logic>(
            packedManagerRequests
                ? Logic(name: 'packed_command', width: managerCommand.width)
                : managerCommand.clone(),
            tagWidth: 1,
            resourceCount: clients,
          ),
        ),
    ];
    final managerResponses = [
      for (var manager = 0; manager < managers; manager++)
        IrrevocableReadyValidInterface(
          ResourceTransaction(_Result(), tagWidth: 1, resourceCount: clients),
        ),
    ];

    void drive(String name, Logic port) =>
        port.gets(addInput(name, Logic(width: port.width), width: port.width));
    void expose(String name, Logic port) =>
        addOutput(name, width: port.width).gets(port);
    for (final (client, port) in clientRequests.indexed) {
      drive('c${client}Req', port.valid);
      drive('c${client}Tag', port.data.tag);
      drive('c${client}Addr', port.data.data.address);
      drive('c${client}Word', port.data.data.word);
      drive('c${client}Write', port.data.data.write);
      expose('c${client}ReqReady', port.ready);

      final response = clientResponses[client];
      drive('c${client}Take', response.ready);
      expose('c${client}Rsp', response.valid);
      expose('c${client}RspTag', response.data.tag);
      expose('c${client}RspWord', response.data.data.data.word);
      expose('c${client}RspFault', response.data.data.data.fault);
      expose('c${client}DecodeError', response.data.data.decodeError);
    }

    for (final (manager, port) in managerRequests.indexed) {
      drive('m${manager}Take', port.ready);
      final command = managerCommand.clone()..gets(port.data.data);
      expose('m${manager}Req', port.valid);
      expose('m${manager}ReqClient', port.data.resource);
      expose('m${manager}ReqTag', port.data.tag);
      expose('m${manager}ReqAddr', command.address);
      expose('m${manager}ReqWord', command.word);
      expose('m${manager}ReqWrite', command.write);

      final response = managerResponses[manager];
      drive('m${manager}Rsp', response.valid);
      drive('m${manager}Client', response.data.resource);
      drive('m${manager}Tag', response.data.tag);
      drive('m${manager}Word', response.data.data.word);
      drive('m${manager}Fault', response.data.data.fault);
      expose('m${manager}RspReady', response.ready);
    }

    final fabric = ReadyValidRequestResponseFabric<Logic, _Result>(
      clk: clk,
      reset: reset,
      clientRequests: clientRequests,
      clientResponses: clientResponses,
      managerRequests: managerRequests,
      managerResponses: managerResponses,
      addressOf: (payload) => (_Command()..gets(payload)).address,
      addressOfName: 'commandAddress',
      addressMap: addressMap ??
          [
            RouteTableEntry.range(start: 0x10, end: 0x1f, outputPort: 0),
            RouteTableEntry.range(start: 0x20, end: 0x2f, outputPort: 1),
          ],
    );
    expose('invalid', fabric.invalidResponse);
  }
}

class _Trace {
  final _FabricFixture dut;
  final vectors = <Vector>[];

  _Trace(this.dut) {
    cycle(
      {for (final name in dut.inputs.keys) name: 0, 'reset': 1},
      const {'m0Req': 0, 'c0Rsp': 0, 'invalid': 0},
    );
  }

  void cycle(Map<String, int> drives, Map<String, int> expected) => vectors
    ..add(Vector({'clk': 0, ...drives}, expected))
    ..add(Vector({'clk': 1}, const {}));

  Future<void> check() async {
    await dut.build();
    await SimCompare.checkFunctionalVector(dut, vectors);
    await checkPackedIcarusVectors(dut, vectors);
  }
}

void main() {
  tearDown(Simulator.reset);

  test(
    '2x2 fabric preserves IDs and holds them through reply consumption',
    () async {
      final trace = _Trace(_FabricFixture());
      final cycle = trace.cycle;
      cycle(
        {
          'reset': 0,
          'c0Req': 1,
          'c0Addr': 0x10,
          'c0Word': 0xa0,
          'c0Write': 1,
          'c1Req': 1,
          'c1Addr': 0x2f,
          'm1Take': 1,
          'c1Take': 1,
        },
        {'c0ReqReady': 1, 'c1ReqReady': 1, 'm0Req': 0, 'm1Req': 0},
      );
      cycle(
        {'c0Tag': 1, 'c0Addr': 0x20, 'c0Word': 0xa1, 'c0Write': 0, 'c1Req': 0},
        {
          'c0ReqReady': 1,
          'm0Req': 1,
          'm0ReqClient': 0,
          'm0ReqTag': 0,
          'm0ReqAddr': 0x10,
          'm0ReqWord': 0xa0,
          'm0ReqWrite': 1,
          'm1Req': 1,
          'm1ReqClient': 1,
          'm1ReqTag': 0,
          'm1ReqAddr': 0x2f,
        },
      );
      cycle(
        {
          'c0Tag': 0,
          'c0Addr': 0x30,
          'm1Rsp': 1,
          'm1Client': 1,
          'm1Word': 0xb0,
          'm1Fault': 1,
        },
        {
          'c0ReqReady': 0,
          'm0Req': 1,
          'm0ReqWord': 0xa0,
          'm1Req': 1,
          'm1ReqClient': 0,
          'm1ReqTag': 1,
          'm1RspReady': 1,
          'c1Rsp': 0,
        },
      );
      cycle(
        {'m0Take': 1, 'm1Client': 0, 'm1Tag': 1, 'm1Word': 0xb1, 'm1Fault': 0},
        {
          'c0ReqReady': 0,
          'm0Req': 1,
          'm0ReqAddr': 0x10,
          'm1RspReady': 1,
          'c1Rsp': 1,
          'c1RspTag': 0,
          'c1RspWord': 0xb0,
          'c1RspFault': 1,
          'c1DecodeError': 0,
        },
      );
      cycle(
        {'m1Rsp': 0, 'm0Rsp': 1, 'm0Word': 0xc0},
        {
          'm0RspReady': 0,
          'invalid': 0,
          'c0ReqReady': 0,
          'c0Rsp': 1,
          'c0RspTag': 1,
          'c0RspWord': 0xb1,
        },
      );
      cycle(
        {'c0Take': 1},
        {
          'm0RspReady': 1,
          'c0ReqReady': 0,
          'c0Rsp': 1,
          'c0RspTag': 1,
          'c0RspWord': 0xb1,
        },
      );
      cycle(
        {'c0Take': 0, 'm0Word': 0xdd},
        {
          'm0RspReady': 1,
          'invalid': 1,
          'c0ReqReady': 0,
          'c0Rsp': 1,
          'c0RspTag': 0,
          'c0RspWord': 0xc0,
        },
      );
      cycle(
        {'c0Take': 1, 'm0Rsp': 0},
        {
          'invalid': 0,
          'c0ReqReady': 0,
          'c0Rsp': 1,
          'c0RspTag': 0,
          'c0RspWord': 0xc0,
        },
      );
      cycle({}, {'c0ReqReady': 1, 'm0Req': 0, 'm1Req': 0, 'c0Rsp': 0});
      cycle({'c0Req': 0, 'c0Take': 0}, {'m0Req': 0, 'm1Req': 0, 'c0Rsp': 0});
      cycle({
        'c0Req': 1,
        'c0Addr': 0x11
      }, {
        'c0ReqReady': 0,
        'm0Req': 0,
        'm1Req': 0,
        'c0Rsp': 1,
        'c0RspTag': 0,
        'c0DecodeError': 1,
        'c0RspWord': 0,
      });
      cycle({'c0Take': 1}, {'c0ReqReady': 0, 'c0Rsp': 1, 'c0DecodeError': 1});
      cycle({}, {'c0ReqReady': 1, 'c0Rsp': 0});
      await trace.check();
    },
  );

  test(
    'rejects premature and misrouted replies and clears ownership on reset',
    () async {
      final trace = _Trace(_FabricFixture(clients: 3));
      final cycle = trace.cycle;
      cycle(
        {'reset': 0, 'c2Req': 1, 'c2Addr': 0x1f, 'c2Tag': 1},
        {'c2ReqReady': 1},
      );
      cycle(
        {
          'c2Req': 0,
          'm0Rsp': 1,
          'm0Client': 2,
          'm0Tag': 1,
          'm1Rsp': 1,
          'm1Client': 3,
          'm1Tag': 1,
        },
        {
          'm0Req': 1,
          'm0ReqClient': 2,
          'm0RspReady': 1,
          'm1RspReady': 1,
          'invalid': 3,
          'c2Rsp': 0,
        },
      );
      cycle(
        {'m0Rsp': 0, 'm1Rsp': 0, 'm0Take': 1},
        {'m0Req': 1, 'm0ReqTag': 1, 'c2Rsp': 0},
      );
      cycle(
        {'m0Rsp': 1, 'm0Word': 0x53, 'm1Rsp': 1, 'm1Client': 2, 'm1Word': 0x99},
        {'m0RspReady': 1, 'm1RspReady': 1, 'invalid': 2, 'c2Rsp': 0},
      );
      cycle(
        {'m0Rsp': 0, 'm1Rsp': 0, 'c0Req': 1, 'c0Addr': 0x22},
        {'c0ReqReady': 1, 'c2Rsp': 1, 'c2RspTag': 1, 'c2RspWord': 0x53},
      );
      cycle({'c0Req': 0}, {'m1Req': 1, 'c2Rsp': 1});
      cycle(
        {'reset': 1, 'c2Req': 1, 'c2Take': 1, 'm0Rsp': 1},
        {
          'c2ReqReady': 0,
          'm0Req': 0,
          'm1Req': 0,
          'm0RspReady': 0,
          'invalid': 0,
          'c2Rsp': 0,
        },
      );
      cycle(
        {'reset': 0},
        {
          'c2ReqReady': 1,
          'm1Req': 0,
          'm0RspReady': 1,
          'invalid': 1,
          'c2Rsp': 0,
        },
      );
      cycle({'c2Req': 0, 'm0Rsp': 0}, {'m0Req': 1, 'c2Rsp': 0});
      await trace.check();
    },
  );

  test('single client and manager can bridge a packed command payload',
      () async {
    final trace = _Trace(_FabricFixture(
      clients: 1,
      managers: 1,
      packedManagerRequests: true,
      addressMap: [
        RouteTableEntry.range(start: 0x10, end: 0x1f, outputPort: 0),
      ],
    ));
    final cycle = trace.cycle;
    cycle({
      'reset': 0,
      'c0Req': 1,
      'c0Addr': 0x11,
      'c0Tag': 1,
      'c0Word': 0xad,
      'c0Write': 1,
      'm0Take': 1,
    }, {
      'c0ReqReady': 1
    });
    cycle({
      'c0Req': 0
    }, {
      'm0Req': 1,
      'm0ReqClient': 0,
      'm0ReqTag': 1,
      'm0ReqAddr': 0x11,
      'm0ReqWord': 0xad,
      'm0ReqWrite': 1,
    });
    cycle({'m0Rsp': 1, 'm0Tag': 1, 'm0Word': 0xbc}, {'m0RspReady': 1});
    cycle({'m0Rsp': 0, 'c0Take': 1},
        {'c0Rsp': 1, 'c0RspTag': 1, 'c0RspWord': 0xbc, 'c0DecodeError': 0});
    await trace.check();
  });

  test(
    'rejects overlapping address ranges and incompatible typed commands',
    () {
      expect(
        () => _FabricFixture(
          addressMap: [
            RouteTableEntry.range(start: 0x20, end: 0x2f, outputPort: 1),
            RouteTableEntry.range(start: 0x10, end: 0x20, outputPort: 0),
          ],
        ),
        throwsArgumentError,
      );
      expect(() => _FabricFixture(managerAddressWidth: 7), throwsArgumentError);
    },
  );
}
