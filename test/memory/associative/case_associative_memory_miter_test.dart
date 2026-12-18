// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// case_associative_memory_miter_test.dart
// Cross-validates the exact-case associative model backends against RTL.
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
  int updates,
  int lookups,
  bool tracking,
});

const _configs = <_Config>[
  (
    entries: 1,
    keyWidth: 2,
    indexWidth: 1,
    updates: 1,
    lookups: 1,
    tracking: true
  ),
  (
    entries: 3,
    keyWidth: 3,
    indexWidth: 2,
    updates: 2,
    lookups: 2,
    tracking: true
  ),
  (
    entries: 4,
    keyWidth: 3,
    indexWidth: 2,
    updates: 2,
    lookups: 1,
    tracking: false
  ),
  (
    entries: 5,
    keyWidth: 2,
    indexWidth: 3,
    updates: 3,
    lookups: 2,
    tracking: true
  ),
];

String _label(_Config c) => 'E${c.entries}_K${c.keyWidth}_I${c.indexWidth}_'
    'U${c.updates}_L${c.lookups}_T${c.tracking ? 1 : 0}';

/// Exposes the memory's ports under the memory's own port names.
class _Device extends MiterDevice {
  late final CaseAssociativeMemory memory;

  _Device(_Config c, {required bool model})
      : super('case_associative_miter_${_label(c)}') {
    final updates = [
      for (var i = 0; i < c.updates; i++)
        TypedAssociativeUpdatePortInterface(Logic(width: c.keyWidth),
            indexWidth: c.indexWidth)
          ..en.gets(stimulate('update_en_$i', 1))
          ..index.gets(stimulate('update_index_$i', c.indexWidth))
          ..key.gets(stimulate('update_key_$i', c.keyWidth))
          ..entryValid.gets(stimulate('update_entryValid_$i', 1)),
    ];
    // Later lookups use wider indices to cover per-port index widths.
    final lookups = [
      for (var i = 0; i < c.lookups; i++)
        TypedAssociativeLookupPortInterface(Logic(width: c.keyWidth),
            indexWidth: c.indexWidth + i)
          ..en.gets(stimulate('lookup_en_$i', 1))
          ..key.gets(stimulate('lookup_key_$i', c.keyWidth)),
    ];
    memory = CaseAssociativeMemory(clk, reset, updates, lookups,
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

  test('deep sparse case CAM keeps symbolic updates and scalar summaries',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    const config = (
      entries: (1 << 40) + 3,
      keyWidth: 3,
      indexWidth: 80,
      updates: 1,
      lookups: 1,
      tracking: true
    );
    final device = _Device(config, model: true);
    await device.build();
    final base = <String, Object>{
      'clk': 0,
      'reset': 1,
      'update_en_0': 0,
      'update_index_0': 0,
      'update_key_0': 5,
      'update_entryValid_0': 1,
      'lookup_en_0': 1,
      'lookup_key_0': 5,
    };
    final vectors = await recordMiterVectors(device, [
      base,
      {'clk': 1},
      {
        'clk': 0,
        'reset': 0,
        'update_en_0': 1,
        'update_index_0': config.entries - 1
      },
      {'clk': 1},
      {'clk': 0, 'update_index_0': 3},
      {'clk': 1},
      {
        'clk': 0,
        'update_index_0': LogicValue.ofInt(0, 80).withSet(0, LogicValue.x)
      },
      {'clk': 1},
      {'clk': 0, 'update_en_0': 0},
      {'clk': 1},
      {'clk': 0, 'reset': 1},
      {'clk': 1},
    ]);
    expect(vectors[5].expectedOutputValues['lookup_index_0'],
        LogicValue.ofInt(3, 80));
    expect(vectors[7].expectedOutputValues['valid_count'].toString(),
        contains('x'));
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
        select: (m) => m is CaseAssociativeMemory,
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
      final vectors =
          await recordMiterVectors(device, fourStateMiterSteps(device));
      expect(
          vectors.any((v) => v.expectedOutputValues.values
              .any((value) => value is LogicValue && !value.isValid)),
          config.tracking,
          reason: 'Unknown outputs arise only from validity tracking.');
      expect(
          vectors.any((v) => v.expectedOutputValues.entries.any((output) =>
              output.key.startsWith('lookup_hit') &&
              output.value == LogicValue.one)),
          isTrue);
      SimCompare.checkIverilogVector(device, vectors);
      await checkFourStateModelSystemC(device.memory.description,
          device.memory.generateSystemC(className: 'Dut'), vectors);
    });
  }

  test('X and Z stored keys match only exactly equal lookup keys', () async {
    const config = (
      entries: 2,
      keyWidth: 3,
      indexWidth: 1,
      updates: 1,
      lookups: 1,
      tracking: true
    );
    final device = _Device(config, model: true);
    await device.build();
    Map<String, Object> write(int index, String key) => {
          'clk': 0,
          'reset': 0,
          'update_en_0': 1,
          'update_index_0': index,
          'update_key_0': LogicValue.ofString(key),
          'update_entryValid_0': 1,
          'lookup_en_0': 1,
          'lookup_key_0': 0,
        };
    Map<String, Object> lookup(String key) => {
          'clk': 0,
          'update_en_0': 0,
          'lookup_key_0': LogicValue.ofString(key),
        };
    final steps = <Map<String, Object>>[
      {...write(0, '000'), 'reset': 1},
      {'clk': 1},
      write(0, '1x0'),
      {'clk': 1},
      write(1, '1z0'),
      {'clk': 1},
      lookup('1x0'),
      lookup('1z0'),
      lookup('100'),
      lookup('xxx'),
    ];
    final vectors = await recordMiterVectors(device, steps);
    final hits = [
      for (final v in vectors.skip(6)) v.expectedOutputValues['lookup_hit_0']
    ];
    expect(hits,
        [LogicValue.one, LogicValue.zero, LogicValue.zero, LogicValue.zero]);
    SimCompare.checkIverilogVector(device, vectors);
    await checkFourStateModelSystemC(device.memory.description,
        device.memory.generateSystemC(className: 'Dut'), vectors);
  });
}
