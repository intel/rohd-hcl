// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// typed_selectable_permutation.dart
// Static-or-runtime selection among typed-array permutations.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/dataflow/layout/layout_shape.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/dataflow/layout/typed_static_permutation.dart';
import 'package:rohd_hcl/src/exceptions.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/static_or_runtime_control.dart';

/// Selects one of several compile-time typed-element permutations.
///
/// Static selection elaborates only one mapping. Runtime selection elaborates
/// all candidates and selects every recursive hardware leaf while preserving
/// the output array's typed geometry. An invalid runtime selector clears the
/// result and deasserts [selectionValid].
/// {@category Dataflow}
class TypedSelectablePermutation<TLogic extends Logic, TValue> extends Module {
  /// Candidate output-to-source mappings.
  final List<PermutationDescriptor> descriptors;

  /// Static or runtime candidate selection.
  final StaticOrRuntimeControl<int> selection;

  /// Selected typed permutation result.
  late final TypedLogicArray<TLogic, TValue> result;

  /// High when the static or runtime selection identifies a candidate.
  Logic get selectionValid => output('selectionValid');

  /// Creates a selectable typed permutation.
  factory TypedSelectablePermutation(
    TypedLogicArray<TLogic, TValue> dataIn, {
    required TypedLogicArray<TLogic, TValue> outputPrototype,
    required Iterable<PermutationDescriptor> descriptors,
    dynamic selection = 0,
    String name = 'typed_selectable_permutation',
  }) {
    final descriptorList = List<PermutationDescriptor>.unmodifiable(
      descriptors,
    );
    final control = _typedPermutationSelection(selection);
    return TypedSelectablePermutation._(
      dataIn,
      outputPrototype: outputPrototype,
      descriptors: descriptorList,
      selection: control,
      name: name,
    );
  }

  TypedSelectablePermutation._(
    TypedLogicArray<TLogic, TValue> dataIn, {
    required TypedLogicArray<TLogic, TValue> outputPrototype,
    required this.descriptors,
    required this.selection,
    required String name,
  }) : super(
          name: name,
          definitionName: 'TypedSelectablePermutation_'
              'N${descriptors.length}_'
              '${payloadShapesIdentity([dataIn, outputPrototype])}_'
              '${_typedSelectionIdentity(selection)}_'
              '${_typedDescriptorIdentity(descriptors)}',
        ) {
    _validateTypedDescriptors(
      dataIn,
      outputPrototype,
      descriptors,
    );
    _validateTypedSelection(selection, descriptors.length);
    final reachable = selection.isRuntime
        ? descriptors
        : [descriptors[selection.staticConfig]];
    for (var index = 0; index < outputPrototype.arrayElements.length; index++) {
      final sources = [
        for (final descriptor in reachable)
          dataIn.arrayElements[descriptor.sourceIndex(index)],
      ];
      if (!rohdPayloadsCompatible(sources, ignoreConstantNames: true) ||
          sources.any((source) => !rohdPayloadsCompatible(
              [source, outputPrototype.arrayElements[index]],
              ignoreConstantNames: true))) {
        throw RohdHclException(
            'Selectable permutation routed payloads must be compatible.');
      }
    }

    final localData =
        addTypedInput<TypedLogicArray<TLogic, TValue>>('dataIn', dataIn);
    result = addTypedPayloadOutput(this, 'result', outputPrototype);
    final localResult = result;
    final localValid = addOutput('selectionValid');
    if (!selection.isRuntime) {
      final permutation = TypedStaticPermutation<TLogic, TValue>(
        localData,
        outputPrototype: outputPrototype,
        descriptor: descriptors[selection.staticConfig],
        name: '${name}_selected',
      );
      _connectTypedArray(localResult, permutation.result);
      localValid <= Const(1);
      return;
    }

    final selector = selection.getRuntimeInput(this)!;
    final candidates = [
      for (var index = 0; index < descriptors.length; index++)
        TypedStaticPermutation<TLogic, TValue>(
          localData,
          outputPrototype: outputPrototype,
          descriptor: descriptors[index],
          name: '${name}_candidate_$index',
        ).result,
    ];
    final valid = _typedSelectorInRange(selector, descriptors.length);
    for (var elementIndex = 0;
        elementIndex < localResult.arrayElements.length;
        elementIndex++) {
      final resultLeaves =
          _logicLeaves(localResult.arrayElements[elementIndex]);
      final candidateLeaves = [
        for (final candidate in candidates)
          _logicLeaves(candidate.arrayElements[elementIndex]),
      ];
      for (var leafIndex = 0; leafIndex < resultLeaves.length; leafIndex++) {
        final options = [
          for (final leaves in candidateLeaves) leaves[leafIndex],
        ];
        resultLeaves[leafIndex] <=
            mux(
              valid,
              options.selectIndex(selector),
              Const(0, width: resultLeaves[leafIndex].width),
            );
      }
    }
    localValid <= valid;
  }
}

StaticOrRuntimeControl<int> _typedPermutationSelection(dynamic selection) {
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

void _validateTypedDescriptors<TLogic extends Logic, TValue>(
  TypedLogicArray<TLogic, TValue> dataIn,
  TypedLogicArray<TLogic, TValue> outputPrototype,
  List<PermutationDescriptor> descriptors,
) {
  if (descriptors.isEmpty) {
    throw RohdHclException('At least one permutation is required.');
  }
  final inputShape = LayoutShape(dataIn.dimensions);
  final outputShape = LayoutShape(outputPrototype.dimensions);
  if (inputShape.elementCount != outputShape.elementCount ||
      dataIn.elementWidth != outputPrototype.elementWidth ||
      !identical(dataIn.valueCodec, outputPrototype.valueCodec) ||
      descriptors.any(
        (descriptor) => descriptor.length != inputShape.elementCount,
      )) {
    throw RohdHclException(
      'Typed permutation shapes, widths, and descriptors must match.',
    );
  }
}

void _validateTypedSelection(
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

Logic _typedSelectorInRange(Logic selector, int choiceCount) =>
    BigInt.from(choiceCount) == (BigInt.one << selector.width)
        ? Const(1)
        : selector.lt(Const(choiceCount, width: selector.width));

void _connectTypedArray<TLogic extends Logic, TValue>(
  TypedLogicArray<TLogic, TValue> destination,
  TypedLogicArray<TLogic, TValue> source,
) {
  for (var index = 0; index < destination.arrayElements.length; index++) {
    final destinationLeaves = _logicLeaves(destination.arrayElements[index]);
    final sourceLeaves = _logicLeaves(source.arrayElements[index]);
    for (var leaf = 0; leaf < destinationLeaves.length; leaf++) {
      destinationLeaves[leaf] <= sourceLeaves[leaf];
    }
  }
}

List<Logic> _logicLeaves(Logic value) =>
    value is LogicStructure ? value.leafElements : [value];

String _typedSelectionIdentity(StaticOrRuntimeControl<int> selection) =>
    selection.isRuntime
        ? 'RuntimeW${selection.runtimeConfig!.width}'
        : 'Static${selection.staticConfig}';

String _typedDescriptorIdentity(List<PermutationDescriptor> descriptors) =>
    descriptors
        .map((descriptor) => descriptor.configurationSignature)
        .join('_');
