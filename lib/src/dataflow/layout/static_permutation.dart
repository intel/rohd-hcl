// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// static_permutation.dart
// Compile-time packed bit and element permutation hardware.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/exceptions.dart';
import 'package:rohd_hcl/src/static_or_runtime_control.dart';

/// Statically permutes fixed-width elements packed into a [Logic].
///
/// Element zero occupies the least-significant [elementWidth] bits.
/// {@category Dataflow}
class StaticPermutation extends Module {
  /// Compile-time output-to-source mapping.
  final PermutationDescriptor descriptor;

  /// Width of each packed element.
  final int elementWidth;

  /// Static or runtime control selecting the permutation instead of bypass.
  late final StaticOrRuntimeParameter applyPermutationParameter;

  /// Permuted packed elements.
  Logic get result => output('result');

  /// Creates static wiring for [descriptor].
  StaticPermutation(
    Logic dataIn, {
    required this.descriptor,
    this.elementWidth = 1,
    dynamic applyPermutation = true,
    super.name = 'static_permutation',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  }) : super(
          definitionName: definitionName ??
              'StaticPermutation_L${descriptor.length}_E${elementWidth}_'
                  'P${descriptor.configurationSignature}_'
                  '${_configurationName(applyPermutation)}',
        ) {
    if (elementWidth <= 0) {
      throw RohdHclException('Permutation element width must be positive.');
    }
    final expectedWidth = descriptor.length * elementWidth;
    if (dataIn.width != expectedWidth) {
      throw PortWidthMismatchException(dataIn, expectedWidth);
    }

    dataIn = addInput('data_in', dataIn, width: dataIn.width);
    applyPermutationParameter =
        StaticOrRuntimeParameter.ofDynamic(applyPermutation);
    late final Logic selected;
    if (applyPermutationParameter.runtimeConfig == null &&
        !applyPermutationParameter.staticConfig) {
      selected = dataIn;
    } else {
      final outputElements = [
        for (var outputIndex = 0;
            outputIndex < descriptor.length;
            outputIndex++)
          dataIn.getRange(
            descriptor.sourceIndex(outputIndex) * elementWidth,
            (descriptor.sourceIndex(outputIndex) + 1) * elementWidth,
          ),
      ];
      final permuted = outputElements.rconcat();
      selected = applyPermutationParameter.runtimeConfig != null
          ? mux(applyPermutationParameter.getLogic(this), permuted, dataIn)
          : permuted;
    }
    addOutput('result', width: dataIn.width) <= selected;
  }

  static String _configurationName(dynamic configuration) {
    final parameter = StaticOrRuntimeParameter.ofDynamic(configuration);
    return parameter.runtimeConfig != null
        ? 'Runtime'
        : parameter.staticConfig
            ? 'Applied'
            : 'Bypassed';
  }
}
