// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// selectable_permutation.dart
// Static-or-runtime selection among packed layout permutations.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/dataflow/layout/static_permutation.dart';
import 'package:rohd_hcl/src/exceptions.dart';
import 'package:rohd_hcl/src/static_or_runtime_control.dart';

/// One named packed-layout permutation candidate.
///
/// Different variants may use different [elementWidth] values as long as their
/// complete packed widths match. This lets one runtime selector choose among
/// byte, word, subword, floating-point, or other format-specific layouts while
/// keeping numeric interpretation outside the permutation component.
/// {@category Dataflow}
@immutable
class LayoutPermutationVariant {
  /// Stable identity used in generated module definitions.
  final String identity;

  /// Compile-time output-to-source element mapping.
  final PermutationDescriptor descriptor;

  /// Width of one element under this layout interpretation.
  final int elementWidth;

  /// Creates a packed layout variant.
  const LayoutPermutationVariant({
    required this.identity,
    required this.descriptor,
    required this.elementWidth,
  });

  /// Total packed width consumed and produced by this variant.
  int get packedWidth => descriptor.length * elementWidth;

  /// Stable configuration signature.
  String get configurationSignature => '${identity}_'
      'L${descriptor.length}_E${elementWidth}_'
      'P${descriptor.configurationSignature}';
}

/// Selects one of several compile-time packed-layout permutations.
///
/// A static [selection] elaborates only the selected permutation. A runtime
/// [selection] elaborates every candidate and multiplexes their results.
/// [selectionValid] is low for runtime selector encodings outside the
/// configured variant list, and [result] is then zero.
///
/// Use the default constructor when all variants reinterpret one common packed
/// input. Use [SelectablePermutation.fromVariantInputs] when each format has a
/// separately prepared, equally wide packed input.
/// {@category Dataflow}
class SelectablePermutation extends Module {
  /// Candidate packed layouts.
  final List<LayoutPermutationVariant> variants;

  /// Static or runtime candidate selection.
  final StaticOrRuntimeControl<int> selection;

  /// Whether every variant reads the same input port.
  final bool sharesInput;

  /// Selected packed permutation result.
  Logic get result => output('result');

  /// High when the static or runtime selection identifies a variant.
  Logic get selectionValid => output('selectionValid');

  /// Creates a selectable reinterpretation of one common packed input.
  factory SelectablePermutation(
    Logic dataIn, {
    required Iterable<LayoutPermutationVariant> variants,
    dynamic selection = 0,
    String name = 'selectable_permutation',
  }) {
    final variantList = List<LayoutPermutationVariant>.unmodifiable(variants);
    return SelectablePermutation._(
      [dataIn],
      variants: variantList,
      selection: _permutationSelection(selection),
      sharesInput: true,
      name: name,
    );
  }

  /// Creates a selector with one separately prepared input per layout.
  factory SelectablePermutation.fromVariantInputs({
    required Iterable<Logic> inputs,
    required Iterable<LayoutPermutationVariant> variants,
    dynamic selection = 0,
    String name = 'selectable_permutation',
  }) =>
      SelectablePermutation._(
        List<Logic>.unmodifiable(inputs),
        variants: List<LayoutPermutationVariant>.unmodifiable(variants),
        selection: _permutationSelection(selection),
        sharesInput: false,
        name: name,
      );

  SelectablePermutation._(
    List<Logic> inputs, {
    required this.variants,
    required this.selection,
    required this.sharesInput,
    required super.name,
  }) : super(
          definitionName: 'SelectablePermutation_'
              'N${variants.length}_W${_packedWidth(variants)}_'
              '${sharesInput ? 'Shared' : 'Distinct'}_'
              '${_selectionIdentity(selection)}_'
              '${_variantIdentity(variants)}',
        ) {
    _validateVariants(inputs, variants, sharesInput);
    _validateSelection(selection, variants.length);

    final localResult = addOutput('result', width: variants.first.packedWidth);
    final localValid = addOutput('selectionValid');
    if (!selection.isRuntime) {
      final selected = selection.staticConfig;
      final localInput = addInput(
        sharesInput ? 'dataIn' : 'dataIn_$selected',
        sharesInput ? inputs.first : inputs[selected],
        width: variants[selected].packedWidth,
      );
      final permutation = StaticPermutation(
        localInput,
        descriptor: variants[selected].descriptor,
        elementWidth: variants[selected].elementWidth,
        name: 'selected',
      );
      localResult <= permutation.result;
      localValid <= Const(1);
      return;
    }

    final localInputs = sharesInput
        ? [
            addInput(
              'dataIn',
              inputs.first,
              width: variants.first.packedWidth,
            ),
          ]
        : [
            for (var index = 0; index < variants.length; index++)
              addInput(
                'dataIn_$index',
                inputs[index],
                width: variants[index].packedWidth,
              ),
          ];
    final selector = selection.getRuntimeInput(this)!;
    final candidates = [
      for (var index = 0; index < variants.length; index++)
        StaticPermutation(
          sharesInput ? localInputs.first : localInputs[index],
          descriptor: variants[index].descriptor,
          elementWidth: variants[index].elementWidth,
          name: 'candidate_$index',
        ).result,
    ];
    final valid = _selectorInRange(selector, variants.length);
    localResult <=
        mux(
          valid,
          candidates.selectIndex(selector),
          Const(0, width: variants.first.packedWidth),
        );
    localValid <= valid;
  }
}

StaticOrRuntimeControl<int> _permutationSelection(dynamic selection) {
  if (selection is StaticOrRuntimeControl<int>) {
    return selection;
  }
  return StaticOrRuntimeControl<int>.ofDynamic(
    selection,
    name: selection is Logic ? selection.name : 'permutationSelect',
    defaultValue: 0,
    convertStatic: (value) {
      if (value is! int) {
        throw RohdHclException(
          'A permutation selection must be an int, Logic, or '
          'StaticOrRuntimeControl<int>.',
        );
      }
      return value;
    },
  );
}

void _validateVariants(
  List<Logic> inputs,
  List<LayoutPermutationVariant> variants,
  bool sharesInput,
) {
  if (variants.isEmpty) {
    throw RohdHclException('At least one permutation variant is required.');
  }
  if (variants.any(
    (variant) => variant.identity.isEmpty || variant.elementWidth < 1,
  )) {
    throw RohdHclException(
      'Every permutation variant needs an identity and positive element width.',
    );
  }
  final packedWidth = variants.first.packedWidth;
  if (variants.any((variant) => variant.packedWidth != packedWidth)) {
    throw RohdHclException(
      'Every permutation variant must have the same complete packed width.',
    );
  }
  if (sharesInput) {
    if (inputs.length != 1 || inputs.first.width != packedWidth) {
      throw RohdHclException(
        'A shared permutation input must match the common packed width.',
      );
    }
  } else if (inputs.length != variants.length ||
      inputs.indexed
          .any((entry) => entry.$2.width != variants[entry.$1].packedWidth)) {
    throw RohdHclException(
      'Distinct permutation inputs must match their corresponding variants.',
    );
  }
}

void _validateSelection(
  StaticOrRuntimeControl<int> selection,
  int choiceCount,
) {
  if (!selection.isRuntime) {
    if (selection.staticConfig < 0 || selection.staticConfig >= choiceCount) {
      throw RohdHclException(
        'Static permutation selection ${selection.staticConfig} is outside '
        'the $choiceCount configured choices.',
      );
    }
    return;
  }
  if ((BigInt.one << selection.runtimeConfig!.width) <
      BigInt.from(choiceCount)) {
    throw RohdHclException(
      'Runtime permutation selector width cannot represent every choice.',
    );
  }
}

Logic _selectorInRange(Logic selector, int choiceCount) =>
    BigInt.from(choiceCount) == (BigInt.one << selector.width)
        ? Const(1)
        : selector.lt(Const(choiceCount, width: selector.width));

int _packedWidth(List<LayoutPermutationVariant> variants) =>
    variants.isEmpty ? 0 : variants.first.packedWidth;

String _selectionIdentity(StaticOrRuntimeControl<int> selection) =>
    selection.isRuntime
        ? 'RuntimeW${selection.runtimeConfig!.width}'
        : 'Static${selection.staticConfig}';

String _variantIdentity(List<LayoutPermutationVariant> variants) => variants
    .map((variant) => '${variant.identity}_'
        'L${variant.descriptor.length}_E${variant.elementWidth}')
    .join('_');
