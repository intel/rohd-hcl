// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multiplier_encoder_test.dart
// Tests for Booth encoding
//
// 2024 May 21
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

const _randomIterations = 4;

class _PortModule extends Module {}

// Here are the variations needed testing:
// - Sign variants
//   - Multiplicand:  [unsigned, signed], [selectedUnsigned, selectedSigned]
//   - Multiplier:  [unsigned, signed], [selectedUnsigned, selectedSigned]
// - Radix Encodings:  [2,4,8,16]
// - Widths:
//   - Cross the shift intervals for each radix
//   - Rectangular: again, need to cross a shift interval
// - Sign Extension: [brute, stop, compact, compactRect]

typedef PartialProductFactory = PartialProductGeneratorBase Function();

void testPartialProductExhaustive(
  String description,
  PartialProductFactory create,
) {
  test('exhaustive: $description', () {
    final pp = create();
    final widthX = pp.selector.multiplicand.width;
    final widthY = pp.encoder.multiplier.width;
    final limitX = pow(2, widthX);
    final limitY = pow(2, widthY);
    final multiplicandSigns = pp.signedMultiplicand
        ? [true]
        : (pp.selectSignedMultiplicand != null)
            ? [false, true]
            : [false];
    final multiplierSigns = pp.signedMultiplier
        ? [true]
        : (pp.selectSignedMultiplier != null)
            ? [false, true]
            : [false];
    for (var i = 0; i < limitX; i++) {
      for (var j = 0; j < limitY; j++) {
        for (final multiplicandSign in multiplicandSigns) {
          final X =
              SignedBigInt.fromSignedInt(i, widthX, signed: multiplicandSign);
          if (pp.selectSignedMultiplicand != null) {
            pp.selectSignedMultiplicand!.put(multiplicandSign ? 1 : 0);
          }
          for (final multiplierSign in multiplierSigns) {
            final Y =
                SignedBigInt.fromSignedInt(j, widthY, signed: multiplierSign);
            if (pp.selectSignedMultiplier != null) {
              pp.selectSignedMultiplier!.put(multiplierSign ? 1 : 0);
            }
            checkPartialProduct(pp, X, Y);
          }
        }
      }
    }
  });
}

void testPartialProductRandom(
  String description,
  int iterations,
  PartialProductFactory create,
) {
  test('random: $description', () {
    final pp = create();
    final widthX = pp.selector.multiplicand.width;
    final widthY = pp.encoder.multiplier.width;
    final multiplicandSigns = pp.signedMultiplicand
        ? [true]
        : (pp.selectSignedMultiplicand != null)
            ? [false, true]
            : [false];
    final multiplierSigns = pp.signedMultiplier
        ? [true]
        : (pp.selectSignedMultiplier != null)
            ? [false, true]
            : [false];
    final rand = Random(47);
    for (var i = 0; i < iterations; i++) {
      for (final multiplicandSign in multiplicandSigns) {
        final X = rand
            .nextLogicValue(width: widthX)
            .toBigInt()
            .toCondSigned(widthX, signed: multiplicandSign);
        if (pp.selectSignedMultiplicand != null) {
          pp.selectSignedMultiplicand!.put(multiplicandSign ? 1 : 0);
        }
        for (final multiplierSign in multiplierSigns) {
          final Y = rand
              .nextLogicValue(width: widthY)
              .toBigInt()
              .toCondSigned(widthY, signed: multiplierSign);
          if (pp.selectSignedMultiplier != null) {
            pp.selectSignedMultiplier!.put(multiplierSign ? 1 : 0);
          }
          checkPartialProduct(pp, X, Y);
        }
      }
    }
  });
}

void testPartialProductSingle(
  String description,
  PartialProductFactory create,
  BigInt X,
  BigInt Y,
) {
  test('single: $description', () {
    final pp = create();
    if (pp.selectSignedMultiplicand != null) {
      pp.selectSignedMultiplicand!.put(X.isNegative ? 1 : 0);
    }
    if (pp.selectSignedMultiplier != null) {
      pp.selectSignedMultiplier!.put(Y.isNegative ? 1 : 0);
    }
    checkPartialProduct(pp, X, Y);
  });
}

void checkPartialProduct(PartialProductGeneratorBase pp, BigInt iX, BigInt iY) {
  final widthX = pp.selector.multiplicand.width;
  final widthY = pp.encoder.multiplier.width;

  final X = iX.toCondSigned(widthX, signed: pp.isSignedMultiplicand());
  final Y = iY.toCondSigned(widthY, signed: pp.isSignedMultiplier());

  final product = X * Y;

  pp.multiplicand.put(X);
  pp.multiplier.put(Y);
  final value = pp.evaluate();
  if (value != product) {
    fail('$X * $Y: expected $product, got $value\n$pp');
  }
}

void main() {
  test('radix encodings retain their names and shape as typed ports', () async {
    addTearDown(Simulator.reset);
    final encoded = RadixEncoder(4).encode(Logic(width: 3), 3);
    final clone = encoded.clone(name: 'renamed');
    expect(clone.name, 'renamed');
    expect(clone.row, encoded.row);
    expect(sameRohdPayloadShape(encoded, clone), isTrue);

    final dut = _PortModule();
    final input = dut.addTypedInput('encoded', encoded);
    final output = dut.addTypedOutput('result', input.clone)..gets(input);
    expect(output.row, 3);
    await dut.build();
    final vectors = [
      Vector({'encoded': 0}, {'result': 0}),
      Vector({'encoded': 5}, {'result': 5}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    checkIverilogVector(dut, vectors);
  });

  test('evaluating partial products reads live rows without adding logic', () {
    final pp = PartialProductGenerator(
        Logic(width: 4), Logic(width: 4), RadixEncoder(4));
    StopBitsSignExtension(pp).signExtend();

    List<int> loads() => [
          for (final row in pp.partialProducts)
            for (final bit in row) bit.dstConnections.length,
        ];
    final before = loads();
    pp.multiplicand.put(5);
    pp.multiplier.put(3);
    expect(pp.evaluate(), BigInt.from(15));
    pp.multiplier.put(9);
    expect(pp.evaluate(), BigInt.from(45));
    expect(loads(), before);
  });

  group('unified signedness controls', () {
    for (final radix in [2, 4]) {
      for (final extension
          in SignExtension.values.where((e) => e != SignExtension.none)) {
        testPartialProductExhaustive('unified_R${radix}_${extension.name}', () {
          final pp = PartialProductGenerator(
            Logic(width: radix.log2Ceil + 1),
            Logic(width: radix.log2Ceil + 1),
            RadixEncoder(radix),
            signedMultiplicand: StaticOrRuntimeParameter.fromLogic(Logic(),
                fallbackName: 'signedMultiplicand'),
            signedMultiplier: StaticOrRuntimeParameter(
                name: 'signedMultiplier', runtimeConfig: Logic()),
          );
          currySignExtensionFunction(extension)(pp).signExtend();
          return pp;
        });
      }
    }

    test('rejects invalid and conflicting controls', () {
      expect(() => StaticOrRuntimeParameter.ofDynamic(1),
          throwsA(isA<RohdHclException>()));
      expect(
          () => MultiplierEncoder(Logic(width: 3), RadixEncoder(4),
              signedMultiplier: StaticOrRuntimeParameter.fromLogic(
                  Logic(width: 2),
                  fallbackName: 'signedMultiplier')),
          throwsA(isA<RohdHclException>()));
      expect(
          () => PartialProductGenerator(
              Logic(width: 3), Logic(width: 3), RadixEncoder(4),
              signedMultiplicand: StaticOrRuntimeParameter.fromLogic(Logic(),
                  fallbackName: 'signedMultiplicand'),
              selectSignedMultiplicand: Logic()),
          throwsA(isA<RohdHclException>()));
    });

    test('partial product definition names distinguish runtime and radix', () {
      final a = Logic(width: 3);
      final b = Logic(width: 3);
      final fixed = PartialProduct(a, b, RadixEncoder(4));
      final runtime = PartialProduct(a, b, RadixEncoder(4),
          signedMultiplicand: StaticOrRuntimeParameter.fromLogic(Logic(),
              fallbackName: 'signedMultiplicand'));
      final otherRadix = PartialProduct(a, b, RadixEncoder(2));
      expect(runtime.definitionName, isNot(fixed.definitionName));
      expect(otherRadix.definitionName, isNot(fixed.definitionName));
    });

    test('partial product forwards rebound controls to a custom generator',
        () async {
      final signedA = Logic();
      final signedB = Logic();
      final pp = PartialProduct(
        Logic(width: 3),
        Logic(width: 3),
        RadixEncoder(4),
        signedMultiplicand: StaticOrRuntimeParameter.fromLogic(signedA,
            fallbackName: 'signedMultiplicand'),
        signedMultiplier: StaticOrRuntimeParameter.fromLogic(signedB,
            fallbackName: 'signedMultiplier'),
        genPPG: (a, b, radix, {signedMultiplicand, signedMultiplier}) {
          expect(signedMultiplicand, isA<StaticOrRuntimeParameter>());
          expect(signedMultiplier, isA<StaticOrRuntimeParameter>());
          return PartialProductGenerator(a, b, radix,
              signedMultiplicand: signedMultiplicand,
              signedMultiplier: signedMultiplier);
        },
      );
      await (pp..generateOutputs()).build();
      expect(pp.inputSource('signedMultiplicand'), same(signedA));
      expect(pp.inputSource('signedMultiplier'), same(signedB));
    });
  });

  group('PartialProduct: fixed sign variants', () {
    for (final signedMultiplicand in [false, true]) {
      for (final signedMultiplier in [false, true]) {
        for (final radix in [2, 4]) {
          final width = radix.log2Ceil + (signedMultiplier ? 1 : 0);
          for (final signExtension
              in SignExtension.values.where((e) => e != SignExtension.none)) {
            testPartialProductExhaustive(
              'fixed_R${radix}_W$width'
              '_SD${signedMultiplicand ? 1 : 0}'
              '_SM${signedMultiplier ? 1 : 0}_${signExtension.name}',
              () {
                final pp = PartialProductGenerator(
                  Logic(name: 'X', width: width),
                  Logic(name: 'Y', width: width),
                  RadixEncoder(radix),
                  signedMultiplicand: StaticOrRuntimeParameter.staticValue(
                      value: signedMultiplicand),
                  signedMultiplier: StaticOrRuntimeParameter.staticValue(
                      value: signedMultiplier),
                );
                currySignExtensionFunction(signExtension)(pp).signExtend();
                return pp;
              },
            );
          }
        }
      }
    }
  });
  group('PartialProduct: singleton fixed sign variants', () {
    const radix = 16;
    final encoder = RadixEncoder(radix);

    for (final signedMultiplicand in [false, true]) {
      for (final signedMultiplier in [false, true]) {
        final width = radix.log2Ceil + (signedMultiplier ? 1 : 0);
        testPartialProductSingle(
          'singleton_R${radix}_W$width'
          '_SD${signedMultiplicand ? 1 : 0}'
          '_SM${signedMultiplier ? 1 : 0}',
          () {
            final pp = PartialProductGenerator(
              Logic(name: 'X', width: width),
              Logic(name: 'Y', width: width),
              encoder,
              signedMultiplicand: StaticOrRuntimeParameter.staticValue(
                  value: signedMultiplicand),
              signedMultiplier:
                  StaticOrRuntimeParameter.staticValue(value: signedMultiplier),
            );
            StopBitsSignExtension(pp).signExtend();
            return pp;
          },
          BigInt.zero,
          BigInt.zero,
        );
      }
    }
  });

  group('PartialProduct: fixed/select sign variants', () {
    for (final radix in [2, 4]) {
      for (final selectMultiplicand in [false, true]) {
        for (final signMultiplicand
            in (!selectMultiplicand ? [false, true] : [false])) {
          for (final selectMultiplier in [false, true]) {
            for (final signMultiplier
                in (!selectMultiplier ? [false, true] : [false])) {
              for (final signExtension in SignExtension.values
                  .where((e) => e != SignExtension.none)) {
                final width = radix.log2Ceil + (signMultiplier ? 1 : 0);
                testPartialProductExhaustive(
                  'select_R${radix}_W$width'
                  '_SD${signMultiplicand ? 1 : 0}'
                  '_SM${signMultiplier ? 1 : 0}'
                  '_SelD${selectMultiplicand ? 1 : 0}'
                  '_SelM${selectMultiplier ? 1 : 0}_${signExtension.name}',
                  () {
                    final selectSignMultiplicand = Logic();
                    final selectSignMultiplier = Logic();
                    final pp = PartialProductGenerator(
                      Logic(name: 'X', width: width),
                      Logic(name: 'Y', width: width),
                      RadixEncoder(radix),
                      signedMultiplicand: StaticOrRuntimeParameter.staticValue(
                          value: signMultiplicand),
                      signedMultiplier: StaticOrRuntimeParameter.staticValue(
                          value: signMultiplier),
                      selectSignedMultiplicand:
                          selectMultiplicand ? selectSignMultiplicand : null,
                      selectSignedMultiplier:
                          selectMultiplier ? selectSignMultiplier : null,
                    );
                    currySignExtensionFunction(signExtension)(pp).signExtend();
                    return pp;
                  },
                );
              }
            }
          }
        }
      }
    }
  });

  group('PartialProduct: singleton fixed/select sign variants', () {
    const radix = 4;
    const width = 4;

    for (final selectMultiplicand in [false, true]) {
      for (final selectMultiplier in [false, true]) {
        testPartialProductSingle(
          'singleton_select_R${radix}_W$width'
          '_SelD${selectMultiplicand ? 1 : 0}'
          '_SelM${selectMultiplier ? 1 : 0}',
          () {
            final selectSignMultiplicand = Logic();
            final selectSignMultiplier = Logic();
            final pp = PartialProductGenerator(
              Logic(name: 'X', width: width),
              Logic(name: 'Y', width: width),
              RadixEncoder(radix),
              signedMultiplicand: StaticOrRuntimeParameter.staticValue(
                  value: !selectMultiplicand),
              signedMultiplier: StaticOrRuntimeParameter.staticValue(
                  value: !selectMultiplier),
              selectSignedMultiplicand:
                  selectMultiplicand ? selectSignMultiplicand : null,
              selectSignedMultiplier:
                  selectMultiplier ? selectSignMultiplier : null,
            );
            CompactRectSignExtension(pp).signExtend();
            return pp;
          },
          BigInt.from(6),
          BigInt.from(-6),
        );
      }
    }
  });

  group('PartialProduct: width/radix/extension sweep', () {
    for (var radix = 2; radix < 16; radix *= 2) {
      final shift = radix.log2Ceil;
      for (var width = shift; width < min(5, 2 * shift); width++) {
        for (final signExtension
            in SignExtension.values.where((e) => e != SignExtension.none)) {
          testPartialProductExhaustive(
            'width_R${radix}_W${width}_${signExtension.name}',
            () {
              final pp = PartialProductGenerator(
                Logic(name: 'X', width: width),
                Logic(name: 'Y', width: width),
                RadixEncoder(radix),
              );
              currySignExtensionFunction(signExtension)(pp).signExtend();
              return pp;
            },
          );
        }
      }
    }
  });
  group('PartialProduct: rectangle/radix/extension sweep', () {
    for (var radix = 2; radix < 8; radix *= 2) {
      final shift = radix.log2Ceil;
      for (final signedMultiplicand in [false, true]) {
        final widthX = shift + 2;
        for (final signedMultiplier in [false, true]) {
          for (var widthY = shift + (signedMultiplier ? 1 : 0);
              widthY < shift + 3 + (signedMultiplier ? 1 : 0);
              widthY++) {
            for (final signExtension in [
              SignExtension.stopBits,
              SignExtension.compactRect
            ]) {
              testPartialProductExhaustive(
                'rectangle_R${radix}_W${widthX}x$widthY'
                '_SD${signedMultiplicand ? 1 : 0}'
                '_SM${signedMultiplier ? 1 : 0}_${signExtension.name}',
                () {
                  final pp = PartialProductGenerator(
                    Logic(name: 'X', width: widthX),
                    Logic(name: 'Y', width: widthY),
                    RadixEncoder(radix),
                    signedMultiplicand: StaticOrRuntimeParameter.staticValue(
                        value: signedMultiplicand),
                    signedMultiplier: StaticOrRuntimeParameter.staticValue(
                        value: signedMultiplier),
                  );
                  currySignExtensionFunction(signExtension)(pp).signExtend();
                  return pp;
                },
              );
            }
          }
        }
      }
    }
  });

  group('PartialProduct: minimum width', () {
    for (var radix = 2; radix < 32; radix *= 2) {
      final shift = radix.log2Ceil;
      for (var width = shift; width < min(5, 2 * shift); width++) {
        for (final signExtension
            in SignExtension.values.where((e) => e != SignExtension.none)) {
          testPartialProductExhaustive(
            'minimum_R${radix}_W${width}_${signExtension.name}',
            () {
              final pp = PartialProductGenerator(
                Logic(name: 'X', width: width),
                Logic(name: 'Y', width: width),
                RadixEncoder(radix),
              );
              currySignExtensionFunction(signExtension)(pp).signExtend();
              return pp;
            },
          );
        }
      }
    }
  });

  group('PartialProduct: minimum rectangle', () {
    for (var radix = 2; radix < 32; radix *= 2) {
      final shift = radix.log2Ceil;
      // At high radices, the unsigned and signed extremes cover the
      // rectangular boundary without repeating the mixed-sign cases already
      // exhaustively covered at lower radices.
      final signCombinations = radix < 8
          ? [
              (multiplicand: false, multiplier: false),
              (multiplicand: false, multiplier: true),
              (multiplicand: true, multiplier: false),
              (multiplicand: true, multiplier: true),
            ]
          : [
              (multiplicand: false, multiplier: false),
              (multiplicand: true, multiplier: true),
            ];
      for (final signs in signCombinations) {
        final signedMultiplicand = signs.multiplicand;
        final widthX = shift;
        final signedMultiplier = signs.multiplier;
        final widthY = shift + (signedMultiplier ? 1 : 0);
        for (final signExtension in [
          SignExtension.brute,
          SignExtension.stopBits,
          SignExtension.compactRect
        ]) {
          testPartialProductExhaustive(
            'minimum_rectangle_R${radix}_W${widthX}x$widthY'
            '_SD${signedMultiplicand ? 1 : 0}'
            '_SM${signedMultiplier ? 1 : 0}_${signExtension.name}',
            () {
              final pp = PartialProductGenerator(
                Logic(name: 'X', width: widthX),
                Logic(name: 'Y', width: widthY),
                RadixEncoder(radix),
                signedMultiplicand: StaticOrRuntimeParameter.staticValue(
                    value: signedMultiplicand),
                signedMultiplier: StaticOrRuntimeParameter.staticValue(
                    value: signedMultiplier),
              );
              currySignExtensionFunction(signExtension)(pp).signExtend();
              return pp;
            },
          );
        }
      }
    }
  });

  group('Rectangle Q collision tests New,', () {
    // These collide with the normal q extension bits
    // These are unsigned tests

    final alignTest = [
      [(2, 5, 0), (4, 7, 1), (8, 7, 2), (16, 9, 3)],
      [(2, 5, 1), (4, 6, 2), (8, 9, 3), (16, 8, 4)],
      [(2, 5, 2), (4, 7, 3), (8, 8, 4), (16, 11, 5)],
      [(4, 6, 4), (8, 7, 5), (16, 10, 6)],
      [(8, 9, 6), (16, 9, 7)],
      [(16, 8, 8)],
    ];
    for (final alignList in alignTest) {
      for (final align in alignList) {
        final radix = align.$1;
        final width = align.$2;

        final skew = align.$3;

        testPartialProductRandom(
          'q_collision_R${radix}_W${width}x${width + skew}',
          _randomIterations,
          () {
            final pp = PartialProductGenerator(
              Logic(name: 'X', width: width),
              Logic(name: 'Y', width: width + skew),
              RadixEncoder(radix),
            );
            CompactRectSignExtension(pp).signExtend();
            return pp;
          },
        );
      }
    }
  });

  test('PartialProduct: flat test', () {
    const radix = 4;
    final radixEncoder = RadixEncoder(radix);
    const widthX = 4;
    const widthY = 3;
    final limitX = pow(2, widthX);
    final limitY = pow(2, widthY);
    for (final signed in [false, true]) {
      final multiplicand = Logic(width: widthX);
      final multiplier = Logic(width: widthY);
      final ppg = PartialProductGenerator(
          multiplicand, multiplier, radixEncoder,
          signedMultiplicand:
              StaticOrRuntimeParameter.staticValue(value: signed),
          signedMultiplier:
              StaticOrRuntimeParameter.staticValue(value: signed));
      CompactSignExtension(ppg).signExtend();
      for (var i = BigInt.zero; i < BigInt.from(limitX); i += BigInt.one) {
        for (var j = BigInt.zero; j < BigInt.from(limitY); j += BigInt.one) {
          final X = signed ? i.toSigned(widthX) : i.toUnsigned(widthX);
          final Y = signed ? j.toSigned(widthY) : j.toUnsigned(widthY);
          multiplicand.put(X);
          multiplier.put(Y);
          final value = ppg.evaluate();
          expect(value, equals(X * Y),
              reason: '$X * $Y = $value should be ${X * Y}');
        }
      }
    }
  });

  test('PP Matrix: module test', () async {
    const radix = 4;
    final radixEncoder = RadixEncoder(radix);
    const widthX = 12;
    const widthY = 12;
    final multiplicand = Logic(width: widthX);
    final multiplier = Logic(width: widthY);

    final ppm = PartialProduct(multiplicand, multiplier, radixEncoder);

    final ppmWithOutputs = ppm
      ..generateOutputs(
        beforeGenerateOutputs: (array) =>
            CompactSignExtension(array).signExtend(),
      );
    final compress =
        ColumnCompressor(ppmWithOutputs.rows, ppmWithOutputs.rowShift);
    await ppmWithOutputs.build();
    await compress.build();

    File('ppg.sv').writeAsStringSync(ppmWithOutputs.dumpSystemVerilog());
    File('compress.sv').writeAsStringSync(compress.dumpSystemVerilog());
  });

  test('single MAC partial product test', () {
    final encoder = RadixEncoder(16);
    const widthX = 8;
    const widthY = 10;

    const i = 1478;
    const j = 9;
    const k = 0;

    final X = BigInt.from(i).toSigned(widthX);
    final Y = BigInt.from(j).toSigned(widthY);
    final Z = BigInt.from(k).toSigned(widthX + widthY);
    final product = X * Y + Z;

    final logicX = Logic(name: 'X', width: widthX);
    final logicY = Logic(name: 'Y', width: widthY);
    final logicZ = Logic(name: 'Z', width: widthX + widthY);
    logicX.put(X);
    logicY.put(Y);
    logicZ.put(Z);
    final pp = PartialProductGenerator(logicX, logicY, encoder,
        signedMultiplicand: StaticOrRuntimeParameter.staticValue(value: true),
        signedMultiplier: StaticOrRuntimeParameter.staticValue(value: true));
    CompactRectSignExtension(pp).signExtend();

    final lastLength =
        pp.partialProducts[pp.rows - 1].length + pp.rowShift[pp.rows - 1];

    final sign = logicZ[logicZ.width - 1];
    // for unsigned versus signed testing
    // final sign = signed ? logicZ[logicZ.width - 1] : Const(0);
    final l = List.generate(logicZ.width, (i) => logicZ[i]);
    while (l.length < lastLength) {
      l.add(sign);
    }
    l
      ..add(~sign)
      ..add(Const(1));

    pp.partialProducts.insert(0, l);
    pp.rowShift.insert(0, 0);

    if (pp.evaluate() != product) {
      stdout.write('Fail: $X * $Y: ${pp.evaluate()} vs expected $product\n');
    }
    expect(pp.evaluate(), equals(product));
  });

  test('single MAC partial product sign extension test', () {
    final encoder = RadixEncoder(16);
    const widthX = 8;
    const widthY = 10;

    const i = 1478;
    const j = 9;
    const k = 0;

    final X = BigInt.from(i).toSigned(widthX);
    final Y = BigInt.from(j).toSigned(widthY);
    final Z = BigInt.from(k).toSigned(widthX + widthY);
    final product = X * Y + Z;

    final logicX = Logic(name: 'X', width: widthX);
    final logicY = Logic(name: 'Y', width: widthY);
    final logicZ = Logic(name: 'Z', width: widthX + widthY);
    logicX.put(X);
    logicY.put(Y);
    logicZ.put(Z);
    final pp = PartialProductGenerator(logicX, logicY, encoder,
        signedMultiplicand: StaticOrRuntimeParameter.staticValue(value: true),
        signedMultiplier: StaticOrRuntimeParameter.staticValue(value: true));
    CompactRectSignExtension(pp).signExtend();

    final lastLength =
        pp.partialProducts[pp.rows - 1].length + pp.rowShift[pp.rows - 1];

    final sign = logicZ[logicZ.width - 1];
    // for unsigned versus signed testing
    // final sign = signed ? logicZ[logicZ.width - 1] : Const(0);
    final l = List.generate(logicZ.width, (i) => logicZ[i]);
    while (l.length < lastLength) {
      l.add(sign);
    }
    l
      ..add(~sign)
      ..add(Const(1));

    pp.partialProducts.insert(0, l);
    pp.rowShift.insert(0, 0);

    if (pp.evaluate() != product) {
      stdout.write('Fail: $X * $Y: ${pp.evaluate()} vs expected $product\n');
    }
    expect(pp.evaluate(), equals(product));
  });

  test('majority function', () {
    expect(LogicValue.ofBigInt(BigInt.from(7), 5).majority(), true);
    expect(LogicValue.ofBigInt(BigInt.from(7) << 1, 5).majority(), true);
    expect(LogicValue.ofBigInt(BigInt.from(11) << 1, 5).majority(), true);
    expect(LogicValue.ofBigInt(BigInt.from(9) << 1, 5).majority(), false);
    expect(LogicValue.ofBigInt(BigInt.from(7) << 3, 7).majority(), false);
  });
}
