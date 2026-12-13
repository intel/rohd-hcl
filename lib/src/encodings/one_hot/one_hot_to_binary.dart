// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// one_hot_to_binary.dart
// Abstract definition of one hot codec for one hot to binary
//
// 2023 February 24
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Decodes a one-hot number into binary using a case block.
abstract class OneHotToBinary extends Module {
  /// The [binary] decoded result.
  Logic get binary => output('binary');

  /// Whether there was an [error] in getting the result.
  ///
  /// Only exists if [generateError] is `true`.
  Logic? get error => tryOutput('error');

  /// If `true`, then the [error] output will be generated.
  final bool generateError;

  /// By default, creates an instance of a [CaseOneHotToBinary] for smaller
  /// widths and a [TreeOneHotToBinary] for larger widths.
  factory OneHotToBinary(Logic onehot,
      {bool generateError = false,
      String name = 'one_hot_to_binary',
      bool reserveName = false,
      bool reserveDefinitionName = false,
      String? definitionName}) {
    final isSmall = onehot.width <= 8;

    return (isSmall ? CaseOneHotToBinary.new : TreeOneHotToBinary.new)(onehot,
        generateError: generateError,
        reserveName: reserveName,
        reserveDefinitionName: reserveDefinitionName,
        name: name,
        definitionName: definitionName ?? 'OneHotToBinary_W${onehot.width}');
  }

  /// The [input] of this instance.
  ///
  /// Should only be used by implementations, since it uses an [input].
  @protected
  Logic get onehot => input('onehot');

  /// Constructs a [Module] which decodes a one-hot number [onehot] into a 2s
  /// complement number [binary] by encoding the position of the '1'.
  @protected
  OneHotToBinary.base(Logic onehot,
      {this.generateError = false,
      super.name = 'one_hot_to_binary',
      super.reserveName,
      super.reserveDefinitionName,
      String? definitionName})
      : super(
            definitionName:
                definitionName ?? 'OneHotToBinary_W${onehot.width}') {
    onehot = addInput('onehot', onehot, width: onehot.width);
    addOutput('binary', width: widthFor(onehot.width));

    if (generateError) {
      addOutput('error');
    }
  }
}

/// Converts one-hot [Logic] signals to binary signals.
extension OneHotToBinaryLogic on Logic {
  /// Decodes this one-hot signal using the default [OneHotToBinary] codec.
  ///
  /// The output width is `widthFor(width)`. The input should have exactly one
  /// set bit; invalid and unknown inputs follow the selected codec's behavior,
  /// which depends on input width.
  ///
  /// For unknown inputs, the case codec can produce different results in ROHD
  /// simulation and generated RTL.
  ///
  /// Use [OneHotToBinary] directly if an error output is needed.
  Logic oneHotToBinary() => OneHotToBinary(this).binary;
}

/// Converts one-hot [LogicValue]s to binary values.
extension OneHotToBinaryLogicValue on LogicValue {
  /// Evaluates the default [OneHotToBinary] codec in ROHD simulation.
  ///
  /// The input should have exactly one set bit. Invalid and unknown inputs
  /// follow the selected codec's behavior, which depends on input width.
  /// For unknown inputs, the case codec can differ in generated RTL.
  LogicValue oneHotToBinary() => OneHotToBinary(Const(this)).binary.value;
}
