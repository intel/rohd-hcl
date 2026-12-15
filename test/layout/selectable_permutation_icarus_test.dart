// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// selectable_permutation_icarus_test.dart
// Tests for Selectable Permutation Icarus.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('packed and typed selectable permutations compile in Icarus', () async {
    await _expectCompiles(
      _PackedPermutationHarness(
        Logic(width: 32),
        Logic(width: 2),
      ),
      'selectable_permutation',
    );
    await _expectCompiles(
      _TypedPermutationHarness(
        TypedLogicArray<_Pair, LogicValue>([4], _Pair.new),
        Logic(width: 2),
      ),
      'typed_selectable_permutation',
    );
  });
}

class _PackedPermutationHarness extends Module {
  _PackedPermutationHarness(Logic data, Logic selector)
      : super(definitionName: 'PackedPermutationHarness') {
    data = addInput('data', data, width: data.width);
    selector = addInput('selector', selector, width: selector.width);
    final permutation = SelectablePermutation(
      data,
      variants: [
        LayoutPermutationVariant(
          identity: 'bytes',
          descriptor: PermutationDescriptor.reverse(4),
          elementWidth: 8,
        ),
        LayoutPermutationVariant(
          identity: 'words',
          descriptor: PermutationDescriptor.reverse(2),
          elementWidth: 16,
        ),
      ],
      selection: selector,
    );
    addOutput('result', width: 32) <= permutation.result;
    addOutput('selectionValid') <= permutation.selectionValid;
  }
}

class _TypedPermutationHarness extends Module {
  _TypedPermutationHarness(
    TypedLogicArray<_Pair, LogicValue> data,
    Logic selector,
  ) : super(definitionName: 'TypedPermutationHarness') {
    data = addTypedInput('data', data);
    selector = addInput('selector', selector, width: selector.width);
    final prototype = TypedLogicArray<_Pair, LogicValue>(
      [2, 2],
      _Pair.new,
      name: 'resultPrototype',
    );
    final permutation = TypedSelectablePermutation<_Pair, LogicValue>(
      data,
      outputPrototype: prototype,
      descriptors: [
        PermutationDescriptor.identity(4),
        PermutationDescriptor.reverse(4),
      ],
      selection: selector,
    );
    final result = addTypedOutput('result', prototype.clone);
    for (var index = 0; index < result.arrayElements.length; index++) {
      for (var leaf = 0;
          leaf < result.arrayElements[index].leafElements.length;
          leaf++) {
        result.arrayElements[index].leafElements[leaf] <=
            permutation.result.arrayElements[index].leafElements[leaf];
      }
    }
    addOutput('selectionValid') <= permutation.selectionValid;
  }
}

class _Pair extends LogicStructure {
  _Pair({String? name})
      : super(
          [
            Logic(name: 'high', width: 4),
            Logic(name: 'low', width: 4),
          ],
          name: name ?? 'pair',
        );

  _Pair._clone(LogicStructure original, {String? name})
      : super(
          original.elements
              .map((element) => element.clone(name: element.name))
              .toList(),
          name: name ?? original.name,
        );

  @override
  _Pair clone({String? name}) => _Pair._clone(this, name: name);
}

Future<void> _expectCompiles(Module module, String name) async {
  await module.build();
  final directory =
      Directory.systemTemp.createTempSync('rohd_hcl_layout_selector_');
  final path = '${directory.path}/$name.sv';
  try {
    File(path).writeAsStringSync(module.dumpSystemVerilog());
    if (!SimCompare.canRunIcarus(buildOnly: true)) {
      return;
    }
    final result = Process.runSync('iverilog', ['-g2012', '-tnull', path]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  } finally {
    directory.deleteSync(recursive: true);
  }
}
