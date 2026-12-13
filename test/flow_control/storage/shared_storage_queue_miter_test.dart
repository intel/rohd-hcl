// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_storage_queue_miter_test.dart
// Cross-validates the SharedStorageQueue model backends against its RTL.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../memory/backend_miter_utils.dart';

class _Payload extends LogicStructure {
  _Payload({String name = 'payload'})
      : super([Logic(name: 'tag', width: 3), Logic(name: 'value', width: 6)],
            name: name);

  @override
  _Payload clone({String? name}) => _Payload(name: name ?? this.name);
}

/// Drives a queue as a ready/valid producer and consumer would, so pushes
/// never overflow, pops are only taken when offered, and channels are legal.
class _QueueDevice extends MiterDevice {
  _QueueDevice({
    required int channels,
    required int entries,
    required bool structured,
    required bool model,
  }) : super('shared_storage_queue_miter') {
    final channelWidth = max(1, channels.log2Ceil);
    final requested = stimulate('pushChannel', channelWidth);
    final pushChannel = channels == 1 << channelWidth
        ? requested
        : mux(requested.lt(channels), requested, Const(0, width: channelWidth));
    final pushData = structured ? _Payload() : Logic(width: 8);
    pushData <= stimulate('pushData', pushData.width);
    final push = Logic(name: 'push');
    final pop = Logic(name: 'pop');
    final queue = SharedStorageQueue(
      clk: clk,
      reset: reset,
      push: push,
      pushChannel: pushChannel,
      pushData: pushData,
      pop: pop,
      channelEnable: stimulate('channelEnable', channels),
      entryCount: entries,
      memoryConfiguration: model
          ? const MemoryConfiguration(backing: MemoryBacking.model)
          : null,
    )..empty;
    push <= stimulate('pushRequest', 1) & ~queue.full;
    pop <= stimulate('popReady', 1) & queue.popValid;
    for (final name in [
      'pushIndex',
      'popValid',
      'full',
      'empty',
      'popData',
      'popChannel',
      'popIndex',
      'occupiedChannels',
    ]) {
      observe(name, queue.output(name));
    }
  }
}

/// Drives a model queue directly, so illegal operations reach it.
class _DirectQueueDevice extends MiterDevice {
  _DirectQueueDevice() : super('shared_storage_queue_direct') {
    final queue = SharedStorageQueue(
      clk: clk,
      reset: reset,
      push: stimulate('push', 1),
      pushChannel: stimulate('pushChannel', 2),
      pushData: stimulate('pushData', 8),
      pop: stimulate('pop', 1),
      channelEnable: stimulate('channelEnable', 4),
      entryCount: 4,
      memoryConfiguration:
          const MemoryConfiguration(backing: MemoryBacking.model),
    )
      ..full
      ..empty;
    for (final output in queue.outputs.entries) {
      observe(output.key, output.value);
    }
  }
}

/// Compares every output, including unknown values, once reset has been
/// sampled.
Map<String, Object> _afterReset(int step, Map<String, LogicValue> outputs) =>
    step < 4
        ? const {}
        : {
            for (final output in outputs.entries)
              output.key:
                  output.value.isValid ? output.value.toInt() : output.value,
          };

void main() {
  tearDown(Simulator.reset);

  // State is unknown until reset, and an illegal pop without a grant makes
  // it unknown until the next reset, identically in Dart and Icarus.
  test("behavioral Verilog matches the model's unknown handling", () async {
    final device = _DirectQueueDevice();
    await device.build();
    const idle = {
      'reset': 0,
      'push': 0,
      'pushChannel': 0,
      'pushData': 0,
      'pop': 0,
      'channelEnable': 15,
    };
    final cycles = [
      idle,
      {...idle, 'reset': 1},
      {...idle, 'push': 1, 'pushChannel': 1, 'pushData': 0x5a},
      idle,
      {...idle, 'pop': 1},
      {...idle, 'pop': 1},
      idle,
      {...idle, 'reset': 1},
      idle,
    ];
    final vectors = await goldenMiterVectors(device, [
      for (final inputs in cycles) ...[
        {'clk': 0, ...inputs},
        {'clk': 1},
      ],
    ]);
    Object? popValid(int cycle) =>
        vectors[2 * cycle + 1].expectedOutputValues['popValid'] as Object?;
    expect(popValid(0), LogicValue.x, reason: 'before reset');
    expect(popValid(1), 0, reason: 'after reset');
    expect(popValid(2), 1, reason: 'after push');
    expect(vectors[8].expectedOutputValues['popData'], 0x5a);
    expect(popValid(4), 0, reason: 'after pop');
    expect(popValid(5), LogicValue.x, reason: 'after illegal pop');
    expect(popValid(7), 0, reason: 'after recovery');
    SimCompare.checkIverilogVector(device, vectors);
  });

  for (final (channels, entries, structured) in [
    (1, 2, false),
    (2, 4, false),
    (3, 6, false),
    (3, 5, true),
  ]) {
    test(
        '$channels channels, $entries entries'
        '${structured ? ', structured payload' : ''} matches RTL in Dart, '
        'Icarus, and SystemC',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      _QueueDevice create({required bool model}) => _QueueDevice(
          channels: channels,
          entries: entries,
          structured: structured,
          model: model);
      await checkBackendMiter(
        rtl: create(model: false),
        model: () => create(model: true),
        select: (module) => module is SharedStorageQueue,
        verify: (device) {
          final queue =
              device.subModules.whereType<SharedStorageQueue>().single;
          expect(queue.isModel, isTrue);
          expect(queue.componentModel, isNotNull);
        },
        cycles: 160,
        expectations: _afterReset,
      );
    });
  }
}
