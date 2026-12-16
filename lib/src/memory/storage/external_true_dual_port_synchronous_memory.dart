// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// external_true_dual_port_synchronous_memory.dart
// Late-bound true dual-port synchronous memory adapter.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A true dual-port synchronous memory implemented by an external macro.
///
/// The generated SystemVerilog instantiates [definitionName] and leaves its
/// implementation to the target technology flow.
class ExternalTrueDualPortSynchronousMemory
    extends ExternalSystemVerilogModule {
  /// Number of addressable words.
  final int entryCount;

  /// Stored word width.
  final int dataWidth;

  /// Address width.
  final int addrWidth;

  /// Read response latency.
  final int readLatency;

  /// Same-address write conflict policy.
  final TrueDualPortWriteConflictPolicy writeConflictPolicy;

  /// Read/write collision behavior.
  final SynchronousRamReadUnderWrite readUnderWrite;

  /// Creates a late-bound true dual-port memory instance.
  ExternalTrueDualPortSynchronousMemory({
    required Logic clk,
    required Logic reset,
    required List<TrueDualPortMemoryPort> ports,
    required this.entryCount,
    required super.definitionName,
    this.readLatency = 1,
    this.writeConflictPolicy = TrueDualPortWriteConflictPolicy.disallow,
    this.readUnderWrite = SynchronousRamReadUnderWrite.readFirst,
    Map<String, String>? parameters,
    super.name = 'external_true_dual_port_synchronous_memory',
  })  : dataWidth = ports.isEmpty ? 0 : ports.first.dataWidth,
        addrWidth = ports.isEmpty ? 0 : ports.first.addrWidth,
        super(parameters: {
          'DEPTH': '$entryCount',
          'WIDTH': '${ports.isEmpty ? 0 : ports.first.dataWidth}',
          'ADDR_WIDTH': '${ports.isEmpty ? 0 : ports.first.addrWidth}',
          'READ_LATENCY': '$readLatency',
          'WRITE_CONFLICT_POLICY': '"${writeConflictPolicy.name}"',
          'READ_UNDER_WRITE': '"${readUnderWrite.systemVerilogParameter}"',
          ...?parameters,
        }) {
    if (ports.length != 2) {
      throw ArgumentError('Exactly two true dual-port memory ports required.');
    }
    if (entryCount < 1 || dataWidth < 1 || addrWidth < 1 || readLatency < 1) {
      throw ArgumentError('Memory geometry and latency must be positive.');
    }
    if ((BigInt.one << addrWidth) < BigInt.from(entryCount)) {
      throw ArgumentError('Address width cannot represent memory entry count.');
    }
    if (ports.any((port) => port.addrWidth != addrWidth)) {
      throw ArgumentError(
          'All true dual-port ports must have matching address widths.');
    }
    if (!rohdPayloadsCompatible([
      for (final port in ports) ...[port.writeData, port.readData],
    ])) {
      throw ArgumentError(
          'All true dual-port ports must share one payload schema.');
    }
    final maskWidths = ports.map((port) => port.maskWidth).toSet();
    if (maskWidths.length != 1) {
      throw ArgumentError('All true dual-port ports must have matching masks.');
    }

    addInput('clk', clk);
    addInput('reset', reset);
    for (var index = 0; index < 2; index++) {
      addInterface(
        ports[index],
        inputTags: {
          TrueDualPortMemoryGroup.request,
          TrueDualPortMemoryGroup.writeData,
        },
        outputTags: {TrueDualPortMemoryGroup.response},
        uniquify: (original) => '${original}_$index',
      );
    }
  }
}

/// A late-bound external true dual-port memory implementation.
class TrueDualPortMemoryFunctor {
  /// Stable implementation identity.
  final String identity;

  /// Builds the external memory module.
  final Module Function({
    required Logic clk,
    required Logic reset,
    required List<TrueDualPortMemoryPort> ports,
    required int entryCount,
    required int readLatency,
    required TrueDualPortWriteConflictPolicy writeConflictPolicy,
    required SynchronousRamReadUnderWrite readUnderWrite,
    required String name,
  }) build;

  /// Creates an external true dual-port implementation descriptor.
  const TrueDualPortMemoryFunctor({
    required this.identity,
    required this.build,
  });

  /// Instantiates the external implementation.
  Module call({
    required Logic clk,
    required Logic reset,
    required List<TrueDualPortMemoryPort> ports,
    required int entryCount,
    required int readLatency,
    required TrueDualPortWriteConflictPolicy writeConflictPolicy,
    required SynchronousRamReadUnderWrite readUnderWrite,
    required String name,
  }) =>
      build(
        clk: clk,
        reset: reset,
        ports: ports,
        entryCount: entryCount,
        readLatency: readLatency,
        writeConflictPolicy: writeConflictPolicy,
        readUnderWrite: readUnderWrite,
        name: name,
      );
}

/// True dual-port memory with simulation-only sparse word storage.
///
/// Port arbitration and read pipelines remain structural, but word storage
/// does not elaborate per-entry signals, write conditions, or read cases.
const trueDualPortMemoryModelFunctor = TrueDualPortMemoryFunctor(
  identity: 'trueDualPortModel',
  build: _buildTrueDualPortMemoryModel,
);

Module _buildTrueDualPortMemoryModel({
  required Logic clk,
  required Logic reset,
  required List<TrueDualPortMemoryPort> ports,
  required int entryCount,
  required int readLatency,
  required TrueDualPortWriteConflictPolicy writeConflictPolicy,
  required SynchronousRamReadUnderWrite readUnderWrite,
  required String name,
}) =>
    TrueDualPortSynchronousMemory(
      clk: clk,
      reset: reset,
      ports: ports,
      entryCount: entryCount,
      readLatency: readLatency,
      writeConflictPolicy: writeConflictPolicy,
      readUnderWrite: readUnderWrite,
      storageImplementation: registerFileModelFunctor,
      name: name,
    );

/// Creates a descriptor for an external true dual-port macro.
TrueDualPortMemoryFunctor externalTrueDualPortMemoryFunctor({
  required String definitionName,
  String? identity,
  int? maskWidth,
  Map<String, String>? parameters,
}) =>
    TrueDualPortMemoryFunctor(
      identity: identity ?? definitionName,
      build: ({
        required clk,
        required reset,
        required ports,
        required entryCount,
        required readLatency,
        required writeConflictPolicy,
        required readUnderWrite,
        required name,
      }) {
        if (maskWidth != null &&
            ports.any((port) => port.maskWidth != maskWidth)) {
          throw ArgumentError(
              'External macro mask width does not match ports.');
        }
        return ExternalTrueDualPortSynchronousMemory(
          clk: clk,
          reset: reset,
          ports: ports,
          entryCount: entryCount,
          readLatency: readLatency,
          writeConflictPolicy: writeConflictPolicy,
          readUnderWrite: readUnderWrite,
          definitionName: definitionName,
          parameters: parameters,
          name: name,
        );
      },
    );
