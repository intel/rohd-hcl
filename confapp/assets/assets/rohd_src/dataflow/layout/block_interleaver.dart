// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// block_interleaver.dart
// Implementation of Block Interleaver.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/dataflow/layout/static_permutation.dart';

/// A rectangular row-column block interleaver or deinterleaver.
///
/// Elements are packed least-significant element first. Interleaving writes
/// input elements row-major and reads them column-major; setting
/// [deinterleave] applies the inverse mapping.
class BlockInterleaver extends Module {
  /// Permuted packed data.
  Logic get result => output('result');

  /// Number of matrix rows.
  final int rows;

  /// Number of matrix columns.
  final int columns;

  /// Whether this instance reverses the interleaving operation.
  final bool deinterleave;

  /// Creates a block interleaver or deinterleaver.
  BlockInterleaver(
    Logic dataIn, {
    required this.rows,
    required this.columns,
    int elementWidth = 1,
    this.deinterleave = false,
    super.name = 'block_interleaver',
  }) : super(
          definitionName: 'BlockInterleaver_R${rows}_C${columns}_E$elementWidth'
              '_D$deinterleave',
        ) {
    final interleave = PermutationDescriptor.blockInterleave(rows, columns);
    final descriptor = deinterleave ? interleave.inverse() : interleave;
    final localData = addInput('data_in', dataIn, width: dataIn.width);
    final permutation = StaticPermutation(
      localData,
      descriptor: descriptor,
      elementWidth: elementWidth,
    );
    addOutput('result', width: localData.width) <= permutation.result;
  }
}
