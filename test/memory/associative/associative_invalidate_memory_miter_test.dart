// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_invalidate_memory_miter_test.dart
// Cross-validates the invalidate-by-key associative model backends.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

import '../backend_miter_utils.dart';
import 'associative_model_miter_utils.dart';

typedef _Config = ({
  int entries,
  int keyWidth,
  int indexWidth,
  int writes,
  int lookups,
  bool tracking,
});

const _configs = <_Config>[
  (
    entries: 1,
    keyWidth: 2,
    indexWidth: 1,
    writes: 1,
    lookups: 1,
    tracking: true
  ),
  (
    entries: 3,
    keyWidth: 3,
    indexWidth: 2,
    writes: 2,
    lookups: 2,
    tracking: true
  ),
  (
    entries: 4,
    keyWidth: 2,
    indexWidth: 2,
    writes: 1,
    lookups: 2,
    tracking: false
  ),
  (
    entries: 5,
    keyWidth: 2,
    indexWidth: 3,
    writes: 2,
    lookups: 1,
    tracking: true
  ),
];

String _label(_Config c) => 'E${c.entries}_K${c.keyWidth}_I${c.indexWidth}_'
    'W${c.writes}_L${c.lookups}_T${c.tracking ? 1 : 0}';

/// Exposes the memory's ports under the memory's own port names.
class _Device extends MiterDevice {
  late final AssociativeInvalidateMemory memory;

  _Device(_Config c, {required bool model})
      : super('associative_invalidate_miter_${_label(c)}') {
    final writes = [
      for (var i = 0; i < c.writes; i++)
        DataPortInterface<Logic>(c.keyWidth, c.indexWidth)
          ..en.gets(stimulate('write_en_$i', 1))
          ..addr.gets(stimulate('write_addr_$i', c.indexWidth))
          ..data.gets(stimulate('write_data_$i', c.keyWidth)),
    ];
    final lookups = [
      for (var i = 0; i < c.lookups; i++)
        AssociativeInvalidateLookupPort(
            indexWidth: c.indexWidth, keyWidth: c.keyWidth)
          ..key.gets(stimulate('lookup_key_$i', c.keyWidth))
          ..invalidate.gets(stimulate('lookup_invalidate_$i', 1)),
    ];
    memory = AssociativeInvalidateMemory(clk, reset, writes, lookups,
        entryCount: c.entries,
        enableValidTracking: c.tracking,
        memoryConfiguration: model
            ? const MemoryConfiguration(backing: MemoryBacking.model)
            : null);
    for (var i = 0; i < c.lookups; i++) {
      observe('lookup_index_$i', lookups[i].index);
      observe('lookup_hit_$i', lookups[i].hit);
    }
    if (c.tracking) {
      observe('valid_count', memory.validCount!);
      observe('full', memory.full!);
      observe('empty', memory.empty!);
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('uncertain writes only affect implicit rows matching known address bits',
      () async {
    final device = _Device((
      entries: 5,
      keyWidth: 3,
      indexWidth: 4,
      writes: 1,
      lookups: 1,
      tracking: true
    ), model: true);
    await device.build();
    final vectors = await recordMiterVectors(device, [
      {
        'clk': 0,
        'reset': 1,
        'write_en_0': 0,
        'write_addr_0': 0,
        'write_data_0': 7,
        'lookup_key_0': 7,
        'lookup_invalidate_0': 0,
      },
      {'clk': 1},
      {
        'clk': 0,
        'reset': 0,
        'write_en_0': 1,
        'write_addr_0': LogicValue.ofString('00z1'),
      },
      {'clk': 1},
      {'clk': 0, 'write_addr_0': 1},
      {'clk': 1},
      {'clk': 0, 'write_addr_0': 3},
      {'clk': 1},
      {'clk': 0, 'write_addr_0': LogicValue.ofString('1x01')},
      {'clk': 1},
    ]);
    final width = device.output('valid_count').width;
    expect(vectors[3].expectedOutputValues['valid_count'],
        LogicValue.filled(width, LogicValue.x));
    for (final index in [7, 9]) {
      expect(vectors[index].expectedOutputValues['valid_count'],
          LogicValue.ofInt(2, width));
    }
    SimCompare.checkIverilogVector(device, vectors);
    await checkFourStateModelSystemC(device.memory.description,
        device.memory.generateSystemC(className: 'Dut'), vectors);
  });

  test('deep sparse invalidate CAM keeps symbolic writes and reset',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    const config = (
      entries: (1 << 40) + 3,
      keyWidth: 3,
      indexWidth: 80,
      writes: 1,
      lookups: 1,
      tracking: true
    );
    final device = _Device(config, model: true);
    await device.build();
    final vectors = await recordMiterVectors(device, [
      {
        'clk': 0,
        'reset': 1,
        'write_en_0': 0,
        'write_addr_0': 0,
        'write_data_0': 5,
        'lookup_key_0': 5,
        'lookup_invalidate_0': 0,
      },
      {'clk': 1},
      {
        'clk': 0,
        'reset': 0,
        'write_en_0': 1,
        'write_addr_0': config.entries - 1
      },
      {'clk': 1},
      {'clk': 0, 'write_addr_0': 3},
      {'clk': 1},
      {
        'clk': 0,
        'write_addr_0': LogicValue.ofInt(0, 80).withSet(0, LogicValue.x)
      },
      {'clk': 1},
      {'clk': 0, 'write_en_0': 0, 'lookup_invalidate_0': 1},
      {'clk': 1},
      {'clk': 0, 'reset': 1},
      {'clk': 1},
    ]);
    expect(vectors[5].expectedOutputValues['lookup_index_0'],
        LogicValue.ofInt(3, 80));
    expect(vectors[7].expectedOutputValues['lookup_hit_0'], LogicValue.x);
    expect(vectors.last.expectedOutputValues['valid_count'],
        LogicValue.ofInt(0, device.output('valid_count').width));
    SimCompare.checkIverilogVector(device, vectors);
    await checkFourStateModelSystemC(device.memory.description,
        device.memory.generateSystemC(className: 'Dut'), vectors);
  });

  for (final config in _configs) {
    test('RTL and model backends agree: ${_label(config)}',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final rtl = _Device(config, model: false);
      await checkBackendMiter(
        rtl: rtl,
        model: () => _Device(config, model: true),
        select: (m) => m is AssociativeInvalidateMemory,
        // Before reset, ROHD's pessimistic lookup Case is unknown but the
        // generated SystemVerilog case selects its default.
        expectations: knownOutputs,
        verify: (built) {
          final memory = (built as _Device).memory;
          expect(memory.componentModel, same(memory));
          expect(memory.componentModelVerilog, same(memory.description));
          expectModelPortsMatch(memory.description, memory);
        },
        cycles: 60,
      );
      expect(rtl.memory.componentModel, isNull);
      expect(rtl.memory.componentModelVerilog, isNull);
      expect(rtl.memory.definitionVerilog('Rtl'), isNull);
      expectModelPortsMatch(rtl.memory.description, rtl.memory);
    });

    test('four-state model matches in Verilog and SystemC: ${_label(config)}',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final device = _Device(config, model: true);
      await device.build();
      final vectors = await recordMiterVectors(
          device, fourStateMiterSteps(device, unknownPercent: 10));
      for (final expected in [LogicValue.one, LogicValue.x]) {
        expect(
            vectors.any((v) => v.expectedOutputValues.entries.any((output) =>
                output.key.startsWith('lookup_hit') &&
                output.value == expected)),
            isTrue,
            reason: 'Stimulus must produce lookup hits of $expected.');
      }
      SimCompare.checkIverilogVector(device, vectors);
      await checkFourStateModelSystemC(device.memory.description,
          device.memory.generateSystemC(className: 'Dut'), vectors);
    });
  }

  test('invalidation clears every matching entry and wins over writes',
      () async {
    const config = (
      entries: 3,
      keyWidth: 3,
      indexWidth: 2,
      writes: 1,
      lookups: 1,
      tracking: true
    );
    final device = _Device(config, model: true);
    await device.build();
    Map<String, Object> step(
            {int reset = 0,
            int en = 0,
            int addr = 0,
            Object data = 0,
            Object key = 0,
            Object invalidate = 0}) =>
        {
          'clk': 0,
          'reset': reset,
          'write_en_0': en,
          'write_addr_0': addr,
          'write_data_0': data,
          'lookup_key_0': key,
          'lookup_invalidate_0': invalidate,
        };
    final steps = <Map<String, Object>>[
      step(reset: 1),
      {'clk': 1},
      for (final addr in [0, 1, 2]) ...[
        step(en: 1, addr: addr, data: addr == 1 ? 6 : 5),
        {'clk': 1},
      ],
      step(key: 5),
      step(key: 5, invalidate: 1, en: 1, addr: 2, data: 7),
      {'clk': 1},
      step(key: 5),
      step(key: 6, invalidate: LogicValue.x),
      {'clk': 1},
      step(key: 6),
      step(key: LogicValue.ofString('1z0')),
    ];
    final vectors = await recordMiterVectors(device, steps);
    Object? output(int step, String name) =>
        vectors[step].expectedOutputValues[name];
    expect(output(8, 'lookup_hit_0'), LogicValue.one);
    expect(output(8, 'valid_count'), LogicValue.ofInt(3, 2));
    expect(output(11, 'lookup_hit_0'), LogicValue.zero);
    expect(output(11, 'valid_count'), LogicValue.ofInt(1, 2));
    expect(output(14, 'lookup_hit_0'), LogicValue.x);
    expect(output(15, 'lookup_hit_0'), LogicValue.x);
    SimCompare.checkIverilogVector(device, vectors);
    await checkFourStateModelSystemC(device.memory.description,
        device.memory.generateSystemC(className: 'Dut'), vectors);
  });
}
