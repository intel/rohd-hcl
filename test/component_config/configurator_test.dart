// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// configurator_test.dart
// Tests for configurators.
//
// 2023 December 6
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:convert';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/interfaces/spi/endpoints/spi_main.dart' as general;
import 'package:rohd_hcl/interfaces/spi/endpoints/spi_sub.dart' as general;
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:rohd_hcl/src/component_config/components/component_registry.dart';
import 'package:test/test.dart';

import '../../confapp/test/example_component.dart';

/// A module that just wraps a hierarchy around a given module.
class Wrapper extends Module {
  Wrapper(Module m) {
    final mOut = m.outputs.values.first;
    addOutput('dummy', width: mOut.width) <= mOut;
  }
}

void main() {
  test('attention formats share labeled definitions and guard removal', () {
    final formats = AttentionNumericFormatsKnob();
    expect(() => formats.definitionsKnob.count = 5, throwsArgumentError);
    for (final role in AttentionFormatRole.values) {
      formats.assignments[role]!.value = 0;
    }
    formats.definitionsKnob.count = 1;
    expect(() => formats.definitionsKnob.count = 0, throwsArgumentError);
    formats.definitionsKnob.count = 2;
    final extra = formats.definitionAt(1);
    extra.labelKnob.value = 'Shared scales';
    extra.formatKnob.widthKnob.value = 10;
    formats.assignments[AttentionFormatRole.value]!.value = 1;
    expect(
        formats.formatFor(AttentionFormatRole.value), same(extra.formatKnob));
    expect(
      formats.assignments[AttentionFormatRole.value]!.labelFor(1),
      '1: Shared scales',
    );
    expect(() => formats.definitionsKnob.count = 1, throwsArgumentError);
    formats.assignments[AttentionFormatRole.value]!.value = 0;
    formats.definitionsKnob.count = 1;
    formats.definitionsKnob.count = 2;
    expect(formats.definitionAt(1), same(extra));
    expect(formats.definitionAt(1).labelKnob.value, 'Shared scales');
    expect(() => formats.assignments[AttentionFormatRole.score]!.value = 2,
        throwsA(isA<RohdHclException>()));
  });

  test('attention format JSON restores expanded and shared pools', () {
    final cfg = FixedPointAttentionConfigurator();
    cfg.formatsKnob.definitionsKnob.count = 7;
    final extra = cfg.formatsKnob.definitionAt(6);
    extra.labelKnob.value = 'Custom values';
    extra.formatKnob.widthKnob.value = 10;
    cfg.formatsKnob.assignments[AttentionFormatRole.value]!.value = 6;
    final expanded = FixedPointAttentionConfigurator()..loadJson(cfg.toJson());
    expect(expanded.toJson(), cfg.toJson());
    expect(expanded.valueKnob.widthKnob.value, 10);
    for (final assignment in cfg.formatsKnob.assignments.values) {
      assignment.value = 0;
    }
    cfg.formatsKnob.definitionsKnob.count = 1;
    cfg.elementKnob.widthKnob.value = 6;
    cfg.elementKnob.fractionBitsKnob.value = 2;
    expanded.loadJson(cfg.toJson());
    expect(expanded.toJson(), cfg.toJson());
    expect(expanded.valueKnob, same(expanded.elementKnob));
    expect(expanded.reciprocalKnob, same(expanded.elementKnob));
    final empty = cfg.formatsKnob.toJson();
    empty['Format Definitions'] = {'knobs': <dynamic>[]};
    expect(() => expanded.formatsKnob.loadJson(empty), throwsArgumentError);
  });

  test('attention restores the original independent format JSON', () {
    final original = FixedPointAttentionRowConfigurator();
    original.valueKnob.widthKnob.value = 10;
    original.scoreKnob.widthKnob.value = 6;
    original.normalizerKnob
      ..widthKnob.value = 8
      ..fractionBitsKnob.value = 4;
    original.expKnob
      ..widthKnob.value = 6
      ..fractionBitsKnob.value = 4;
    original.reciprocalKnob
      ..widthKnob.value = 8
      ..fractionBitsKnob.value = 6;
    original.outputWidthKnob.value = 8;
    final legacy = jsonDecode(original.toJson()) as Map<String, dynamic>;
    (legacy['knobs'] as Map<String, dynamic>)
      ..remove('Numeric Formats')
      ..addAll({
        'Query/Key Format': original.elementKnob.toJson(),
        'Value Format': original.valueKnob.toJson(),
        'Score Format': original.scoreKnob.toJson(),
        'Normalizer Format': original.normalizerKnob.toJson(),
        'Exponential Format': original.expKnob.toJson(),
        'Reciprocal Format': original.reciprocalKnob.toJson(),
      });
    final restored = FixedPointAttentionRowConfigurator()
      ..loadJson(jsonEncode(legacy));
    expect(restored.toJson(), original.toJson());
  });

  test('narrow attention preview computes and retires an average', () async {
    addTearDown(Simulator.reset);
    final module = FixedPointAttentionConfigurator().createModule();
    if (module is! FixedPointAttentionCore) {
      fail('Default attention must expose its action core.');
    }
    await module.build();
    var valueBits = BigInt.zero;
    for (final (index, value) in [1, 3, 3, 1].indexed) {
      valueBits |= BigInt.from(value) << (index * module.valueWidth);
    }
    final fields = [
      BigInt.zero,
      BigInt.zero,
      valueBits,
      BigInt.from(3),
      BigInt.from(3),
      BigInt.from(2),
      BigInt.from(5)
    ];
    var request = BigInt.zero;
    var offset = 0;
    for (final (index, element) in module.request.elements.indexed) {
      request |= fields[index] << offset;
      offset += element.width;
    }
    final result = BigInt.from(2) |
        (BigInt.from(2) << module.outputWidth) |
        (BigInt.from(5) << (module.outputWidth * module.valueDimension));
    final vectors = <Vector>[];
    void cycle(Map<String, dynamic> inputs, Map<String, dynamic> outputs) {
      vectors
        ..add(Vector({'clk': 0, ...inputs}, outputs))
        ..add(Vector({'clk': 1}, const {}));
    }

    cycle({'reset': 1, 'load': 0, 'retire': 0, 'request': 0}, const {});
    cycle({'reset': 0, 'load': 1, 'request': request},
        {'canLoad': 1, 'resultValid': 0});
    cycle({'load': 0}, {'busy': 1, 'resultValid': 0});
    cycle(const {}, {'busy': 1, 'resultValid': 0});
    cycle(const {}, {'resultValid': 1, 'result': result});
    cycle({'retire': 1}, {'resultValid': 1, 'result': result});
    cycle({'retire': 0}, {'resultValid': 0, 'canLoad': 1});
    await SimCompare.checkFunctionalVector(module, vectors);
    SimCompare.checkIverilogVector(module, vectors);
  });

  test('RMS preview retains mean-square range at the negative input limit',
      () async {
    addTearDown(Simulator.reset);
    final module = RmsNormConfigurator().createModule();
    if (module is! RmsNorm) {
      fail('RMS preview must create RMS normalization hardware.');
    }
    await module.build();
    final vectors = [
      // Two raw -4 values, unit weights (raw 2), and raw -2 output lanes.
      Vector(
        {'values': 36, 'weights': 34, 'activeMask': 3},
        {'meanSquare': 17, 'inverseRms': 8, 'normalizedValues': 4030},
      ),
    ];
    await SimCompare.checkFunctionalVector(module, vectors);
    expect(module.status.overflow.value, LogicValue.zero);
    SimCompare.checkIverilogVector(module, vectors);
  });

  test('shared attention format generates all cores and transport adapters',
      () async {
    for (final cfg in [
      FixedPointAttentionConfigurator(),
      FixedPointAttentionRowConfigurator(),
      ScratchpadFixedPointAttentionConfigurator(),
    ]) {
      for (final selection in cfg.formatsKnob.assignments.values) {
        selection.value = 0;
      }
      cfg.formatsKnob.definitionsKnob.count = 1;
      cfg.elementKnob.widthKnob.value = 6;
      cfg.elementKnob.fractionBitsKnob.value = 2;
      for (final boundary in cfg is ScratchpadFixedPointAttentionConfigurator
          ? [InferenceConfiguratorBoundary.actions]
          : InferenceConfiguratorBoundary.values) {
        cfg.boundaryKnob.value = boundary;
        final module = cfg.createModule();
        if (module is FixedPointAttentionCore) {
          expect(module.elementWidth, 6);
          expect(module.valueWidth, 6);
          expect(module.scoreWidth, 6);
          expect(module.elementFractionBits, 2);
          expect(module.valueFractionBits, 2);
          expect(module.scoreFractionBits, 2);
        }
        await module.build();
        SimCompare.checkIverilogVector(module, const [], buildOnly: true);
      }
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('to and from json', () {
    final cfg = ExampleConfigurator();
    cfg.knobs['a']!.value = 'banana';
    cfg.knobs['b']!.value = 42;
    cfg.knobs['c']!.value = false;
    cfg.knobs['d']!.value = ExampleEnum.yes;

    cfg.knobs['e']!.value = 5;
    for (final k in (cfg.knobs['e']! as ListOfKnobsKnob).knobs) {
      // Knob values are dynamic because configurators support mixed
      // value types.
      // ignore: avoid_dynamic_calls
      k.value += 10;
    }

    (cfg.knobs['f']! as GroupOfKnobs).subKnobs.forEach((key, value) {
      // Knob values are dynamic because configurators support mixed
      // value types.
      // ignore: avoid_dynamic_calls
      value.value += 'x';
    });

    final json = cfg.toJson(pretty: true);

    final cfgLoaded = ExampleConfigurator()..loadJson(json);

    expect(cfgLoaded.knobs['a']!.value, 'banana');
    expect(cfgLoaded.knobs['b']!.value, 42);
    expect(cfgLoaded.knobs['c']!.value, false);
    expect(cfgLoaded.knobs['d']!.value, ExampleEnum.yes);

    expect((cfgLoaded.knobs['e']! as ListOfKnobsKnob).knobs[3].value, 13);

    expect((cfg.knobs['f']! as GroupOfKnobs).subKnobs['2']!.value, '2x');
  });

  test('taxonomy tags do not change serialized configuration identifiers', () {
    final cfg = RippleCarryAdderConfigurator();
    final decoded = jsonDecode(cfg.toJson()) as Map<String, dynamic>;

    expect(cfg.category, ComponentCategory.arithmetic);
    expect(cfg.subcategory, 'addition');
    expect(decoded.keys.toSet(), {'name', 'knobs'});
    expect(decoded['name'], 'Ripple Carry Adder');
  });

  test('every registered configurator has taxonomy tags', () {
    for (final cfg in componentRegistry) {
      expect(
        cfg.category,
        isNot(ComponentCategory.other),
        reason: '${cfg.name} has no category tag',
      );
      expect(
        cfg.subcategory,
        isNot('uncategorized'),
        reason: '${cfg.name} has no subcategory tag',
      );
    }
  });

  test('inference catalog generates hardware and restores its configuration',
      () async {
    final inference = componentRegistry
        .where((cfg) => cfg.category == ComponentCategory.inference)
        .toList();
    final restoredConfigs = componentRegistry;
    expect(inference, hasLength(25));
    for (final cfg in inference) {
      final restored = restoredConfigs
          .singleWhere((other) => other.name == cfg.name)
        ..loadJson(cfg.toJson());
      expect(restored.toJson(), cfg.toJson(), reason: cfg.name);
      final module = restored.createModule();
      await module.build();
      expect(module.dumpSystemVerilog(), contains(module.definitionName),
          reason: cfg.name);
      expect(module.outputs, isNotEmpty, reason: cfg.name);
      SimCompare.checkIverilogVector(module, const [], buildOnly: true);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('inference boundaries generate cores and existing protocol shells',
      () async {
    final configurations = componentRegistry.where((cfg) =>
        cfg.category == ComponentCategory.inference &&
        cfg.knobs.containsKey('Boundary'));
    final restoredConfigs = componentRegistry;
    expect(configurations, hasLength(7));
    for (final cfg in configurations) {
      final boundary = cfg.knobs['Boundary'];
      if (boundary is! ChoiceConfigKnob<InferenceConfiguratorBoundary>) {
        fail('${cfg.name} must expose the typed boundary selection.');
      }
      final core = cfg.createModule();
      await core.build();
      expect(core.inputs.keys.where((name) => name.endsWith('_valid')), isEmpty,
          reason: '${cfg.name} action core must not require ready/valid');
      boundary.value = InferenceConfiguratorBoundary.readyValid;
      final shell = cfg.createModule();
      await shell.build();
      expect(shell.inputs.keys.any((name) => name.endsWith('_valid')), isTrue,
          reason: '${cfg.name} shell must expose its protocol');
      expect(shell.dumpSystemVerilog(), contains(shell.definitionName));
      SimCompare.checkIverilogVector(shell, const [], buildOnly: true);
      final restored = restoredConfigs
          .singleWhere((other) => other.name == cfg.name)
        ..loadJson(cfg.toJson());
      expect(restored.toJson(), cfg.toJson());
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('synchronous scan architecture round-trips through configuration', () {
    final config = AssociativeMemoryConfigurator()
      ..architectureKnob.value = AssociativeMemoryArchitecture.synchronousScan;
    final restored = AssociativeMemoryConfigurator()..loadJson(config.toJson());
    expect(restored.architectureKnob.value,
        AssociativeMemoryArchitecture.synchronousScan);
    expect(restored.architectureKnob.labelFor(restored.architectureKnob.value),
        'synchronousScan');
    expect(restored.createModule(),
        isA<ReadyValidSynchronousScanAssociativeMemory>());
  });

  test('memory catalog generates bounded hardware and restores configuration',
      () async {
    final memory = <Configurator>[
      BankedSynchronousMemoryConfigurator(),
      TrueDualPortSynchronousMemoryConfigurator(),
      SynchronousReadOnlyMemoryConfigurator(),
      BankAddressMapperConfigurator(),
      MemoryPortArbiterConfigurator(),
      MemoryReadResponseBufferConfigurator(),
      OutstandingRequestLimiterConfigurator(),
      ReadResponseTrackerConfigurator(),
      HeadMetadataCacheConfigurator(),
      MemoryIndexAllocatorConfigurator(),
      FreeIndexQueueConfigurator(),
      SynchronousScanAssociativeMemoryConfigurator(),
      AssociativeInvalidatorConfigurator(),
      KvCacheBlockTableConfigurator(),
      TappedDelayLineConfigurator(),
    ];
    final restoredConfigs = componentRegistry;
    for (final cfg in memory) {
      final restored = restoredConfigs
          .singleWhere((other) => other.name == cfg.name)
        ..loadJson(cfg.toJson());
      expect(restored.toJson(), cfg.toJson(), reason: cfg.name);
      final module = restored.createModule();
      await module.build();
      final rtl = module.dumpSystemVerilog();
      expect(rtl, contains(module.definitionName), reason: cfg.name);
      expect(rtl.length, lessThanOrEqualTo(60000), reason: cfg.name);
      SimCompare.checkIverilogVector(module, const [], buildOnly: true);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('memory boundaries generate action cores and ready/valid shells',
      () async {
    final configurations = componentRegistry.where((cfg) =>
        cfg.category == ComponentCategory.memory &&
        cfg.knobs['Boundary'] is ChoiceConfigKnob<ConfiguratorBoundary>);
    expect(configurations, hasLength(6));
    for (final cfg in configurations) {
      final boundary = cfg.knobs['Boundary']!
          as ChoiceConfigKnob<ConfiguratorBoundary>
        ..value = ConfiguratorBoundary.actions;
      final core = cfg.createModule();
      await core.build();
      expect(core.inputs.keys.where((name) => name.endsWith('_valid')), isEmpty,
          reason: '${cfg.name} action core must not require ready/valid');
      SimCompare.checkIverilogVector(core, const [], buildOnly: true);
      boundary.value = ConfiguratorBoundary.readyValid;
      final shell = cfg.createModule();
      await shell.build();
      expect(shell.inputs.keys.any((name) => name.endsWith('_valid')), isTrue,
          reason: '${cfg.name} shell must expose its protocol');
      expect(shell.subModules.map((module) => module.definitionName),
          contains(core.definitionName),
          reason: '${cfg.name} shell must wrap its action core');
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('transport boundaries generate action cores and ready/valid shells',
      () async {
    final configurations = componentRegistry.where((cfg) =>
        cfg.category == ComponentCategory.flowControl &&
        cfg.knobs['Boundary'] is ChoiceConfigKnob<ConfiguratorBoundary>);
    final restoredConfigs = componentRegistry;
    expect(configurations, hasLength(7));
    for (final cfg in configurations) {
      final boundary = cfg.knobs['Boundary']!
          as ChoiceConfigKnob<ConfiguratorBoundary>
        ..value = ConfiguratorBoundary.actions;
      final core = cfg.createModule();
      await core.build();
      expect(core.inputs.keys.where((name) => name.endsWith('_valid')), isEmpty,
          reason: '${cfg.name} action core must not require ready/valid');
      SimCompare.checkIverilogVector(core, const [], buildOnly: true);
      boundary.value = ConfiguratorBoundary.readyValid;
      final shell = cfg.createModule();
      await shell.build();
      expect(shell.inputs.keys.any((name) => name.endsWith('_valid')), isTrue,
          reason: '${cfg.name} shell must expose its protocol');
      expect(shell.subModules.map((module) => module.definitionName),
          contains(core.definitionName),
          reason: '${cfg.name} shell must wrap its action core');
      SimCompare.checkIverilogVector(shell, const [], buildOnly: true);
      final restored = restoredConfigs
          .singleWhere((other) => other.name == cfg.name)
        ..loadJson(cfg.toJson());
      expect(restored.toJson(), cfg.toJson(), reason: cfg.name);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('memory action cores generate no retention for scheduled consumers',
      () async {
    final configurations = componentRegistry
        .where((cfg) => cfg.knobs['Retain Results'] is ToggleConfigKnob);
    expect(configurations, hasLength(4));
    bool consumes(String name) =>
        name.startsWith('consume') || name == 'advance';
    for (final cfg in configurations) {
      final boundary = cfg.knobs['Boundary']!
          as ChoiceConfigKnob<ConfiguratorBoundary>
        ..value = ConfiguratorBoundary.actions;
      final retain = cfg.knobs['Retain Results']! as ToggleConfigKnob;
      final retained = cfg.createModule();
      expect(retained.inputs.keys.where(consumes), isNotEmpty,
          reason: '${cfg.name} retains results for a runtime consumer');
      retain.value = false;
      final scheduled = cfg.createModule();
      await scheduled.build();
      expect(scheduled.inputs.keys.where(consumes), isEmpty,
          reason: '${cfg.name} must not wait for a scheduled consumer');
      expect(scheduled.definitionName, isNot(retained.definitionName));
      SimCompare.checkIverilogVector(scheduled, const [], buildOnly: true);
      retain.value = true;
      boundary.value = ConfiguratorBoundary.readyValid;
    }
  });

  test('inference operation choices generate every supported implementation',
      () async {
    final softmax = OnlineSoftmaxConfigurator();
    for (final operation in OnlineSoftmaxConfiguratorOperation.values) {
      softmax.operationKnob.value = operation;
      expect(await softmax.generateSV(), contains('OnlineSoftmax'));
      final restored = OnlineSoftmaxConfigurator()..loadJson(softmax.toJson());
      expect(restored.toJson(), softmax.toJson());
    }
    final approximation = FixedPointApproximationConfigurator();
    for (final operation in FixedPointApproximationOperation.values) {
      approximation.operationKnob.value = operation;
      expect(await approximation.generateSV(), contains('Approximation'));
    }
    final reduction = VectorReduceConfigurator();
    for (final operation in InferenceVectorReduction.values) {
      reduction.operationKnob.value = operation;
      expect(await reduction.generateSV(), contains('VectorReduce'));
    }
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('tensor configurators retain nondefault schemas and storage choices',
      () async {
    final transpose = TensorTileTransposeConfigurator();
    transpose.tensorKnob
      ..rowsKnob.value = 1
      ..columnsKnob.value = 3
      ..unpackedKnob.value = true;
    transpose.tensorKnob.formatKnob
      ..widthKnob.value = 6
      ..fractionBitsKnob.value = 2;
    final module =
        transpose.createModule() as TensorTileTranspose<Logic, LogicValue>;
    expect(module.result.data.dimensions, [3, 1]);
    expect(module.result.data.numUnpackedDimensions, 2);
    expect(
        module.result.data.arrayElements.first,
        isA<FixedPoint>()
            .having((element) => element.fractionWidth, 'fraction width', 2));
    expect(module.result.format.elementWidth, 6);
    expect(module.result.format.signed, isTrue);
    final restored = TensorTileTransposeConfigurator()
      ..loadJson(transpose.toJson());
    expect(restored.toJson(), transpose.toJson());
    expect(await restored.generateSV(), contains('TensorTileTranspose'));
    await module.build();
    SimCompare.checkIverilogVector(module, const [], buildOnly: true);

    final scratchpad = TensorScratchpadConfigurator()
      ..depthKnob.value = 5
      ..bankCountKnob.value = 3
      ..mappingKnob.value = TensorScratchpadBankMapping.modulo
      ..unpackedKnob.value = true;
    scratchpad.elementKnob.fractionBitsKnob.value = 2;
    for (final sram in [false, true]) {
      scratchpad.sramKnob.value = sram;
      final storage = scratchpad.createModule();
      await storage.build();
      expect(storage.dumpSystemVerilog(), contains('TensorScratchpadCore'));
      SimCompare.checkIverilogVector(storage, const [], buildOnly: true);
    }
    final dma = TensorDmaConfigurator()..unpackedKnob.value = true;
    dma.elementKnob.fractionBitsKnob.value = 2;
    final movement = dma.createModule();
    await movement.build();
    expect(movement.dumpSystemVerilog(), contains('TensorDmaEngine'));
    SimCompare.checkIverilogVector(movement, const [], buildOnly: true);
    final pooling = PoolingWindowSequencerConfigurator()
      ..splitsKnob.value = true;
    expect(pooling.createModule().inputs, contains('splitCount'));
  });

  test('inference configurators reject unsupported configuration geometry', () {
    final tensor = InferenceTensorKnob();
    tensor.formatKnob.fractionBitsKnob.value = 8;
    expect(tensor.tile, throwsArgumentError);
    final mapping = GroupedQueryAttentionTileDistributorConfigurator()
      ..queryHeadsKnob.value = 3;
    expect(mapping.createModule, throwsArgumentError);
    final scratchpad = TensorScratchpadConfigurator()..bankCountKnob.value = 3;
    expect(scratchpad.createModule, throwsArgumentError);
    final bank = TensorMaskedSramBankConfigurator()..depthKnob.value = 3;
    expect(bank.createModule, throwsArgumentError);
  });

  test('static-or-runtime integer knobs preserve static values and inputs', () {
    final knob = StaticOrRuntimeIntKnob(staticValue: null)
      ..loadJson({'value': 7});
    expect(knob.resolve('threshold'), 7);

    knob.modeKnob.value = StaticOrRuntimeIntMode.runtime;
    knob.runtimeWidthKnob.value = 5;
    final runtimeControl =
        knob.resolve('threshold') as StaticOrRuntimeControl<int>;
    expect(runtimeControl.name, 'threshold');
    expect(runtimeControl.runtimeConfig!.width, 5);

    final restored = StaticOrRuntimeIntKnob()..loadJson(knob.toJson());
    expect(restored.modeKnob.value, StaticOrRuntimeIntMode.runtime);
    expect(restored.runtimeWidthKnob.value, 5);
  });

  test('conditional knobs update after their maps are first accessed', () {
    final floatingPointAdder = FloatingPointAdderConfigurator();
    expect(floatingPointAdder.knobs.containsKey('Generate Subtract Input'),
        isFalse);
    floatingPointAdder.dualPathAdderKnob.value = true;
    expect(floatingPointAdder.knobs.containsKey('Generate Subtract Input'),
        isTrue);

    final spi = SpiConfigurator();
    expect(spi.knobs.containsKey('Subordinate Bus Input'), isFalse);
    spi.roleKnob.value = SpiRole.sub;
    expect(spi.knobs.containsKey('Subordinate Bus Input'), isTrue);
    expect(spi.knobs.containsKey('Subordinate Reset'), isTrue);

    final findPattern = FindPatternConfigurator();
    expect(
        findPattern.knobs.containsKey('Nth Occurrence Input Width'), isFalse);
    findPattern.includeOccurrenceKnob.value = true;
    expect(findPattern.knobs.containsKey('Nth Occurrence Input Width'), isTrue);

    final shiftRegister = ShiftRegisterConfigurator();
    expect(shiftRegister.knobs.containsKey('Asynchronous Reset'), isFalse);
    shiftRegister.includeResetKnob.value = true;
    expect(shiftRegister.knobs.containsKey('Asynchronous Reset'), isTrue);
    expect(shiftRegister.knobs.containsKey('Reset Value'), isTrue);

    final signMagnitudeAdder = SignMagnitudeAdderConfigurator();
    expect(signMagnitudeAdder.knobs.containsKey('Largest Magnitude First'),
        isTrue);
    signMagnitudeAdder.implementationKnob.value =
        SignMagnitudeAdderImplementation.dual;
    expect(signMagnitudeAdder.knobs.containsKey('Largest Magnitude First'),
        isFalse);
    expect(signMagnitudeAdder.knobs.containsKey('Generate End-Around Carry'),
        isFalse);

    final dotProduct = DotProductConfigurator();
    expect(dotProduct.knobs.containsKey('Reduction Tree Radix'), isTrue);
    dotProduct.implementationKnob.value =
        DotProductImplementation.compressionTree;
    expect(dotProduct.knobs.containsKey('Reduction Tree Radix'), isFalse);
    expect(dotProduct.knobs.containsKey('Lane Multiplier'), isFalse);

    final generalDotProduct = DotProductConfigurator()
      ..multiplierSelectKnob.compressionTreeMultiplierKnob.value = true;
    expect(
      generalDotProduct.multiplierSelectKnob.subKnobs.containsKey('Pipelined'),
      isFalse,
    );
  });

  test('SPI configurator builds typed endpoints for both roles', () {
    final spi = SpiConfigurator();
    expect(spi.createModule(), isA<general.SpiMain<Logic, Logic>>());
    spi.roleKnob.value = SpiRole.sub;
    expect(spi.createModule(), isA<general.SpiSub<Logic, Logic>>());
    spi.subBusInKnob.value = false;
    expect((spi.createModule() as general.SpiSub<Logic, Logic>).busIn, isNull);
  });

  test('loads conditional floating-point adder knobs from JSON', () {
    final configured = FloatingPointAdderConfigurator()
      ..dualPathAdderKnob.value = true
      ..dualPathSubtractInputKnob.value = true;

    final loaded = FloatingPointAdderConfigurator()
      ..loadJson(configured.toJson());

    expect(loaded.dualPathAdderKnob.value, isTrue);
    expect(loaded.dualPathSubtractInputKnob.value, isTrue);
    expect(loaded.knobs.containsKey('Generate Subtract Input'), isTrue);
  });

  test('all configurator knobs round-trip through JSON', () {
    final restoredConfigs = componentRegistry;
    for (final configured in componentRegistry) {
      final loaded = restoredConfigs.singleWhere(
        (candidate) => candidate.runtimeType == configured.runtimeType,
      )..loadJson(configured.toJson());

      expect(
        loaded.toJson(),
        configured.toJson(),
        reason: '${configured.name} configuration did not round-trip.',
      );
    }
  });

  test('reusable conditional knobs retain non-default JSON values', () {
    final multiplier = MultiplierSelectKnob(
      allowSigned: true,
      allowPipelining: true,
    )
      ..compressionTreeMultiplierKnob.value = true
      ..radixKnob.value = 8
      ..use42CompressorsKnob.value = true
      ..multiplicandWidthKnob.value = 7
      ..multiplierWidthKnob.value = 9
      ..signMultiplicandValueKnob.value = 'selected'
      ..signMultiplierValueKnob.value = 'signed'
      ..pipelinedKnob.value = true
      ..adderSelectionKnob.parallelPrefixAdderKnob.value = true
      ..adderSelectionKnob.parallelPrefixTypeKnob.value = Ripple;
    final loadedMultiplier = MultiplierSelectKnob(
      allowSigned: true,
      allowPipelining: true,
    )..loadJson(multiplier.toJson());

    expect(loadedMultiplier.toJson(), multiplier.toJson());
    expect(loadedMultiplier.subKnobs.containsKey('Pipelined'), isTrue);
    expect(loadedMultiplier.pipelinedKnob.value, isTrue);
    expect(loadedMultiplier.use42CompressorsKnob.value, isTrue);
    final selected = loadedMultiplier.selectedMultiplier()(
      Logic(width: 7),
      Logic(width: 9),
    );
    expect(selected, isA<CompressionTreeMultiplier>());
    expect(selected.definitionName, endsWith('_C42'));
    expect(
      loadedMultiplier.adderSelectionKnob.parallelPrefixTypeKnob.value,
      Ripple,
    );

    final priorityEncoder = PriorityEncoderSelectKnob()
      ..implementationKnob.value = ParallelPrefixPriorityEncoder;
    final loadedPriorityEncoder = PriorityEncoderSelectKnob()
      ..loadJson(priorityEncoder.toJson());

    expect(loadedPriorityEncoder.toJson(), priorityEncoder.toJson());
  });

  group('rotate generator', () {
    test('should return Ripple Carry Adder for component name', () {
      final rotate = RotateConfigurator();
      expect(rotate.name, 'Rotate');
    });

    test('should return true if config knob has correct data type', () {
      final rotate = RotateConfigurator();
      expect(rotate.knobs.values.toList()[0],
          isA<ChoiceConfigKnob<RotateDirection>>());
      expect(rotate.knobs.values.toList()[1], isA<IntConfigKnob>());
      expect(rotate.knobs.values.toList()[2], isA<IntConfigKnob>());
    });

    test('type-valued choice knobs provide stable display labels', () {
      final oneHot = OneHotConfigurator();

      expect(oneHot.directionKnob.labelFor(BinaryToOneHot), 'BinaryToOneHot');
      expect(oneHot.directionKnob.labelFor(OneHotToBinary), 'OneHotToBinary');
    });

    test('type-valued choice knobs require stable labels', () {
      expect(
        () => ChoiceConfigKnob<Type>(
          [BinaryToOneHot, OneHotToBinary],
          value: OneHotToBinary,
        ),
        throwsA(isA<RohdHclException>()),
      );
    });

    test('choice knobs reject duplicate serialized labels', () {
      expect(
        () => ChoiceConfigKnob<Type>(
          [BinaryToOneHot, OneHotToBinary],
          value: OneHotToBinary,
          choiceLabels: const {
            BinaryToOneHot: 'converter',
            OneHotToBinary: 'converter',
          },
        ),
        throwsA(isA<RohdHclException>()),
      );
    });

    test('choice labels cannot collide with default serialized values', () {
      expect(
        () => ChoiceConfigKnob<Object>(
          const [1, 'one'],
          value: 1,
          choiceLabels: const {1: 'one'},
        ),
        throwsA(isA<RohdHclException>()),
      );
    });

    test('choice labels are stored as an unmodifiable copy', () {
      final labels = <int, String>{1: 'one', 2: 'two'};
      final knob = ChoiceConfigKnob<int>(
        const [1, 2],
        value: 1,
        choiceLabels: labels,
      );

      labels[1] = 'two';

      expect(knob.toJson(), {'value': 'one'});
      expect(
        () => knob.choiceLabels[1] = 'two',
        throwsUnsupportedError,
      );
    });

    test('type-valued choice knobs use stable JSON values', () {
      final oneHot = OneHotConfigurator()..directionKnob.value = BinaryToOneHot;

      expect(oneHot.directionKnob.toJson(), {'value': 'BinaryToOneHot'});

      final loaded = OneHotConfigurator()
        ..directionKnob.loadJson({'value': 'BinaryToOneHot'});
      expect(loaded.directionKnob.value, BinaryToOneHot);
    });

    test('should return RotateRight module when generate() with default value',
        () async {
      final rotate = RotateConfigurator();
      expect(await rotate.generateSV(), contains('RotateRight'));
    });

    test('should return RotateLeft when invoke generate() with default value',
        () async {
      final rotate = RotateConfigurator();
      const oriWidth = 10;
      const rotateAmountWidth = 5;

      rotate.directionKnob.value = RotateDirection.left;
      rotate.originalWidthKnob.value = oriWidth;
      rotate.rotateWidthKnob.value = rotateAmountWidth;

      final sv = await rotate.generateSV();
      expect(sv, contains('RotateLeft'));
      expect(sv, contains('input logic [9:0] original'));
      expect(sv, contains('input logic [4:0] rotate_amount'));
    });
  });

  group('ripple carry adder', () {
    test('should return Ripple Carry Adder for component name', () {
      final multiplier = RippleCarryAdderConfigurator();
      expect(multiplier.name, 'Ripple Carry Adder');
    });

    test('should return single Int knobs to be configured', () {
      final multiplier = RippleCarryAdderConfigurator();
      for (final element in multiplier.knobs.values.toList()) {
        expect(element, isA<IntConfigKnob>());
      }
    });

    test('should return rtl code when invoke generate() with default value',
        () async {
      final multiplier = RippleCarryAdderConfigurator();
      expect(await multiplier.generateSV(), contains('RippleCarryAdder'));
    });

    test('should return true when compare lower width with default width',
        () async {
      final multiplierDefault = RippleCarryAdderConfigurator();

      final multiplierCustom = RippleCarryAdderConfigurator();
      multiplierCustom.knobs.values.toList()[0].value = 4;

      final multiplierDefaultRTL = await multiplierDefault.generateSV();
      final multiplierCustomRTL = await multiplierCustom.generateSV();

      expect(multiplierDefaultRTL.length > multiplierCustomRTL.length,
          equals(true));
    });
  });

  group('pipelined_integer_multiplier', () {
    test('should return Carry Save Multiplier for component name', () {
      final multiplier = CarrySaveMultiplierConfigurator();
      expect(multiplier.name, 'Carry Save Multiplier');
    });

    test('should return both Int knobs to be configured', () {
      final multiplier = CarrySaveMultiplierConfigurator();
      expect(multiplier.knobs.values.whereType<IntConfigKnob>().length, 1);
    });

    test('should return rtl code when invoke generate() with default value',
        () async {
      final multiplier = CarrySaveMultiplierConfigurator();
      expect(await multiplier.generateSV(), contains('CarrySaveMultiplier'));
    });

    test('should return rtl code when invoke generate() with custom value',
        () async {
      final multiplierDefault = CarrySaveMultiplierConfigurator();
      final multiplierCustom = CarrySaveMultiplierConfigurator();
      multiplierCustom.knobs.values.toList()[0].value = 2;

      final multiplierDefaultRTL = await multiplierDefault.generateSV();
      final multiplierCustomRTL = await multiplierCustom.generateSV();

      expect(multiplierDefaultRTL.length > multiplierCustomRTL.length,
          equals(true));
    });
  });

  group('multiplier', () {
    test('should return Compression Tree Multiplier for component name', () {
      final multiplier = MultiplierConfigurator();
      expect(multiplier.name, 'Multiplier');
      multiplier.createModule();
    });

    test(
        'should return correct rtl code when invoking generate() with '
        'different multiplier selections', () async {
      final cfg = MultiplierConfigurator();
      final svDefault = await cfg.generateSV();
      expect(svDefault, contains('Multiplier'));
      cfg.multiplierSelectKnob.compressionTreeMultiplierKnob.value = true;

      var sv = await cfg.generateSV();
      expect(sv, contains('compressor'));
      cfg.multiplierSelectKnob.adderSelectionKnob.parallelPrefixAdderKnob
          .value = true;
      sv = await cfg.generateSV();
      expect(sv, contains('ParallelPrefix'));
      cfg.multiplierSelectKnob.adderSelectionKnob.parallelPrefixTypeKnob.value =
          KoggeStone;
      sv = await cfg.generateSV();
      expect(sv, contains('kogge_stone'));
    });
  });

  group('fifo configurator', () {
    test('should generate FIFO', () async {
      final cfg = FifoConfigurator()
        ..dataWidthKnob.value = 6
        ..depthKnob.value = 7
        ..generateBypassKnob.value = true
        ..generateErrorKnob.value = true
        ..generateOccupancyKnob.value = true;

      final sv = await cfg.generateSV();

      expect(sv, contains('bypass'));
      expect(sv, contains('occupancy'));
      expect(sv, contains('error'));
      expect(sv, contains('input logic [5:0] writeData'));
      expect(sv, contains('wrPointer'));
      expect(sv, contains("3'h6")); // pointers wrap at depth - 1
    });
  });

  group('fixed-point sqrt configurator', () {
    test('fixed-point sqrt', () async {
      final cfg = FixedPointSqrtConfigurator();

      final sv = await cfg.generateSV();

      expect(sv, contains('FixedPointSquareRoot'));
    });
  });

  group('floating-point sqrt configurator', () {
    test('floating-point sqrt', () async {
      final cfg = FloatingPointSqrtConfigurator();

      final sv = await cfg.generateSV();

      expect(sv, contains('FloatingPointSqrtSimple'));
    });
  });

  group('leading-digit-anticipate configurator', () {
    test('leading-digit-anticipate', () async {
      final cfg = LeadingDigitAnticipateConfigurator()
        ..anticipator.value = LeadingDigitAnticipate;

      final sv = await cfg.generateSV();

      expect(sv, contains('LeadingDigitAnticipate'));
    });

    test('leading-zero-anticipate', () async {
      final cfg = LeadingDigitAnticipateConfigurator()
        ..anticipator.value = LeadingZeroAnticipate;

      final sv = await cfg.generateSV();

      expect(sv, contains('LeadingZeroAnticipate'));
    });
  });

  group('one-hot configurator', () {
    test('one-hot to binary', () async {
      final cfg = OneHotConfigurator()
        ..directionKnob.value = OneHotToBinary
        ..generateErrorKnob.value = true;

      final sv = await cfg.generateSV();

      expect(sv, contains('OneHotToBinary'));
      expect(sv, contains('error'));
    });

    test('binary to one-hot', () async {
      final cfg = OneHotConfigurator()..directionKnob.value = BinaryToOneHot;

      final sv = await cfg.generateSV();

      expect(sv, contains('BinaryToOneHot'));
    });
  });

  group('rf configurator', () {
    test('should generate rf', () async {
      final cfg = RegisterFileConfigurator()..maskedWritesKnob.value = true;

      final sv = await cfg.generateSV();

      expect(sv, contains('wr_mask_0'));
    });

    test('supports zero read ports when write ports are present', () async {
      final cfg = RegisterFileConfigurator()..numReadPortsKnobs.value = 0;
      final loaded = RegisterFileConfigurator()..loadJson(cfg.toJson());

      expect(loaded.numReadPortsKnobs.value, 0);
      expect(loaded.numWritePortsKnobs.value, 1);
      final rf = loaded.createModule() as RegisterFile<Logic>;
      expect(rf.reads, isEmpty);
      expect(rf.writes, hasLength(1));
      expect(await loaded.generateSV(), contains('module RegisterFile'));
    });

    test('rejects negative read ports and configurations without ports', () {
      final cfg = RegisterFileConfigurator();
      expect(() => cfg.numReadPortsKnobs.value = -1, throwsArgumentError);
      expect(() => cfg.numReadPortsKnobs.setValueFromString('-1'),
          throwsArgumentError);
      expect(() => cfg.numReadPortsKnobs.loadJson({'value': -1}),
          throwsArgumentError);
      expect(() => cfg.numReadPortsKnobs.loadJson({'value': '-1'}),
          throwsArgumentError);

      cfg.numReadPortsKnobs.value = 0;
      cfg.numWritePortsKnobs.value = 0;
      expect(cfg.createModule, throwsA(isA<RohdHclException>()));
    });
  });

  group('sort generator.dart', () {
    test('should return Bitonic Sort for module name', () {
      final sortGenerator = BitonicSortConfigurator();
      expect(sortGenerator.name, 'Bitonic Sort');
    });

    test('should return 3 Knobs of correct type to be configured.', () {
      final sortGenerator = BitonicSortConfigurator();
      expect(sortGenerator.knobs.values.whereType<IntConfigKnob>().length, 2);
      expect(
          sortGenerator.knobs.values.whereType<ToggleConfigKnob>().length, 1);
    });

    test('should return sorted module component code in ascending.', () async {
      final bitonicSortGenerator = BitonicSortConfigurator();

      const lengthOfInput = 4;
      const logicWidth = 8;
      const sortDirection = true;

      bitonicSortGenerator.lengthOfListKnob.value = lengthOfInput;
      bitonicSortGenerator.logicWidthKnob.value = logicWidth;
      bitonicSortGenerator.isAscendingKnob.value = sortDirection;

      final sv = await bitonicSortGenerator.generateSV();

      expect(sv, contains('input logic [7:0]'));
      expect(sv, contains('BitonicSort_W2'));
      expect(sv, contains('if((toSort3 < toSort1)) begin'));
    });

    test('should return sorted module component code in descending.', () async {
      final bitonicSortGenerator = BitonicSortConfigurator();

      const lengthOfInput = 4;
      const logicWidth = 8;
      const sortDirection = false;

      bitonicSortGenerator.lengthOfListKnob.value = lengthOfInput;
      bitonicSortGenerator.logicWidthKnob.value = logicWidth;
      bitonicSortGenerator.isAscendingKnob.value = sortDirection;

      final sv = await bitonicSortGenerator.generateSV();

      expect(sv, contains('input logic [7:0]'));
      expect(sv, contains('BitonicSort_W2'));
      expect(sv, contains('if((toSort1 < toSort3)) begin'));
    });
  });

  test('hamming ecc configurator', () async {
    final cfg = EccConfigurator();
    cfg.typeKnob.value = HammingType.secded;
    cfg.dataWidthKnob.value = 11;
    final sv = await cfg.generateSV();
    expect(sv, contains('input logic [15:0] transmission'));
  });

  test('find configurator', () async {
    final cfg = FindConfigurator();
    cfg.includeNKnob.value = true;
    cfg.generateErrorKnob.value = true;
    final sv = await cfg.generateSV();
    expect(sv, contains('module Find'));
  });

  test('prefix tree adder configurator', () async {
    final cfg = ParallelPrefixAdderConfigurator();

    final sv = await cfg.generateSV();
    expect(sv, contains('concat'));
  });

  test('compound adder configurator', () async {
    final cfg = CompoundAdderConfigurator();
    final svDefault = await cfg.generateSV();
    expect(svDefault, contains('concat'));

    cfg.adderSelectionKnob.parallelPrefixAdderKnob.value = true;
    final sv = await cfg.generateSV();
    expect(sv, contains('concat'));
  });

  test('floating point simple adder configurator', () async {
    final cfg = FloatingPointAdderConfigurator();

    final svDefault = await cfg.generateSV();
    expect(svDefault, contains('concat'));

    cfg.adderSelectionKnob.parallelPrefixAdderKnob.value = true;

    var sv = await cfg.generateSV();
    expect(sv, contains('concat'));

    cfg.adderSelectionKnob.parallelPrefixTypeKnob.value = Sklansky;
    sv = await cfg.generateSV();
    expect(sv, contains('concat'));

    cfg.pipelinedKnob.value = true;
    sv = await cfg.generateSV();
    expect(sv, contains('concat'));
  });

  test('floating point multiplier configurator', () async {
    final cfg = FloatingPointMultiplierSimpleConfigurator();
    cfg.multiplierSelectKnob.adderSelectionKnob.parallelPrefixAdderKnob.value =
        true;

    final sv = await cfg.generateSV();
    expect(sv, contains('concat'));
  });

  test('sum configurator', () {
    final cfg = SumConfigurator();
    cfg.initialValueKnob.staticValueKnob.value = 6;
    cfg.widthKnob.value = 10;
    cfg.minValueKnob.staticValueKnob.value = 5;
    cfg.maxValueKnob.staticValueKnob.value = 25;
    cfg.saturatesKnob.value = true;

    final mod = cfg.createModule() as Sum;

    // Verify the protected signal generated from the public configuration knob.
    // ignore: invalid_use_of_protected_member
    expect(mod.initialValueLogic.value.toInt(), 6);
    expect(mod.width, 10);
    // Verify the protected signal generated from the public configuration knob.
    // ignore: invalid_use_of_protected_member
    expect(mod.minValueLogic.value.toInt(), 5);
    // Verify the protected signal generated from the public configuration knob.
    // ignore: invalid_use_of_protected_member
    expect(mod.maxValueLogic.value.toInt(), 25);
    expect(mod.saturates, true);
  });

  test('summation configurators forward new controls', () async {
    final sumConfigurator = SumConfigurator()
      ..widthKnob.value = 8
      ..initialValueKnob.modeKnob.value = StaticOrRuntimeIntMode.runtime
      ..initialValueKnob.runtimeWidthKnob.value = 8
      ..minValueKnob.modeKnob.value = StaticOrRuntimeIntMode.runtime
      ..minValueKnob.runtimeWidthKnob.value = 8
      ..maxValueKnob.modeKnob.value = StaticOrRuntimeIntMode.runtime
      ..maxValueKnob.runtimeWidthKnob.value = 8;
    final sum = sumConfigurator.createModule() as Sum;
    expect(
        sum.inputs.keys, containsAll(['initialValue', 'minValue', 'maxValue']));
    await sumConfigurator.generateSV();

    final counterConfigurator = CounterConfigurator()
      ..asyncResetKnob.value = true
      ..trackOverflowKnob.value = false
      ..trackUnderflowKnob.value = false
      ..resetValueKnob.modeKnob.value = StaticOrRuntimeIntMode.runtime
      ..resetValueKnob.runtimeWidthKnob.value = 8;
    final counter = counterConfigurator.createModule() as Counter;
    expect(counter.inputs, contains('resetValue'));
    expect(counter.asyncReset, isTrue);
    expect(counter.trackOverflow, isFalse);
    expect(counter.trackUnderflow, isFalse);
    expect(counter.overflowed, isNull);
    expect(counter.underflowed, isNull);
    expect(counter.outputs, isNot(contains('overflowed')));
    expect(counter.outputs, isNot(contains('underflowed')));
    await counterConfigurator.generateSV();

    final gatedCounterConfigurator = CounterConfigurator()
      ..clockGatingKnob.value = true
      ..asyncResetKnob.value = true
      ..trackOverflowKnob.value = false
      ..trackUnderflowKnob.value = false;
    final gatedCounter =
        gatedCounterConfigurator.createModule() as GatedCounter;
    expect(gatedCounter.asyncReset, isTrue);
    expect(gatedCounter.trackOverflow, isFalse);
    expect(gatedCounter.trackUnderflow, isFalse);
    expect(gatedCounter.overflowed, isNull);
    expect(gatedCounter.underflowed, isNull);
    expect(gatedCounter.outputs, isNot(contains('overflowed')));
    expect(gatedCounter.outputs, isNot(contains('underflowed')));
    await gatedCounterConfigurator.generateSV();
  });

  test('count and extrema configurators forward radix', () async {
    final countConfigurator = CountConfigurator()..radixKnob.value = 3;
    final count = countConfigurator.createModule() as Count;
    expect(count.treeDepth, isPositive);
    expect(await countConfigurator.generateSV(), contains('_R3'));

    final extremaConfigurator = ExtremaConfigurator()..radixKnob.value = 3;
    final extrema = extremaConfigurator.createModule() as Extrema;
    expect(extrema.treeDepth, isPositive);
    expect(await extremaConfigurator.generateSV(), contains('_R3'));
  });

  test('gated counter configurator', () async {
    final cfg = CounterConfigurator();
    cfg.clockGatingKnob.value = true;

    final mod = cfg.createModule() as GatedCounter;
    await mod.build();
  });

  test('serialization configurator', () async {
    final cfg = SerializationConfigurator();
    final svDefault = await cfg.generateSV();
    expect(svDefault, contains('Serializer'));

    cfg.directionKnob.value = Deserializer;
    final sv = await cfg.generateSV();
    expect(sv, contains('Deserializer'));
  });

  group('configuration coverage', () {
    test('documents every synthesizable public component in the registry', () {
      final names = componentRegistry.map((configurator) => configurator.name);

      expect(
        names,
        containsAll([
          'APB CSR Completer',
          'Asynchronous FIFO',
          'Binary to Gray Converter',
          'Gray to Binary Converter',
          'Ones Complement Adder',
          'Sign Magnitude Adder',
          'Carry-Select Ones Complement Compound Adder',
          'Parallel Associative Memory',
          'Clock Gate',
          'Count',
          'Find Pattern',
          'FP8 To Fixed Converter',
          'Floating-Point Converter',
          'Compression Tree Multiply-Accumulate',
          'Dot Product',
          'Multi-Cycle Divider',
          'Parallel Prefix Operation',
          'Parity',
          'Priority Encoder',
          'Reduction Tree',
          'Shift Register',
          'Signed Shifter',
          'SPI Gasket',
          'Toggle Gate',
        ]),
      );
    });

    test('floating-point configurators forward rounding and format knobs',
        () async {
      final fixedToFloat = FixedToFloatConfigurator()
        ..outputExplicitJBitKnob.value = true
        ..roundingModeKnob.value =
            FloatingPointRoundingMode.roundTowardsInfinity;
      final roundedFixedToFloat = fixedToFloat.createModule() as FixedToFloat;
      expect(roundedFixedToFloat.float.explicitJBit, isTrue);
      final truncatedFixedToFloat = FixedToFloatConfigurator()
        ..roundingModeKnob.value = FloatingPointRoundingMode.truncate;
      expect(
        await fixedToFloat.generateSV(),
        isNot(equals(await truncatedFixedToFloat.generateSV())),
      );

      final floatToFixed = FloatToFixedConfigurator()
        ..integerWidthKnob.value = 4
        ..fractionWidthKnob.value = 7
        ..checkOverflowKnob.value = true
        ..roundingModeKnob.value =
            FloatingPointRoundingMode.roundTowardsNegativeInfinity;
      final fixed = floatToFixed.createModule() as FloatToFixed;
      expect(fixed.integerWidth, 4);
      expect(fixed.fractionWidth, 7);
      expect(fixed.checkOverflow, isTrue);
      expect(fixed.overflow, isNotNull);
      await floatToFixed.generateSV();

      final multiplier = FloatingPointMultiplierSimpleConfigurator()
        ..outputWidthSelectKnob.differentWidthOutput.value = true
        ..outputWidthSelectKnob.exponentWidthKnob.value = 6
        ..outputWidthSelectKnob.mantissaWidthKnob.value = 9
        ..roundingModeKnob.value =
            FloatingPointRoundingMode.roundNearestTiesAway;
      final floatingMultiplier =
          multiplier.createModule() as FloatingPointMultiplier;
      expect(floatingMultiplier.exponentWidth, 6);
      expect(floatingMultiplier.mantissaWidth, 9);
      expect(floatingMultiplier.roundingMode,
          FloatingPointRoundingMode.roundNearestTiesAway);
      await multiplier.generateSV();

      final dualPathAdder = FloatingPointAdderConfigurator()
        ..dualPathAdderKnob.value = true
        ..dualPathSubtractInputKnob.value = true;
      expect(
        dualPathAdder.createModule().inputs.containsKey('subtract'),
        isTrue,
      );
      await dualPathAdder.generateSV();

      final apbCompleter = ApbCsrCompleterConfigurator()
        ..userRequestWidthKnob.value = 3
        ..userDataWidthKnob.value = 4
        ..userResponseWidthKnob.value = 2
        ..includeWakeupKnob.value = true
        ..selectCountKnob.value = 2;
      expect(apbCompleter.createModule(), isA<ApbCsrCompleter>());
      await apbCompleter.generateSV();
    });

    test('multiplier signedness selections generate runtime control inputs',
        () async {
      final configurator = MultiplierConfigurator()
        ..multiplierSelectKnob.signMultiplicandValueKnob.value = 'selected'
        ..multiplierSelectKnob.signMultiplierValueKnob.value = 'selected';
      final module = configurator.createModule();

      expect(module.inputs, contains('signedMultiplicand'));
      expect(module.inputs, contains('signedMultiplier'));
      await configurator.generateSV();
    });
  });

  group('configurator builds', () {
    for (final componentConfigurator in componentRegistry) {
      test(componentConfigurator.name, () async {
        final module = componentConfigurator.createModule();

        // MultiCycleDivider is independently verified in divider_test.dart.
        // Its PairInterface-based hierarchy cannot be nested under this
        // generic output-only wrapper because it cannot own prewired inputs.
        if (componentConfigurator is MultiCycleDividerConfigurator) {
          await module.build();
          module.dumpSystemVerilog();
          return;
        }

        // Build through the parent once, then synthesize both hierarchy roots.
        final wrapper = Wrapper(module);
        await wrapper.build();
        module.dumpSystemVerilog();
        wrapper.dumpSystemVerilog();
      });
    }
  });
}
