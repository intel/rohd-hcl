// Copyright (C) 2024-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multiplier_test.dart
// Test Multiplier and MultiplerAccumulate:  CompressionTree implementations
//
// 2024 August 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// These white-box tests drive protected multiplier signals and inspect state.
// ignore_for_file: invalid_use_of_protected_member

import 'dart:async';
import 'dart:math';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

const _randomIterations = 4;

typedef _SignControl = ({int? runtimeValue, bool staticValue});

const _signControls = <_SignControl>[
  (runtimeValue: null, staticValue: false),
  (runtimeValue: null, staticValue: true),
  (runtimeValue: 0, staticValue: false),
  (runtimeValue: 1, staticValue: false),
];

StaticOrRuntimeParameter _signControl(String name, _SignControl configuration) {
  final runtimeValue = configuration.runtimeValue;
  return runtimeValue == null
      ? StaticOrRuntimeParameter(
          name: name,
          staticConfig: configuration.staticValue,
        )
      : StaticOrRuntimeParameter(
          name: name,
          runtimeConfig: Const(runtimeValue),
        );
}

Logic? _runtimeSignLogic(_SignControl configuration) =>
    configuration.runtimeValue == null
        ? null
        : Const(configuration.runtimeValue);

String _signControlName(_SignControl configuration) =>
    configuration.runtimeValue == null
        ? 'static${configuration.staticValue ? 1 : 0}'
        : 'runtime${configuration.runtimeValue}';

/// The following routines are useful only during testing.
extension TestMultiplierSignage on Multiplier {
  /// Return `true` if multiplicand [a] is truly signed (fixed or runtime).
  bool isSignedMultiplicand() => (selectSignedMultiplicand == null)
      ? signedMultiplicand
      : !selectSignedMultiplicand!.value.isZero;

  /// Return `true` if multiplier [b] is truly signed (fixed or runtime).
  bool isSignedMultiplier() => (selectSignedMultiplier == null)
      ? signedMultiplier
      : !selectSignedMultiplier!.value.isZero;

  /// Return `true` if accumulate result is truly signed (fixed or runtime).
  bool isSignedResult() => isSignedMultiplicand() | isSignedMultiplier();
}

/// The following routines are useful only during testing.
extension TestMultiplierAccumulateSignage on MultiplyAccumulate {
  /// Return `true` if multiplicand [a] is truly signed (fixed or runtime).
  bool isSignedMultiplicand() => (selectSignedMultiplicand == null)
      ? signedMultiplicand
      : !selectSignedMultiplicand!.value.isZero;

  /// Return `true` if multiplier [b] is truly signed (fixed or runtime).
  bool isSignedMultiplier() => (selectSignedMultiplier == null)
      ? signedMultiplier
      : !selectSignedMultiplier!.value.isZero;

  /// Return `true` if addend [c] is truly signed (fixed or runtime).
  bool isSignedAddend() => (selectSignedAddend == null)
      ? signedAddend
      : !selectSignedAddend!.value.isZero;

  /// Return `true` if accumulate result is truly signed (fixed or runtime).
  bool isSignedResult() =>
      isSignedAddend() | isSignedMultiplicand() | isSignedMultiplier();
}

/// Simple multiplier to demonstrate instantiation of
/// [CompressionTreeMultiplier].
class SimpleMultiplier extends Multiplier {
  /// The output of the simple multiplier
  @override
  Logic get product => output('product');

  /// Construct a simple multiplier with runtime sign operation
  SimpleMultiplier(
      Logic a,
      Logic b,
      StaticOrRuntimeParameter? signedMultiplicand,
      StaticOrRuntimeParameter? signedMultiplier)
      : super(a, b) {
    final mult = CompressionTreeMultiplier(a, b,
        adderGen: ParallelPrefixAdder.new,
        signedMultiplicand: signedMultiplicand,
        signedMultiplier: signedMultiplier);
    product <= mult.product;
  }
}

// Inner test of a multipy accumulate unit
void checkMultiplyAccumulate(
    MultiplyAccumulate mod, BigInt bA, BigInt bB, BigInt bC) {
  final golden = bA * bB + bC;
  mod.a.put(bA);
  mod.b.put(bB);
  mod.c.put(bC);

  final result = mod.accumulate.value
      .toBigInt()
      .toCondSigned(mod.accumulate.width, signed: mod.isSignedResult());
  expect(result, equals(golden));
}

void testMultiplyAccumulateSingle(
  int width,
  BigInt ibA,
  BigInt ibB,
  BigInt ibC,
  String configurationName,
  MultiplyAccumulate Function(Logic a, Logic b, Logic c) fn,
) {
  test('single_W${width}_$configurationName', () async {
    final a = Logic(name: 'a', width: width)..put(0);
    final b = Logic(name: 'b', width: width)..put(0);
    final c = Logic(name: 'c', width: width * 2)..put(0);
    final mod = fn(a, b, c);
    final multiplyOnly = mod is MultiplyOnly;
    await mod.build();
    final bA = ibA.toCondSigned(width, signed: mod.isSignedMultiplicand());
    final bB = ibB.toCondSigned(width, signed: mod.isSignedMultiplier());
    final bC = multiplyOnly
        ? BigInt.zero
        : ibC.toCondSigned(width * 2, signed: mod.isSignedAddend());

    checkMultiplyAccumulate(mod, bA, bB, bC);
  });
}

void testMultiplyAccumulateRandom(
  int width,
  int iterations,
  String configurationName,
  MultiplyAccumulate Function(Logic a, Logic b, Logic c) fn,
) {
  test('random_W${width}_I${iterations}_$configurationName', () {
    final a = Logic(name: 'a', width: width)..put(0);
    final b = Logic(name: 'b', width: width)..put(0);
    final c = Logic(name: 'c', width: width * 2)..put(0);
    final mod = fn(a, b, c);
    final multiplyOnly = mod is MultiplyOnly;

    final rand = Random(47);
    for (var i = 0; i < iterations; i++) {
      final bA = rand
          .nextLogicValue(width: width)
          .toBigInt()
          .toCondSigned(width, signed: mod.isSignedMultiplicand());
      final bB = rand
          .nextLogicValue(width: width)
          .toBigInt()
          .toCondSigned(width, signed: mod.isSignedMultiplier());

      final bC = multiplyOnly
          ? BigInt.zero
          : rand
              .nextLogicValue(width: width)
              .toBigInt()
              .toCondSigned(width, signed: mod.isSignedAddend());

      checkMultiplyAccumulate(mod, bA, bB, bC);
    }
  });
}

void testMultiplyAccumulateExhaustive(
  int width,
  String configurationName,
  MultiplyAccumulate Function(Logic a, Logic b, Logic c) fn,
) {
  test('Multiplier exhaustive_W${width}_$configurationName', () async {
    final a = Logic(name: 'a', width: width)..put(0);
    final b = Logic(name: 'b', width: width)..put(0);
    final c = Logic(name: 'c', width: 2 * width)..put(0);
    final mod = fn(a, b, c);
    await mod.build();
    final multiplyOnly = mod is MultiplyOnly;

    for (var aa = 0; aa < (1 << width); ++aa) {
      for (var bb = 0; bb < (1 << width); ++bb) {
        for (var cc = 0; cc < (multiplyOnly ? 1 : (1 << (2 * width))); ++cc) {
          final bA = SignedBigInt.fromSignedInt(aa, width,
              signed: mod.isSignedMultiplicand());
          final bB = SignedBigInt.fromSignedInt(bb, width,
              signed: mod.isSignedMultiplier());
          final bC = multiplyOnly
              ? BigInt.zero
              : SignedBigInt.fromSignedInt(bb, width * 2,
                  signed: mod.isSignedAddend());
          checkMultiplyAccumulate(mod, bA, bB, bC);
        }
      }
    }
  });
}

typedef MultiplyAccumulateCallback = MultiplyAccumulate Function(
    Logic a, Logic b, Logic c);

typedef MultiplierCallback = Multiplier Function(Logic a, Logic b,
    {StaticOrRuntimeParameter? signedMultiplicand,
    StaticOrRuntimeParameter? signedMultiplier});

MultiplierCallback curryCompressionTreeMultiplier(int radix,
    {SignExtensionFunction seGen = CompactRectSignExtension.new,
    Adder Function(Logic a, Logic b, {Logic? carryIn, String name}) adderGen =
        NativeAdder.new,
    StaticOrRuntimeParameter? signedMultiplicand,
    StaticOrRuntimeParameter? signedMultiplier}) {
  String adderName(Logic a, Logic b) => '${adderGen(a, b).name}_W${a.width}';
  String genName(Logic a, Logic b) =>
      seGen(PartialProductGenerator(a, b, RadixEncoder(radix))).name;
  final signage = '${Multiplier.signedMD(signedMultiplicand)}_'
      '${Multiplier.signedML(signedMultiplier)}';
  return (a, b, {signedMultiplicand, signedMultiplier}) =>
      CompressionTreeMultiplier(a, b,
          radix: radix,
          signedMultiplicand: signedMultiplicand,
          signedMultiplier: signedMultiplier,
          signExtensionGen: seGen,
          adderGen: adderGen,
          name: 'compression_tree_multiplier_'
              '${adderName(a, b)}_'
              '${signage}_R${radix}_E${genName(a, b)}');
}

MultiplyAccumulateCallback curryMultiplierAsMultiplyAccumulate(int radix,
        {SignExtensionFunction seGen = CompactRectSignExtension.new,
        Adder Function(Logic a, Logic b, {Logic? carryIn, String name})
            adderGen = NativeAdder.new,
        StaticOrRuntimeParameter? signedMultiplicand,
        StaticOrRuntimeParameter? signedMultiplier}) =>
    (a, b, c) => MultiplyOnly(
        a,
        b,
        c,
        signedMultiplicand: signedMultiplicand,
        signedMultiplier: signedMultiplier,
        curryCompressionTreeMultiplier(
          radix,
          adderGen: adderGen,
          seGen: seGen,
          signedMultiplicand: signedMultiplicand,
          signedMultiplier: signedMultiplier,
        ));

MultiplyAccumulateCallback curryMultiplyAccumulate(int radix,
    {Adder Function(Logic a, Logic b, {Logic? carryIn, String name}) adderGen =
        NativeAdder.new,
    SignExtensionFunction seGen = CompactRectSignExtension.new,
    StaticOrRuntimeParameter? signedMultiplicand,
    StaticOrRuntimeParameter? signedMultiplier,
    StaticOrRuntimeParameter? signedAddend}) {
  String genName(Logic a, Logic b) =>
      seGen(PartialProductGenerator(a, b, RadixEncoder(radix))).name;
  final signage = '${Multiplier.signedMD(signedMultiplicand)}_'
      '${Multiplier.signedML(signedMultiplier)}_'
      '${MultiplyAccumulate.signedAD(signedAddend)}';

  return (a, b, c) => CompressionTreeMultiplyAccumulate(a, b, c,
      radix: radix,
      adderGen: adderGen,
      seGen: seGen,
      signedMultiplicand: signedMultiplicand,
      signedMultiplier: signedMultiplier,
      signedAddend: signedAddend,
      name: 'compression_tree_mac_'
          '${signage}_R${radix}_E${genName(a, b)}');
}

/// Curries a [MultiplyOnly] wrapping a [NativeMultiplier] into a
/// [MultiplyAccumulateCallback], mirroring
/// [curryMultiplierAsMultiplyAccumulate]'s pattern for the compression-tree
/// multiplier. An earlier version of this test file had a comment claiming
/// this wasn't possible because the runtime select signals needed to be set
/// in the enclosing module; that turned out not to be a real limitation --
/// [selectSignedMultiplicand]/[selectSignedMultiplier] just need to be
/// created once by the caller (as this does implicitly by taking them as
/// parameters) and passed down, exactly as with any other [Logic] input.
MultiplyAccumulateCallback curryNativeMultiplierAsMultiplyAccumulate({
  Logic? selectSignedMultiplicand,
  bool signedMultiplicand = false,
  Logic? selectSignedMultiplier,
  bool signedMultiplier = false,
}) =>
    (a, b, c) => MultiplyOnly(
        a,
        b,
        c,
        signedMultiplicand: selectSignedMultiplicand != null
            ? StaticOrRuntimeParameter(
                name: 'selectSignedMultiplicand',
                runtimeConfig: selectSignedMultiplicand)
            : StaticOrRuntimeParameter(
                name: 'selectSignedMultiplicand',
                staticConfig: signedMultiplicand),
        signedMultiplier: selectSignedMultiplier != null
            ? StaticOrRuntimeParameter(
                name: 'selectSignedMultiplier',
                runtimeConfig: selectSignedMultiplier)
            : StaticOrRuntimeParameter(
                name: 'selectSignedMultiplier', staticConfig: signedMultiplier),
        (a, b, {signedMultiplicand, signedMultiplier}) => NativeMultiplier(a, b,
            signedMultiplicand: signedMultiplicand,
            signedMultiplier: signedMultiplier,
            name: 'NativeMultiplier_W${a.width}x${b.width}'
                '_${Multiplier.signedMD(signedMultiplicand)}_'
                '${Multiplier.signedML(signedMultiplier)}'));

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('Native multiplier sweep with signage test', () {
    const width = 4;
    final a = Logic(width: width);
    final b = Logic(width: width);

    for (final selectSignedMultiplicand in [null, Const(0), Const(1)]) {
      for (final signedMultiplicand
          in (selectSignedMultiplicand == null) ? [false, true] : [false]) {
        for (final selectSignedMultiplier in [null, Const(0), Const(1)]) {
          for (final signedMultiplier
              in (selectSignedMultiplier == null) ? [false, true] : [false]) {
            final signedMultiplicandConfig = StaticOrRuntimeParameter(
                name: 'signedMultiplicand',
                runtimeConfig: selectSignedMultiplicand,
                staticConfig: signedMultiplicand);
            final signedMultiplierConfig = StaticOrRuntimeParameter(
                name: 'signedMultiplier',
                runtimeConfig: selectSignedMultiplier,
                staticConfig: signedMultiplier);
            final mod = NativeMultiplier(a, b,
                signedMultiplicand: signedMultiplicandConfig,
                signedMultiplier: signedMultiplierConfig,
                name: 'NativeMultiplier_W${a.width}x${b.width}'
                    '_${Multiplier.signedMD(signedMultiplicandConfig)}_'
                    '${Multiplier.signedML(signedMultiplierConfig)}');

            for (var i = 0; i < pow(2, width); i++) {
              for (var j = 0; j < pow(2, width); j++) {
                final ai = signedMultiplicandConfig.value
                    ? BigInt.from(i).toSigned(width)
                    : BigInt.from(i).toUnsigned(width);
                final bi = signedMultiplierConfig.value
                    ? BigInt.from(j).toSigned(width)
                    : BigInt.from(j).toUnsigned(width);
                a.put(ai);
                b.put(bi);
                final expected = ai * bi;
                final product = mod.isSignedResult()
                    ? mod.product.value.toBigInt().toSigned(width * 2)
                    : mod.product.value.toBigInt();
                expect(product, equals(expected));
              }
            }
          }
        }
      }
    }
  });

  test('Native multiplier supports independent operand widths', () {
    final a = Logic(width: 4);
    final b = Logic(width: 3);

    for (final signedA in [false, true]) {
      for (final signedB in [false, true]) {
        final multiplier = NativeMultiplier(
          a,
          b,
          signedMultiplicand:
              StaticOrRuntimeParameter.staticValue(value: signedA),
          signedMultiplier:
              StaticOrRuntimeParameter.staticValue(value: signedB),
        );
        for (var aValue = 0; aValue < 16; aValue++) {
          for (var bValue = 0; bValue < 8; bValue++) {
            a.put(aValue);
            b.put(bValue);
            final expected =
                BigInt.from(aValue).toCondSigned(4, signed: signedA) *
                    BigInt.from(bValue).toCondSigned(3, signed: signedB);
            final actual = multiplier.product.value.toBigInt().toCondSigned(
                  multiplier.product.width,
                  signed: signedA || signedB,
                );
            expect(
              actual,
              expected,
              reason: 'a=$aValue b=$bValue signed=[$signedA,$signedB]',
            );
          }
        }
      }
    }
  });

  group('Native multiplier check', () {
    // The direct NativeMultiplier sweep above already covers every pair of
    // sign controls. Here, cover the MultiplyOnly wrapper once per control
    // mode rather than repeating that Cartesian product.
    for (final configuration in _signControls) {
      testMultiplyAccumulateExhaustive(
        4,
        'native_${_signControlName(configuration)}',
        curryNativeMultiplierAsMultiplyAccumulate(
          selectSignedMultiplicand: _runtimeSignLogic(configuration),
          signedMultiplicand: configuration.staticValue,
          selectSignedMultiplier: _runtimeSignLogic(configuration),
          signedMultiplier: configuration.staticValue,
        ),
      );
    }
  });

  group('Compression Tree Multiplier: curried random radix/ptree/width', () {
    for (final radix in [2, 4]) {
      for (final (index, ppTree)
          in [KoggeStone.new, BrentKung.new, Sklansky.new].indexed) {
        // Across both radices, each tree is exercised at both boundary widths.
        final width = (radix + index).isEven ? 3 : 4;
        Adder adderFn(Logic a, Logic b, {Logic? carryIn, String? name}) =>
            ParallelPrefixAdder(a, b, carryIn: carryIn, ppGen: ppTree);
        testMultiplyAccumulateRandom(
            width,
            _randomIterations,
            'tree_R${radix}_W${width}_$index',
            curryMultiplierAsMultiplyAccumulate(radix, adderGen: adderFn));
      }
    }
  });

  group('Compression Tree Multiplier: curried random radix/extension/width',
      () {
    for (final radix in [2, 4]) {
      for (final signExtension
          in SignExtension.values.where((e) => e != SignExtension.none)) {
        final seg = currySignExtensionFunction(signExtension);
        testMultiplyAccumulateRandom(
            radix == 2 ? 3 : 4,
            _randomIterations,
            'extension_R${radix}_${signExtension.name}',
            curryMultiplierAsMultiplyAccumulate(radix,
                adderGen: ParallelPrefixAdder.new, seGen: seg));
      }
    }
  });

  group('Compression Tree Multiplier: curried random sign/select', () {
    for (final selectSignedMultiplicand in [null, Const(0), Const(1)]) {
      for (final signedMultiplicand
          in (selectSignedMultiplicand == null) ? [false, true] : [false]) {
        for (final selectSignedMultiplier in [null, Const(0), Const(1)]) {
          for (final signedMultiplier
              in (selectSignedMultiplier == null) ? [false, true] : [false]) {
            for (final radix in [4]) {
              for (final width in [1 + radix.log2Ceil]) {
                final signedMultiplicandConfig = StaticOrRuntimeParameter(
                    name: 'signedMultiplicand',
                    runtimeConfig: selectSignedMultiplicand,
                    staticConfig: signedMultiplicand);
                final signedMultiplierConfig = StaticOrRuntimeParameter(
                    name: 'signedMultiplier',
                    runtimeConfig: selectSignedMultiplier,
                    staticConfig: signedMultiplier);
                final multiplicandControlName = selectSignedMultiplicand == null
                    ? 'static${signedMultiplicand ? 1 : 0}'
                    : 'runtime${selectSignedMultiplicand.value.toInt()}';
                final multiplierControlName = selectSignedMultiplier == null
                    ? 'static${signedMultiplier ? 1 : 0}'
                    : 'runtime${selectSignedMultiplier.value.toInt()}';
                testMultiplyAccumulateRandom(
                    width,
                    _randomIterations,
                    'sign_R${radix}_${multiplicandControlName}_'
                    '$multiplierControlName',
                    curryMultiplierAsMultiplyAccumulate(radix,
                        adderGen: ParallelPrefixAdder.new,
                        signedMultiplicand: signedMultiplicandConfig,
                        signedMultiplier: signedMultiplierConfig));
              }
            }
          }
        }
      }
    }
  });

  group('Compression Tree MAC: curried random sign/select', () {
    const modeTriples = [
      (multiplicand: 0, multiplier: 0, addend: 0),
      (multiplicand: 1, multiplier: 1, addend: 1),
      (multiplicand: 2, multiplier: 2, addend: 2),
      (multiplicand: 3, multiplier: 3, addend: 3),
      (multiplicand: 0, multiplier: 1, addend: 2),
      (multiplicand: 1, multiplier: 2, addend: 3),
      (multiplicand: 2, multiplier: 3, addend: 0),
      (multiplicand: 3, multiplier: 0, addend: 1),
    ];
    // Each control mode appears twice in every role, including mixed static
    // and runtime configurations, without the redundant 4^3 matrix.
    for (final modes in modeTriples) {
      final signedMultiplicandConfig = _signControl(
        'signedMultiplicand',
        _signControls[modes.multiplicand],
      );
      final signedMultiplierConfig = _signControl(
        'signedMultiplier',
        _signControls[modes.multiplier],
      );
      final signedAddendConfig = _signControl(
        'signedAddend',
        _signControls[modes.addend],
      );
      testMultiplyAccumulateRandom(
        1 + 4.log2Ceil,
        _randomIterations,
        'mac_${modes.multiplicand}_${modes.multiplier}_${modes.addend}',
        curryMultiplyAccumulate(
          4,
          adderGen: ParallelPrefixAdder.new,
          signedMultiplicand: signedMultiplicandConfig,
          signedMultiplier: signedMultiplierConfig,
          signedAddend: signedAddendConfig,
        ),
      );
    }
  });

  test('Compression Tree Multiplier: pipelined test', () async {
    final clk = SimpleClockGenerator(10).clk;
    final Logic? signedSelect;
    signedSelect = Logic()..put(1);
    const width = 5;
    final a = Logic(name: 'a', width: width);
    final b = Logic(name: 'b', width: width);
    final bA = BigInt.from(-10).toSigned(width);
    final bB = BigInt.from(-10).toSigned(width);
    final mod = CompressionTreeMultiplier(a, b,
        clk: clk,
        adderGen: ParallelPrefixAdder.new,
        signedMultiplicand: StaticOrRuntimeParameter(
            name: 'selectSignedMultiplicand', runtimeConfig: signedSelect),
        signedMultiplier: StaticOrRuntimeParameter(
            name: 'selectSignedMultiplier', runtimeConfig: signedSelect));
    unawaited(Simulator.run());
    a.put(bA);
    b.put(bB);

    await clk.nextNegedge;
    final golden = bA * bB;
    a.put(0);
    b.put(0);

    final result = mod.product.value.toBigInt().toSigned(mod.product.width);
    expect(result, equals(golden));
    await Simulator.endSimulation();
  });

  test('Compression Tree MAC: pipelined test', () async {
    final clk = SimpleClockGenerator(10).clk;
    final Logic? signedSelect;
    signedSelect = Logic()..put(1);
    const width = 5;
    final a = Logic(name: 'a', width: width);
    final b = Logic(name: 'b', width: width);
    final c = Logic(name: 'c', width: width * 2);
    final bA = BigInt.from(0).toSigned(width);
    final bB = BigInt.from(0).toSigned(width);
    final bC = BigInt.from(-512).toSigned(width * 2);
    a.put(0);
    b.put(0);
    c.put(0);

    final mod = CompressionTreeMultiplyAccumulate(a, b, c,
        clk: clk,
        adderGen: ParallelPrefixAdder.new,
        signedMultiplicand: StaticOrRuntimeParameter(
            name: 'selectSignedMultiplicand', runtimeConfig: signedSelect),
        signedMultiplier: StaticOrRuntimeParameter(
            name: 'selectSignedMultiplier', runtimeConfig: signedSelect),
        signedAddend: StaticOrRuntimeParameter(
            name: 'selectSignedAddend', runtimeConfig: signedSelect));
    unawaited(Simulator.run());
    a.put(bA);
    b.put(bB);
    c.put(bC);

    await clk.nextNegedge;
    final golden = bA * bB + bC;
    a.put(0);
    b.put(0);
    c.put(0);

    final result =
        mod.accumulate.value.toBigInt().toSigned(mod.accumulate.width);
    expect(result, equals(golden));
    await Simulator.endSimulation();
  });

  test('single multiplier', () {
    const width = 8;
    final a = Logic(name: 'a', width: width);
    final b = Logic(name: 'b', width: width);
    const av = 1;
    const bv = 1;
    for (final signed in [false]) {
      for (final useSignedLogic in [false]) {
        final bA = SignedBigInt.fromSignedInt(av, width, signed: signed);
        final bB = SignedBigInt.fromSignedInt(bv, width, signed: signed);

        final Logic? signedSelect;

        if (useSignedLogic) {
          signedSelect = Logic()..put(signed ? 1 : 0);
        } else {
          signedSelect = null;
        }

        // Set these so that printing inside module build will have Logic values
        a.put(bA);
        b.put(bB);

        final mod = CompressionTreeMultiplier(a, b,
            adderGen: ParallelPrefixAdder.new,
            signExtensionGen: StopBitsSignExtension.new,
            signedMultiplicand: StaticOrRuntimeParameter(
                name: 'signedMultiplicand',
                runtimeConfig: signedSelect,
                staticConfig: signed),
            signedMultiplier: StaticOrRuntimeParameter(
                name: 'signedMultiplicand',
                runtimeConfig: signedSelect,
                staticConfig: signed));
        final golden = bA * bB;
        final result = mod.isSignedResult()
            ? mod.product.value.toBigInt().toSigned(mod.product.width)
            : mod.product.value.toBigInt().toUnsigned(mod.product.width);
        expect(result, equals(golden));
      }
    }
  });

  test('trivial instantiated multiplier', () {
    // Using this to find trace errors when instantiating multipliers
    const dataWidth = 5;
    final av = BigInt.from(-16).toSigned(dataWidth);
    final bv = BigInt.from(-6).toSigned(dataWidth);

    final multA = Logic(name: 'multA', width: dataWidth);
    final multB = Logic(name: 'multB', width: dataWidth);

    final signedOperands = Logic(name: 'signedOperands')..put(1);
    multA.put(av);
    multB.put(bv);

    final mod = MultiplyOnly(
        multA,
        multB,
        Logic(),
        (a, b, {signedMultiplicand, signedMultiplier}) =>
            SimpleMultiplier(a, b, signedMultiplicand, signedMultiplier),
        signedMultiplicand: StaticOrRuntimeParameter(
            name: 'selectSignedMultiplicand', runtimeConfig: signedOperands),
        signedMultiplier: StaticOrRuntimeParameter(
            name: 'selectSignedMultiplier', runtimeConfig: signedOperands));

    checkMultiplyAccumulate(mod, av, bv, BigInt.zero);
  });

  test('single mac', () {
    const width = 8;
    final a = Logic(name: 'a', width: width);
    final b = Logic(name: 'b', width: width);
    final c = Logic(name: 'c', width: 2 * width);
    const av = 10;
    const bv = 6;
    const cv = 0;
    for (final signed in [false, true]) {
      final bA = SignedBigInt.fromSignedInt(av, width, signed: signed);
      final bB = SignedBigInt.fromSignedInt(bv, width, signed: signed);
      final bC = SignedBigInt.fromSignedInt(cv, width * 2, signed: signed);

      final signedOperands = Logic(name: 'signedOperands')..put(1);

      // Set these so that printing inside module build will have Logic values
      a.put(bA);
      b.put(bB);
      c.put(bC);

      final mod = CompressionTreeMultiplyAccumulate(a, b, c,
          signedMultiplicand: StaticOrRuntimeParameter(
              name: 'selectSignedMultiplicand', runtimeConfig: signedOperands),
          signedMultiplier: StaticOrRuntimeParameter(
              name: 'selectSignedMultiplier', runtimeConfig: signedOperands),
          signedAddend: StaticOrRuntimeParameter(
              name: 'selectSignedAddend', runtimeConfig: signedOperands));

      checkMultiplyAccumulate(mod, bA, bB, bC);
    }
  });

  test('single rectangular mac', () {
    const widthA = 8;
    const widthB = 8;
    const widthC = widthA + widthB;
    final a = Logic(name: 'a', width: widthA);
    final b = Logic(name: 'b', width: widthB);
    final c = Logic(name: 'c', width: widthC);

    const av = 10;
    const bv = 0;
    const cv = 0;
    for (final signed in [true, false]) {
      final bA = SignedBigInt.fromSignedInt(av, widthA, signed: signed);
      final bB = SignedBigInt.fromSignedInt(bv, widthB, signed: signed);
      final bC = SignedBigInt.fromSignedInt(cv, widthC, signed: signed);

      // Set these so that printing inside module build will have Logic values
      a.put(bA);
      b.put(bB);
      c.put(bC);

      final mod = CompressionTreeMultiplyAccumulate(a, b, c,
          signedMultiplicand: StaticOrRuntimeParameter(
              name: 'selectSignedMultiplicand', staticConfig: signed),
          signedMultiplier: StaticOrRuntimeParameter(
              name: 'selectSignedMultiplier', staticConfig: signed),
          signedAddend: StaticOrRuntimeParameter(
              name: 'selectSignedAddend', staticConfig: signed));
      checkMultiplyAccumulate(mod, bA, bB, bC);
    }
  });

  test('trivial compression tree multiply-accumulate test', () {
    const widthA = 6;
    const widthB = 6;
    const radix = 8;
    final a = Logic(name: 'a', width: widthA);
    final b = Logic(name: 'b', width: widthB);
    final c = Logic(name: 'c', width: widthA + widthB);

    a.put(15);
    b.put(3);
    c.put(5);

    final multiplier = CompressionTreeMultiplyAccumulate(a, b, c,
        radix: radix,
        signedMultiplier: StaticOrRuntimeParameter(
            name: 'selectSignedMultiplier', staticConfig: true));
    final accumulate = multiplier.accumulate;
    expect(accumulate.value.toBigInt(), equals(BigInt.from(15 * 3 + 5)));
  });

  test('trivial compression MAC signed', () {
    const widthA = 6;
    const widthB = 6;
    const widthC = widthA + widthB;
    final a = Logic(name: 'a', width: widthA);
    final b = Logic(name: 'b', width: widthB);
    final c = Logic(name: 'c', width: widthC);

    const av = 10;
    const bv = 6;
    const cv = 0;
    for (final signed in [false, true]) {
      final bA = SignedBigInt.fromSignedInt(av, widthA, signed: signed);
      final bB = SignedBigInt.fromSignedInt(bv, widthB, signed: signed);
      final bC = SignedBigInt.fromSignedInt(cv, widthC, signed: signed);

      final golden = bA * bB + bC;

      a.put(bA);
      b.put(bB);
      c.put(bC);

      final multiplier = CompressionTreeMultiplyAccumulate(a, b, c,
          signedMultiplicand: StaticOrRuntimeParameter(
              name: 'selectSignedMultiplicand', staticConfig: signed),
          signedMultiplier: StaticOrRuntimeParameter(
              name: 'selectSignedMultiplier', staticConfig: signed));

      final accumulate = multiplier.accumulate;
      expect(accumulate.value.toBigInt(), equals(golden));
    }
  });

  test('CompressionTreeMultiplyAccumulate: variable outputWidth exhaustive',
      () {
    const width = 3;
    final a = Logic(name: 'a', width: width);
    final b = Logic(name: 'b', width: width);
    final c = Logic(name: 'c', width: width * 2)..put(0);
    const naturalWidth = width + width + 1;

    for (final outputWidth in [
      1,
      3,
      naturalWidth,
      naturalWidth + 1,
      naturalWidth + 10
    ]) {
      final mod = CompressionTreeMultiplyAccumulate(a, b, c,
          outputWidth: outputWidth, name: 'mac_ow$outputWidth');
      expect(mod.accumulate.width, equals(outputWidth));
      final mask = (BigInt.one << outputWidth) - BigInt.one;
      for (var ai = 0; ai < (1 << width); ai++) {
        for (var bi = 0; bi < (1 << width); bi++) {
          a.put(ai);
          b.put(bi);
          final expected = BigInt.from(ai * bi) & mask;
          expect(mod.accumulate.value.toBigInt(), equals(expected),
              reason: 'ai=$ai bi=$bi outputWidth=$outputWidth');
        }
      }
    }
  });

  test('CompressionTreeMultiplyAccumulate: wide signed outputWidth exhaustive',
      () {
    const width = 3;
    const outputWidth = 20;
    final a = Logic(name: 'a', width: width);
    final b = Logic(name: 'b', width: width);
    final c = Logic(name: 'c', width: width * 2)..put(0);
    final mod = CompressionTreeMultiplyAccumulate(a, b, c,
        outputWidth: outputWidth,
        signedMultiplicand: StaticOrRuntimeParameter.staticValue(value: true),
        signedMultiplier: StaticOrRuntimeParameter.staticValue(value: true));
    expect(mod.accumulate.width, equals(outputWidth));

    for (var ai = 0; ai < (1 << width); ai++) {
      for (var bi = 0; bi < (1 << width); bi++) {
        final aSigned = BigInt.from(ai).toSigned(width);
        final bSigned = BigInt.from(bi).toSigned(width);
        a.put(BigInt.from(ai).toUnsigned(width));
        b.put(BigInt.from(bi).toUnsigned(width));
        final expected = aSigned * bSigned;
        final computed = mod.accumulate.value.toBigInt().toSigned(outputWidth);
        expect(computed, equals(expected), reason: 'ai=$aSigned bi=$bSigned');
      }
    }
  });

  test('MultiplyOnly: variable outputWidth', () {
    const width = 4;
    final a = Logic(name: 'a', width: width)..put(3);
    final b = Logic(name: 'b', width: width)..put(3);
    final c = Logic(name: 'c', width: width * 2)..put(0);

    final narrow = MultiplyOnly(a, b, c, NativeMultiplier.new, outputWidth: 5);
    expect(narrow.accumulate.width, equals(5));
    expect(narrow.accumulate.value.toInt(), equals(9));

    final wide = MultiplyOnly(a, b, c, NativeMultiplier.new, outputWidth: 16);
    expect(wide.accumulate.width, equals(16));
    expect(wide.accumulate.value.toInt(), equals(9));
  });

  test('Multiplier Components exhaustive', () {
    const width = 3;
    final a = Logic(name: 'a', width: width);
    final b = Logic(name: 'b', width: width);
    final ppG0 = PartialProductGenerator(a, b, RadixEncoder(4));
    CompactRectSignExtension(ppG0).signExtend();

    final vec = <Logic>[];
    for (var row = 0; row < ppG0.rows; row++) {
      vec.add(ppG0.partialProducts[row].rconcat());
    }
    final cc = ColumnCompressor(vec, ppG0.rowShift);
    final multiplier0 = CompressionTreeMultiplier(a, b);
    final adder = ParallelPrefixAdder(cc.add0, cc.add1);
    final product = adder.sum.slice(a.width + b.width - 1, 0);
    const limit = 1 << width;
    for (var ai = 0; ai < limit; ai++) {
      for (var bi = 0; bi < limit; bi++) {
        final aVal = SignedBigInt.fromSignedInt(ai, width);
        final bVal = SignedBigInt.fromSignedInt(bi, width);

        a.put(aVal);
        b.put(bVal);
        final computed = EvaluateLivePartialProduct(ppG0).evaluate();

        final adderVal = product.value.toBigInt();
        final expected = multiplier0.product.value.toBigInt();
        expect(computed, equals(expected));
        expect(adderVal, equals(expected));
      }
    }
  });

  test('setting PPG', () {
    const width = 8;
    final a = Logic(name: 'a', width: width);
    final b = Logic(name: 'b', width: width);
    final select = Logic(name: 'select')..put(0);
    a.put(6);
    b.put(3);

    final ppG0 = PartialProductGenerator(a, b, RadixEncoder(4),
        signedMultiplicand: StaticOrRuntimeParameter.staticValue(value: true),
        signedMultiplier: StaticOrRuntimeParameter.staticValue(value: true));
    CompactRectSignExtension(ppG0).signExtend();

    final bit_0_5 = ppG0.getAbsolute(0, 5);
    expect(bit_0_5.value, equals(LogicValue.one));
    ppG0.setAbsolute(0, 5, Const(0));
    expect(ppG0.getAbsolute(0, 5).value, equals(LogicValue.zero));

    final bit_1_2 = ppG0.getAbsolute(1, 2);
    expect(bit_1_2.value, equals(LogicValue.zero));
    ppG0.setAbsolute(1, 2, Const(1));
    expect(ppG0.getAbsolute(1, 2).value, equals(LogicValue.one));

    final bits_3_678 = ppG0.getAbsoluteAll(3, [6, 7, 8]);

    expect(bits_3_678.concat().value, equals(Const(0, width: 3).value));

    ppG0.setAbsoluteAll(3, 6, [Const(1), Const(1), Const(0)]);

    expect(ppG0.getAbsoluteAll(3, [6, 7, 8]).concat().value,
        equals([Const(1), Const(1), Const(0)].concat().value));

    ppG0
      ..muxAbsolute(0, 4, select, Const(0))
      ..muxAbsoluteAll(1, 9, select, [Const(1), Const(0)]);

    expect(ppG0.getAbsolute(0, 4).value, equals(Const(1).value));
    expect(ppG0.getAbsolute(1, 9).value, equals(Const(0).value));
    expect(ppG0.getAbsolute(1, 10).value, equals(Const(1).value));

    select.put(1);
    expect(ppG0.getAbsolute(0, 4).value, equals(Const(0).value));
    expect(ppG0.getAbsolute(1, 9).value, equals(Const(1).value));
    expect(ppG0.getAbsolute(1, 10).value, equals(Const(0).value));

    final rows = [
      for (var row = 0; row < ppG0.rows; row++)
        ppG0.partialProducts[row].rconcat(),
    ];
    final cc = ColumnCompressor(rows, ppG0.rowShift, dontCompress: true);
    const expectedRep = '''
	pp3,15	pp3,14	pp3,13	pp3,12	pp3,11	pp3,10	pp3,9	pp3,8	pp3,7	pp3,6	pp3,5	pp2,4	pp2,3	pp1,2	pp1,1	pp0,0
			pp2,13	pp2,12	pp1,11	pp2,10	pp2,9	pp2,8	pp2,7	pp2,6	pp2,5	pp0,4	pp0,3	pp0,2	pp0,1	
					pp2,11	pp1,10	pp1,9	pp1,8	pp1,7	pp1,6	pp1,5	pp1,4	pp1,3			
						pp0,10	pp0,9	pp0,8	pp0,7	pp0,6	pp0,5					
''';
    expect(cc.representation(), equals(expectedRep));

    final (v, ts) = cc.evaluate(printOut: true);

    const expectedEval = '''
       15      14      13      12      11      10       9       8       7       6       5       4       3       2       1       0
        1       1       0       0       0       0       0       0       1       1       0       0       0       1       1       0        = 49350 (-16186)
                        1       1       1       0       0       0       0       0       0       0       1       0       0                = 14344 (14344)
                                        0       0       1       0       0       0       0       1       1                                = 536 (536)
                                                0       1       1       1       1       0                                                = 960 (960)
p       1       1       1       1       1       1       1       0       1       0       1       0       0       1       1       0        = 65190 (-346)''';
    expect(ts.toString(), equals(expectedEval));
  });
}
