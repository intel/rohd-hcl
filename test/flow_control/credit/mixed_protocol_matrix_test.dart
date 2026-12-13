// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mixed_protocol_matrix_test.dart
// Functional coverage for every mixed-protocol matrix cell.
//
// 2026 October 10
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Payload extends LogicStructure {
  Logic get data => elements[0];
  Logic get tag => elements[1];

  _Payload()
      : super([
          Logic(name: 'data', width: 8),
          Logic(name: 'tag', width: 2),
        ], name: 'payload');

  _Payload._clone(LogicStructure original, {String? name})
      : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  _Payload clone({String? name}) => _Payload._clone(this, name: name);
}

CreditContract _contract(
  int initial,
  int maximum, {
  CreditSameCyclePolicy policy = CreditSameCyclePolicy.atomicNet,
}) =>
    CreditContract(
      initialCredits: initial,
      maximumCredits: maximum,
      sameCyclePolicy: policy,
    );

void main() {
  tearDown(Simulator.reset);

  for (final depth in [1, 2, 4]) {
    test('Credit to ReadyValid FIFO atomic replacement depth $depth', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstream = CreditInterface<_Payload>(
        _Payload(),
        contract: _contract(depth, depth),
      );
      final downstream = ReadyAndValidInterface<_Payload>(_Payload());
      final adapter = CreditToReadyValidAdapter<_Payload>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        depth: depth,
      );
      await adapter.build();
      unawaited(Simulator.run());
      reset.inject(1);
      upstream.valid.inject(0);
      downstream.ready.inject(0);
      await clk.nextPosedge;
      reset.inject(0);
      for (var index = 0; index < depth; index++) {
        upstream.valid.inject(1);
        upstream.data.data.inject(0x08 + index);
        upstream.data.tag.inject(index);
        await clk.nextPosedge;
      }
      upstream.data.data.inject(0x60 + depth);
      upstream.data.tag.inject(depth);
      downstream.ready.inject(1);
      await Simulator.tick();
      expect(adapter.overflow.value, LogicValue.zero);
      expect(upstream.creditReturn.value, LogicValue.one);
      expect(downstream.valid.value, LogicValue.one);
      expect(downstream.data.data.value, LogicValue.ofInt(0x08, 8));
      await clk.nextPosedge;
      upstream.valid.inject(0);
      downstream.ready.inject(0);
      await Simulator.tick();
      expect(adapter.occupancy.value.toInt(), depth);
      await Simulator.endSimulation();
    });
  }

  for (final depth in [1, 2, 4]) {
    test('ReadyValid to Credit FIFO depth $depth', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstream = ReadyAndValidInterface<_Payload>(_Payload());
      final downstream = CreditInterface<_Payload>(
        _Payload(),
        contract: _contract(0, 1),
      );
      final adapter = ReadyValidToCreditAdapter<_Payload>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        depth: depth,
      );
      await adapter.build();
      unawaited(Simulator.run());
      reset.inject(1);
      upstream.valid.inject(0);
      downstream.creditReturn.inject(0);
      await clk.nextPosedge;
      reset.inject(0);

      for (var index = 0; index < depth; index++) {
        upstream.valid.inject(1);
        upstream.data.data.inject(0x10 + index);
        upstream.data.tag.inject(index);
        await clk.nextPosedge;
      }
      await Simulator.tick();
      expect(adapter.occupancy.value.toInt(), depth);
      expect(upstream.ready.value, LogicValue.zero);
      expect(downstream.valid.value, LogicValue.zero);

      upstream.data.data.inject(0x70 + depth);
      downstream.creditReturn.inject(1);
      await Simulator.tick();
      expect(upstream.ready.value, LogicValue.one);
      expect(downstream.valid.value, LogicValue.one);
      expect(downstream.data.data.value, LogicValue.ofInt(0x10, 8));
      await clk.nextPosedge;
      upstream.valid.inject(0);
      downstream.creditReturn.inject(0);
      await Simulator.tick();
      expect(adapter.occupancy.value.toInt(), depth);

      await Simulator.endSimulation();
    });
  }

  for (final count in [1, 2, 4]) {
    test('Credit to ReadyValid round robin count $count', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstreams = List.generate(
        count,
        (_) => CreditInterface<_Payload>(_Payload(), contract: _contract(1, 1)),
      );
      final downstream = ReadyAndValidInterface<_Payload>(_Payload());
      final mux = CreditToReadyValidRoundRobinMux<_Payload>(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstream: downstream,
      );
      await mux.build();
      unawaited(Simulator.run());
      reset.inject(1);
      downstream.ready.inject(0);
      for (var index = 0; index < count; index++) {
        upstreams[index].valid.inject(0);
        upstreams[index].data.data.inject(0x20 + index);
        upstreams[index].data.tag.inject(index);
      }
      await clk.nextPosedge;
      reset.inject(0);
      for (final upstream in upstreams) {
        upstream.valid.inject(1);
      }
      await clk.nextPosedge;
      for (var index = 0; index < count; index++) {
        upstreams[index].valid.inject(index == 0 ? 1 : 0);
      }
      upstreams[0].data.data.inject(0xee);
      await Simulator.tick();
      expect(mux.overflow[0].value, LogicValue.one);
      await clk.nextPosedge;
      upstreams[0].valid.inject(0);
      expect(downstream.valid.value, LogicValue.one);
      for (var expected = 0; expected < count; expected++) {
        downstream.ready.inject(1);
        await clk.nextPosedge;
        expect(
          downstream.data.data.previousValue,
          LogicValue.ofInt(0x20 + expected, 8),
        );
        for (var index = 0; index < count; index++) {
          expect(
            upstreams[index].creditReturn.previousValue,
            index == expected ? LogicValue.one : LogicValue.zero,
          );
        }
      }
      await Simulator.endSimulation();
    });

    test('ReadyValid to Credit round robin count $count', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstreams = List.generate(
        count,
        (_) => ValidThenReadyInterface<_Payload>(_Payload()),
      );
      final downstream = CreditInterface<_Payload>(
        _Payload(),
        contract: _contract(0, 1),
      );
      final mux = ReadyValidToCreditRoundRobinMux<_Payload>(
        clk: clk,
        reset: reset,
        upstreams: upstreams,
        downstream: downstream,
      );
      await mux.build();
      unawaited(Simulator.run());
      reset.inject(1);
      downstream.creditReturn.inject(0);
      for (var index = 0; index < count; index++) {
        upstreams[index].valid.inject(0);
        upstreams[index].data.data.inject(0x30 + index);
        upstreams[index].data.tag.inject(index);
      }
      await clk.nextPosedge;
      reset.inject(0);
      for (final upstream in upstreams) {
        upstream.valid.inject(1);
      }
      await Simulator.tick();
      expect(downstream.valid.value, LogicValue.zero);
      for (final upstream in upstreams) {
        expect(upstream.ready.value, LogicValue.zero);
      }
      for (var expected = 0; expected < count; expected++) {
        downstream.creditReturn.inject(1);
        await Simulator.tick();
        expect(downstream.valid.value, LogicValue.one);
        expect(
          downstream.data.data.value,
          LogicValue.ofInt(0x30 + expected, 8),
        );
        expect(upstreams[expected].ready.value, LogicValue.one);
        await clk.nextPosedge;
      }
      await Simulator.endSimulation();
    });
  }

  test('credit to irrevocable ReadyValid retains a stalled owner', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreams = List.generate(
      2,
      (_) => CreditInterface<_Payload>(_Payload(), contract: _contract(1, 1)),
    );
    final downstream = IrrevocableReadyValidInterface<_Payload>(_Payload());
    final mux = CreditToReadyValidRoundRobinMux<_Payload>(
      clk: clk,
      reset: reset,
      upstreams: upstreams,
      downstream: downstream,
    );
    expect(mux.retentionPolicy, ArbitrationRetentionPolicy.holdUntilAccepted);
    await mux.build();
    unawaited(Simulator.run());
    reset.inject(1);
    downstream.ready.inject(0);
    for (final upstream in upstreams) {
      upstream.valid.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstreams[1].valid.inject(1);
    upstreams[1].data.data.inject(0x82);
    upstreams[1].data.tag.inject(2);
    await clk.nextPosedge;
    upstreams[1].valid.inject(0);
    await clk.nextPosedge;
    expect(mux.grant.value.toInt(), 2);
    expect(downstream.data.data.value, LogicValue.ofInt(0x82, 8));

    upstreams[0].valid.inject(1);
    upstreams[0].data.data.inject(0x81);
    upstreams[0].data.tag.inject(1);
    await clk.nextPosedge;
    upstreams[0].valid.inject(0);
    for (var cycle = 0; cycle < 2; cycle++) {
      await clk.nextPosedge;
      expect(mux.grant.previousValue!.toInt(), 2);
      expect(downstream.data.data.previousValue, LogicValue.ofInt(0x82, 8));
    }
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(upstreams[1].creditReturn.previousValue, LogicValue.one);
    await Simulator.tick();
    expect(mux.grant.value.toInt(), 1);
    expect(downstream.data.data.value, LogicValue.ofInt(0x81, 8));
    await Simulator.endSimulation();
  });

  test('credit to ReadyValid rejects externally released lock retention', () {
    final upstream = CreditInterface<_Payload>(
      _Payload(),
      contract: _contract(1, 1),
    );
    expect(
      () => CreditToReadyValidPolicyMux<_Payload>(
        clk: Logic(),
        reset: Logic(),
        upstreams: [upstream],
        downstream: IrrevocableReadyValidInterface<_Payload>(_Payload()),
        policy: fixedPriorityArbitrationPolicy,
        retentionPolicy: ArbitrationRetentionPolicy.lockUntilRelease,
        captureOwner: Logic(),
        releaseOwner: Logic(),
      ),
      throwsA(
        isA<ArgumentError>().having(
          (error) => error.message,
          'message',
          contains('topology-specific shell'),
        ),
      ),
    );
  });

  test('generic ReadyValid output preserves explicit lock semantics', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final capture = Logic();
    final release = Logic();
    final upstreams = List.generate(
      2,
      (_) => CreditInterface<_Payload>(_Payload(), contract: _contract(1, 1)),
    );
    final downstream = ReadyAndValidInterface<_Payload>(_Payload());
    final mux = CreditToReadyValidPolicyMux<_Payload>(
      clk: clk,
      reset: reset,
      upstreams: upstreams,
      downstream: downstream,
      policy: fixedPriorityArbitrationPolicy,
      retentionPolicy: ArbitrationRetentionPolicy.lockUntilRelease,
      captureOwner: capture,
      releaseOwner: release,
    );
    expect(mux.retentionPolicy, ArbitrationRetentionPolicy.lockUntilRelease);
    await mux.build();
    unawaited(Simulator.run());
    reset.inject(1);
    capture.inject(0);
    release.inject(0);
    downstream.ready.inject(0);
    for (final upstream in upstreams) {
      upstream.valid.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    upstreams[1].valid.inject(1);
    upstreams[1].data.data.inject(0x92);
    upstreams[1].data.tag.inject(2);
    await clk.nextPosedge;
    upstreams[1].valid.inject(0);
    capture.inject(1);
    await clk.nextPosedge;
    capture.inject(0);
    await Simulator.tick();
    expect(mux.locked.value, LogicValue.one);
    expect(mux.grant.value.toInt(), 2);

    upstreams[0].valid.inject(1);
    upstreams[0].data.data.inject(0x91);
    upstreams[0].data.tag.inject(1);
    await clk.nextPosedge;
    upstreams[0].valid.inject(0);
    await Simulator.tick();
    expect(mux.grant.value.toInt(), 2);
    expect(downstream.data.data.value, LogicValue.ofInt(0x92, 8));

    release.inject(1);
    await clk.nextPosedge;
    release.inject(0);
    await Simulator.tick();
    expect(mux.locked.value, LogicValue.zero);
    expect(mux.grant.value.toInt(), 1);
    expect(downstream.data.data.value, LogicValue.ofInt(0x91, 8));
    await Simulator.endSimulation();
  });

  test('policy input widths distinguish mixed mux definitions', () async {
    CreditInterface<_Payload> creditedInput() =>
        CreditInterface<_Payload>(_Payload(), contract: _contract(1, 1));
    final c2r2 = CreditToReadyValidPolicyMux<_Payload>(
      clk: Logic(),
      reset: Logic(),
      upstreams: [creditedInput(), creditedInput()],
      downstream: ReadyAndValidInterface<_Payload>(_Payload()),
      policy: highestScoreArbitrationPolicy,
      policyInputs: [Logic(width: 2), Logic(width: 2)],
    );
    final c2r4 = CreditToReadyValidPolicyMux<_Payload>(
      clk: Logic(),
      reset: Logic(),
      upstreams: [creditedInput(), creditedInput()],
      downstream: ReadyAndValidInterface<_Payload>(_Payload()),
      policy: highestScoreArbitrationPolicy,
      policyInputs: [Logic(width: 4), Logic(width: 4)],
    );
    final r2c2 = ReadyValidToCreditPolicyMux<_Payload>(
      clk: Logic(),
      reset: Logic(),
      upstreams: [
        ReadyAndValidInterface<_Payload>(_Payload()),
        ReadyAndValidInterface<_Payload>(_Payload()),
      ],
      downstream: CreditInterface<_Payload>(
        _Payload(),
        contract: _contract(1, 1),
      ),
      policy: highestScoreArbitrationPolicy,
      policyInputs: [Logic(width: 2), Logic(width: 2)],
    );
    final r2c4 = ReadyValidToCreditPolicyMux<_Payload>(
      clk: Logic(),
      reset: Logic(),
      upstreams: [
        ReadyAndValidInterface<_Payload>(_Payload()),
        ReadyAndValidInterface<_Payload>(_Payload()),
      ],
      downstream: CreditInterface<_Payload>(
        _Payload(),
        contract: _contract(1, 1),
      ),
      policy: highestScoreArbitrationPolicy,
      policyInputs: [Logic(width: 4), Logic(width: 4)],
    );
    expect(c2r2.definitionName, isNot(c2r4.definitionName));
    expect(r2c2.definitionName, isNot(r2c4.definitionName));
    await c2r2.build();
    await c2r4.build();
    await r2c2.build();
    await r2c4.build();
    expect(c2r2.dumpSystemVerilog(), isNotEmpty);
    expect(r2c4.dumpSystemVerilog(), isNotEmpty);
  });

  for (final fanout in [1, 2, 4]) {
    test('Credit to ReadyValid selective fork fanout $fanout', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstream = CreditInterface<_Payload>(
        _Payload(),
        contract: _contract(1, 1),
      );
      final downstreams = List.generate(
        fanout,
        (_) => ValidThenReadyInterface<_Payload>(_Payload()),
      );
      final selection = Logic(width: fanout);
      final fork = CreditToReadyValidSelectiveFork<_Payload>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        selection: selection,
      );
      await fork.build();
      unawaited(Simulator.run());
      reset.inject(1);
      upstream.valid.inject(0);
      selection.inject(0);
      for (final downstream in downstreams) {
        downstream.ready.inject(0);
      }
      await clk.nextPosedge;
      reset.inject(0);
      upstream.valid.inject(1);
      upstream.data.data.inject(0x41);
      selection.inject((1 << fanout) - 1);
      await clk.nextPosedge;
      upstream.valid.inject(0);
      for (var index = 0; index < fanout; index++) {
        downstreams[index].ready.inject(1);
        await clk.nextPosedge;
        downstreams[index].ready.inject(0);
        expect(
          upstream.creditReturn.previousValue,
          index == fanout - 1 ? LogicValue.one : LogicValue.zero,
        );
      }
      expect(fork.occupied.value, LogicValue.zero);
      await Simulator.endSimulation();
    });

    test('ReadyValid to Credit selective fork fanout $fanout', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final upstream = ReadyAndValidInterface<_Payload>(_Payload());
      final downstreams = List.generate(
        fanout,
        (_) => CreditInterface<_Payload>(_Payload(), contract: _contract(0, 1)),
      );
      final selection = Logic(width: fanout);
      final fork = ReadyValidToCreditSelectiveFork<_Payload>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstreams: downstreams,
        selection: selection,
      );
      await fork.build();
      unawaited(Simulator.run());
      reset.inject(1);
      upstream.valid.inject(0);
      selection.inject(0);
      for (final downstream in downstreams) {
        downstream.creditReturn.inject(0);
      }
      await clk.nextPosedge;
      reset.inject(0);
      upstream.valid.inject(1);
      upstream.data.data.inject(0x51);
      selection.inject((1 << fanout) - 1);
      await clk.nextPosedge;
      upstream.valid.inject(0);
      for (var index = 0; index < fanout; index++) {
        downstreams[index].creditReturn.inject(1);
        await Simulator.tick();
        expect(downstreams[index].valid.value, LogicValue.one);
        expect(downstreams[index].data.data.value, LogicValue.ofInt(0x51, 8));
        await clk.nextPosedge;
        downstreams[index].creditReturn.inject(0);
      }
      expect(fork.occupied.value, LogicValue.zero);
      await Simulator.endSimulation();
    });
  }

  test('mixed attachments reject mismatched credit capacity', () {
    final upstream = CreditInterface<Logic>(
      Logic(width: 8),
      contract: _contract(1, 1),
    );
    expect(
      () => CreditToReadyValidRoundRobinMux<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstreams: [upstream],
        downstream: ReadyAndValidInterface<Logic>(Logic(width: 8)),
        inputDepth: 2,
      ),
      throwsArgumentError,
    );
  });

  test('credit egress attachment reports contract-specific reuse', () {
    const atomic = CreditEgressAttachmentPolicy<Logic>(
      contract: ResolvedCreditContract(
        initialCredits: 0,
        maximumCredits: 1,
        sameCyclePolicy: CreditSameCyclePolicy.atomicNet,
      ),
    );
    const conservative = CreditEgressAttachmentPolicy<Logic>(
      contract: ResolvedCreditContract(
        initialCredits: 0,
        maximumCredits: 1,
        sameCyclePolicy: CreditSameCyclePolicy.debitThenReturn,
      ),
    );
    expect(atomic.capabilities.supportsSameCycleCreditReuse, isTrue);
    expect(conservative.capabilities.supportsSameCycleCreditReuse, isFalse);
  });

  test(
    'conservative credited egress waits one cycle in every topology',
    () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      CreditInterface<_Payload> conservativeOutput() =>
          CreditInterface<_Payload>(
            _Payload(),
            contract: _contract(
              0,
              1,
              policy: CreditSameCyclePolicy.debitThenReturn,
            ),
          );

      final straightInput = ReadyAndValidInterface<_Payload>(_Payload());
      final straightOutput = conservativeOutput();
      final straight = ReadyValidToCreditAdapter<_Payload>(
        clk: clk,
        reset: reset,
        upstream: straightInput,
        downstream: straightOutput,
        depth: 1,
      );
      final muxInput = ValidThenReadyInterface<_Payload>(_Payload());
      final muxOutput = conservativeOutput();
      final mux = ReadyValidToCreditRoundRobinMux<_Payload>(
        clk: clk,
        reset: reset,
        upstreams: [muxInput],
        downstream: muxOutput,
      );
      final forkInput = ReadyAndValidInterface<_Payload>(_Payload());
      final forkOutput = conservativeOutput();
      final selection = Logic();
      final fork = ReadyValidToCreditSelectiveFork<_Payload>(
        clk: clk,
        reset: reset,
        upstream: forkInput,
        downstreams: [forkOutput],
        selection: selection,
      );

      await straight.build();
      await mux.build();
      await fork.build();
      unawaited(Simulator.run());
      reset.inject(1);
      straightInput.valid.inject(0);
      muxInput.valid.inject(0);
      forkInput.valid.inject(0);
      straightOutput.creditReturn.inject(0);
      muxOutput.creditReturn.inject(0);
      forkOutput.creditReturn.inject(0);
      selection.inject(0);
      await clk.nextPosedge;
      reset.inject(0);
      straightInput.valid.inject(1);
      straightInput.data.data.inject(0x71);
      muxInput.valid.inject(1);
      muxInput.data.data.inject(0x72);
      forkInput.valid.inject(1);
      forkInput.data.data.inject(0x73);
      selection.inject(1);
      await clk.nextPosedge;
      straightInput.valid.inject(0);
      forkInput.valid.inject(0);
      straightOutput.creditReturn.inject(1);
      muxOutput.creditReturn.inject(1);
      forkOutput.creditReturn.inject(1);
      await Simulator.tick();
      expect(straightOutput.valid.value, LogicValue.zero);
      expect(muxOutput.valid.value, LogicValue.zero);
      expect(forkOutput.valid.value, LogicValue.zero);
      await clk.nextPosedge;
      straightOutput.creditReturn.inject(0);
      muxOutput.creditReturn.inject(0);
      forkOutput.creditReturn.inject(0);
      await Simulator.tick();
      expect(straightOutput.valid.value, LogicValue.one);
      expect(muxOutput.valid.value, LogicValue.one);
      expect(forkOutput.valid.value, LogicValue.one);
      await Simulator.endSimulation();
    },
  );
}
