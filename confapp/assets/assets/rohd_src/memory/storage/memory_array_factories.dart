// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_array_factories.dart
// Shared factories for addressed memory arrays.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';
import 'package:rohd_hcl/src/memory/contracts/memory_array.dart';
import 'package:rohd_hcl/src/memory/contracts/synchronous_memory.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';
import 'package:rohd_hcl/src/models/memory/memory_model.dart';

/// Adapts the fixed-valid read ports to the caller's raw array ports.
class _SynchronousRegisterFileArray<T extends Logic> extends Memory<T> {
  @override
  final int readLatency;

  _SynchronousRegisterFileArray(
      super.clk, super.reset, super.writePorts, super.readPorts,
      {required this.readLatency, required int entryCount, required super.name})
      : super(
            definitionName: 'SyncRegisterFileArray_E${entryCount}_'
                'L${readLatency}_W${writePorts.length}_R${readPorts.length}') {
    final reads = [
      for (final port in rdPorts)
        SynchronousReadDataPortInterface<T>.typed(port.data, addrWidth)
          ..en.gets(port.en)
          ..addr.gets(port.addr),
    ];
    SynchronousRegisterFile<T>(clk, reset, wrPorts, reads,
        entryCount: entryCount, readLatency: readLatency);
    for (final (i, port) in rdPorts.indexed) {
      port.data <= reads[i].data;
      if (port is SynchronousReadDataPortInterface<T>) {
        port.valid <= reads[i].valid;
      }
    }
  }
}

/// A read-first, flop-backed array with a fixed positive read latency.
MemoryArrayFunctor<T> synchronousRegisterFileArray<T extends Logic>({
  int readLatency = 1,
}) {
  if (readLatency < 1) {
    throw ArgumentError.value(readLatency, 'readLatency', 'Must be positive.');
  }
  return MemoryArrayFunctor<T>(
    identity: 'synchronousRegisterFile_L$readLatency',
    capabilities: MemoryArrayCapabilities(
      readLatency: readLatency,
      readCollision: MemoryArrayReadCollision.oldData,
      writeCollision: MemoryArrayWriteCollision.unspecified,
      supportsMaskedWrites: true,
      implementation: MemoryArrayImplementation.synthesizable,
    ),
    build: ({
      required clk,
      required reset,
      required writePorts,
      required readPorts,
      required entryCount,
      required name,
    }) =>
        _SynchronousRegisterFileArray<T>(clk, reset, writePorts, readPorts,
            entryCount: entryCount, readLatency: readLatency, name: name),
  );
}

/// Creates the zero-latency, flop-backed register-file array factory.
MemoryArrayFunctor<T> registerFileArray<T extends Logic>() =>
    MemoryArrayFunctor<T>(
      identity: 'registerFile',
      capabilities: const MemoryArrayCapabilities(
        readLatency: 0,
        readCollision: MemoryArrayReadCollision.combinational,
        writeCollision: MemoryArrayWriteCollision.unspecified,
        supportsMaskedWrites: true,
        implementation: MemoryArrayImplementation.synthesizable,
      ),
      build: ({
        required clk,
        required reset,
        required writePorts,
        required readPorts,
        required entryCount,
        required name,
      }) =>
          RegisterFile<T>(clk, reset, writePorts, readPorts,
              entryCount: entryCount, name: name),
    );

/// Creates the behavioral equivalent of [registerFileArray].
MemoryArrayFunctor<T> registerFileModelArray<T extends Logic>() =>
    _registerFileModelArray<T>('model');

MemoryArrayFunctor<T> _registerFileModelArray<T extends Logic>(
        String identity) =>
    MemoryArrayFunctor<T>(
      identity: identity,
      capabilities: const MemoryArrayCapabilities(
        readLatency: 0,
        readCollision: MemoryArrayReadCollision.combinational,
        writeCollision: MemoryArrayWriteCollision.unspecified,
        supportsMaskedWrites: true,
        implementation: MemoryArrayImplementation.simulationOnly,
      ),
      build: ({
        required clk,
        required reset,
        required writePorts,
        required readPorts,
        required entryCount,
        required name,
      }) =>
          MemoryModel<T>.registerFile(clk, reset, writePorts, readPorts,
              entryCount: entryCount, name: name),
    );

/// Former name of [registerFileModelArray].
@Deprecated('Use registerFileModelArray instead.')
MemoryArrayFunctor<T> behavioralRegisterFileArray<T extends Logic>() =>
    _registerFileModelArray<T>('behavioral');
