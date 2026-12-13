// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protocol_core_functor_test.dart
// Tests direct action-driven core construction without channel interfaces.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Packet extends LogicStructure {
  Logic get data => elements[0];
  Logic get tag => elements[1];

  _Packet()
      : super([
          Logic(name: 'data', width: 8),
          Logic(name: 'tag', width: 2),
        ], name: 'packet');

  _Packet._clone(LogicStructure original, {String? name})
      : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  _Packet clone({String? name}) => _Packet._clone(this, name: name);
}

class _FifoFunctorHarness<LogicType extends Logic> extends Module {
  late final LogicType payloadOut;

  Logic get canEnqueue => output('canEnqueue');
  Logic get outputValid => output('outputValid');
  Logic get slotReleased => output('slotReleased');
  Logic get full => output('full');
  Logic get empty => output('empty');

  _FifoFunctorHarness({
    required Logic clk,
    required Logic reset,
    required Logic enqueue,
    required Logic dequeue,
    required LogicType payload,
    required int depth,
    bool generateBypass = false,
  }) : super(
          definitionName: 'FifoFunctorHarness_D${depth}_'
              'B${generateBypass ? 1 : 0}_W${payload.width}',
        ) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localEnqueue = addInput('enqueue', enqueue);
    final localDequeue = addInput('dequeue', dequeue);
    final localPayload = addTypedInput('payload', payload);
    final functor = FifoCoreFunctor<LogicType>(
      depth: depth,
      generateBypass: generateBypass,
    );
    final binding = functor.construct(
      FifoCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        enqueue: localEnqueue,
        dequeue: localDequeue,
        payload: localPayload,
        requirements: FifoCoreRequirements(
          fullReplacement: true,
          emptyBypass: generateBypass,
        ),
      ),
      name: 'fifo_core',
    );

    addOutput('canEnqueue') <= binding.canEnqueue;
    addOutput('outputValid') <= binding.outputValid;
    addOutput('slotReleased') <= binding.slotReleased;
    addOutput('full') <= binding.full;
    addOutput('empty') <= binding.empty;
    payloadOut = addTypedOutput(
      'payloadOut',
      payload.clone as LogicType Function({String? name}),
    )..gets(binding.output);
  }
}

class _PolicyMuxFunctorHarness<LogicType extends Logic> extends Module {
  late final LogicType selectedData;

  Logic get grant => output('grant');
  Logic get valid => output('valid');
  Logic get accepted => output('accepted');
  Logic get completed => output('completed');
  Logic get locked => output('locked');

  _PolicyMuxFunctorHarness({
    required Logic clk,
    required Logic reset,
    required List<LogicType> payloads,
    required List<Logic> requests,
    required Logic service,
    ArbitrationPolicy policy = roundRobinArbitrationPolicy,
  }) : super(
          definitionName: 'PolicyMuxFunctorHarness_N${payloads.length}_'
              'W${payloads.first.width}',
        ) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localPayloads = [
      for (var index = 0; index < payloads.length; index++)
        addTypedInput('payload_$index', payloads[index]),
    ];
    final localRequests = [
      for (var index = 0; index < requests.length; index++)
        addInput('request_$index', requests[index]),
    ];
    final localService = addInput('service', service);
    final functor = PolicyMuxCoreFunctor<LogicType>(
      inputCount: payloads.length,
      policy: policy,
    );
    final binding = functor.construct(
      PolicyMuxCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        payloads: localPayloads,
        requests: localRequests,
        service: localService,
      ),
      name: 'policy_mux_core',
    );

    addOutput('grant', width: payloads.length) <= binding.grant;
    addOutput('valid') <= binding.valid;
    addOutput('accepted') <= binding.accepted;
    addOutput('completed') <= binding.completed;
    addOutput('locked') <= binding.locked;
    selectedData = addTypedOutput(
      'selectedData',
      payloads.first.clone as LogicType Function({String? name}),
    )..gets(binding.selectedData);
  }
}

class _SelectiveForkFunctorHarness<LogicType extends Logic> extends Module {
  late final LogicType retainedPayload;

  Logic get canLoad => output('canLoad');
  Logic get occupied => output('occupied');
  Logic get loadAccepted => output('loadAccepted');
  Logic get remaining => output('remaining');
  Logic get outputValidMask => output('outputValidMask');

  _SelectiveForkFunctorHarness({
    required Logic clk,
    required Logic reset,
    required LogicType payload,
    required Logic selection,
    required Logic load,
    required Logic advance,
    required int outputCount,
  }) : super(
          definitionName: 'SelectiveForkFunctorHarness_N${outputCount}_'
              'W${payload.width}',
        ) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localPayload = addTypedInput('payload', payload);
    final localSelection = addInput('selection', selection, width: outputCount);
    final localLoad = addInput('load', load);
    final localAdvance = addInput('advance', advance, width: outputCount);
    final functor = SelectiveForkCoreFunctor<LogicType>(
      outputCount: outputCount,
    );
    final binding = functor.construct(
      SelectiveForkCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        payload: localPayload,
        selection: localSelection,
        load: localLoad,
        advance: localAdvance,
      ),
      name: 'selective_fork_core',
    );

    addOutput('canLoad') <= binding.canLoad;
    addOutput('occupied') <= binding.occupied;
    addOutput('loadAccepted') <= binding.loadAccepted;
    addOutput('remaining', width: outputCount) <= binding.remaining;
    addOutput('outputValidMask', width: outputCount) <= binding.outputValidMask;
    retainedPayload = addTypedOutput(
      'retainedPayload',
      payload.clone as LogicType Function({String? name}),
    )..gets(binding.retainedPayload);
  }
}

int _validMask(Iterable<ReadyValidInterface<_Packet>> interfaces) {
  var mask = 0;
  for (final (index, interface) in interfaces.indexed) {
    mask |= interface.valid.value.toInt() << index;
  }
  return mask;
}

void main() {
  tearDown(Simulator.reset);

  test(
    'FIFO functor supports direct full replacement with plain actions',
    () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final enqueue = Logic();
      final dequeue = Logic();
      final payload = _Packet();
      final harness = _FifoFunctorHarness<_Packet>(
        clk: clk,
        reset: reset,
        enqueue: enqueue,
        dequeue: dequeue,
        payload: payload,
        depth: 1,
      );
      await harness.build();
      expect(harness.dumpSystemVerilog(), contains('FifoCore_fifo_core_D1'));
      unawaited(Simulator.run());

      reset.inject(1);
      enqueue.inject(0);
      dequeue.inject(0);
      payload.data.inject(0);
      payload.tag.inject(0);
      await clk.nextPosedge;
      reset.inject(0);

      enqueue.inject(1);
      payload.data.inject(0x11);
      payload.tag.inject(1);
      await clk.nextPosedge;
      expect(harness.full.value, LogicValue.one);
      expect(harness.outputValid.value, LogicValue.one);
      expect(harness.payloadOut.data.value, LogicValue.ofInt(0x11, 8));

      dequeue.inject(1);
      payload.data.inject(0x22);
      payload.tag.inject(2);
      await clk.nextNegedge;
      expect(harness.canEnqueue.value, LogicValue.one);
      expect(harness.slotReleased.value, LogicValue.one);
      await clk.nextPosedge;
      expect(harness.payloadOut.data.previousValue, LogicValue.ofInt(0x11, 8));
      expect(harness.full.value, LogicValue.one);
      expect(harness.payloadOut.data.value, LogicValue.ofInt(0x22, 8));
      expect(harness.payloadOut.tag.value, LogicValue.ofInt(2, 2));

      await Simulator.endSimulation();
    },
  );

  test('FIFO functor exposes empty bypass without releasing a slot', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final enqueue = Logic();
    final dequeue = Logic();
    final payload = Logic(width: 8);
    final harness = _FifoFunctorHarness<Logic>(
      clk: clk,
      reset: reset,
      enqueue: enqueue,
      dequeue: dequeue,
      payload: payload,
      depth: 2,
      generateBypass: true,
    );
    await harness.build();
    unawaited(Simulator.run());

    reset.inject(1);
    enqueue.inject(0);
    dequeue.inject(0);
    payload.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    enqueue.inject(1);
    dequeue.inject(1);
    payload.inject(0x5a);
    await clk.nextNegedge;
    expect(harness.outputValid.value, LogicValue.one);
    expect(harness.payloadOut.value, LogicValue.ofInt(0x5a, 8));
    expect(harness.slotReleased.value, LogicValue.zero);
    await clk.nextPosedge;
    expect(harness.empty.value, LogicValue.one);

    await Simulator.endSimulation();
  });

  for (final inputCount in [1, 2, 4]) {
    test(
      'policy mux functor fairly services $inputCount plain inputs',
      () async {
        final clk = SimpleClockGenerator(10).clk;
        final reset = Logic();
        final service = Logic();
        final requests = List.generate(inputCount, (_) => Logic());
        final payloads = List.generate(inputCount, (_) => _Packet());
        final harness = _PolicyMuxFunctorHarness<_Packet>(
          clk: clk,
          reset: reset,
          payloads: payloads,
          requests: requests,
          service: service,
        );
        await harness.build();
        unawaited(Simulator.run());

        reset.inject(1);
        service.inject(0);
        for (var index = 0; index < inputCount; index++) {
          requests[index].inject(0);
          payloads[index].data.inject(0x20 + index);
          payloads[index].tag.inject(index);
        }
        await clk.nextPosedge;
        reset.inject(0);
        for (final request in requests) {
          request.inject(1);
        }

        for (var cycle = 0; cycle < 3; cycle++) {
          await clk.nextPosedge;
          expect(harness.grant.previousValue, LogicValue.ofInt(1, inputCount));
          expect(harness.accepted.previousValue, LogicValue.zero);
          expect(harness.completed.previousValue, LogicValue.zero);
        }

        service.inject(1);
        for (var cycle = 0; cycle < inputCount * 2; cycle++) {
          final expected = cycle % inputCount;
          await clk.nextPosedge;
          expect(
            harness.grant.previousValue,
            LogicValue.ofInt(1 << expected, inputCount),
          );
          expect(
            harness.selectedData.data.previousValue,
            LogicValue.ofInt(0x20 + expected, 8),
          );
          expect(harness.accepted.previousValue, LogicValue.one);
          expect(harness.completed.previousValue, LogicValue.one);
        }

        await Simulator.endSimulation();
      },
    );
  }

  for (final outputCount in [1, 2, 4]) {
    test(
      'selective fork functor independently advances $outputCount outputs',
      () async {
        final clk = SimpleClockGenerator(10).clk;
        final reset = Logic();
        final payload = _Packet();
        final selection = Logic(width: outputCount);
        final load = Logic();
        final advance = Logic(width: outputCount);
        final harness = _SelectiveForkFunctorHarness<_Packet>(
          clk: clk,
          reset: reset,
          payload: payload,
          selection: selection,
          load: load,
          advance: advance,
          outputCount: outputCount,
        );
        await harness.build();
        unawaited(Simulator.run());

        reset.inject(1);
        load.inject(0);
        advance.inject(0);
        selection.inject(0);
        payload.data.inject(0);
        payload.tag.inject(0);
        await clk.nextPosedge;
        reset.inject(0);
        expect(harness.canLoad.value, LogicValue.one);

        final allSelected = (1 << outputCount) - 1;
        payload.data.inject(0xa0 + outputCount);
        payload.tag.inject(outputCount - 1);
        selection.inject(allSelected);
        load.inject(1);
        await clk.nextPosedge;
        load.inject(0);
        expect(harness.occupied.value, LogicValue.one);
        expect(harness.remaining.value.toInt(), allSelected);
        expect(harness.outputValidMask.value.toInt(), allSelected);
        expect(
          harness.retainedPayload.data.value,
          LogicValue.ofInt(0xa0 + outputCount, 8),
        );

        var expectedMask = allSelected;
        for (var index = 0; index < outputCount; index++) {
          advance.inject(1 << index);
          await clk.nextPosedge;
          expectedMask &= ~(1 << index);
          expect(harness.remaining.value.toInt(), expectedMask);
          expect(harness.outputValidMask.value.toInt(), expectedMask);
        }
        advance.inject(0);
        expect(harness.occupied.value, LogicValue.zero);
        expect(harness.canLoad.value, LogicValue.one);

        selection.inject(0);
        load.inject(1);
        await clk.nextPosedge;
        load.inject(0);
        expect(harness.loadAccepted.previousValue, LogicValue.one);
        expect(harness.occupied.value, LogicValue.zero);

        selection.inject(1);
        load.inject(1);
        await clk.nextPosedge;
        load.inject(0);
        expect(harness.occupied.value, LogicValue.one);
        reset.inject(1);
        await clk.nextPosedge;
        expect(harness.occupied.value, LogicValue.zero);
        expect(harness.outputValidMask.value.toInt(), 0);

        await Simulator.endSimulation();
      },
    );
  }

  for (final outputCount in [1, 2, 4]) {
    test(
      'selective fork replaces on final advance for $outputCount outputs',
      () async {
        final clk = SimpleClockGenerator(10).clk;
        final reset = Logic();
        final payload = _Packet();
        final selection = Logic(width: outputCount);
        final load = Logic();
        final advance = Logic(width: outputCount);
        final harness = _SelectiveForkFunctorHarness<_Packet>(
          clk: clk,
          reset: reset,
          payload: payload,
          selection: selection,
          load: load,
          advance: advance,
          outputCount: outputCount,
        );
        await harness.build();
        unawaited(Simulator.run());

        reset.inject(1);
        load.inject(0);
        advance.inject(0);
        selection.inject(0);
        payload.data.inject(0);
        payload.tag.inject(0);
        await clk.nextPosedge;
        reset.inject(0);

        final allSelected = (1 << outputCount) - 1;
        final finalBit = 1 << (outputCount - 1);
        payload.data.inject(0xb1);
        payload.tag.inject(1);
        selection.inject(allSelected);
        load.inject(1);
        await clk.nextPosedge;
        load.inject(0);

        final skewAdvance = allSelected & ~finalBit;
        if (skewAdvance != 0) {
          advance.inject(skewAdvance);
          await clk.nextPosedge;
          advance.inject(0);
          expect(harness.remaining.value.toInt(), finalBit);
        }

        advance.inject(finalBit);
        load.inject(1);
        selection.inject(1);
        payload.data.inject(0xb2);
        payload.tag.inject(2);
        await Simulator.tick();
        expect(harness.canLoad.value, LogicValue.one);
        expect(harness.loadAccepted.value, LogicValue.one);
        expect(harness.outputValidMask.value.toInt(), finalBit);
        expect(
          harness.retainedPayload.data.value,
          LogicValue.ofInt(0xb1, 8),
        );
        await clk.nextPosedge;

        advance.inject(0);
        load.inject(0);
        await Simulator.tick();
        expect(harness.occupied.value, LogicValue.one);
        expect(harness.remaining.value.toInt(), 1);
        expect(
          harness.retainedPayload.data.value,
          LogicValue.ofInt(0xb2, 8),
        );

        advance.inject(1);
        load.inject(1);
        selection.inject(0);
        payload.data.inject(0xb3);
        payload.tag.inject(3);
        await Simulator.tick();
        expect(harness.canLoad.value, LogicValue.one);
        expect(harness.loadAccepted.value, LogicValue.one);
        await clk.nextPosedge;

        advance.inject(0);
        load.inject(0);
        await Simulator.tick();
        expect(harness.occupied.value, LogicValue.zero);
        expect(harness.remaining.value.toInt(), 0);
        expect(
          harness.retainedPayload.data.value,
          LogicValue.ofInt(0xb3, 8),
        );

        await Simulator.endSimulation();
      },
    );
  }

  test('round-robin wrapper and direct core have cycle parity', () async {
    const inputCount = 4;
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final service = Logic();
    final requests = List.generate(inputCount, (_) => Logic());
    final payloads = List.generate(inputCount, (_) => _Packet());
    final core = _PolicyMuxFunctorHarness<_Packet>(
      clk: clk,
      reset: reset,
      payloads: payloads,
      requests: requests,
      service: service,
    );
    final upstreams = List.generate(
      inputCount,
      (_) => ValidThenReadyInterface<_Packet>(_Packet()),
    );
    final downstream = ReadyAndValidInterface<_Packet>(_Packet());
    final wrapper = ReadyValidRoundRobinMux<_Packet>(
      clk: clk,
      reset: reset,
      upstreams: upstreams,
      downstream: downstream,
    );
    await core.build();
    await wrapper.build();
    unawaited(Simulator.run());

    reset.inject(1);
    service.inject(0);
    downstream.ready.inject(0);
    for (var index = 0; index < inputCount; index++) {
      requests[index].inject(0);
      upstreams[index].valid.inject(0);
      payloads[index].data.inject(0x30 + index);
      payloads[index].tag.inject(index);
      upstreams[index].data.data.inject(0x30 + index);
      upstreams[index].data.tag.inject(index);
    }
    await clk.nextPosedge;
    reset.inject(0);
    for (var index = 0; index < inputCount; index++) {
      requests[index].inject(1);
      upstreams[index].valid.inject(1);
    }

    for (final enabled in [false, false, true, true, false, true, true]) {
      service.inject(enabled ? 1 : 0);
      downstream.ready.inject(enabled ? 1 : 0);
      await clk.nextNegedge;
      expect(core.grant.value, wrapper.grant.value);
      expect(core.valid.value, downstream.valid.value);
      expect(core.selectedData.data.value, downstream.data.data.value);
      await clk.nextPosedge;
    }

    await Simulator.endSimulation();
  });

  test('selective-fork wrapper and direct core have cycle parity', () async {
    const outputCount = 4;
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final payload = _Packet();
    final selection = Logic(width: outputCount);
    final load = Logic();
    final advance = Logic(width: outputCount);
    final core = _SelectiveForkFunctorHarness<_Packet>(
      clk: clk,
      reset: reset,
      payload: payload,
      selection: selection,
      load: load,
      advance: advance,
      outputCount: outputCount,
    );
    final upstream = ReadyAndValidInterface<_Packet>(_Packet());
    final downstreams = List.generate(
      outputCount,
      (_) => ValidThenReadyInterface<_Packet>(_Packet()),
    );
    final wrapper = ReadyValidSelectiveFork<_Packet>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstreams: downstreams,
      selection: selection,
    );
    await core.build();
    await wrapper.build();
    unawaited(Simulator.run());

    reset.inject(1);
    load.inject(0);
    advance.inject(0);
    selection.inject(0);
    payload.data.inject(0);
    payload.tag.inject(0);
    upstream.valid.inject(0);
    for (final downstream in downstreams) {
      downstream.ready.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    selection.inject(0xb);
    payload.data.inject(0x66);
    payload.tag.inject(2);
    upstream.data.data.inject(0x66);
    upstream.data.tag.inject(2);
    load.inject(1);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    load.inject(0);
    upstream.valid.inject(0);
    expect(core.occupied.value, wrapper.occupied.value);
    expect(core.outputValidMask.value.toInt(), _validMask(downstreams));

    for (final mask in [0x1, 0x2, 0x8]) {
      advance.inject(mask);
      for (var index = 0; index < outputCount; index++) {
        downstreams[index].ready.inject((mask >> index) & 1);
      }
      await clk.nextPosedge;
      final wrapperMask = _validMask(downstreams);
      expect(core.outputValidMask.value.toInt(), wrapperMask);
      expect(core.occupied.value, wrapper.occupied.value);
      for (final downstream in downstreams) {
        if (downstream.valid.value == LogicValue.one) {
          expect(core.retainedPayload.data.value, downstream.data.data.value);
        }
      }
    }

    await Simulator.endSimulation();
  });

  test(
    'functors reject requests incompatible with configured capabilities',
    () {
      final fifoFunctor = FifoCoreFunctor<Logic>(depth: 2);
      expect(
        () => fifoFunctor.construct(
          FifoCoreRequest<Logic>(
            clk: Logic(),
            reset: Logic(),
            enqueue: Logic(),
            dequeue: Logic(),
            payload: Logic(width: 8),
            requirements: const FifoCoreRequirements(emptyBypass: true),
          ),
          name: 'fifo',
        ),
        throwsArgumentError,
      );

      final muxFunctor = PolicyMuxCoreFunctor<Logic>(
        inputCount: 2,
        policy: highestScoreArbitrationPolicy,
        policyInputWidths: const [3, 3],
      );
      expect(
        () => muxFunctor.construct(
          PolicyMuxCoreRequest<Logic>(
            clk: Logic(),
            reset: Logic(),
            payloads: [Logic(width: 8), Logic(width: 8)],
            requests: [Logic(), Logic()],
            service: Logic(),
            policyInputs: [Logic(width: 2), Logic(width: 3)],
          ),
          name: 'mux',
        ),
        throwsArgumentError,
      );

      final forkFunctor = SelectiveForkCoreFunctor<Logic>(outputCount: 4);
      expect(
        () => forkFunctor.construct(
          SelectiveForkCoreRequest<Logic>(
            clk: Logic(),
            reset: Logic(),
            payload: Logic(width: 8),
            selection: Logic(width: 3),
            load: Logic(),
            advance: Logic(width: 4),
          ),
          name: 'fork',
        ),
        throwsArgumentError,
      );
    },
  );
}
