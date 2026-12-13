// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ecc_configurator_test.dart
// Tests for ECC configurator profiles, persistence, and hardware size.
//
// 2026 October 25
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/component_config/components/component_registry.dart';
import 'package:test/test.dart';

int _moduleCount(Module module) =>
    1 +
    module.subModules.fold<int>(0, (sum, child) => sum + _moduleCount(child));

Future<String> _roundTripAndGenerate(
  Configurator configured,
  Configurator restored,
  String expectedModule,
) async {
  restored.loadJson(configured.toJson());
  expect(restored.toJson(), configured.toJson());
  final module = restored.createModule();
  expect(module.runtimeType.toString().split('<').first, expectedModule);
  await module.build();
  final sv = module.dumpSystemVerilog();
  expect(sv, contains('module ${module.definitionName}'));
  return sv;
}

void main() {
  test('registers five named ECC families alongside the legacy ECC entry', () {
    const expected = {
      'ECC': 'protection',
      'Hamming ECC': 'protection',
      'Hsiao ECC': 'protection',
      'BCH': 'bch',
      'Reed-Solomon': 'reed-solomon',
      'LDPC': 'ldpc',
    };
    for (final entry in expected.entries) {
      final config =
          componentRegistry.singleWhere((config) => config.name == entry.key);
      expect(config.category, ComponentCategory.errorControl);
      expect(config.subcategory, entry.value);
    }
  });

  for (final direction in EccDirection.values) {
    for (final type in HammingType.values) {
      test('Hamming ${direction.name} ${type.name} generates and persists',
          () async {
        final config = HammingEccConfigurator()
          ..directionKnob.value = direction
          ..typeKnob.value = type
          ..dataWidthKnob.value = 11;
        final encoding = direction == EccDirection.encoder;
        final sv = await _roundTripAndGenerate(
          config,
          HammingEccConfigurator(),
          encoding ? 'HammingEccTransmitter' : 'HammingEccReceiver',
        );
        if (!encoding) {
          final receiver = config.createModule();
          expect(
              receiver.input('transmission').srcConnections.single.parentModule,
              isNull);
          expect(
            sv,
            contains('input logic [${type.hasExtraParityBit ? 15 : 14}:0]'
                ' transmission'),
          );
        }
      });
    }

    test('Hsiao ${direction.name} generates and persists', () async {
      final config = HsiaoEccConfigurator()
        ..directionKnob.value = direction
        ..dataWidthKnob.value = 11;
      final encoding = direction == EccDirection.encoder;
      final sv = await _roundTripAndGenerate(
        config,
        HsiaoEccConfigurator(),
        encoding ? 'HsiaoEccTransmitter' : 'HsiaoEccReceiver',
      );
      if (!encoding) {
        final receiver = config.createModule() as HsiaoEccReceiver;
        expect(receiver.originalData.width, 11);
        expect(
            receiver.input('transmission').srcConnections.single.parentModule,
            isNull);
        expect(sv, contains(' transmission'));
      }
    });
  }

  const bchModules = {
    BchArchitecture.encoder: 'ReadyValidBchEncoder',
    BchArchitecture.iterativeEncoder: 'ReadyValidBchIterativeEncoder',
    BchArchitecture.singleErrorDecoder: 'BchSingleErrorDecoder',
    BchArchitecture.twoErrorDecoder: 'BchTwoErrorDecoder',
    BchArchitecture.generalDecoder: 'BchGeneralDecoder',
    BchArchitecture.readyValidDecoder: 'ReadyValidBchSingleErrorDecoder',
    BchArchitecture.pipelinedDecoder:
        'ReadyValidBchSingleErrorPipelinedDecoder',
    BchArchitecture.twoErrorPipelinedDecoder:
        'ReadyValidBchTwoErrorPipelinedDecoder',
    BchArchitecture.generalPipelinedDecoder:
        'ReadyValidBchGeneralPipelinedDecoder',
  };
  for (final architecture in BchArchitecture.values) {
    test('BCH ${architecture.name} generates and persists', () async {
      final config = BchConfigurator()
        ..architectureKnob.value = architecture
        ..polynomialKnob.value = 0x13
        ..shorteningKnob.value = 1
        ..correctionCapacityKnob.value = 1
        ..pipelineDepthKnob.value = 4;
      await _roundTripAndGenerate(
        config,
        BchConfigurator(),
        bchModules[architecture]!,
      );
      final demo = BchConfigurator()..architectureKnob.value = architecture;
      expect(await demo.generateSV(), contains(bchModules[architecture]));
    });
  }

  const rsModules = {
    ReedSolomonArchitecture.encoder: 'ReedSolomonEncoder',
    ReedSolomonArchitecture.readyValidEncoder: 'ReadyValidReedSolomonEncoder',
    ReedSolomonArchitecture.decoder: 'ReedSolomonDecoder',
    ReedSolomonArchitecture.readyValidDecoder: 'ReadyValidReedSolomonDecoder',
    ReedSolomonArchitecture.erasureDecoder: 'ReedSolomonErasureDecoder',
    ReedSolomonArchitecture.erasureReadyValidDecoder:
        'ReadyValidReedSolomonErasureDecoder',
  };
  for (final architecture in ReedSolomonArchitecture.values) {
    test('Reed-Solomon ${architecture.name} generates and persists', () async {
      final config = ReedSolomonConfigurator()
        ..architectureKnob.value = architecture
        ..lengthKnob.value = 6
        ..messageSymbolsKnob.value = 2
        ..firstRootKnob.value = 1
        ..shorteningKnob.value = 1;
      await _roundTripAndGenerate(
        config,
        ReedSolomonConfigurator(),
        rsModules[architecture]!,
      );
      final demo = ReedSolomonConfigurator()
        ..architectureKnob.value = architecture;
      expect(await demo.generateSV(), contains(rsModules[architecture]));
    });
  }

  const ldpcModules = {
    LdpcArchitecture.encoder: 'LdpcEncoder',
    LdpcArchitecture.readyValidEncoder: 'ReadyValidLdpcEncoder',
    LdpcArchitecture.minSumDecoder: 'ReadyValidLdpcMinSumDecoder',
    LdpcArchitecture.qcEncoder: 'QcLdpcTriangularEncoder',
    LdpcArchitecture.qcLayeredDecoder: 'ReadyValidQcLdpcLayeredMinSumDecoder',
    LdpcArchitecture.qcMemoryLayeredDecoder:
        'ReadyValidQcLdpcMemoryLayeredMinSumDecoder',
  };
  for (final architecture in LdpcArchitecture.values) {
    test('LDPC ${architecture.name} generates and persists', () async {
      final config = LdpcConfigurator()
        ..architectureKnob.value = architecture
        ..lengthKnob.value = 6
        ..parityRowsKnob.value = '0xb, 0x15, 0x26'
        ..baseMatrixKnob.value = '[[0,0,0,-1],[0,1,-1,0]]'
        ..parityBlockColumnsKnob.value = '[2,3]'
        ..liftingSizeKnob.value = 2
        ..parallelismKnob.value = 2
        ..llrWidthKnob.value = 4
        ..maxIterationsKnob.value = 2
        ..normalizationNumeratorKnob.value = 3
        ..normalizationShiftKnob.value = 2
        ..offsetKnob.value = 1;
      await _roundTripAndGenerate(
        config,
        LdpcConfigurator(),
        ldpcModules[architecture]!,
      );
      final demo = LdpcConfigurator()..architectureKnob.value = architecture;
      expect(await demo.generateSV(), contains(ldpcModules[architecture]));
    });
  }

  test('demonstration defaults generate RTL within hierarchy size budgets',
      () async {
    for (final (config, maximumModules) in <(Configurator, int)>[
      (HammingEccConfigurator(), 64),
      (HsiaoEccConfigurator(), 64),
      (BchConfigurator(), 1200),
      (ReedSolomonConfigurator(), 1800),
      (LdpcConfigurator(), 16),
      (
        LdpcConfigurator()
          ..architectureKnob.value = LdpcArchitecture.minSumDecoder,
        550
      ),
      (
        LdpcConfigurator()
          ..architectureKnob.value = LdpcArchitecture.qcLayeredDecoder,
        500
      ),
      (
        LdpcConfigurator()
          ..architectureKnob.value = LdpcArchitecture.qcMemoryLayeredDecoder,
        1200
      ),
    ]) {
      final module = config.createModule();
      await module.build();
      expect(module.dumpSystemVerilog(), contains('module '));
      expect(_moduleCount(module), lessThanOrEqualTo(maximumModules),
          reason: '${module.definitionName} must remain a compact demo');
    }
  });

  test('BCH general pipeline still generates at two-error capacity', () async {
    final config = BchConfigurator()
      ..architectureKnob.value = BchArchitecture.generalPipelinedDecoder
      ..polynomialKnob.value = 0x13
      ..correctionCapacityKnob.value = 2;
    await _roundTripAndGenerate(
      config,
      BchConfigurator(),
      'ReadyValidBchGeneralPipelinedDecoder',
    );
  });

  test('code parameters determine independent decoder port widths', () {
    final bch = (BchConfigurator()
          ..polynomialKnob.value = 0xb
          ..designedDistanceKnob.value = 3
          ..correctionCapacityKnob.value = 1)
        .createModule() as BchGeneralDecoder;
    expect(bch.input('codeword').width, 7);
    expect(bch.message.width, 4);

    final rs = (ReedSolomonConfigurator()
          ..polynomialKnob.value = 0x13
          ..lengthKnob.value = 15
          ..messageSymbolsKnob.value = 11)
        .createModule() as ReedSolomonDecoder;
    expect(rs.input('received').width, 60);
    expect(rs.message.width, 44);

    final ldpc = (LdpcConfigurator()
          ..architectureKnob.value = LdpcArchitecture.minSumDecoder
          ..lengthKnob.value = 7
          ..parityRowsKnob.value = '0x55, 0x66, 0x78'
          ..llrWidthKnob.value = 6)
        .createModule() as ReadyValidLdpcMinSumDecoder;
    expect(ldpc.upstream.data.data.width, 42);
    expect(ldpc.downstream.data.data.width, 4);

    final qc = (LdpcConfigurator()
          ..architectureKnob.value = LdpcArchitecture.qcMemoryLayeredDecoder
          ..baseMatrixKnob.value = '[[0,0,0,-1],[0,1,-1,0]]'
          ..parityBlockColumnsKnob.value = '[2,3]'
          ..liftingSizeKnob.value = 2
          ..parallelismKnob.value = 2
          ..llrWidthKnob.value = 4)
        .createModule() as ReadyValidQcLdpcMemoryLayeredMinSumDecoder;
    expect(qc.upstream.data.data.width, 32);
    expect(qc.downstream.data.data.width, 4);
    expect(qc.schedule.parallelism, 2);
    expect(qc.decoderContract.stateStorage,
        LdpcDecoderStateStorageKind.synchronousMemory);
  });

  test('only architecture-relevant knobs are exposed', () {
    final bch = BchConfigurator();
    expect(bch.knobs, contains('Correction Capacity'));
    expect(bch.knobs, isNot(contains('Pipeline Depth')));
    bch.architectureKnob.value = BchArchitecture.pipelinedDecoder;
    expect(bch.knobs, contains('Pipeline Depth'));
    expect(bch.knobs, isNot(contains('Correction Capacity')));

    final rs = ReedSolomonConfigurator();
    expect(rs.knobs, isNot(contains('Erasure Count')));
    rs.architectureKnob.value = ReedSolomonArchitecture.erasureDecoder;
    expect(rs.knobs, contains('Erasure Count'));
    rs.architectureKnob.value = ReedSolomonArchitecture.encoder;
    expect(rs.knobs, isNot(contains('Correction Capacity')));

    final ldpc = LdpcConfigurator();
    expect(ldpc.knobs, contains('Parity-Check Rows'));
    expect(ldpc.knobs, isNot(contains('LLR Width')));
    ldpc.architectureKnob.value = LdpcArchitecture.qcLayeredDecoder;
    expect(ldpc.knobs, contains('QC Base Matrix (JSON)'));
    expect(ldpc.knobs, contains('Parallelism'));
    expect(ldpc.knobs, contains('LLR Width'));
    expect(ldpc.knobs, isNot(contains('Parity-Check Rows')));
  });

  test('BCH rejects insufficient distance and invalid pipeline depth', () {
    final config = BchConfigurator()
      ..designedDistanceKnob.value = 3
      ..correctionCapacityKnob.value = 2;
    expect(config.createModule, throwsArgumentError);
    config.architectureKnob.value = BchArchitecture.twoErrorDecoder;
    expect(config.createModule, throwsArgumentError);
    config
      ..designedDistanceKnob.value = 5
      ..architectureKnob.value = BchArchitecture.generalPipelinedDecoder
      ..pipelineDepthKnob.value = 2;
    expect(config.createModule, throwsArgumentError);
    config.firstRootKnob.value = 15;
    expect(config.createModule, throwsArgumentError);
  });

  test('Reed-Solomon validates code geometry and correction budgets', () {
    final config = ReedSolomonConfigurator()..correctionCapacityKnob.value = 3;
    expect(config.createModule, throwsArgumentError);
    config
      ..architectureKnob.value = ReedSolomonArchitecture.erasureDecoder
      ..correctionCapacityKnob.value = 2;
    expect(config.createModule, throwsArgumentError);
    config
      ..correctionCapacityKnob.value = 1
      ..lengthKnob.value = 8;
    expect(config.createModule, throwsArgumentError);
  });

  test('LDPC rejects malformed rows and invalid code matrices', () {
    for (final rows in ['0x55, nope', '', '0x55,', '0x55, 0x55', '0x1']) {
      final config = LdpcConfigurator()..parityRowsKnob.value = rows;
      expect(config.createModule,
          throwsA(anyOf(isA<ArgumentError>(), isA<RohdHclException>())),
          reason: rows);
    }
  });

  test('QC LDPC rejects invalid JSON shapes and schedule parameters', () {
    final config = LdpcConfigurator()
      ..architectureKnob.value = LdpcArchitecture.qcLayeredDecoder;
    config.baseMatrixKnob.value = 'not JSON';
    expect(config.createModule, throwsFormatException);
    for (final matrix in ['{}', '[0,1]', '[[0,"x"]]', '[[0],[0,1]]']) {
      config.baseMatrixKnob.value = matrix;
      expect(config.createModule,
          throwsA(anyOf(isA<ArgumentError>(), isA<RohdHclException>())),
          reason: matrix);
    }
    config
      ..baseMatrixKnob.value = '[[0,0,0,-1],[0,1,-1,0]]'
      ..parityBlockColumnsKnob.value = '["2",3]';
    expect(config.createModule, throwsArgumentError);
    config
      ..parityBlockColumnsKnob.value = '[2,3]'
      ..parallelismKnob.value = 3;
    expect(config.createModule, throwsArgumentError);
  });

  test('LDPC validates min-sum quantization and normalization', () {
    final config = LdpcConfigurator()
      ..architectureKnob.value = LdpcArchitecture.minSumDecoder
      ..normalizationNumeratorKnob.value = 2;
    expect(config.createModule, throwsArgumentError);
    config
      ..normalizationNumeratorKnob.value = 1
      ..offsetKnob.value = 16;
    expect(config.createModule, throwsArgumentError);
    expect(() => config.llrWidthKnob.value = 2, throwsArgumentError);
  });
}
