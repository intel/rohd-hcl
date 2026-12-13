// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// invalidating_associative_cache_test.dart
// Reference and RTL-versus-model checks for InvalidatingAssociativeCache.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

const _dataWidth = 6;

/// Builds an RTL cache and a fully modeled cache from the same inputs.
class _Harness extends Module {
  late final InvalidatingAssociativeCache rtl;
  late final InvalidatingAssociativeCache model;

  static const outputNames = [
    'lookupHit',
    'lookupIndex',
    'lookupData',
    'fillIndex',
    'fillEvicts',
    'occupancy',
    'full',
    'empty',
  ];

  _Harness(Map<String, Logic> inputs, int ways) : super(name: 'harness') {
    final local = {
      for (final MapEntry(:key, :value) in inputs.entries)
        key: addInput(key, value, width: value.width),
    };
    InvalidatingAssociativeCache build(String name,
            {required CacheReplacement replacement,
            MemoryConfiguration? configuration}) =>
        InvalidatingAssociativeCache(
          clk: local['clk']!,
          reset: local['reset']!,
          lookupEnable: local['lookupEnable']!,
          lookupKey: local['lookupKey']!,
          lookupInvalidate: local['lookupInvalidate'],
          fillEnable: local['fillEnable']!,
          fillValid: local['fillValid']!,
          fillKey: local['fillKey']!,
          fillData: local['fillData']!,
          ways: ways,
          replacement: replacement,
          memoryConfiguration: configuration,
          name: name,
        );
    rtl = build('rtl', replacement: CacheReplacement.treePseudoLru);
    model = build('model',
        replacement:
            CacheReplacement.model(ReplacementPolicyModelKind.treePseudoLru),
        configuration: const MemoryConfiguration(backing: MemoryBacking.model));
    for (final name in outputNames) {
      addOutput('rtl_$name', width: rtl.output(name).width) <= rtl.output(name);
      addOutput('model_$name', width: model.output(name).width) <=
          model.output(name);
    }
  }
}

/// Per-entry reference state.
class _Entry {
  bool valid = false;
  int key = 0;
  int data = 0;
}

Future<Map<String, int>> _run(int ways,
    {required int seed, int cycles = 800}) async {
  final keyWidth = max(1, (2 * ways - 1).bitLength);
  final clk = SimpleClockGenerator(10).clk;
  final inputs = <String, Logic>{
    'clk': clk,
    'reset': Logic(name: 'reset'),
    'lookupEnable': Logic(name: 'lookupEnable'),
    'lookupKey': Logic(name: 'lookupKey', width: keyWidth),
    'lookupInvalidate': Logic(name: 'lookupInvalidate'),
    'fillEnable': Logic(name: 'fillEnable'),
    'fillValid': Logic(name: 'fillValid'),
    'fillKey': Logic(name: 'fillKey', width: keyWidth),
    'fillData': Logic(name: 'fillData', width: _dataWidth),
  };
  final harness = _Harness(inputs, ways);
  await harness.build();
  final random = Random(seed);
  final entries = List.generate(ways, (_) => _Entry());
  final coverage = <String, int>{};
  void cover(String name, {required bool when}) {
    if (when) {
      coverage[name] = (coverage[name] ?? 0) + 1;
    }
  }

  for (final MapEntry(:key, :value) in inputs.entries) {
    if (key != 'clk') {
      value.inject(0);
    }
  }
  inputs['reset']!.inject(1);
  Simulator.setMaxSimTime(cycles * 10 + 100);
  unawaited(Simulator.run());
  await clk.nextNegedge;

  for (var cycle = 0; cycle < cycles; cycle++) {
    final reset = cycle == 0 || cycle == cycles ~/ 2;
    final le = random.nextInt(4) != 0;
    final lookupKey = random.nextInt(2 * ways);
    final li = random.nextInt(3) == 0;
    final fe = random.nextBool();
    final fv = random.nextInt(5) != 0;
    final fillKey = random.nextInt(2 * ways);
    final data = random.nextInt(1 << _dataWidth);
    for (final (name, value) in [
      ('reset', reset ? 1 : 0),
      ('lookupEnable', le ? 1 : 0),
      ('lookupKey', lookupKey),
      ('lookupInvalidate', li ? 1 : 0),
      ('fillEnable', fe ? 1 : 0),
      ('fillValid', fv ? 1 : 0),
      ('fillKey', fillKey),
      ('fillData', data),
    ]) {
      inputs[name]!.put(value);
    }

    int? find(int key) {
      final way = entries.indexWhere((e) => e.valid && e.key == key);
      return way < 0 ? null : way;
    }

    LogicValue out(String name) => harness.output('rtl_$name').value;
    for (final name in _Harness.outputNames) {
      expect(harness.output('model_$name').value, out(name),
          reason: 'cycle $cycle model $name');
    }
    final context = 'cycle $cycle';
    final lookupWay = le ? find(lookupKey) : null;
    expect(out('lookupHit').toBool(), lookupWay != null, reason: context);
    expect(out('lookupIndex').toInt(), lookupWay ?? 0, reason: context);
    expect(out('lookupData').toInt(),
        lookupWay == null ? 0 : entries[lookupWay].data,
        reason: context);
    final count = entries.where((e) => e.valid).length;
    expect(out('occupancy').toInt(), count, reason: context);
    expect(out('full').toBool(), count == ways, reason: context);
    expect(out('empty').toBool(), count == 0, reason: context);

    final freed = li ? lookupWay : null;
    final fillWay = fe ? find(fillKey) : null;
    final allocate = fe && fv && fillWay == null;
    int? writeWay;
    if (fe && fillWay != null) {
      expect(out('fillIndex').toInt(), fillWay, reason: context);
      writeWay = fv ? fillWay : null;
    }
    if (allocate) {
      writeWay = out('fillIndex').toInt();
      final free = [
        for (var i = 0; i < ways; i++)
          if (!entries[i].valid || i == freed) i,
      ];
      expect(free.isEmpty || free.contains(writeWay), isTrue,
          reason: '$context allocation must use a free entry');
      expect(out('fillEvicts').toBool(), free.isEmpty, reason: context);
      cover('evict', when: free.isEmpty);
      cover('reuseFreed', when: writeWay == freed);
    } else {
      expect(out('fillEvicts').toBool(), isFalse, reason: context);
    }
    cover('hit', when: lookupWay != null);
    cover('lookupRemove', when: freed != null);
    cover('fillUpdate', when: fe && fv && fillWay != null);
    cover('fillRemove', when: fe && !fv && fillWay != null);
    cover('fillKeepsLookupEntry', when: freed != null && writeWay == freed);
    cover('reset', when: reset && cycle > 0);

    await clk.nextNegedge;
    if (reset) {
      for (final entry in entries) {
        entry.valid = false;
      }
      continue;
    }
    if (freed != null && writeWay != freed) {
      entries[freed].valid = false;
    }
    if (fe && !fv && fillWay != null) {
      entries[fillWay].valid = false;
    }
    if (writeWay != null) {
      entries[writeWay]
        ..valid = true
        ..key = fillKey
        ..data = data;
    }
  }
  await Simulator.endSimulation();
  return coverage;
}

void main() {
  tearDown(Simulator.reset);

  for (final ways in [1, 2, 4, 8]) {
    test('RTL and model match the reference with $ways ways', () async {
      final coverage = await _run(ways, seed: ways);
      for (final name in [
        'hit',
        'lookupRemove',
        'fillUpdate',
        'fillRemove',
        'evict',
        'reuseFreed',
        'fillKeepsLookupEntry',
        'reset',
      ]) {
        expect(coverage[name] ?? 0, greaterThan(0), reason: 'covered $name');
      }
    });
  }

  test('default replacement follows the memory backing', () async {
    InvalidatingAssociativeCache build(MemoryConfiguration configuration) =>
        InvalidatingAssociativeCache(
          clk: Logic(),
          reset: Logic(),
          lookupEnable: Logic(),
          lookupKey: Logic(width: 3),
          fillEnable: Logic(),
          fillValid: Logic(),
          fillKey: Logic(width: 3),
          fillData: Logic(width: 4),
          ways: 4,
          memoryConfiguration: configuration,
        );
    expect(
        build(const MemoryConfiguration(backing: MemoryBacking.flop))
            .replacement
            .identity,
        CacheReplacement.treePseudoLru.identity);
    final model =
        build(const MemoryConfiguration(backing: MemoryBacking.model));
    expect(model.replacement.identity, 'model_treePseudoLru');
    await model.build();
    expect(model.subModules.whereType<ReplacementPolicyModel>(), hasLength(1));
  });

  test('RTL and model-backed caches generate SystemVerilog', () async {
    InvalidatingAssociativeCache build(MemoryConfiguration configuration) =>
        InvalidatingAssociativeCache(
          clk: Logic(),
          reset: Logic(),
          lookupEnable: Logic(),
          lookupKey: Logic(width: 3),
          lookupInvalidate: Logic(),
          fillEnable: Logic(),
          fillValid: Logic(),
          fillKey: Logic(width: 3),
          fillData: Logic(width: 4),
          ways: 4,
          memoryConfiguration: configuration,
        );
    final rtl = build(const MemoryConfiguration(backing: MemoryBacking.flop));
    await rtl.build();
    expect(
        SynthBuilder(rtl, SystemVerilogSynthesizer())
            .getSynthFileContents()
            .map((file) => file.contents)
            .join(),
        contains('module InvalidatingAssociativeCache'));
    final model =
        build(const MemoryConfiguration(backing: MemoryBacking.model));
    await model.build();
    // Model-backed storage emits its behavioral Verilog definitions.
    expect(
        SynthBuilder(model, SystemVerilogSynthesizer())
            .getSynthFileContents()
            .map((file) => file.contents)
            .join(),
        contains('module InvalidatingAssociativeCache'));
  });
}
