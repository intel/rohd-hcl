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
    show MemoryModel, registerFileBitwiseModelFunctor, registerFileModelFunctor;

/// Whether [implementation] selects a built-in sparse model.
bool isIndexedRegisterFileModel(RegisterFileFunctor? implementation) =>
    identical(implementation, registerFileModelFunctor) ||
    identical(implementation, registerFileBitwiseModelFunctor);

/// Binds actual addressed ports without elaborating parallel entry signals.
List<Logic> connectIndexedRegisterFile({
  required Logic clk,
  required Logic reset,
  required List<DataPortInterface> writePorts,
  required List<Logic> writeEnables,
  required List<Logic> readAddresses,
  required Logic prototype,
  required int entryCount,
  required String name,
  bool bitwiseWriteMask = false,
}) {
  final writes = <DataPortInterface<Logic>>[
    for (final port in writePorts)
      if (port is MaskedDataPortInterface)
        MaskedDataPortInterface<Logic>.typed(prototype, port.addrWidth,
            segmentWidth: port.segmentWidth)
      else
        DataPortInterface<Logic>.typed(prototype, port.addrWidth),
  ];
  for (var index = 0; index < writes.length; index++) {
    final target = writes[index];
    final source = writePorts[index];
    target.en <= writeEnables[index];
    target.addr <= source.addr;
    target.data <= source.data;
    if (target is MaskedDataPortInterface &&
        source is MaskedDataPortInterface) {
      target.mask <= source.mask;
    }
  }
  final reads = [
    for (final address in readAddresses)
      DataPortInterface<Logic>.typed(prototype, address.width)
        ..en.gets(Const(1))
        ..addr.gets(address),
  ];
  MemoryModel<Logic>.registerFile(
    clk,
    reset,
    writes,
    reads,
    entryCount: entryCount,
    fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    caseRead: true,
    bitwiseWriteMask: bitwiseWriteMask,
    name: name,
  );
  return [for (final read in reads) read.data];
}

/// Exact case-address decoding without a case item for every memory entry.
Logic indexedMemoryAddressValid(Logic address, int entryCount) {
  final known = [
    for (var bit = 0; bit < address.width; bit++)
      Logic(name: 'address_bit_${bit}_known'),
  ];
  for (var bit = 0; bit < address.width; bit++) {
    Combinational([
      Case(address[bit], [
        CaseItem(Const(0), [known[bit] < Const(1)]),
        CaseItem(Const(1), [known[bit] < Const(1)]),
      ], defaultItem: [
        known[bit] < Const(0)
      ]),
    ]);
  }
  return known.concat().and() &
      (BigInt.from(entryCount) == BigInt.one << address.width
          ? Const(1)
          : address.lt(Const(entryCount, width: address.width)));
}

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
