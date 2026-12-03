// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _Domain(this.payloadShapeMetadata, {super.name}) : super(width: 4);

  @override
  _Domain clone({String? name}) =>
      _Domain(payloadShapeMetadata, name: name ?? this.name);
}

class _BadDomain extends _Domain {
  _BadDomain() : super('original', name: 'metadata');

  @override
  _Domain clone({String? name}) => _Domain('changed', name: name);
}

class _StatusBit extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;
  final bool badClone;

  _StatusBit(this.payloadShapeMetadata, {this.badClone = false, super.name});

  @override
  _StatusBit clone({String? name}) =>
      _StatusBit(badClone ? 'changed' : payloadShapeMetadata,
          name: name ?? this.name);
}

RecoveryParticipantStatus _status(String domain, {bool badClone = false}) =>
    RecoveryParticipantStatus(
      quiesced: _StatusBit(domain, name: 'quiesced', badClone: badClone),
      canceled: Logic(name: 'canceled'),
      restored: Logic(name: 'restored'),
    );

PreciseCommitEvent<Logic> _event(Logic metadata) => PreciseCommitEvent<Logic>(
      metadata,
      logicalDestinationWidth: 2,
      physicalDestinationWidth: 2,
      storeTagWidth: 2,
      statusDomainCount: 2,
      causeWidth: 2,
      addressWidth: 4,
    );

CompressedOrderEntry<Logic> _entry(Logic metadata) =>
    CompressedOrderEntry<Logic>(
      metadata: metadata,
      maxUops: 2,
      uopCountWidth: 2,
      realDestCountWidth: 2,
    );

ReadyValidCompressedRetirementSelector<Logic, CompressedOrderEntry<Logic>>
    _selector(Logic metadata, {bool empty = false}) {
  final head = CompactedLanes<Logic>(
      TypedLogicArray<Logic, LogicValue>(
          [1], ({name}) => Logic(width: 2, name: name)),
      countWidth: 1);
  final downstream = ReadyAndValidInterface(
    CompactedLanes<Tagged<CompressedOrderEntry<Logic>>>(
      TypedLogicArray<Tagged<CompressedOrderEntry<Logic>>, LogicValue>(
        [1],
        ({name}) =>
            Tagged(_entry(metadata.cloneTyped()), tagWidth: 2, name: name),
      ),
      countWidth: 1,
    ),
  );
  return ReadyValidCompressedRetirementSelector(
    clk: Logic(),
    reset: Logic(),
    quiesce: Logic(),
    headWindow: head,
    entries: empty ? [] : [_entry(metadata)],
    downstream: downstream,
  );
}

class _CommitHarness extends Module {
  _CommitHarness() {
    final event = _event(_Domain('test', name: 'metadata'));
    event.metadata <= addInput('metadata', Logic(width: 4), width: 4);
    event.trap <= addInput('trap', Logic());
    event.interrupt <= Const(0);
    event.architecturalWrite <= Const(1);
    event.staleRelease <= Const(1);
    event.storeCommit <= Const(1);
    event.statusWriteMask <= Const(3, width: 2);
    event.redirect <= Const(0);
    event.logicalDestination <= Const(0, width: 2);
    event.physicalDestination <= Const(0, width: 2);
    event.stalePhysicalDestination <= Const(0, width: 2);
    event.storeTag <= Const(0, width: 2);
    event.cause <= Const(0, width: 2);
    event.trapValue <= Const(0, width: 4);
    event.redirectTarget <= Const(0, width: 4);
    final gate = PreciseCommitEffectGate(event);
    addOutput('metadataOut', width: 4) <= gate.normalized.metadata;
    addOutput('write') <= gate.normalized.architecturalWrite;
    addOutput('store') <= gate.normalized.storeCommit;
    addOutput('status', width: 2) <= gate.normalized.statusWriteMask;
    addOutput('redirect') <= gate.normalized.redirect;
  }
}

class _ObservationHarness extends Module {
  _ObservationHarness() {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    for (final tagWidth in [1, 2]) {
      final identity =
          GenerationalTag(tagWidth: tagWidth, generationWidth: 3 - tagWidth);
      identity.tag <=
          addInput('tag$tagWidth', Logic(width: tagWidth), width: tagWidth);
      identity.generation <=
          addInput('generation$tagWidth', Logic(width: 3 - tagWidth),
              width: 3 - tagWidth);
      final bridge = RegisteredGenerationalTagObservationBridge(
          clk: clk, reset: reset, identities: [identity]);
      addOutput('outTag$tagWidth', width: tagWidth) <=
          bridge.observations.single.tag;
      addOutput('outGeneration$tagWidth', width: 3 - tagWidth) <=
          bridge.observations.single.generation;
    }
  }
}

class _RecoveryStatusHarness extends Module {
  _RecoveryStatusHarness() {
    final first = _status('first');
    final second = _status('second');
    first.quiesced <= addInput('q0', Logic());
    second.quiesced <= addInput('q1', Logic());
    first.canceled <= addInput('c0', Logic());
    second.canceled <= addInput('c1', Logic());
    first.restored <= Const(1);
    second.restored <= Const(0);
    final boundary = RecoveryParticipantAcknowledgmentBoundary(
        participants: [first, second]);
    addOutput('quiesced', width: 2) <= boundary.quiescedMask;
    addOutput('canceled', width: 2) <= boundary.canceledMask;
    addOutput('restored', width: 2) <= boundary.restoredMask;
    addOutput('failed', width: 2) <= boundary.failedMask;
  }
}

List<Logic> _selection({
  required Logic request,
  required int resourceCount,
  required String name,
}) =>
    [request[0]];

class _CallbackPoliciesHarness extends Module {
  _CallbackPoliciesHarness() {
    final request = addInput('request', Logic(width: 4), width: 4);
    final valid = addInput('valid', Logic());
    final ready = addInput('ready', Logic());
    for (final second in [false, true]) {
      final upstream = ReadyAndValidInterface(
          Tagged<Logic>(Logic(name: 'data', width: 4), tagWidth: 2));
      final downstream = ReadyAndValidInterface(ResourceTransaction<Logic>(
          Logic(name: 'data', width: 4),
          tagWidth: 2,
          resourceCount: 2));
      upstream.data.data <= request;
      upstream.data.tag <= Const(0, width: 2);
      upstream.valid <= valid;
      downstream.ready <= ready;
      final classifier = ReadyValidResourceClassifier<Logic>(
        upstream: upstream,
        downstream: downstream,
        resourceCount: 2,
        selectionName: second ? 'swap' : 'direct',
        selectionGenerator: (
                {required request, required resourceCount, required name}) =>
            second ? [request[1], request[0]] : [request[0], request[1]],
      );
      final event = _event(Logic(name: 'metadata', width: 4));
      event.metadata <= request;
      event.storeCommit <= Const(1);
      for (final field in event.elements.skip(1)) {
        if (!identical(field, event.storeCommit)) {
          field <= Const(0, width: field.width);
        }
      }
      final commit = ReadyAndValidInterface(event);
      final store = ReadyAndValidInterface(TagRelease(tagWidth: 2));
      commit.valid <= valid;
      store.ready <= ready;
      final boundary = PreciseStoreCommitBoundary<Logic>(
        commit: commit,
        storeCommit: store,
        storePredicateName: second ? 'secondBit' : 'firstBit',
        isStore: (normalized) =>
            second ? normalized.metadata[1] : normalized.metadata[0],
      );
      final suffix = second ? 'b' : 'a';
      addOutput('resource_$suffix') <= downstream.data.resource;
      addOutput('selectedValid_$suffix') <= downstream.valid;
      addOutput('noMatch_$suffix') <= classifier.noMatch;
      addOutput('storeValid_$suffix') <= store.valid;
      addOutput('commitReady_$suffix') <= commit.ready;
      addOutput('invalid_$suffix') <= boundary.invalidStoreCommit;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('completion validation cannot change the forwarded payload schema',
      () async {
    ReadyValidCompletionIdentityValidator<Logic> create(
            Logic input, Logic output) =>
        ReadyValidCompletionIdentityValidator(
          upstream: ReadyAndValidInterface(input),
          downstream: ReadyAndValidInterface(output),
          liveGenerations: [Const(0), Const(1)],
          liveMask: Const(3, width: 2),
          identityOf: (completion) =>
              (index: completion[0], generation: completion[1]),
        );
    expect(() => create(_Domain('a'), _Domain('b')),
        throwsA(isA<PortTypeException>()));
    final input = _Domain('a');
    final validator = create(input, Logic(width: 4));
    await validator.build();
    input.put(15);
    expect(validator.downstream.data.value.toInt(), 15);
  });

  test('resource tracking validates each direction independently', () async {
    ReadyValidResourceTracker<Logic, Logic> create(Logic requestIn,
            Logic requestOut, Logic responseIn, Logic responseOut) =>
        ReadyValidResourceTracker(
          clk: Logic(),
          reset: Logic(),
          upstreamRequests: ReadyAndValidInterface(
              ResourceTransaction(requestIn, tagWidth: 2, resourceCount: 2)),
          downstreamRequests: ReadyAndValidInterface(
              ResourceTransaction(requestOut, tagWidth: 2, resourceCount: 2)),
          downstreamResponses:
              ReadyAndValidInterface(Tagged(responseIn, tagWidth: 2)),
          upstreamResponses: ReadyAndValidInterface(
              ResourceTransaction(responseOut, tagWidth: 2, resourceCount: 2)),
          resourceCount: 2,
          maxTrackedKeys: 4,
        );
    expect(
        () => create(_Domain('request'), _Domain('wrong'), _Domain('response'),
            _Domain('response')),
        throwsArgumentError);
    expect(
        () => create(_Domain('request'), _Domain('request'),
            _Domain('response'), _Domain('wrong')),
        throwsArgumentError);
    final tracker = create(_Domain('request'), Logic(width: 4), Logic(width: 4),
        _Domain('response'));
    await tracker.build();
  });

  test('physical writeback compares the values sharing register storage', () {
    PhysicalRegisterState<Logic> create(List<Logic> values,
            {PhysicalWritePortFactory? portFactory}) =>
        PhysicalRegisterState(
          clk: Logic(),
          reset: Logic(),
          markBusy: [Logic()],
          busyTags: [Logic(width: 2)],
          writebacks: [for (final _ in values) Logic()],
          writebackData: [
            for (final value in values)
              ExecutionWritebackEvent(value,
                  destinationWidth: 2, domainWidth: 1)
          ],
          readTags: [Logic(width: 2)],
          capacity: 4,
          valueWidth: 4,
          writePortFactory: portFactory,
          policyIdentity: portFactory == null ? 'default' : 'declaredWritePort',
        );
    expect(() => create([_Domain('a'), Logic(width: 4), _Domain('b')]),
        throwsArgumentError);
    expect(
        () => create([_Domain('a')],
            portFactory: (
                    {required valueWidth, required tagWidth, required name}) =>
                DataPortInterface<Logic>.typed(_Domain('b'), tagWidth)),
        throwsArgumentError);
    expect(() => create([_Domain('a'), Logic(width: 4)]), returnsNormally);
  });

  test('physical wakeup output must match the value extractor', () async {
    ReadyValidPhysicalRegisterState<Logic> create(Logic wakeup) =>
        ReadyValidPhysicalRegisterState(
          clk: Logic(),
          reset: Logic(),
          markBusy: [ReadyAndValidInterface(Logic(width: 2))],
          writebacks: [
            ReadyAndValidInterface(ExecutionWritebackEvent<Logic>(
                Logic(width: 4),
                destinationWidth: 2,
                domainWidth: 1))
          ],
          wakeups: [ReadyAndValidInterface(WakeupEvent(wakeup, tagWidth: 2))],
          readTags: [Logic(width: 2)],
          capacity: 4,
          valueWidth: 4,
          wakeupValue: (event) => _Domain('extracted')..gets(event.result),
          policyIdentity: 'extracted',
        );
    expect(() => create(_Domain('different')), throwsArgumentError);
    expect(() => create(Logic(width: 4)), returnsNormally);
    final compatible = create(_Domain('extracted'));
    await compatible.build();
    final core =
        compatible.subModules.whereType<PhysicalRegisterState<Logic>>().single;
    expect(core.wakeupData.single.data, isA<_Domain>());
    SimCompare.checkIverilogVector(compatible, [], buildOnly: true);
  });

  test('precise commit and compressed retirement preserve metadata schemas',
      () {
    final first = _event(_Domain('a', name: 'metadata'));
    final second = _event(_Domain('b', name: 'metadata'));
    final gate = PreciseCommitEffectGate(first);
    expect(gate.normalized.metadata, isA<_Domain>());
    expect(gate.definitionName,
        isNot(PreciseCommitEffectGate(second).definitionName));
    expect(() => PreciseCommitEffectGate(_event(_BadDomain())),
        throwsA(isA<Exception>()));
    expect(_selector(_Domain('a', name: 'metadata')).definitionName,
        isNot(_selector(_Domain('b', name: 'metadata')).definitionName));
    expect(() => _selector(_Domain('a', name: 'metadata'), empty: true),
        throwsArgumentError);
  });

  test('observation definitions distinguish each tag and generation width', () {
    List<GenerationalTag> identities(int tagWidth, int generationWidth) =>
        [GenerationalTag(tagWidth: tagWidth, generationWidth: generationWidth)];
    expect(
        GenerationalTagObservationBridge(identities: identities(1, 2))
            .definitionName,
        isNot(GenerationalTagObservationBridge(identities: identities(2, 1))
            .definitionName));
    expect(
        RegisteredGenerationalTagObservationBridge(
                clk: Logic(), reset: Logic(), identities: identities(1, 2))
            .definitionName,
        isNot(RegisteredGenerationalTagObservationBridge(
                clk: Logic(), reset: Logic(), identities: identities(2, 1))
            .definitionName));
  });

  test('recovery status clones validate and identify participant schemas', () {
    expect(_status('a').clone().quiesced, isA<_StatusBit>());
    expect(
        () => _status('a', badClone: true).clone(), throwsA(isA<Exception>()));
    expect(
        RecoveryParticipantAcknowledgmentBoundary(participants: [_status('a')])
            .definitionName,
        isNot(RecoveryParticipantAcknowledgmentBoundary(
            participants: [_status('b')]).definitionName));
  });

  test('resource classifier validates and identifies payload schemas', () {
    ReadyValidResourceClassifier<Logic> create(Logic input, Logic output) =>
        ReadyValidResourceClassifier<Logic>(
          upstream: ReadyAndValidInterface(Tagged<Logic>(input, tagWidth: 2)),
          downstream: ReadyAndValidInterface(ResourceTransaction<Logic>(output,
              tagWidth: 2, resourceCount: 1)),
          resourceCount: 1,
          selectionGenerator: _selection,
          selectionName: 'firstBit',
        );
    Logic domain(String value) => _Domain(value, name: 'data');
    Logic packed() => Logic(width: 4, name: 'data');
    expect(() => create(domain('a'), domain('b')), throwsArgumentError);
    expect(() => create(packed(), domain('b')), returnsNormally);
    expect(create(domain('a'), packed()).definitionName,
        isNot(create(domain('b'), packed()).definitionName));
    expect(
        ResourceClassifier<Logic>(
                request: domain('a'),
                resourceCount: 1,
                selectionGenerator: _selection,
                selectionName: 'firstBit')
            .definitionName,
        isNot(ResourceClassifier<Logic>(
                request: domain('b'),
                resourceCount: 1,
                selectionGenerator: _selection,
                selectionName: 'firstBit')
            .definitionName));
  });

  test('precise gate retains four-state metadata while suppressing effects',
      () async {
    final dut = _CommitHarness();
    await dut.build();
    final value = LogicValue.ofString('10xz');
    final vectors = [
      Vector({
        'metadata': value,
        'trap': 0
      }, {
        'metadataOut': value,
        'write': 1,
        'store': 1,
        'status': 3,
        'redirect': 0
      }),
      Vector({
        'trap': 1
      }, {
        'metadataOut': value,
        'write': 0,
        'store': 0,
        'status': 0,
        'redirect': 1
      }),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('registered observations retain distinct layouts and four-state values',
      () async {
    final dut = _ObservationHarness();
    await dut.build();
    final tag = LogicValue.ofString('xz');
    final generation = LogicValue.ofString('zx');
    final vectors = [
      Vector({
        'clk': 0,
        'reset': 1,
        'tag1': 0,
        'generation1': 0,
        'tag2': 0,
        'generation2': 0,
      }, {}),
      Vector({
        'clk': 1
      }, {
        'outTag1': 0,
        'outGeneration1': 0,
        'outTag2': 0,
        'outGeneration2': 0,
      }),
      Vector({
        'clk': 0,
        'reset': 0,
        'tag1': 1,
        'generation1': generation,
        'tag2': tag,
        'generation2': 1,
      }, {}),
      Vector({
        'clk': 1
      }, {
        'outTag1': 1,
        'outGeneration1': generation,
        'outTag2': tag,
        'outGeneration2': 1,
      }),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('distinct callback policies coexist in generated RTL', () async {
    final dut = _CallbackPoliciesHarness();
    await dut.build();
    final classifiers =
        dut.subModules.whereType<ReadyValidResourceClassifier<Logic>>();
    for (final modules in [
      classifiers,
      classifiers.expand(
          (shell) => shell.subModules.whereType<ResourceClassifier<Logic>>()),
      dut.subModules.whereType<PreciseStoreCommitBoundary<Logic>>(),
    ]) {
      expect(
          modules.map((module) => module.definitionName).toSet(), hasLength(2));
    }
    final vectors = [
      Vector({
        'request': 1,
        'valid': 1,
        'ready': 0
      }, {
        'resource_a': 0,
        'resource_b': 1,
        'selectedValid_a': 1,
        'selectedValid_b': 1,
        'noMatch_a': 0,
        'noMatch_b': 0,
        'storeValid_a': 1,
        'storeValid_b': 0,
        'commitReady_a': 0,
        'commitReady_b': 1,
        'invalid_a': 0,
        'invalid_b': 1,
      }),
      Vector({
        'request': 2,
        'ready': 1
      }, {
        'resource_a': 1,
        'resource_b': 0,
        'storeValid_a': 0,
        'storeValid_b': 1,
        'commitReady_a': 1,
        'commitReady_b': 1,
        'invalid_a': 1,
        'invalid_b': 0,
      }),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('recovery status masks preserve four-state participant ordering',
      () async {
    final dut = _RecoveryStatusHarness();
    await dut.build();
    final vectors = [
      Vector({
        'q0': LogicValue.x,
        'q1': 1,
        'c0': LogicValue.z,
        'c1': 0,
      }, {
        'quiesced': LogicValue.ofString('1x'),
        'canceled': LogicValue.ofString('0z'),
        'restored': 1,
        'failed': 0,
      }),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });
}
