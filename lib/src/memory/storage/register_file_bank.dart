// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// register_file_bank.dart
// Register-file backing for parallel next-state banks.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';
import 'package:rohd_hcl/src/models/memory/memory_model.dart'
    show registerFileBitwiseModelFunctor, registerFileModelFunctor;

/// Binds parallel current and next values to an edge-committed register file.
///
/// The built-in model retains raw X/Z like the direct flops it replaces.
RegisterFileBinding connectRegisterFileBank({
  required Logic clk,
  required Logic reset,
  required List<Logic> current,
  required List<Logic> next,
  required List<LogicValue> resetValues,
  required RegisterFileFunctor implementation,
  required String name,
}) {
  if (current.isEmpty ||
      current.length != next.length ||
      current.length != resetValues.length ||
      current.any((entry) => entry.width != current.first.width) ||
      next.any((entry) => entry.width != current.first.width) ||
      resetValues.any((value) => value.width != current.first.width)) {
    throw ArgumentError('Register-file bank entries and resets must match.');
  }
  final width = current.first.width;
  final bits = (current.length - 1).bitLength;
  final addrWidth = bits == 0 ? 1 : bits;
  final writes = List.generate(
      current.length, (_) => DataPortInterface<Logic>(width, addrWidth));
  final reads = List.generate(
      current.length, (_) => DataPortInterface<Logic>(width, addrWidth));
  for (var index = 0; index < current.length; index++) {
    writes[index].en <= Const(1);
    writes[index].addr <= Const(index, width: addrWidth);
    writes[index].data <= next[index];
    reads[index].en <= Const(1);
    reads[index].addr <= Const(index, width: addrWidth);
    current[index] <= reads[index].data;
  }
  final backing = identical(implementation, registerFileModelFunctor)
      ? registerFileBitwiseModelFunctor
      : implementation;
  return backing(
    clk: clk,
    reset: reset,
    writePorts: writes,
    readPorts: reads,
    entryCount: current.length,
    readUnderWrite: RegisterFileReadUnderWrite.readFirst,
    resetValue: resetValues,
    name: name,
  );
}
