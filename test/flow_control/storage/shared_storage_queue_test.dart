// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_storage_queue_test.dart
// Cycle-by-cycle comparison of the SharedStorageQueue RTL and model.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

const _dataWidth = 8;

/// Builds RTL and model queues as children of one parent so every port
/// crosses a module boundary, and exposes both sets of outputs.
class _LockstepHarness extends Module {
  late final SharedStorageQueue rtl;
  late final SharedStorageQueue model;
  final List<String> compared = [];

  _LockstepHarness(Map<String, Logic> inputs, int numEntries,
      {SharedStorageOccupancyObserver? occupancyObserver})
      : super(name: 'lockstep_harness') {
    final internal = {
      for (final MapEntry(:key, :value) in inputs.entries)
        key: addInput(key, value, width: value.width),
    };
    SharedStorageQueue build(SharedStorageQueueImplementation implementation) {
      // Pop only what is offered, as a ready/valid consumer does.
      final pop = Logic(name: 'pop_${implementation.name}');
      final queue = SharedStorageQueue(
        clk: internal['clk']!,
        reset: internal['reset']!,
        push: internal['push']!,
        pushChannel: internal['pushChannel']!,
        pushData: internal['pushData']!,
        pop: pop,
        channelEnable: internal['channelEnable']!,
        numEntries: numEntries,
        implementation: implementation,
        occupancyObserver: occupancyObserver,
        name: 'queue_${implementation.name}',
      )
        ..full
        ..empty;
      pop <= internal['popReady']! & queue.popValid;
      return queue;
    }

    rtl = build(SharedStorageQueueImplementation.rtl);
    model = build(SharedStorageQueueImplementation.model);
    for (final MapEntry(key: name, value: rtlPort) in rtl.outputs.entries) {
      addOutput('rtl_$name', width: rtlPort.width) <= rtlPort;
      addOutput('model_$name', width: rtlPort.width) <= model.output(name);
      compared.add(name);
    }
  }

  void expectMatching(String context) {
    for (final name in compared) {
      expect(output('model_$name').value, equals(output('rtl_$name').value),
          reason: '$context: $name');
    }
  }
}

Map<String, Logic> _inputs(int numChannels) => {
      'clk': SimpleClockGenerator(10).clk,
      'reset': Logic(name: 'reset'),
      'push': Logic(name: 'push'),
      'pushChannel':
          Logic(name: 'pushChannel', width: max(1, numChannels.log2Ceil)),
      'pushData': Logic(name: 'pushData', width: _dataWidth),
      'popReady': Logic(name: 'popReady'),
      'channelEnable': Logic(name: 'channelEnable', width: numChannels),
    };

/// Drives legal random traffic, including a mid-run reset, comparing every
/// output after each edge and after each input change.
Future<Map<String, int>> _runLockstep(
    {required int numChannels,
    required int numEntries,
    int cycles = 600,
    int seed = 1}) async {
  final inputs = _inputs(numChannels);
  final clk = inputs['clk']!;
  final harness = _LockstepHarness(inputs, numEntries);
  await harness.build();
  final random = Random(seed);
  final rtl = harness.rtl;
  for (final MapEntry(:key, :value) in inputs.entries) {
    if (key != 'clk') {
      value.inject(0);
    }
  }
  inputs['reset']!.inject(1);
  inputs['channelEnable']!
      .inject(LogicValue.filled(numChannels, LogicValue.one));

  final coverage = <String, int>{};
  void cover(String name, {required bool when}) {
    if (when) {
      coverage[name] = (coverage[name] ?? 0) + 1;
    }
  }

  Simulator.setMaxSimTime(cycles * 10 + 1000);
  unawaited(Simulator.run());
  await clk.nextNegedge;
  await clk.nextNegedge;
  inputs['reset']!.inject(0);

  for (var cycle = 0; cycle < cycles; cycle++) {
    await clk.nextNegedge;
    final resetNow = cycle == cycles ~/ 2;
    inputs['reset']!.put(resetNow ? 1 : 0);
    cover('reset', when: resetNow);
    harness.expectMatching('cycle $cycle after edge');

    if (random.nextInt(4) == 0) {
      inputs['channelEnable']!
          .put(LogicValue.ofInt(random.nextInt(1 << numChannels), numChannels));
    }
    final canPush = !rtl.full.value.toBool();
    final push = !resetNow && canPush && random.nextInt(3) != 0;
    final pushChannel = random.nextInt(numChannels);
    inputs['push']!.put(push ? 1 : 0);
    inputs['pushChannel']!.put(pushChannel);
    inputs['pushData']!.put(random.nextInt(1 << _dataWidth));
    final popReady = random.nextInt(3) != 0;
    inputs['popReady']!.put(popReady ? 1 : 0);

    final popValid = rtl.popValid.value.toBool();
    final pop = popValid && popReady;
    cover('full', when: !canPush);
    cover('push', when: push);
    cover('pop', when: pop);
    cover('samePushPop',
        when: push && pop && rtl.popChannel.value.toInt() == pushChannel);
    cover('blockedByEnable', when: !popValid && !rtl.empty.value.toBool());
    harness.expectMatching('cycle $cycle inputs');
  }
  await Simulator.endSimulation();
  return coverage;
}

void main() {
  tearDown(Simulator.reset);

  group('SharedStorageQueue model matches RTL', () {
    for (final (channels, entries) in [(1, 2), (2, 2), (3, 6), (4, 8)]) {
      test('$channels channels, $entries entries', () async {
        final coverage =
            await _runLockstep(numChannels: channels, numEntries: entries);
        for (final name in [
          'full',
          'push',
          'pop',
          'samePushPop',
          'blockedByEnable',
          'reset'
        ]) {
          expect(coverage[name] ?? 0, greaterThan(0), reason: 'covered $name');
        }
      });
    }
  });

  // Model state is unknown until reset; an illegal pop with no grant, which
  // corrupts the RTL, makes the model unknown until the next reset.
  test('model reports unknown state before reset and after illegal pop',
      () async {
    final inputs = _inputs(4);
    final clk = inputs['clk']!;
    final reset = inputs['reset']!;
    final pop = Logic();
    final queue = SharedStorageQueue(
      clk: clk,
      reset: reset,
      push: inputs['push']!,
      pushChannel: inputs['pushChannel']!,
      pushData: inputs['pushData']!,
      pop: pop,
      channelEnable: inputs['channelEnable']!,
      numEntries: 4,
      implementation: SharedStorageQueueImplementation.model,
    );
    await queue.build();
    for (final signal in [
      reset,
      pop,
      inputs['push']!,
      inputs['pushChannel']!,
      inputs['pushData']!
    ]) {
      signal.inject(0);
    }
    inputs['channelEnable']!.inject(LogicValue.filled(4, LogicValue.one));
    Simulator.setMaxSimTime(200);
    unawaited(Simulator.run());

    await clk.nextNegedge;
    expect(queue.popValid.value, LogicValue.x, reason: 'before reset');
    reset.put(1);
    await clk.nextNegedge;
    reset.put(0);
    expect(queue.popValid.value, LogicValue.zero, reason: 'after reset');
    expect(queue.pushIndex.value.toInt(), 0, reason: 'first free entry');

    pop.put(1);
    await clk.nextNegedge;
    pop.put(0);
    expect(queue.popValid.value, LogicValue.x, reason: 'after illegal pop');

    reset.put(1);
    await clk.nextNegedge;
    reset.put(0);
    expect(queue.popValid.value, LogicValue.zero, reason: 'after recovery');
    await Simulator.endSimulation();
  });

  // Observers key on the owning child, so both implementations must report
  // the same hierarchy in the same order.
  test('occupancy observer sees the same hierarchy in both implementations',
      () async {
    final observed = <Logic>[];
    final harness = _LockstepHarness(_inputs(3), 4,
        occupancyObserver: (occupancy, capacity) {
      expect(capacity, 4);
      observed.add(occupancy);
    });
    await harness.build();
    String owner(Logic signal) =>
        signal.parentModule!.hierarchicalName.replaceFirst('_model', '_rtl');
    final names = observed.map(owner).toList();
    expect(names, hasLength(6));
    expect(names.sublist(3), names.sublist(0, 3));
    expect(names.first, endsWith('ch0_tracking'));
  });

  test('model-backed memory scope builds model register files', () async {
    final inputs = _inputs(4);
    final queue = MemoryConfigurationScope.run(
        const MemoryConfiguration(backing: MemoryBacking.model),
        () => SharedStorageQueue(
              clk: inputs['clk']!,
              reset: inputs['reset']!,
              push: inputs['push']!,
              pushChannel: inputs['pushChannel']!,
              pushData: inputs['pushData']!,
              pop: inputs['popReady']!,
              channelEnable: inputs['channelEnable']!,
              numEntries: 4,
            ));
    await queue.build();
    Iterable<Module> descendants(Module module) sync* {
      for (final child in module.subModules) {
        yield child;
        yield* descendants(child);
      }
    }

    // Free indices, linked-list pointers, and payloads.
    expect(descendants(queue).whereType<MemoryModel>(), hasLength(3));
  });

  test('only the RTL queue generates SystemVerilog', () async {
    Future<SharedStorageQueue> build(
        SharedStorageQueueImplementation implementation) async {
      final inputs = _inputs(4);
      final queue = SharedStorageQueue(
        clk: inputs['clk']!,
        reset: inputs['reset']!,
        push: inputs['push']!,
        pushChannel: inputs['pushChannel']!,
        pushData: inputs['pushData']!,
        pop: inputs['popReady']!,
        channelEnable: inputs['channelEnable']!,
        numEntries: 4,
        implementation: implementation,
      );
      await queue.build();
      return queue;
    }

    final rtl = await build(SharedStorageQueueImplementation.rtl);
    expect(
        SynthBuilder(rtl, SystemVerilogSynthesizer())
            .getSynthFileContents()
            .map((file) => file.contents)
            .join(),
        contains('module SharedStorageQueue'));
    final model = await build(SharedStorageQueueImplementation.model);
    expect(() => SynthBuilder(model, SystemVerilogSynthesizer()),
        throwsUnsupportedError);
  });

  test('implementation scope selects the model', () {
    SharedStorageQueue build() {
      final inputs = _inputs(4);
      return SharedStorageQueue(
        clk: inputs['clk']!,
        reset: inputs['reset']!,
        push: inputs['push']!,
        pushChannel: inputs['pushChannel']!,
        pushData: inputs['pushData']!,
        pop: inputs['popReady']!,
        channelEnable: inputs['channelEnable']!,
        numEntries: 4,
      );
    }

    expect(build().implementation, SharedStorageQueueImplementation.rtl);
    expect(
        SharedStorageQueueImplementationScope.run(
                SharedStorageQueueImplementation.model, build)
            .implementation,
        SharedStorageQueueImplementation.model);
  });

  test('rejects queues with fewer than two entries', () {
    final inputs = _inputs(2);
    expect(
        () => SharedStorageQueue(
              clk: inputs['clk']!,
              reset: inputs['reset']!,
              push: inputs['push']!,
              pushChannel: inputs['pushChannel']!,
              pushData: inputs['pushData']!,
              pop: inputs['popReady']!,
              channelEnable: inputs['channelEnable']!,
              numEntries: 1,
            ),
        throwsArgumentError);
  });
}
