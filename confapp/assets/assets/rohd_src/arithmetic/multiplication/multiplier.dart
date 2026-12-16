// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multiplier.dart
// Abstract class of of multiplier module implementation. All multiplier module
// need to inherit this module to ensure consistency.
//
// 2023 May 29
// Author: Yao Jing Quek <yao.jing.quek@intel.com>,
//         Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>
// <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// An abstract class for all multiplier implementations.
abstract class Multiplier extends Module {
  /// The clk for pipelining the multiplication.
  @protected
  Logic? clk;

  /// Optional reset for configurable pipestaging.
  @protected
  Logic? reset;

  /// Optional enable for configurable pipestaging.
  @protected
  Logic? enable;

  /// The multiplicand input [a].
  @protected
  Logic get a => input('a');

  /// The multiplier input [b].
  @protected
  Logic get b => input('b');

  /// The multiplication result [product].
  Logic get product => output('product');

  /// Configuration for signed multiplicand [a].
  @protected
  late final StaticOrRuntimeParameter signedMultiplicandParameter;

  /// Configuration for signed multiplier [b].
  @protected
  late final StaticOrRuntimeParameter signedMultiplierParameter;

  /// The multiplier treats input [a] always as a signed input.
  @protected
  late bool signedMultiplicand;

  /// The multiplier treats input [b] always as a signed input.
  @protected
  late bool signedMultiplier;

  /// If not null, use this signal to select between signed and unsigned
  /// multiplicand [a].
  @protected
  Logic? get selectSignedMultiplicand =>
      signedMultiplicandParameter.tryRuntimeInput(this);

  /// If not null, use this signal to select between signed and unsigned
  /// multiplier [b]
  @protected
  Logic? get selectSignedMultiplier =>
      signedMultiplierParameter.tryRuntimeInput(this);

  /// [Logic] that tells us [product] is signed.
  @protected
  Logic get isProductSigned => output('isProductSigned');

  /// Take input [a] and input [b] and return the [product] of the
  /// multiplication result.
  ///
  /// [signedMultiplicand] and [signedMultiplier] configure operand signedness
  /// with [StaticOrRuntimeParameter]. Omitted controls default to unsigned.
  ///
  /// If [clk] is not null then a set of flops are used to make the multiply a
  /// 2-cycle latency operation. [reset] and [enable] are optional inputs to
  /// control these flops when [clk] is provided.
  Multiplier(Logic a, Logic b,
      {Logic? clk,
      Logic? reset,
      Logic? enable,
      StaticOrRuntimeParameter? signedMultiplicand,
      StaticOrRuntimeParameter? signedMultiplier,
      super.name = 'multiplier',
      super.reserveName,
      super.reserveDefinitionName,
      String? definitionName})
      : super(
            definitionName: definitionName ??
                '${b.width}_$signedMD(signedMultiplicand)}_'
                    '$signedML(signedMultiplier)}') {
    this.clk = (clk != null) ? addInput('clk', clk) : null;
    this.reset = (reset != null) ? addInput('reset', reset) : null;
    this.enable = (enable != null) ? addInput('enable', enable) : null;
    a = addInput('a', a, width: a.width);
    b = addInput('b', b, width: b.width);

    signedMultiplicandParameter = signedMultiplicand ??
        StaticOrRuntimeParameter.staticValue(value: false);
    this.signedMultiplicand = signedMultiplicandParameter.staticConfig;
    signedMultiplierParameter =
        signedMultiplier ?? StaticOrRuntimeParameter.staticValue(value: false);
    this.signedMultiplier = signedMultiplierParameter.staticConfig;

    addOutput('product', width: a.width + b.width);
    addOutput('isProductSigned') <=
        signedMultiplicandParameter.getLogic(this) |
            signedMultiplierParameter.getLogic(this);
  }

  /// This is a helper function that prints out the kind of multiplicand
  /// (selected by a [Logic] or set statically via `bool`).
  /// - UD: unsigned multiplicand.
  /// - SD: signed multiplicand.
  /// - SSD: dynamic selection of signed multiplicand.
  static String signedMD(StaticOrRuntimeParameter? mdConfig) =>
      _signedConfigName(mdConfig, unsigned: 'UD', signed: 'SD', runtime: 'SSD');

  /// This is a helper function that prints out the kind of multiplier (selected
  /// by a [Logic] or set statically via `bool`).)
  /// - UM: unsigned multiplier.
  /// - SM: signed multiplier.
  /// - SSM: dynamic selection of signed multiplier.
  static String signedML(StaticOrRuntimeParameter? mlConfig) =>
      _signedConfigName(mlConfig, unsigned: 'UM', signed: 'SM', runtime: 'SSM');

  static String _signedConfigName(
    StaticOrRuntimeParameter? config, {
    required String unsigned,
    required String signed,
    required String runtime,
  }) {
    final parameter =
        config ?? StaticOrRuntimeParameter.staticValue(value: false);
    return parameter.isRuntime
        ? runtime
        : parameter.staticConfig
            ? signed
            : unsigned;
  }
}

/// A class which wraps the native '*' operator so that it can be passed
/// into other modules as a parameter for using the native operation.
class NativeMultiplier extends Multiplier {
  /// Inputs [a] and [b] may have independent widths.
  NativeMultiplier(super.a, super.b,
      {super.clk,
      super.reset,
      super.enable,
      super.signedMultiplicand,
      super.signedMultiplier,
      super.name = 'native_multiplier',
      super.reserveName,
      super.reserveDefinitionName,
      String? definitionName})
      : super(
            definitionName: definitionName ??
                'NativeMultiplier_W${a.width}x'
                    '${b.width}_${Multiplier.signedMD(signedMultiplicand)}_'
                    '${Multiplier.signedML(signedMultiplier)}') {
    final pW = a.width + b.width;

    final Logic extendedMultiplicand;
    final Logic extendedMultiplier;
    if (selectSignedMultiplicand == null) {
      extendedMultiplicand =
          signedMultiplicand ? a.signExtend(pW) : a.zeroExtend(pW);
    } else {
      final len = a.width;
      final sign = a[len - 1];
      final extension = [
        for (var i = len; i < pW; i++)
          mux(selectSignedMultiplicand!, sign, Const(0))
      ];
      extendedMultiplicand = (a.elements + extension).rconcat();
    }
    if (selectSignedMultiplier == null) {
      extendedMultiplier =
          (signedMultiplier ? b.signExtend(pW) : b.zeroExtend(pW))
              .named('extended_multiplier', naming: Naming.mergeable);
    } else {
      final len = b.width;
      final sign = b[len - 1];
      final extension = [
        for (var i = len; i < pW; i++)
          mux(selectSignedMultiplier!, sign, Const(0))
      ];
      extendedMultiplier = (b.elements + extension)
          .rconcat()
          .named('extended_multiplier', naming: Naming.mergeable);
    }

    final internalProduct =
        (extendedMultiplicand * extendedMultiplier).named('internalProduct');
    product <= condFlop(clk, reset: reset, en: enable, internalProduct);
  }
}

/// An implementation of an integer multiplier using compression trees.
class CompressionTreeMultiplier extends Multiplier {
  /// Construct a compression tree integer multiplier with a given [radix]
  /// and an [Adder] generator functor [adderGen] for the final adder.
  ///
  /// Sign extension methodology is defined by the partial product generator
  /// supplied via [signExtensionGen].
  ///
  /// If [clk] is not null then a set of flops are used to latch the output
  /// after compression.  [reset] and [enable] are optional
  /// inputs to control these flops when [clk] is provided. If [clk] is null,
  /// the Column Compressor is built as a combinational tree of compressors.
  ///
  /// [use42Compressors] enables 4:2 compressors in the compression tree.
  /// [delayConfig] overrides the tree's input-to-output delay estimates.
  CompressionTreeMultiplier(
    super.a,
    super.b, {
    int radix = 4,
    bool use42Compressors = false,
    CompressionTreeDelayConfig? delayConfig,
    super.clk,
    super.reset,
    super.enable,
    super.signedMultiplicand,
    super.signedMultiplier,
    Adder Function(Logic a, Logic b, {Logic? carryIn}) adderGen =
        NativeAdder.new,
    PartialProductSignExtension Function(PartialProductGeneratorBase pp,
            {String name})
        signExtensionGen = CompactRectSignExtension.new,
    super.name = 'compression_tree_multiplier',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  }) : super(
            definitionName: definitionName ??
                'CompressionTreeMultiplier_W${a.width}x'
                    '${b.width}_${Multiplier.signedMD(signedMultiplicand)}_'
                    '${Multiplier.signedML(signedMultiplier)}_'
                    'with${adderGen(a, a).definitionName}'
                    '${use42Compressors ? '_C42' : ''}'
                    '${delayConfig?.definitionNameSuffix ?? ''}') {
    final pp = PartialProduct(a, b, RadixEncoder(radix),
        signedMultiplicand: signedMultiplicandParameter.forChild(this),
        signedMultiplier: signedMultiplierParameter.forChild(this),
        name: 'comp_partial_product');

    final ppWithOutputs = pp
      ..generateOutputs(
        beforeGenerateOutputs: (array) => signExtensionGen(array).signExtend(),
      );

    final compressor = ColumnCompressor(
      ppWithOutputs.rows,
      ppWithOutputs.rowShift,
      clk: clk,
      reset: reset,
      enable: enable,
      use42Compressors: use42Compressors,
      delayConfig: delayConfig,
    );
    final adder = adderGen(compressor.add0, compressor.add1);
    product <= adder.sum.slice(a.width + b.width - 1, 0);
  }
}
