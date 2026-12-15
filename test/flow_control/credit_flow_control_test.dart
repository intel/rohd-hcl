// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_flow_control_test.dart
// Tests shared credit flow-control event views.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart' show SimCompare, Vector;
import 'package:test/test.dart';

class _Payload extends LogicStructure {
  _Payload({String? name})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name ?? 'data');

  @override
  _Payload clone({String? name}) => _Payload(name: name ?? this.name);
}

class _DomainLogic extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _DomainLogic(this.payloadShapeMetadata, {super.name}) : super(width: 8);

  @override
  _DomainLogic clone({String? name}) =>
      _DomainLogic(payloadShapeMetadata, name: name ?? this.name);
}

class _MisclonedDomain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _MisclonedDomain(this.payloadShapeMetadata, {super.name}) : super(width: 8);

  @override
  _MisclonedDomain clone({String? name}) =>
      _MisclonedDomain('different', name: name ?? this.name);
}

class _SingleWithSideband<T extends Logic> extends CreditInterface<T> {
  _SingleWithSideband(super.data) {
    setPorts([Logic.port('sideband')], [PairDirection.fromProvider]);
  }

  @override
  _SingleWithSideband<T> clone() => _SingleWithSideband(data.cloneTyped());
}

class _MultiWithSideband<T extends Logic> extends MultiPoolCreditInterface<T> {
  _MultiWithSideband(super.data) : super(poolCount: 2) {
    setPorts([Logic.port('sideband')], [PairDirection.fromProvider]);
  }

  @override
  _MultiWithSideband<T> clone() => _MultiWithSideband(data.cloneTyped());
}

class _CreditBridge extends Module {
  _CreditBridge({required bool multiPool}) {
    PairInterface channel<T extends Logic>(T payload) => multiPool
        ? _MultiWithSideband<T>(payload)
        : _SingleWithSideband<T>(payload);

    final input = channel(_Payload());
    final output = channel(_Payload());
    final externalInput = channel(Logic(name: 'data', width: 8));
    final externalOutput = channel(Logic(name: 'data', width: 8));
    input.pairConnectIO(this, externalInput, PairRole.consumer,
        uniquify: (name) => 'input_$name');
    output.pairConnectIO(this, externalOutput, PairRole.provider,
        uniquify: (name) => 'output_$name');
    output.port('data') <= input.port('data');
    output.port('valid') <= input.port('valid');
    output.port('sideband') <= input.port('sideband');
    input.port('creditReturn') <= output.port('creditReturn');
    if (multiPool) {
      output.port('pool') <= input.port('pool');
    }
  }
}

class _Connection extends Module {
  _Connection(PairInterface target, PairInterface source, PairRole role) {
    target.pairConnectIO(this, source, role);
  }
}

class _ScalarCreditConsumer extends Module {
  _ScalarCreditConsumer(PairInterface source, String dataName) {
    final local = addPairInterfacePorts(source, PairRole.consumer);
    addOutput('out', width: 4) <= local.port(dataName);
  }
}

class _CreditInOutRegistration extends Module {
  _CreditInOutRegistration(PairInterface target, PairInterface source,
      {required bool input}) {
    target.connectIO(this, source,
        inputTags: input ? [PairDirection.fromProvider] : null,
        outputTags: input ? null : [PairDirection.fromProvider],
        inOutTags: [PairDirection.fromProvider]);
  }
}

class _ScalarCreditHarness extends Module {
  _ScalarCreditHarness({required bool multiPool}) {
    final constant = Const(LogicValue.ofString('10xz'));
    final source = multiPool
        ? MultiPoolCreditInterface<Logic>(constant, poolCount: 2)
        : CreditInterface<Logic>(constant);
    source.port('valid') <= addInput('validIn', Logic());
    if (multiPool) {
      source.port('pool') <= Const(0);
    }
    addOutput('out', width: 4) <=
        _ScalarCreditConsumer(source, constant.name).output('out');
  }
}

class _TypedMemoryFrontHarness extends Module {
  _TypedMemoryFrontHarness() {
    final response = _Payload()
      ..gets(addInput('dataIn', Logic(width: 8), width: 8));
    final downstream = ReadyAndValidInterface<Logic>(_Payload());
    downstream.ready <= addInput('readyOut', Logic());
    final buffer = MemoryReadResponseBuffer<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      responseValid: addInput('validIn', Logic()),
      responseData: response,
      downstream: downstream,
      depth: 2,
    );
    addOutput('readyIn') <= buffer.responseReady;
    addOutput('validOut') <= downstream.valid;
    addOutput('dataOut', width: 8) <= downstream.data;
  }
}

class _TypedPolicyMuxHarness extends Module {
  _TypedPolicyMuxHarness() {
    final first = _Payload()
      ..gets(addInput('first', Logic(width: 8), width: 8));
    final second = addInput('second', Logic(width: 8), width: 8);
    final core = PolicyMuxCoreFunctor<Logic>(
      inputCount: 2,
      policy: fixedPriorityArbitrationPolicy,
    ).construct(
      PolicyMuxCoreRequest<Logic>(
        clk: addInput('clk', Logic()),
        reset: addInput('reset', Logic()),
        payloads: [first, second],
        requests: [
          addInput('request0', Logic()),
          addInput('request1', Logic()),
        ],
        service: Const(0),
      ),
      name: 'typed_mux',
    );
    addOutput('out', width: 8) <= core.selectedData;
  }
}

class _TypedDependencyHarness extends Module {
  _TypedDependencyHarness() {
    final load = ReadyAndValidInterface(
        DependencyOperand<Logic>(_Payload(), tagWidth: 2));
    load.valid <= addInput('loadValid', Logic());
    load.data.data <= addInput('loadData', Logic(width: 8), width: 8);
    load.data.tag <= Const(2, width: 2);
    load.data.ready <= Const(0);
    load.data.speculative <= Const(0);
    final wakeup = ReadyAndValidInterface(
        WakeupEvent<Logic>(Logic(name: 'data', width: 8), tagWidth: 2));
    wakeup.valid <= addInput('wakeupValid', Logic());
    wakeup.data.data <= addInput('wakeupData', Logic(width: 8), width: 8);
    wakeup.data.tag <= Const(2, width: 2);
    wakeup.data.speculative <= addInput('speculative', Logic());
    final invalidation =
        ReadyAndValidInterface(WakeupInvalidation(tagWidth: 2));
    invalidation.valid <= addInput('invalidate', Logic());
    invalidation.data.tag <= Const(2, width: 2);
    final tracker = DependencyTracker<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      load: load,
      wakeups: [wakeup],
      invalidation: invalidation,
    );
    addOutput('data', width: 8) <= tracker.operand.data;
    addOutput('ready') <= tracker.operand.ready;
    addOutput('isSpeculative') <= tracker.operand.speculative;
  }
}

class _TypedLsqPolicyHarness extends Module {
  _TypedLsqPolicyHarness() {
    LoadQueueEntry<Logic> load(Logic metadata, int index) {
      final entry = LoadQueueEntry<Logic>(
        metadata,
        addressWidth: 8,
        byteCount: 1,
        memorySequenceWidth: 3,
        loadSequenceWidth: 3,
        destinationTagWidth: 2,
      );
      entry.metadata <= addInput('metadata$index', Logic(width: 8), width: 8);
      entry.address <= Const(0, width: 8);
      entry.byteEnable <= Const(1);
      entry.memorySequence <= Const(index + 1, width: 3);
      entry.loadSequence <= Const(0, width: 3);
      entry.destinationTag <= Const(0, width: 2);
      entry.addressValid <= Const(1);
      entry.executed <= Const(0);
      entry.waitingForMiss <= Const(0);
      return entry;
    }

    final store = StoreQueueEntry<Logic>(
      Logic(name: 'metadata', width: 8),
      dataWidth: 8,
      addressWidth: 8,
      byteCount: 1,
      memorySequenceWidth: 3,
      storeSequenceWidth: 3,
    );
    store <= Const(0, width: store.width);
    final policy = LoadStoreQueuePolicy<Logic>(
      occupiedLoads: addInput('occupied', Logic(width: 2), width: 2),
      occupiedStores: Const(0),
      loadEntries: [
        load(Logic(name: 'data', width: 8), 0),
        load(_Payload(), 1),
      ],
      storeEntries: [store],
      maximumLiveEntries: 3,
    );
    addOutput('valid') <= policy.selectedLoadValid;
    addOutput('selected', width: 8) <= policy.selectedLoad.entry.metadata;
  }
}

class _TypedReplayHarness extends Module {
  _TypedReplayHarness() {
    final upstream =
        ReadyAndValidInterface(TaggedReplay<Logic>(_Payload(), tagWidth: 1));
    upstream.valid <= addInput('validIn', Logic());
    upstream.data.data <= addInput('dataIn', Logic(width: 8), width: 8);
    upstream.data.tag <= Const(0);
    upstream.data.reason <= Const(0);
    final downstream = ReadyAndValidInterface(
        TaggedReplay<Logic>(Logic(name: 'data', width: 8), tagWidth: 1));
    downstream.ready <= addInput('readyOut', Logic());
    final cancel = ReadyAndValidInterface(TagCancel(tagWidth: 1));
    cancel.valid <= Const(0);
    cancel.data <= Const(0, width: cancel.data.width);
    final replay = ReadyValidTaggedReplayBuffer<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      upstream: upstream,
      downstream: downstream,
      cancel: cancel,
      selectedTag: Const(0),
      tagCount: 2,
    );
    addOutput('readyIn') <= upstream.ready;
    addOutput('validOut') <= downstream.valid;
    addOutput('dataOut', width: 8) <= downstream.data.data;
    addOutput('occupied', width: 2) <= replay.occupiedTags;
  }
}

class _SharedPoolArbitrationHarness extends Module {
  _SharedPoolArbitrationHarness({bool unpacked = false}) {
    Logic payload() => unpacked
        ? TypedLogicArray<Logic, LogicValue>(
            [2], ({name}) => Logic(width: 4, name: name),
            name: 'data', numUnpackedDimensions: 1)
        : _Payload();
    final inputs = [
      for (var index = 0; index < 2; index++)
        ReadyAndValidInterface(PoolRequest<Logic>(
            index == 0 ? payload() : Logic(name: 'data', width: 8),
            poolCount: 2)),
    ];
    final outputs = [
      for (var index = 0; index < 2; index++)
        ReadyAndValidInterface<Logic>(payload())
    ];
    for (var index = 0; index < inputs.length; index++) {
      inputs[index].data.data <=
          addInput('data$index', Logic(width: 8), width: 8);
      inputs[index].data.pool <= addInput('pool$index', Logic());
      inputs[index].valid <= addInput('valid$index', Logic());
      addOutput('ready$index') <= inputs[index].ready;
      outputs[index].ready <= addInput('consume$index', Logic());
      addOutput('out$index', width: 8) <= outputs[index].data;
      addOutput('outValid$index') <= outputs[index].valid;
    }
    final adapter = RoundRobinSharedPoolAdapter<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      sources: inputs,
      downstreams: outputs,
      totalCapacity: 2,
    );
    addOutput('creditReturn', width: 2) <= adapter.creditReturn;
    addOutput('grant', width: 2) <= adapter.grant;
    addOutput('occupancy', width: 2) <= adapter.occupancy;
  }
}

List<Logic> _secondSourceGrant({
  required List<Logic> requests,
  required Logic accepted,
  required Logic clk,
  required Logic reset,
  required String name,
}) =>
    [requests[0] & ~requests[1], requests[1]];

class _SharedPoolPoliciesHarness extends Module {
  _SharedPoolPoliciesHarness() {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final valid0 = addInput('valid0', Logic());
    final valid1 = addInput('valid1', Logic());
    for (final custom in [false, true]) {
      final inputs = [
        for (var index = 0; index < 2; index++)
          ReadyAndValidInterface(PoolRequest<Logic>(
              custom ? Logic(name: 'data', width: 8) : _Payload(),
              poolCount: 1))
      ];
      final output = ReadyAndValidInterface<Logic>(
          custom ? Logic(name: 'data', width: 8) : _Payload());
      for (var index = 0; index < inputs.length; index++) {
        inputs[index].valid <= (index == 0 ? valid0 : valid1);
        inputs[index].data.data <= Const(index + 1, width: 8);
        inputs[index].data.pool <= Const(0);
      }
      output.ready <= Const(0);
      final adapter = RoundRobinSharedPoolAdapter<Logic>(
        clk: clk,
        reset: reset,
        sources: inputs,
        downstreams: [output],
        totalCapacity: 2,
        grantGenerator:
            custom ? _secondSourceGrant : roundRobinSharedPoolGrantGenerator,
        grantGeneratorName: custom ? 'secondSource' : 'roundRobin',
      );
      final suffix = custom ? 'custom' : 'roundRobin';
      addOutput('grant_$suffix', width: 2) <= adapter.grant;
      addOutput('data_$suffix', width: 8) <= output.data;
      addOutput('valid_$suffix') <= output.valid;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('shared-pool arbitration checks payload and policy identities', () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    List<Logic> customGrant({
      required List<Logic> requests,
      required Logic accepted,
      required Logic clk,
      required Logic reset,
      required String name,
    }) =>
        [requests.first, Const(0)];
    List<Logic> wideGrant({
      required List<Logic> requests,
      required Logic accepted,
      required Logic clk,
      required Logic reset,
      required String name,
    }) =>
        [Logic(width: 2)];
    RoundRobinSharedPoolAdapter<Logic> create(
      List<Logic> inputs,
      List<Logic> outputs, {
      SharedPoolGrantGenerator grantGenerator =
          roundRobinSharedPoolGrantGenerator,
      String grantGeneratorName = 'roundRobin',
    }) =>
        RoundRobinSharedPoolAdapter<Logic>(
          clk: Logic(),
          reset: Logic(),
          sources: [
            for (final input in inputs)
              ReadyAndValidInterface(
                  PoolRequest<Logic>(input, poolCount: outputs.length))
          ],
          downstreams: [
            for (final output in outputs) ReadyAndValidInterface<Logic>(output)
          ],
          totalCapacity: 2,
          grantGenerator: grantGenerator,
          grantGeneratorName: grantGeneratorName,
        );

    expect(() => create([domain('a'), domain('b')], [packed()]),
        throwsArgumentError);
    expect(() => create([domain('a'), packed()], [domain('b')]),
        throwsArgumentError);
    expect(
        () => create([packed()], [domain('a'), domain('b')]), returnsNormally);
    expect(() => create([_MisclonedDomain('a', name: 'data')], [packed()]),
        throwsA(isA<Exception>()));
    expect(create([domain('a')], [packed()]).definitionName,
        equals(create([domain('b')], [packed()]).definitionName));
    expect(create([packed()], [domain('a')]).definitionName,
        equals(create([packed()], [domain('b')]).definitionName));
    expect(() => create([packed()], [packed()], grantGenerator: customGrant),
        throwsArgumentError);
    expect(
        () => create([packed()], [packed()],
            grantGenerator: customGrant, grantGeneratorName: 'not-valid'),
        throwsArgumentError);
    expect(
        () => create([packed()], [packed()],
            grantGenerator: wideGrant, grantGeneratorName: 'wide'),
        throwsArgumentError);
    expect(
        create([packed(), packed()], [packed()]).definitionName,
        isNot(create([packed(), packed()], [packed()],
                grantGenerator: customGrant, grantGeneratorName: 'custom')
            .definitionName));
  });

  for (final unpacked in [false, true]) {
    test(
        'shared-pool arbitration retains data and returns credits '
        'to the source unpacked=$unpacked', () async {
      final dut = _SharedPoolArbitrationHarness(unpacked: unpacked);
      await dut.build();
      final first = LogicValue.ofString('10xz0101');
      final retainedFirst = LogicValue.ofString('10xx0101');
      final second = LogicValue.ofString('0110x101');
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'valid0': 0,
          'valid1': 0,
          'data0': 0,
          'data1': 0,
          'pool0': 1,
          'pool1': 1,
          'consume0': 0,
          'consume1': 0,
        }, {}),
        Vector({'clk': 1}, {'occupancy': 0, 'outValid1': 0}),
        Vector({
          'clk': 0,
          'reset': 0,
          'valid0': 1,
          'valid1': 1,
          'data0': first,
          'data1': second
        }, {
          'grant': 1,
          'ready0': 1
        }),
        Vector({'clk': 1},
            {'outValid1': 1, 'out1': retainedFirst, 'occupancy': 1}),
        Vector({'clk': 0, 'valid0': 0},
            {'grant': 2, 'ready1': 1, 'out1': retainedFirst}),
        Vector({'clk': 1}, {'occupancy': 2, 'out1': retainedFirst}),
        Vector({'clk': 0, 'valid1': 0},
            {'out1': retainedFirst, 'creditReturn': 0}),
        Vector({'clk': 1}, {'out1': retainedFirst, 'occupancy': 2}),
        Vector({'clk': 0, 'consume1': 1},
            {'out1': retainedFirst, 'creditReturn': 1}),
        Vector({'clk': 1}, {'out1': second, 'creditReturn': 2, 'occupancy': 1}),
        Vector({'clk': 0}, {'out1': second, 'creditReturn': 2}),
        Vector({'clk': 1}, {'outValid1': 0, 'creditReturn': 0, 'occupancy': 0}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      SimCompare.checkIverilogVector(dut, vectors);
    });
  }

  test('shared-pool definitions preserve distinct grant policies', () async {
    final dut = _SharedPoolPoliciesHarness();
    await dut.build();
    final vectors = [
      Vector({'clk': 0, 'reset': 1, 'valid0': 0, 'valid1': 0}, {}),
      Vector({'clk': 1}, {}),
      Vector({'clk': 0, 'reset': 0, 'valid0': 1, 'valid1': 1},
          {'grant_roundRobin': 1, 'grant_custom': 2}),
      Vector({
        'clk': 1
      }, {
        'valid_roundRobin': 1,
        'valid_custom': 1,
        'data_roundRobin': 1,
        'data_custom': 2,
      }),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('memory front buffer validates typed response schemas', () {
    MemoryReadResponseBuffer<Logic> create(Logic response, Logic downstream) =>
        MemoryReadResponseBuffer<Logic>(
          clk: Logic(),
          reset: Logic(),
          responseValid: Logic(),
          responseData: response,
          downstream: ReadyAndValidInterface<Logic>(downstream),
          depth: 2,
        );
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    expect(() => create(domain('a'), domain('b')), throwsArgumentError);
    expect(() => create(_MisclonedDomain('a', name: 'data'), packed()),
        throwsA(isA<Exception>()));
    expect(create(domain('a'), packed()).definitionName,
        equals(create(domain('b'), packed()).definitionName));
  });

  test('memory front buffer retains typed four-state data while stalled',
      () async {
    final dut = _TypedMemoryFrontHarness();
    await dut.build();
    final value = LogicValue.ofString('10xz0101');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'validIn': 0,
        'dataIn': 0,
        'readyOut': 0,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({'clk': 0, 'reset': 0, 'validIn': 1, 'dataIn': value},
          {'readyIn': 1}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': value}),
      Vector({'clk': 0, 'validIn': 0, 'dataIn': 0x5a}, {'dataOut': value}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': value}),
      Vector({'clk': 0, 'readyOut': 1}, {'validOut': 1, 'dataOut': value}),
      Vector({'clk': 1}, {'validOut': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('metadata writes compare declared schemas across packed lanes', () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    ReadyValidMultiMetadataTable<Logic> create(List<Logic> payloads) =>
        ReadyValidMultiMetadataTable<Logic>(
          clk: Logic(),
          reset: Logic(),
          writes: [
            for (final payload in payloads)
              ReadyAndValidInterface<Tagged<Logic>>(
                  Tagged<Logic>(payload, tagWidth: 1)),
          ],
          lookupTags: [Logic()],
          capacity: 2,
        );

    expect(() => create([domain('a'), packed(), domain('b')]),
        throwsArgumentError);
    expect(() => create([domain('a'), packed()]), returnsNormally);
    expect(() => create([_MisclonedDomain('a', name: 'data')]),
        throwsA(isA<Exception>()));
    expect(create([packed(), domain('a')]).definitionName,
        equals(create([packed(), domain('b')]).definitionName));
  });

  test('lifecycle and completion writes reject incompatible schemas', () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    List<ReadyValidInterface<Tagged<Logic>>> writes(String last) => [
          ReadyAndValidInterface(Tagged<Logic>(domain('a'), tagWidth: 1)),
          ReadyAndValidInterface(
              Tagged<Logic>(Logic(name: 'data', width: 8), tagWidth: 1)),
          ReadyAndValidInterface(Tagged<Logic>(domain(last), tagWidth: 1)),
        ];
    ReadyValidInterface<Logic> mask() =>
        ReadyAndValidInterface(Logic(width: 2));
    Module lifecycle(String last) => ReadyValidMultiLifecycleTracker<Logic>(
          clk: Logic(),
          reset: Logic(),
          quiesce: Logic(),
          allocations: writes(last),
          cancellationMask: mask(),
          releaseMask: mask(),
          lookupTags: [Logic()],
          capacity: 2,
        );
    Module completion(String last) =>
        ReadyValidMultiTaggedCompletionTable<Logic>(
          clk: Logic(),
          reset: Logic(),
          writes: writes(last),
          cancellationMask: mask(),
          releaseMask: mask(),
          lookupTags: [Logic()],
          capacity: 2,
        );
    for (final create in [lifecycle, completion]) {
      expect(() => create('b'), throwsArgumentError);
      expect(() => create('a'), returnsNormally);
    }
  });

  test('retirement checks corresponding lanes independently', () async {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    ReadyValidMultiRetirementSelector<Logic> create(List<Logic> inputs,
            {required bool mismatch}) =>
        ReadyValidMultiRetirementSelector<Logic>(
          clk: Logic(),
          reset: Logic(),
          quiesce: Logic(),
          headWindow: CompactedLanes(
            TypedLogicArray<Logic, LogicValue>(
                [2], ({name}) => Logic(name: name)),
            countWidth: 2,
          ),
          completionValid: Logic(width: 2),
          completionData: inputs,
          retirementAllowed: Logic(width: 2),
          downstream: IrrevocableReadyValidInterface(CompactedLanes(
            TypedLogicArray<Tagged<Logic>, LogicValue>([2], ({name}) {
              final lane = name!.endsWith('0') ? 'a' : 'b';
              return Tagged<Logic>(domain(mismatch && lane == 'b' ? 'c' : lane),
                  tagWidth: 1, name: name);
            }),
            countWidth: 2,
          )),
        );
    expect(() => create([domain('a'), domain('b')], mismatch: true),
        throwsArgumentError);
    final selector = create([domain('a'), domain('b')], mismatch: false);
    await selector.build();
    expect(selector.downstream.data.lanes.arrayElements, hasLength(2));
  });

  test('tag translation validates schemas and completion policy identity', () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    Logic finalBeat(Logic data) => data[0];
    ReadyValidTagTranslator<Logic, Logic> create(
      Logic request,
      Logic requestOut,
      Logic response,
      Logic responseOut, {
      TransactionCompletionPredicate<Logic>? completion,
      String completionName = 'everyBeat',
    }) =>
        ReadyValidTagTranslator<Logic, Logic>(
          clk: Logic(),
          reset: Logic(),
          upstreamRequests:
              ReadyAndValidInterface(Tagged<Logic>(request, tagWidth: 2)),
          downstreamRequests:
              ReadyAndValidInterface(Tagged<Logic>(requestOut, tagWidth: 1)),
          downstreamResponses:
              ReadyAndValidInterface(Tagged<Logic>(response, tagWidth: 1)),
          upstreamResponses:
              ReadyAndValidInterface(Tagged<Logic>(responseOut, tagWidth: 2)),
          maxInFlight: 2,
          responseCompletion: completion ?? completesTransactionOnEveryBeat,
          responseCompletionName: completionName,
        );

    expect(() => create(domain('a'), domain('b'), packed(), packed()),
        throwsArgumentError);
    expect(() => create(packed(), packed(), domain('a'), domain('b')),
        throwsArgumentError);
    expect(() => create(domain('a'), packed(), packed(), domain('b')),
        returnsNormally);
    expect(
        () => create(packed(), packed(), packed(), packed(),
            completion: finalBeat),
        throwsArgumentError);
    expect(
        create(packed(), packed(), packed(), packed()).definitionName,
        isNot(create(packed(), packed(), packed(), packed(),
                completion: finalBeat, completionName: 'finalBeat')
            .definitionName));
  });

  test('single-pool and multi-pool interfaces expose the same event view', () {
    final single = CreditInterface(Logic.port('data', 8));
    final singleFlow = single.creditFlow;
    single.valid.put(1);
    single.creditReturn.put(0);
    expect(singleFlow.debit.value, LogicValue.one);
    expect(singleFlow.invalidPool.value, LogicValue.zero);

    final multi = MultiPoolCreditInterface(Logic.port('data', 8), poolCount: 3);
    final flow = multi.creditFlow;
    multi.valid.put(1);
    multi.pool.put(2);
    multi.creditReturn.put(5);
    expect(flow.debit.value.toInt(), 4);
    expect(flow.creditReturn.value.toInt(), 5);
    expect(flow.invalidPool.value, LogicValue.zero);

    multi.pool.put(3);
    expect(flow.debit.value.toInt(), 0);
    expect(flow.invalidPool.value, LogicValue.one);
    multi.valid.put(0);
    expect(flow.invalidPool.value, LogicValue.zero);
  });

  test('credit view rejects missing or undersized selectors', () {
    expect(
        () => CreditFlowControl(valid: Logic(), creditReturn: Logic(width: 3)),
        throwsArgumentError);
    expect(
        () => CreditFlowControl(
            valid: Logic(), pool: Logic(), creditReturn: Logic(width: 3)),
        throwsArgumentError);
  });

  for (final multiPool in [false, true]) {
    test('typed credit bridges preserve sidebands: multiPool=$multiPool',
        () async {
      final module = _CreditBridge(multiPool: multiPool);
      await module.build();
      expect(module.input('input_data'), isA<_Payload>());
      expect(module.output('output_data'), isA<_Payload>());
      final vectors = [
        Vector({
          'input_data': 0xa5,
          'input_valid': 1,
          'input_sideband': 1,
          'output_creditReturn': multiPool ? 2 : 1,
          if (multiPool) 'input_pool': 1,
        }, {
          'output_data': 0xa5,
          'output_valid': 1,
          'output_sideband': 1,
          'input_creditReturn': multiPool ? 2 : 1,
          if (multiPool) 'output_pool': 1,
        }),
      ];
      await SimCompare.checkFunctionalVector(module, vectors);
      SimCompare.checkIverilogVector(module, vectors);
    });

    test('credit connections reject mismatched layouts: multiPool=$multiPool',
        () {
      PairInterface channel(Logic payload) => multiPool
          ? MultiPoolCreditInterface(payload, poolCount: 2)
          : CreditInterface(payload);
      for (final role in [PairRole.consumer, PairRole.provider]) {
        expect(
            () => _Connection(
                channel(_Payload()),
                channel(LogicStructure([
                  Logic(name: 'other', width: 4),
                  Logic(name: 'high', width: 4),
                ], name: 'data')),
                role),
            throwsA(isA<PortTypeException>()));
      }
    });

    test('credit connections validate semantic metadata: multiPool=$multiPool',
        () {
      PairInterface channel(Logic payload) => multiPool
          ? MultiPoolCreditInterface<Logic>(payload, poolCount: 2)
          : CreditInterface<Logic>(payload);
      for (final role in [PairRole.consumer, PairRole.provider]) {
        expect(
            () => _Connection(channel(_DomainLogic('first', name: 'data')),
                channel(_DomainLogic('second', name: 'data')), role),
            throwsA(isA<PortTypeException>()));
        expect(
            () => _Connection(channel(_DomainLogic('first', name: 'data')),
                channel(Logic(name: 'data', width: 8)), role),
            returnsNormally);
      }
    });

    test('credit clone rejects changed metadata: multiPool=$multiPool', () {
      final channel = multiPool
          ? MultiPoolCreditInterface<Logic>(
              _MisclonedDomain('first', name: 'data'),
              poolCount: 2)
          : CreditInterface<Logic>(_MisclonedDomain('first', name: 'data'));
      expect(channel.clone, throwsA(isA<Exception>()));
    });

    test(
        'credit ports reject conflicting provider directions: '
        'multiPool=$multiPool', () {
      PairInterface channel() => multiPool
          ? MultiPoolCreditInterface(Logic(name: 'data'), poolCount: 2)
          : CreditInterface(Logic(name: 'data'));
      for (final input in [true, false]) {
        expect(
            () => _CreditInOutRegistration(channel(), channel(), input: input),
            throwsA(isA<PortTypeException>()));
      }
    });

    test(
        'credit consumers accept widened four-state constants: '
        'multiPool=$multiPool', () async {
      final module = _ScalarCreditHarness(multiPool: multiPool);
      await module.build();
      final vectors = [
        Vector({'validIn': 1}, {'out': LogicValue.ofString('10xz')})
      ];
      await SimCompare.checkFunctionalVector(module, vectors);
      SimCompare.checkIverilogVector(module, vectors);
    });

    test('credit ports preserve unpacked typed arrays: multiPool=$multiPool',
        () async {
      TypedLogicArray<_Payload, LogicValue> array() =>
          TypedLogicArray<_Payload, LogicValue>([2], _Payload.new,
              name: 'data', numUnpackedDimensions: 1);
      PairInterface channel(Logic payload) => multiPool
          ? MultiPoolCreditInterface(payload, poolCount: 2)
          : CreditInterface(payload);
      final module =
          _Connection(channel(array()), channel(array()), PairRole.consumer);
      await module.build();
      final input =
          module.input('data') as TypedLogicArray<_Payload, LogicValue>;
      expect(input.dimensions, [2]);
      expect(input.numUnpackedDimensions, 1);
      expect(module.dumpSystemVerilog(), contains('module'));
    });
  }

  test('credit storage and adapters reject incompatible declared payloads', () {
    Logic first() => _DomainLogic('first', name: 'data');
    Logic second() => _DomainLogic('second', name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    final constructors = <Module Function(Logic, Logic)>[
      (a, b) => CreditFifo<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: CreditInterface<Logic>(a),
            downstream: CreditInterface<Logic>(b),
            depth: 2,
            initialDownstreamCredits: 2,
          ),
      (a, b) => CreditToReadyValidAdapter<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: CreditInterface<Logic>(a),
            downstream: ReadyAndValidInterface<Logic>(b),
            depth: 2,
          ),
      (a, b) => ReadyValidToCreditAdapter<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: ReadyAndValidInterface<Logic>(a),
            downstream: CreditInterface<Logic>(b),
            depth: 2,
            initialDownstreamCredits: 2,
          ),
      (a, b) => MultiPoolCreditToReadyValidAdapter<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: MultiPoolCreditInterface<Logic>(a, poolCount: 2),
            downstreams: [
              ReadyAndValidInterface<Logic>(Logic(name: 'data', width: 8)),
              ReadyAndValidInterface<Logic>(b),
            ],
            depthPerPool: 2,
          ),
      (a, b) => SharedPoolCreditToReadyValidAdapter<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: MultiPoolCreditInterface<Logic>(a, poolCount: 2),
            downstreams: [
              ReadyAndValidInterface<Logic>(Logic(name: 'data', width: 8)),
              ReadyAndValidInterface<Logic>(b),
            ],
            totalCapacity: 2,
          ),
    ];
    for (final create in constructors) {
      expect(() => create(first(), second()), throwsArgumentError);
      expect(() => create(first(), packed()), returnsNormally);
      expect(create(packed(), first()).definitionName,
          equals(create(packed(), second()).definitionName));
    }
  });

  for (final shared in [false, true]) {
    test(
        'multi-pool adapter retains structured payload while stalled: '
        'shared=$shared', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstream =
          MultiPoolCreditInterface<_Payload>(_Payload(), poolCount: 2);
      final downstreams = [
        for (var pool = 0; pool < 2; pool++)
          ReadyAndValidInterface<_Payload>(_Payload())
      ];
      final module = shared
          ? SharedPoolCreditToReadyValidAdapter<_Payload>(
              clk: clk,
              reset: reset,
              upstream: upstream,
              downstreams: downstreams,
              totalCapacity: 2,
            )
          : MultiPoolCreditToReadyValidAdapter<_Payload>(
              clk: clk,
              reset: reset,
              upstream: upstream,
              downstreams: downstreams,
              depthPerPool: 2,
            );
      await module.build();
      unawaited(Simulator.run());
      reset.inject(1);
      upstream.valid.inject(0);
      upstream.pool.inject(1);
      for (final downstream in downstreams) {
        downstream.ready.inject(0);
      }
      await clk.nextPosedge;
      reset.inject(0);
      upstream.data.inject(0xa5);
      upstream.valid.inject(1);
      await clk.nextPosedge;
      upstream.valid.inject(0);
      await Simulator.tick();
      expect(downstreams[0].valid.value, LogicValue.zero);
      expect(downstreams[1].valid.value, LogicValue.one);
      expect(downstreams[1].data.value.toInt(), 0xa5);
      await clk.nextPosedge;
      expect(downstreams[1].valid.value, LogicValue.one);
      expect(downstreams[1].data.value.toInt(), 0xa5);
      downstreams[1].ready.inject(1);
      await Simulator.tick();
      expect(upstream.creditReturn.value.toInt(), 2);
      await clk.nextPosedge;
      await Simulator.tick();
      expect(downstreams[1].valid.value, LogicValue.zero);
      await Simulator.endSimulation();
    });
  }

  test('credit CDC bridges validate schemas and use width-based names', () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    final constructors = <Module Function(Logic, Logic)>[
      (a, b) => CreditAsyncFifoBridge<Logic>(
            writeClk: Logic(),
            readClk: Logic(),
            writeReset: Logic(),
            readReset: Logic(),
            upstream: CreditInterface<Logic>(a),
            downstream: ReadyAndValidInterface<Logic>(b),
            depth: 2,
          ),
      (a, b) => MultiPoolCreditAsyncFifoBridge<Logic>(
            writeClk: Logic(),
            readClk: Logic(),
            writeReset: Logic(),
            readReset: Logic(),
            upstream: MultiPoolCreditInterface<Logic>(a, poolCount: 1),
            downstreams: [ReadyAndValidInterface<Logic>(b)],
            depthPerPool: 2,
          ),
      (a, b) => SharedPoolCreditAsyncFifoBridge<Logic>(
            writeClk: Logic(),
            readClk: Logic(),
            writeReset: Logic(),
            readReset: Logic(),
            upstream: MultiPoolCreditInterface<Logic>(a, poolCount: 1),
            downstreams: [ReadyAndValidInterface<Logic>(b)],
            depth: 2,
          ),
    ];
    for (final create in constructors) {
      expect(() => create(domain('a'), domain('b')), throwsArgumentError);
      expect(() => create(domain('a'), packed()), returnsNormally);
      expect(create(packed(), domain('a')).definitionName,
          equals(create(packed(), domain('b')).definitionName));
    }
  });

  test('credit CDC retains a structured payload until accepted', () async {
    final writeClk = SimpleClockGenerator(10).clk;
    final readClk = SimpleClockGenerator(14).clk;
    final writeReset = Logic();
    final readReset = Logic();
    final upstream = CreditInterface<_Payload>(_Payload());
    final downstream = ReadyAndValidInterface<_Payload>(_Payload());
    final dut = CreditAsyncFifoBridge<_Payload>(
      writeClk: writeClk,
      readClk: readClk,
      writeReset: writeReset,
      readReset: readReset,
      upstream: upstream,
      downstream: downstream,
      depth: 2,
    );
    await dut.build();
    unawaited(Simulator.run());
    writeReset.inject(1);
    readReset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await writeClk.nextPosedge;
    await readClk.nextPosedge;
    await writeClk.nextPosedge;
    writeReset.inject(0);
    readReset.inject(0);
    await writeClk.nextNegedge;
    upstream.data.inject(0xa5);
    upstream.valid.inject(1);
    await writeClk.nextPosedge;
    await writeClk.nextNegedge;
    upstream.valid.inject(0);
    for (var cycle = 0;
        cycle < 12 && downstream.valid.value != LogicValue.one;
        cycle++) {
      await readClk.nextNegedge;
    }
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0xa5);
    await readClk.nextPosedge;
    await readClk.nextNegedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value.toInt(), 0xa5);
    downstream.ready.inject(1);
    await readClk.nextPosedge;
    var returned = false;
    for (var cycle = 0; cycle < 12 && !returned; cycle++) {
      await writeClk.nextNegedge;
      returned = upstream.creditReturn.value == LogicValue.one;
    }
    expect(returned, isTrue);
    await Simulator.endSimulation();
  });

  test('credit mux rejects incompatible declared inputs through packed output',
      () {
    CreditInterface<Logic> input(Logic payload) => CreditInterface<Logic>(
          payload,
          contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
        );
    CreditRoundRobinMux<Logic> create(Logic a, Logic b, Logic out) =>
        CreditRoundRobinMux<Logic>(
          clk: Logic(),
          reset: Logic(),
          upstreams: [input(a), input(b)],
          downstream: CreditInterface<Logic>(out),
          inputDepth: 1,
          initialDownstreamCredits: 1,
          maximumDownstreamCredits: 1,
        );
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    expect(
        () => create(domain('a'), domain('b'), packed()), throwsArgumentError);
    expect(() => create(domain('a'), packed(), domain('a')), returnsNormally);
    expect(create(domain('a'), packed(), packed()).definitionName,
        equals(create(domain('b'), packed(), packed()).definitionName));
  });

  test('typed policy mux preserves four-state packed bridge in RTL', () async {
    final dut = _TypedPolicyMuxHarness();
    await dut.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 0,
        'request0': 1,
        'request1': 0,
        'first': LogicValue.ofString('10xz0101'),
        'second': 0x3c,
      }, {
        'out': LogicValue.ofString('10xz0101'),
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'request0': 0,
        'request1': 1,
        'first': 0xa5,
        'second': LogicValue.ofString('01zx1010'),
      }, {
        'out': LogicValue.ofString('01zx1010'),
      }),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('credited and mixed forks validate each output shape', () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    CreditInterface<Logic> credit(Logic payload) => CreditInterface<Logic>(
          payload,
          contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
        );
    final constructors = <Module Function(Logic, Logic)>[
      (a, b) => CreditSelectiveFork<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: credit(a),
            downstreams: [credit(b)],
            selection: Logic(),
          ),
      (a, b) => CreditToReadyValidSelectiveFork<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: credit(a),
            downstreams: [ReadyAndValidInterface<Logic>(b)],
            selection: Logic(),
          ),
      (a, b) => ReadyValidToCreditSelectiveFork<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: ReadyAndValidInterface<Logic>(a),
            downstreams: [credit(b)],
            selection: Logic(),
          ),
    ];
    for (final create in constructors) {
      expect(() => create(domain('a'), domain('b')), throwsArgumentError);
      expect(() => create(domain('a'), packed()), returnsNormally);
      expect(create(packed(), domain('a')).definitionName,
          equals(create(packed(), domain('b')).definitionName));
    }
  });

  test('request response router checks request and response schemas', () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    ReadyValidRequestResponseRouter<Logic, Logic> create(
            Logic firstRequest, Logic secondRequest, Logic response) =>
        ReadyValidRequestResponseRouter<Logic, Logic>(
          clk: Logic(),
          reset: Logic(),
          upstreamRequests: [
            ReadyAndValidInterface<Logic>(firstRequest),
            ReadyAndValidInterface<Logic>(secondRequest),
          ],
          downstreamRequests: ReadyAndValidInterface<Logic>(packed()),
          downstreamResponses: ReadyAndValidInterface<Logic>(domain('result')),
          upstreamResponses: [
            ReadyAndValidInterface<Logic>(packed()),
            ReadyAndValidInterface<Logic>(response),
          ],
          maximumOutstanding: 2,
        );
    expect(() => create(domain('a'), domain('b'), domain('result')),
        throwsArgumentError);
    expect(() => create(domain('a'), packed(), domain('other')),
        throwsArgumentError);
    expect(
        () => create(domain('a'), packed(), domain('result')), returnsNormally);
    expect(create(domain('a'), packed(), domain('result')).definitionName,
        equals(create(domain('b'), packed(), domain('result')).definitionName));
  });

  test('virtual channel router checks payload schemas across ports', () async {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    ReadyValidVirtualChannelRouter<Logic> create(Logic input, Logic output) =>
        ReadyValidVirtualChannelRouter<Logic>(
          clk: Logic(),
          reset: Logic(),
          upstreams: [
            ReadyAndValidInterface(PoolRequest<Logic>(input, poolCount: 1)),
          ],
          downstreams: [
            ReadyAndValidInterface(PoolRequest<Logic>(output, poolCount: 1)),
          ],
          creditReturnCounts: [Logic()],
          inputVcCount: 1,
          outputVcCount: 1,
          inputVcDepth: 2,
          maximumOutputVcCredits: [1],
          initialOutputVcCredits: [1],
          routeCandidateGenerator: (_) => Const(1),
          isFirst: (_) => Const(1),
          isFinal: (_) => Const(1),
        );
    expect(() => create(domain('a'), domain('b')), throwsArgumentError);
    expect(() => create(domain('a'), packed()), returnsNormally);
    expect(create(packed(), domain('a')).definitionName,
        equals(create(packed(), domain('b')).definitionName));
    final dut = create(_Payload(), Logic(name: 'data', width: 8));
    await dut.build();
    SimCompare.checkIverilogVector(dut, [], buildOnly: true);
  });

  test('tagged writeback and decode status reject malformed nested clones', () {
    Logic malformed() => _MisclonedDomain('original', name: 'data');
    expect(
        () => ExecutionWritebackEvent<Logic>(malformed(),
                destinationWidth: 3, domainWidth: 2)
            .clone(),
        throwsA(isA<Exception>()));
    expect(
        () => BlockDecodeStatus(malformed(),
                syndromeWidth: 2, correctionCountWidth: 2)
            .clone(),
        throwsA(isA<Exception>()));
    expect(() => Tagged<Logic>(malformed(), tagWidth: 2).clone(),
        throwsA(isA<Exception>()));
    expect(() => RecoveryEvent<Logic>(malformed(), indexWidth: 2).clone(),
        throwsA(isA<Exception>()));
    expect(
        () => ReservationStationEntry<Logic, Logic>(malformed(),
                operands: [], tagWidth: 2, ageWidth: 2)
            .clone(),
        throwsA(isA<Exception>()));
    expect(
        () => UncachedMemoryReadRequest<Logic>(malformed(),
                addressWidth: 16, byteCount: 2)
            .clone(),
        throwsA(isA<Exception>()));
  });

  test('recovery sequencer validates typed source and output schemas', () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    ReadyValidRecoverySequencer<Logic> create(
            List<Logic> sources, Logic result) =>
        ReadyValidRecoverySequencer<Logic>(
          clk: Logic(),
          reset: Logic(),
          start: ReadyAndValidInterface<Logic>(Logic(name: 'data')),
          events: ReadyAndValidInterface<RecoveryEvent<Logic>>(
              RecoveryEvent<Logic>(result, indexWidth: 1)),
          sourceEntries: sources,
        );
    expect(() => create([], packed()), throwsArgumentError);
    expect(() => create([domain('a'), domain('b')], packed()),
        throwsArgumentError);
    expect(() => create([domain('a'), packed()], domain('a')), returnsNormally);
    expect(create([domain('a'), packed()], packed()).definitionName,
        equals(create([domain('b'), packed()], packed()).definitionName));
  });

  test('dependency tracker checks all wakeup schemas and names definitions',
      () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    DependencyTracker<Logic> create(Logic load, List<Logic> wakeups) =>
        DependencyTracker<Logic>(
          clk: Logic(),
          reset: Logic(),
          load: ReadyAndValidInterface(
              DependencyOperand<Logic>(load, tagWidth: 2)),
          wakeups: [
            for (final data in wakeups)
              ReadyAndValidInterface(WakeupEvent<Logic>(data, tagWidth: 2)),
          ],
          invalidation: ReadyAndValidInterface(WakeupInvalidation(tagWidth: 2)),
        );
    expect(() => create(packed(), [domain('a'), domain('b')]),
        throwsArgumentError);
    expect(() => create(domain('a'), [packed()]), returnsNormally);
    expect(create(domain('a'), [packed()]).definitionName,
        equals(create(domain('b'), [packed()]).definitionName));
  });

  test('structured dependency captures packed wakeups in simulation and RTL',
      () async {
    final dut = _TypedDependencyHarness();
    await dut.build();
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'loadValid': 0,
        'loadData': 0,
        'wakeupValid': 0,
        'wakeupData': 0,
        'speculative': 0,
        'invalidate': 0,
      }, {}),
      Vector({'clk': 1}, {'ready': 0}),
      Vector({
        'clk': 0,
        'reset': 0,
        'loadValid': 1,
        'wakeupValid': 1,
        'wakeupData': 0xa5,
        'speculative': 1,
      }, {}),
      Vector({'clk': 1}, {'data': 0xa5, 'ready': 1, 'isSpeculative': 1}),
      Vector({'clk': 0, 'loadValid': 0, 'wakeupValid': 0, 'invalidate': 1}, {}),
      Vector({'clk': 1}, {'ready': 0, 'isSpeculative': 0}),
      Vector({
        'clk': 0,
        'wakeupValid': 1,
        'wakeupData': 0x5a,
        'speculative': 0,
      }, {}),
      Vector({'clk': 1}, {'data': 0x5a, 'ready': 1, 'isSpeculative': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('multi-issue queue checks operation and wakeup payload schemas',
      () async {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    ReservationStationEntry<Logic, Logic> entry(Logic op, Logic operand) =>
        ReservationStationEntry<Logic, Logic>(
          op,
          operands: [DependencyOperand<Logic>(operand, tagWidth: 2)],
          tagWidth: 2,
          ageWidth: 2,
        );
    ReadyValidMultiIssueQueue<Logic, Logic> create(
        Logic op, Logic issuedOp, List<Logic> wakeups,
        {Logic? secondIssuedOp, int cancelReasonWidth = 1}) {
      final prototype = entry(op, packed());
      return ReadyValidMultiIssueQueue<Logic, Logic>(
        clk: Logic(),
        reset: Logic(),
        quiesce: Logic(),
        dispatch: IrrevocableReadyValidInterface(CompactedLanes(
          TypedLogicArray<ReservationStationEntry<Logic, Logic>, LogicValue>(
              [1], prototype.cloneTyped),
          countWidth: 1,
        )),
        issues: [
          ReadyAndValidInterface(entry(issuedOp, packed())),
          if (secondIssuedOp != null)
            ReadyAndValidInterface(entry(secondIssuedOp, packed())),
        ],
        wakeups: [
          for (final data in wakeups)
            ReadyAndValidInterface(WakeupEvent<Logic>(data, tagWidth: 2)),
        ],
        invalidation: ReadyAndValidInterface(WakeupInvalidation(tagWidth: 2)),
        cancel: ReadyAndValidInterface(
            TagCancel(tagWidth: 2, reasonWidth: cancelReasonWidth)),
        cancellationMask: ReadyAndValidInterface(Logic()),
        structuralReady: [Logic(), if (secondIssuedOp != null) Logic()],
        capacity: 1,
      );
    }

    expect(() => create(domain('a'), domain('b'), [packed()]),
        throwsArgumentError);
    expect(() => create(packed(), packed(), [domain('a'), domain('b')]),
        throwsArgumentError);
    expect(() => create(domain('a'), packed(), [packed()]), returnsNormally);
    final fanout =
        create(packed(), domain('a'), [packed()], secondIssuedOp: domain('b'));
    await fanout.build();
    SimCompare.checkIverilogVector(fanout, [], buildOnly: true);
    expect(create(domain('a'), packed(), [packed()]).definitionName,
        equals(create(domain('b'), packed(), [packed()]).definitionName));
    expect(
        create(packed(), packed(), [packed()]).definitionName,
        isNot(create(packed(), packed(), [packed()], cancelReasonWidth: 2)
            .definitionName));
  });

  test('switches validate declared schemas through packed payloads', () async {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    ReadyValidVirtualOutputQueueSwitch<Logic> voq(List<Logic> inputs,
            [List<Logic>? outputs]) =>
        ReadyValidVirtualOutputQueueSwitch<Logic>(
          clk: Logic(),
          reset: Logic(),
          upstreams: [
            for (final data in inputs)
              ReadyAndValidInterface(
                  PoolRequest<Logic>(data, poolCount: outputs?.length ?? 1)),
          ],
          downstreams: [
            for (final data in outputs ?? [packed()])
              ReadyAndValidInterface<Logic>(data),
          ],
          inputCapacity: 2,
        );
    CompactedLanes<Logic> lanes(Logic data) => CompactedLanes<Logic>(
          TypedLogicArray<Logic, LogicValue>([1], data.cloneTyped,
              name: 'lanes'),
          countWidth: 1,
        );
    ReadyValidCountedSpeedupSwitch<Logic> counted(List<Logic> inputs,
            [List<Logic>? outputs]) =>
        ReadyValidCountedSpeedupSwitch<Logic>(
          clk: Logic(),
          reset: Logic(),
          upstreams: [
            for (final data in inputs) ReadyAndValidInterface(lanes(data)),
          ],
          downstreams: [
            for (final data in outputs ?? [packed()])
              ReadyAndValidInterface(lanes(data)),
          ],
          destinationGenerator: (_) => Const(0),
          inputCapacity: 2,
          speedup: 1,
        );
    for (final (create, allowsDistinctOutputs) in [
      (voq, false),
      (counted, true),
    ]) {
      expect(() => create([domain('a'), domain('b')]), throwsArgumentError);
      expect(() => create([domain('a'), packed()]), returnsNormally);
      if (!allowsDistinctOutputs) {
        expect(() => create([packed()], [domain('a'), domain('b')]),
            throwsArgumentError);
      }
      final fanout = create(
          [packed()], [domain('a'), domain(allowsDistinctOutputs ? 'b' : 'a')]);
      await fanout.build();
      SimCompare.checkIverilogVector(fanout, [], buildOnly: true);
      expect(create([domain('a')]).definitionName,
          equals(create([domain('b')]).definitionName));
    }
  });

  test('Hamming adapter validates endpoint schemas and retains packed bridge',
      () async {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    ReadyValidHammingEccAdapter<Logic> create(Logic input, Logic output) =>
        ReadyValidHammingEccAdapter<Logic>(
          upstream: ReadyAndValidInterface<Logic>(input),
          downstream: ReadyAndValidInterface<Logic>(output),
          errorMask: Logic(width: 13),
        );
    expect(() => create(domain('a'), domain('b')), throwsArgumentError);
    expect(create(domain('a'), packed()).definitionName,
        equals(create(domain('b'), packed()).definitionName));
    final dut = create(_Payload(), packed());
    await dut.build();
    SimCompare.checkIverilogVector(dut, [], buildOnly: true);
  });

  test('Reed-Solomon adapter checks declared endpoint payloads', () {
    final code = ReedSolomonCode(
      field:
          BinaryExtensionField(modulus: BinaryPolynomial.fromBinary('10011')),
      length: 5,
      messageSymbols: 2,
    );
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    ReadyValidReedSolomonEccAdapter create(Logic input, Logic output) =>
        ReadyValidReedSolomonEccAdapter(
          code: code,
          correctionCapacity: 1,
          upstream: ReadyAndValidInterface<Logic>(input),
          downstream: ReadyAndValidInterface<Logic>(output),
          errorMask: Logic(width: 20),
        );
    expect(() => create(domain('a'), domain('b')), throwsArgumentError);
    expect(create(domain('a'), packed()).definitionName,
        equals(create(domain('b'), packed()).definitionName));
  });

  test('replay buffer validates payloads and shares names across equal widths',
      () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    ReadyValidTaggedReplayBuffer<Logic> create(Logic input, Logic output) =>
        ReadyValidTaggedReplayBuffer<Logic>(
          clk: Logic(),
          reset: Logic(),
          upstream:
              ReadyAndValidInterface(TaggedReplay<Logic>(input, tagWidth: 1)),
          downstream:
              ReadyAndValidInterface(TaggedReplay<Logic>(output, tagWidth: 1)),
          cancel: ReadyAndValidInterface(TagCancel(tagWidth: 1)),
          selectedTag: Logic(),
          tagCount: 2,
        );
    expect(() => create(domain('a'), domain('b')), throwsArgumentError);
    expect(() => create(_MisclonedDomain('a', name: 'data'), packed()),
        throwsA(isA<Exception>()));
    expect(create(domain('a'), packed()).definitionName,
        equals(create(domain('b'), packed()).definitionName));
    expect(() => create(_Payload(), packed()), returnsNormally);
  });

  test('typed replay retains four-state payload under backpressure', () async {
    final dut = _TypedReplayHarness();
    await dut.build();
    final value = LogicValue.ofString('10xz0101');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'validIn': 0,
        'dataIn': 0,
        'readyOut': 0,
      }, {}),
      Vector({'clk': 1}, {'validOut': 0, 'occupied': 0}),
      Vector({'clk': 0, 'reset': 0, 'validIn': 1, 'dataIn': value},
          {'readyIn': 1}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': value, 'occupied': 1}),
      Vector({'clk': 0, 'validIn': 0, 'dataIn': 0x5a}, {'dataOut': value}),
      Vector({'clk': 1}, {'validOut': 1, 'dataOut': value, 'occupied': 1}),
      Vector({'clk': 0, 'readyOut': 1}, {'validOut': 1, 'dataOut': value}),
      Vector({'clk': 1}, {'validOut': 0, 'occupied': 0}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('rewindable windows retain typed payloads and use width-based names',
      () async {
    ReadyValidRewindableOrderWindow<Logic> create(Logic payload) =>
        ReadyValidRewindableOrderWindow<Logic>(
          clk: Logic(),
          reset: Logic(),
          flush: Logic(),
          enqueue: IrrevocableReadyValidInterface(CompactedLanes(
            TypedLogicArray<Logic, LogicValue>([1], payload.cloneTyped),
            countWidth: 1,
          )),
          retire: ReadyAndValidInterface(Logic(width: 2)),
          rewind: ReadyAndValidInterface(OrderedTag(tagWidth: 1, ageWidth: 3)),
          capacity: 2,
          sequenceWidth: 3,
        );
    final structured = create(_Payload());
    expect(structured.headWindow.lanes.arrayElements.single, isA<_Payload>());
    await structured.build();
    SimCompare.checkIverilogVector(structured, [], buildOnly: true);
    expect(create(_DomainLogic('a', name: 'data')).definitionName,
        equals(create(_DomainLogic('b', name: 'data')).definitionName));
    expect(() => create(_MisclonedDomain('a', name: 'data')),
        throwsA(isA<Exception>()));
    final heterogeneous = TypedLogicArray<Logic, LogicValue>([2],
        ({name}) => _DomainLogic(name!.endsWith('0') ? 'a' : 'b', name: name));
    expect(
        () => ReadyValidRewindableOrderWindow<Logic>(
              clk: Logic(),
              reset: Logic(),
              flush: Logic(),
              enqueue: IrrevocableReadyValidInterface(
                  CompactedLanes(heterogeneous, countWidth: 2)),
              retire: ReadyAndValidInterface(Logic(width: 2)),
              rewind:
                  ReadyAndValidInterface(OrderedTag(tagWidth: 1, ageWidth: 3)),
              capacity: 2,
              sequenceWidth: 3,
            ),
        throwsArgumentError);
  });

  test('load-store policy validates each selection set', () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    LoadQueueEntry<Logic> load(Logic metadata, {int addressWidth = 8}) =>
        LoadQueueEntry<Logic>(
          metadata,
          addressWidth: addressWidth,
          byteCount: 1,
          memorySequenceWidth: 4,
          loadSequenceWidth: 4,
          destinationTagWidth: 2,
        );
    StoreQueueEntry<Logic> store(Logic metadata) => StoreQueueEntry<Logic>(
          metadata,
          dataWidth: 8,
          addressWidth: 8,
          byteCount: 1,
          memorySequenceWidth: 4,
          storeSequenceWidth: 4,
        );
    LoadStoreQueuePolicy<Logic> create(List<LoadQueueEntry<Logic>> loads) =>
        LoadStoreQueuePolicy<Logic>(
          occupiedLoads: Logic(width: loads.length),
          occupiedStores: Logic(),
          loadEntries: loads,
          storeEntries: [store(packed())],
          maximumLiveEntries: loads.length + 1,
        );
    expect(() => create([load(domain('a')), load(packed()), load(domain('b'))]),
        throwsArgumentError);
    expect(() => create([load(packed()), load(packed(), addressWidth: 9)]),
        throwsArgumentError);
    expect(create([load(domain('a'))]).definitionName,
        equals(create([load(domain('b'))]).definitionName));
    expect(() => create([load(_Payload()), load(packed())]), returnsNormally);
  });

  test('load-store policy selects packed-bridge metadata without losing X/Z',
      () async {
    final dut = _TypedLsqPolicyHarness();
    await dut.build();
    final vectors = [
      Vector({
        'occupied': 1,
        'metadata0': LogicValue.ofString('10xz0101'),
        'metadata1': 0x3c,
      }, {
        'valid': 1,
        'selected': LogicValue.ofString('10xz0101'),
      }),
      Vector({
        'occupied': 2,
        'metadata0': 0x55,
        'metadata1': LogicValue.ofString('01zx1010'),
      }, {
        'valid': 1,
        'selected': LogicValue.ofString('01zx1010'),
      }),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('load-store boundary validates selected metadata and field geometry',
      () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    LoadQueueEntry<Logic> load(Logic metadata,
            {int addressWidth = 8, int loadSequenceWidth = 3}) =>
        LoadQueueEntry<Logic>(
          metadata,
          addressWidth: addressWidth,
          byteCount: 1,
          memorySequenceWidth: 3,
          loadSequenceWidth: loadSequenceWidth,
          destinationTagWidth: 2,
        );
    StoreQueueEntry<Logic> store(Logic metadata) => StoreQueueEntry<Logic>(
          metadata,
          dataWidth: 8,
          addressWidth: 8,
          byteCount: 1,
          memorySequenceWidth: 3,
          storeSequenceWidth: 3,
        );
    ReadyValidLoadStoreIssueBoundary<Logic> create(Logic input, Logic output,
            {bool wrongGeometry = false}) =>
        ReadyValidLoadStoreIssueBoundary<Logic>(
          clk: Logic(),
          reset: Logic(),
          quiesce: Logic(),
          selectedLoadValid: Logic(),
          selectedLoadTag: Logic(),
          selectedLoad: ConservativeLoadIssue(load(input), dataWidth: 8),
          selectedStoreValid: Logic(),
          selectedStoreTag: Logic(),
          selectedStore: store(packed()),
          loadIssue: ReadyAndValidInterface(Tagged(
              ConservativeLoadIssue(
                  load(output,
                      addressWidth: wrongGeometry ? 9 : 8,
                      loadSequenceWidth: wrongGeometry ? 2 : 3),
                  dataWidth: 8),
              tagWidth: 1)),
          loadExecutionUpdate: ReadyAndValidInterface(
              Tagged<Logic>(Logic(width: 2), tagWidth: 1)),
          storeDrain:
              ReadyAndValidInterface(Tagged(store(packed()), tagWidth: 1)),
          storeRelease: ReadyAndValidInterface(TagRelease(tagWidth: 1)),
        );
    expect(() => create(domain('a'), domain('b')), throwsArgumentError);
    expect(() => create(packed(), packed(), wrongGeometry: true),
        throwsArgumentError);
    expect(() => create(_Payload(), packed()), returnsNormally);
    expect(create(domain('a'), packed()).definitionName,
        equals(create(domain('b'), packed()).definitionName));
    expect(() => create(_MisclonedDomain('a', name: 'data'), packed()),
        throwsA(isA<Exception>()));
  });

  test('scalar issue facade identifies schemas and rejects unsafe wakeups', () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    ReservationStationEntry<Logic, Logic> entry(Logic op) =>
        ReservationStationEntry<Logic, Logic>(
          op,
          operands: [DependencyOperand<Logic>(packed(), tagWidth: 2)],
          tagWidth: 2,
          ageWidth: 2,
        );
    ReadyValidIssueQueue<Logic, Logic> create(Logic op, List<Logic> wakeups,
            {int cancelReasonWidth = 1}) =>
        ReadyValidIssueQueue<Logic, Logic>(
          clk: Logic(),
          reset: Logic(),
          dispatch: ReadyAndValidInterface(entry(op)),
          issue: ReadyAndValidInterface(entry(packed())),
          wakeups: [
            for (final data in wakeups)
              ReadyAndValidInterface(WakeupEvent<Logic>(data, tagWidth: 2)),
          ],
          invalidation: ReadyAndValidInterface(WakeupInvalidation(tagWidth: 2)),
          cancel: ReadyAndValidInterface(
              TagCancel(tagWidth: 2, reasonWidth: cancelReasonWidth)),
          structuralReady: Logic(),
          capacity: 1,
        );
    expect(() => create(packed(), [domain('a'), domain('b')]),
        throwsArgumentError);
    expect(create(domain('a'), [packed()]).definitionName,
        equals(create(domain('b'), [packed()]).definitionName));
    expect(
        create(packed(), [packed()]).definitionName,
        isNot(
            create(packed(), [packed()], cancelReasonWidth: 2).definitionName));
  });

  test('conservative LSQ checks each metadata sink against its request',
      () async {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    Logic packed() => Logic(name: 'data', width: 8);
    MemoryQueueRequest<Logic> request(Logic metadata) =>
        MemoryQueueRequest<Logic>(
          metadata,
          dataWidth: 8,
          addressWidth: 8,
          byteCount: 1,
          destinationTagWidth: 2,
        );
    LoadQueueEntry<Logic> load(Logic metadata) => LoadQueueEntry<Logic>(
          metadata,
          addressWidth: 8,
          byteCount: 1,
          memorySequenceWidth: 3,
          loadSequenceWidth: 3,
          destinationTagWidth: 2,
        );
    StoreQueueEntry<Logic> store(Logic metadata) => StoreQueueEntry<Logic>(
          metadata,
          dataWidth: 8,
          addressWidth: 8,
          byteCount: 1,
          memorySequenceWidth: 3,
          storeSequenceWidth: 3,
        );
    ReadyValidConservativeLoadStoreQueue<Logic> create(
      Logic input,
      Logic allocation,
      Logic loadOutput,
      Logic storeOutput,
    ) =>
        ReadyValidConservativeLoadStoreQueue<Logic>(
          clk: Logic(),
          reset: Logic(),
          quiesce: Logic(),
          request: ReadyAndValidInterface(request(input)),
          allocation: IrrevocableReadyValidInterface(AllocatedMemoryOperation(
              request(allocation),
              queueTagWidth: 1,
              sequenceWidth: 3)),
          loadAddressUpdate: ReadyAndValidInterface(
              Tagged(MemoryAccess(addressWidth: 8, byteCount: 1), tagWidth: 1)),
          storeAddressUpdate: ReadyAndValidInterface(
              Tagged(MemoryAccess(addressWidth: 8, byteCount: 1), tagWidth: 1)),
          storeDataUpdate: ReadyAndValidInterface(
              Tagged<Logic>(Logic(width: 8), tagWidth: 1)),
          loadRelease: ReadyAndValidInterface(TagRelease(tagWidth: 1)),
          storeCommit: ReadyAndValidInterface(TagRelease(tagWidth: 1)),
          loadCancellationMask: ReadyAndValidInterface(Logic()),
          storeCancellationMask: ReadyAndValidInterface(Logic()),
          loadIssue: IrrevocableReadyValidInterface(Tagged(
              ConservativeLoadIssue(load(loadOutput), dataWidth: 8),
              tagWidth: 1)),
          storeDrain: IrrevocableReadyValidInterface(
              Tagged(store(storeOutput), tagWidth: 1)),
          loadCount: 1,
          storeCount: 1,
          sequenceWidth: 3,
        );

    expect(() => create(domain('a'), domain('b'), packed(), packed()),
        throwsArgumentError);
    expect(() => create(domain('a'), packed(), domain('b'), packed()),
        throwsArgumentError);
    final first = create(domain('a'), packed(), packed(), packed());
    final second = create(domain('b'), packed(), packed(), packed());
    expect(first.definitionName, equals(second.definitionName));
    final fanout = create(packed(), domain('a'), domain('b'), domain('c'));
    await fanout.build();
    SimCompare.checkIverilogVector(fanout, [], buildOnly: true);
  });

  test('externally allocated LSQ checks update geometry and metadata identity',
      () {
    Logic domain(String value) => _DomainLogic(value, name: 'data');
    ReadyValidExternallyAllocatedLoadStoreState<Logic> create(
            Logic metadata, int addressWidth, int dataWidth) =>
        ReadyValidExternallyAllocatedLoadStoreState<Logic>(
          clk: Logic(),
          reset: Logic(),
          quiesce: Logic(),
          allocation: ReadyAndValidInterface(AllocatedMemoryOperation(
            MemoryQueueRequest<Logic>(metadata,
                dataWidth: 8,
                addressWidth: 8,
                byteCount: 1,
                destinationTagWidth: 2),
            queueTagWidth: 1,
            sequenceWidth: 3,
          )),
          loadAddressUpdate: ReadyAndValidInterface(Tagged(
              MemoryAccess(addressWidth: addressWidth, byteCount: 1),
              tagWidth: 1)),
          storeAddressUpdate: ReadyAndValidInterface(
              Tagged(MemoryAccess(addressWidth: 8, byteCount: 1), tagWidth: 1)),
          storeDataUpdate: ReadyAndValidInterface(
              Tagged<Logic>(Logic(width: dataWidth), tagWidth: 1)),
          loadExecutionUpdate: ReadyAndValidInterface(
              Tagged<Logic>(Logic(width: 2), tagWidth: 1)),
          loadRelease: ReadyAndValidInterface(TagRelease(tagWidth: 1)),
          storeCommit: ReadyAndValidInterface(TagRelease(tagWidth: 1)),
          storeRelease: ReadyAndValidInterface(TagRelease(tagWidth: 1)),
          loadCancellationMask: ReadyAndValidInterface(Logic()),
          storeCancellationMask: ReadyAndValidInterface(Logic()),
          loadCount: 1,
          storeCount: 1,
        );
    expect(() => create(domain('a'), 9, 8), throwsArgumentError);
    expect(() => create(domain('a'), 8, 9), throwsArgumentError);
    expect(create(domain('a'), 8, 8).definitionName,
        equals(create(domain('b'), 8, 8).definitionName));
    expect(() => create(_MisclonedDomain('a', name: 'data'), 8, 8),
        throwsA(isA<Exception>()));
  });

  test('LDPC monitor definition identifies all result dimensions', () {
    StorageLdpcDecodeResult result(int addressWidth) => StorageLdpcDecodeResult(
          requestIdWidth: 2,
          blockAddressWidth: addressWidth,
          messageWidth: 4,
          codewordWidth: 6,
          syndromeWidth: 2,
          retryLevelWidth: 2,
          iterationWidth: 3,
        );
    StorageLdpcReliabilityMonitor create(int addressWidth,
            {bool clear = false}) =>
        StorageLdpcReliabilityMonitor(
          clk: Logic(),
          reset: Logic(),
          upstream: ReadyAndValidInterface(result(addressWidth)),
          downstream: ReadyAndValidInterface(result(addressWidth)),
          clear: clear ? Logic() : null,
        );
    expect(create(4).definitionName, isNot(create(5).definitionName));
    expect(
        create(4).definitionName, isNot(create(4, clear: true).definitionName));
  });
}
