// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// external_multi_port_synchronous_memory.dart
// Late-bound generalized multi-port synchronous memory adapter.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

String _maskedWritePortParameter(List<DataPortInterface> ports) =>
    ports.map((port) => port is MaskedDataPortInterface ? 1 : 0).join(',');

/// A generalized synchronous memory implemented by an external macro.
class ExternalMultiPortSynchronousMemory extends ExternalSystemVerilogModule {
  /// Number of addressable words.
  final int entryCount;

  /// Stored word width.
  final int dataWidth;

  /// Address width.
  final int addrWidth;

  /// Read response latency.
  final int readLatency;

  /// Creates a late-bound generalized multi-port memory.
  ExternalMultiPortSynchronousMemory({
    required Logic clk,
    required Logic reset,
    required List<DataPortInterface> writePorts,
    required List<SynchronousReadDataPortInterface> readPorts,
    required this.entryCount,
    required super.definitionName,
    this.readLatency = 1,
    SynchronousMemoryBankConflictPolicy bankConflictPolicy =
        SynchronousMemoryBankConflictPolicy.disallow,
    SynchronousRamReadUnderWrite readUnderWrite =
        SynchronousRamReadUnderWrite.readFirst,
    Map<String, String>? parameters,
    super.name = 'external_multi_port_synchronous_memory',
  })  : dataWidth = [...writePorts, ...readPorts].firstOrNull?.dataWidth ?? 0,
        addrWidth = [...writePorts, ...readPorts].firstOrNull?.addrWidth ?? 0,
        super(
          parameters: {
            'DEPTH': '$entryCount',
            'WIDTH':
                '${[...writePorts, ...readPorts].firstOrNull?.dataWidth ?? 0}',
            'ADDR_WIDTH':
                '${[...writePorts, ...readPorts].firstOrNull?.addrWidth ?? 0}',
            'WRITE_PORTS': '${writePorts.length}',
            'READ_PORTS': '${readPorts.length}',
            'READ_LATENCY': '$readLatency',
            'BANK_CONFLICT_POLICY': '"${bankConflictPolicy.name}"',
            'READ_UNDER_WRITE': '"${readUnderWrite.systemVerilogParameter}"',
            'MASKED_WRITE_PORTS': '"${_maskedWritePortParameter(writePorts)}"',
            ...?parameters,
          },
        ) {
    if (writePorts.isEmpty && readPorts.isEmpty) {
      throw ArgumentError('At least one memory port is required.');
    }
    if (entryCount < 1 || dataWidth < 1 || addrWidth < 1 || readLatency < 1) {
      throw ArgumentError('Memory geometry and latency must be positive.');
    }
    if ((BigInt.one << addrWidth) < BigInt.from(entryCount)) {
      throw ArgumentError('Address width cannot represent memory entry count.');
    }
    final allPorts = <DataPortInterface>[...writePorts, ...readPorts];
    if (allPorts.any((port) => port.addrWidth != addrWidth) ||
        !rohdPayloadsCompatible(allPorts.map((port) => port.data))) {
      throw ArgumentError('All memory ports must have matching shapes.');
    }

    addInput('clk', clk);
    addInput('reset', reset);
    for (var index = 0; index < writePorts.length; index++) {
      addInterface<DataPortInterface, DataPortGroup>(
        writePorts[index],
        inputTags: {DataPortGroup.control, DataPortGroup.data},
        outputTags: const {},
        uniquify: (original) => 'write_${index}_$original',
      );
    }
    for (var index = 0; index < readPorts.length; index++) {
      addInterface<SynchronousReadDataPortInterface, DataPortGroup>(
        readPorts[index],
        inputTags: {DataPortGroup.control},
        outputTags: {DataPortGroup.data},
        uniquify: (original) => 'read_${index}_$original',
      );
    }
  }
}

/// Creates a capability-aware external generalized multi-port macro binding.
MultiPortSynchronousMemoryFunctor externalMultiPortMemoryFunctor({
  required String definitionName,
  required SynchronousMemoryCapabilities capabilities,
  String? identity,
  Map<String, String>? parameters,
}) =>
    MultiPortSynchronousMemoryFunctor(
      identity: identity ?? definitionName,
      capabilities: capabilities,
      build: ({
        required clk,
        required reset,
        required writePorts,
        required readPorts,
        required entryCount,
        required readLatency,
        required writeLatency,
        required readUnderWrite,
        required bankConflictPolicy,
        required bankCount,
        required bankMapping,
        required name,
      }) {
        if (writeLatency != 0) {
          throw ArgumentError(
            'External generalized memory adapter requires zero write latency.',
          );
        }
        ExternalMultiPortSynchronousMemory(
          clk: clk,
          reset: reset,
          writePorts: writePorts,
          readPorts: readPorts,
          entryCount: entryCount,
          readLatency: readLatency,
          bankConflictPolicy: bankConflictPolicy,
          readUnderWrite: readUnderWrite,
          definitionName: definitionName,
          parameters: {
            'BANK_COUNT': '$bankCount',
            'BANK_MAPPING': '"${bankMapping.name}"',
            ...?parameters,
          },
          name: name,
        );
      },
    );
