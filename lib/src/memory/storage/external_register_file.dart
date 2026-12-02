// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// external_register_file.dart
// Late-bound combinational-read register-file external-module adapter.
//
// 2026 September 23
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

int _externalRegisterFileDataWidth(
  List<DataPortInterface> writePorts,
  List<DataPortInterface> readPorts,
) =>
    writePorts.isNotEmpty
        ? writePorts.first.dataWidth
        : readPorts.first.dataWidth;

/// A combinational-read register file implemented outside generated RTL.
///
/// The generated wrapper instantiates [definitionName] without defining it.
/// The target flow supplies the matching macro or wrapper. This is an external
/// implementation boundary, not a generated replacement.
/// {@category Memory}
class ExternalRegisterFile extends Memory {
  /// Number of addressable register-file entries.
  final int entryCount;

  /// Same-address read/write collision behavior required of the target.
  final RegisterFileReadUnderWrite readUnderWrite;

  /// Creates an external combinational-read register-file wrapper.
  ExternalRegisterFile({
    required Logic clk,
    required Logic reset,
    required List<DataPortInterface> writePorts,
    required List<DataPortInterface> readPorts,
    required this.entryCount,
    required String definitionName,
    this.readUnderWrite = RegisterFileReadUnderWrite.readFirst,
    Map<String, String>? parameters,
    super.name = 'external_register_file',
  }) : super(
          clk,
          reset,
          writePorts,
          readPorts,
          definitionName: 'ExternalRegisterFile_WP${writePorts.length}_'
              'RP${readPorts.length}',
        ) {
    if (entryCount < 1) {
      throw ArgumentError.value(entryCount, 'entryCount', 'Must be positive.');
    }
    _ExternalRegisterFileInstance(
      clk: this.clk,
      reset: this.reset,
      writePorts: wrPorts,
      readPorts: rdPorts,
      entryCount: entryCount,
      definitionName: definitionName,
      readUnderWrite: readUnderWrite,
      parameters: parameters,
      name: '${name}_macro',
    );
  }

  @override
  int get readLatency => 0;
}

class _ExternalRegisterFileInstance extends ExternalSystemVerilogModule {
  _ExternalRegisterFileInstance({
    required Logic clk,
    required Logic reset,
    required List<DataPortInterface> writePorts,
    required List<DataPortInterface> readPorts,
    required int entryCount,
    required RegisterFileReadUnderWrite readUnderWrite,
    required super.definitionName,
    Map<String, String>? parameters,
    super.name = 'external_register_file_instance',
  }) : super(parameters: {
          'DEPTH': '$entryCount',
          'WIDTH': '${_externalRegisterFileDataWidth(writePorts, readPorts)}',
          'WRITE_PORTS': '${writePorts.length}',
          'READ_PORTS': '${readPorts.length}',
          'READ_UNDER_WRITE': '"${readUnderWrite.name}"',
          ...?parameters,
        }) {
    addInput('clk', clk);
    addInput('reset', reset);
    for (var index = 0; index < writePorts.length; index++) {
      addInterface(
        writePorts[index],
        inputTags: {DataPortGroup.control, DataPortGroup.data},
        outputTags: <DataPortGroup>{},
        uniquify: (original) => 'write_${index}_$original',
      );
    }
    for (var index = 0; index < readPorts.length; index++) {
      addInterface(
        readPorts[index],
        inputTags: {DataPortGroup.control},
        outputTags: {DataPortGroup.data},
        uniquify: (original) => 'read_${index}_$original',
      );
    }
  }
}

/// Creates an external combinational-read register-file implementation.
///
/// The generated RTL instantiates [definitionName] but does not define it.
/// A target simulation or synthesis flow must supply the compatible module.
RegisterFileFunctor externalRegisterFileFunctor({
  required String definitionName,
  required Set<RegisterFileReadUnderWrite> supportedReadUnderWrite,
  String? identity,
  Map<String, String>? parameters,
}) =>
    RegisterFileFunctor(
      identity ?? definitionName,
      RegisterFileCapabilities(
        readLatency: 0,
        writeLatency: 0,
        supportedReadUnderWrite: supportedReadUnderWrite,
        supportsMaskedWrites: false,
        writeConflictResolution:
            RegisterFileWriteConflictResolution.lastPortWins,
        stateTransactions: StateTransactionCapabilities.unsupported,
      ),
      ({
        required clk,
        required reset,
        required writePorts,
        required readPorts,
        required entryCount,
        required readUnderWrite,
        required resetValue,
        required name,
      }) =>
          ExternalRegisterFile(
        clk: clk,
        reset: reset,
        writePorts: writePorts,
        readPorts: readPorts,
        entryCount: entryCount,
        definitionName: definitionName,
        readUnderWrite: readUnderWrite,
        parameters: parameters,
        name: name,
      ),
    );
