// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_port_synchronous_memory_binding.dart
// Capability-aware bindings for generalized synchronous memories.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Builds a generalized multi-port synchronous memory.
typedef MultiPortSynchronousMemoryBuilder = void Function({
  required Logic clk,
  required Logic reset,
  required List<DataPortInterface> writePorts,
  required List<SynchronousReadDataPortInterface> readPorts,
  required int entryCount,
  required int readLatency,
  required int writeLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
  required SynchronousMemoryBankConflictPolicy bankConflictPolicy,
  required int bankCount,
  required SynchronousMemoryBankMapping bankMapping,
  required String name,
});

/// A resolved generalized multi-port memory binding.
class MultiPortSynchronousMemoryBinding {
  /// Functor that owns this binding.
  final MultiPortSynchronousMemoryFunctor implementation;

  /// Request resolved by this binding.
  final SynchronousMemoryRequest request;

  /// Effective implementation contract.
  final SynchronousMemoryContract contract;

  MultiPortSynchronousMemoryBinding._(
    this.implementation,
    this.request,
    this.contract,
  );

  /// Stable implementation identity.
  String get identity => implementation.identity;

  /// Instantiates the binding on ports matching [request].
  void instantiate({
    required Logic clk,
    required Logic reset,
    required List<DataPortInterface> writePorts,
    required List<SynchronousReadDataPortInterface> readPorts,
    required String name,
  }) {
    final actual = SynchronousMemoryRequest.fromPorts(
      writePorts: writePorts,
      readPorts: readPorts,
      entryCount: request.entryCount,
      readLatency: request.readLatency,
      writeLatency: request.writeLatency,
      readUnderWrite: request.readUnderWrite,
      requiredResetBehavior: request.requiredResetBehavior,
      protectedPartialWritePolicy: request.protectedPartialWritePolicy,
      bankConflictPolicy: request.bankConflictPolicy,
      bankCount: request.bankCount,
      bankMapping: request.bankMapping,
    );
    if (!_sameShape(actual, request)) {
      throw ArgumentError(
        'Bound multi-port memory ports do not match the resolved request.',
      );
    }
    implementation._build(
      clk: clk,
      reset: reset,
      writePorts: writePorts,
      readPorts: readPorts,
      entryCount: request.entryCount,
      readLatency: contract.readLatency,
      writeLatency: contract.writeLatency,
      readUnderWrite: contract.readUnderWrite,
      bankConflictPolicy: contract.bankConflictPolicy,
      bankCount: contract.bankCount,
      bankMapping: contract.bankMapping,
      name: name,
    );
  }

  static bool _sameShape(
    SynchronousMemoryRequest left,
    SynchronousMemoryRequest right,
  ) {
    if (left.dataWidth != right.dataWidth ||
        left.addrWidth != right.addrWidth ||
        left.entryCount != right.entryCount ||
        left.writePortCount != right.writePortCount ||
        left.readPortCount != right.readPortCount ||
        left.protectedPartialWritePolicy != right.protectedPartialWritePolicy ||
        left.bankConflictPolicy != right.bankConflictPolicy ||
        left.bankCount != right.bankCount ||
        left.bankMapping != right.bankMapping ||
        left.maskedWritePorts.length != right.maskedWritePorts.length) {
      return false;
    }
    for (var index = 0; index < left.maskedWritePorts.length; index++) {
      if (left.maskedWritePorts[index] != right.maskedWritePorts[index]) {
        return false;
      }
    }
    return true;
  }
}

/// Capability-aware generalized multi-port memory implementation.
class MultiPortSynchronousMemoryFunctor {
  final MultiPortSynchronousMemoryBuilder _build;

  /// Stable implementation identity.
  final String identity;

  /// Static capabilities available before elaboration.
  final SynchronousMemoryCapabilities capabilities;

  /// Creates a generalized multi-port implementation descriptor.
  const MultiPortSynchronousMemoryFunctor({
    required this.identity,
    required this.capabilities,
    required MultiPortSynchronousMemoryBuilder build,
  }) : _build = build;

  /// Resolves [request] without instantiating hardware.
  MultiPortSynchronousMemoryBinding resolve(SynchronousMemoryRequest request) {
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(identity)) {
      throw ArgumentError.value(
        identity,
        'identity',
        'Must be a valid SystemVerilog identifier fragment.',
      );
    }
    final incompatibility = capabilities.incompatibilityReason(request);
    if (incompatibility != null) {
      throw ArgumentError('Memory implementation $identity $incompatibility.');
    }
    final contract = SynchronousMemoryContract(
      readLatency: request.readLatency,
      writeLatency: capabilities.writeLatency,
      readUnderWrite: request.readUnderWrite,
      bankConflictPolicy: request.bankConflictPolicy,
      bankCount: request.bankCount,
      bankMapping: request.bankMapping,
      resetBehavior: capabilities.resetBehavior,
      implementationKind: capabilities.implementationKind,
    );
    return MultiPortSynchronousMemoryBinding._(this, request, contract);
  }

  /// Instantiates an exact generalized multi-port request.
  MultiPortSynchronousMemoryBinding call({
    required Logic clk,
    required Logic reset,
    required List<DataPortInterface> writePorts,
    required List<SynchronousReadDataPortInterface> readPorts,
    required int entryCount,
    required int readLatency,
    required SynchronousRamReadUnderWrite readUnderWrite,
    required String name,
    int writeLatency = 0,
    SynchronousMemoryResetBehavior requiredResetBehavior =
        SynchronousMemoryResetBehavior.none,
    SynchronousMemoryBankConflictPolicy bankConflictPolicy =
        SynchronousMemoryBankConflictPolicy.disallow,
    int bankCount = 1,
    SynchronousMemoryBankMapping bankMapping =
        SynchronousMemoryBankMapping.lowAddressBits,
    ProtectedPartialWritePolicy protectedPartialWritePolicy =
        ProtectedPartialWritePolicy.none,
  }) {
    final request = SynchronousMemoryRequest.fromPorts(
      writePorts: writePorts,
      readPorts: readPorts,
      entryCount: entryCount,
      readLatency: readLatency,
      writeLatency: writeLatency,
      readUnderWrite: readUnderWrite,
      requiredResetBehavior: requiredResetBehavior,
      protectedPartialWritePolicy: protectedPartialWritePolicy,
      bankConflictPolicy: bankConflictPolicy,
      bankCount: bankCount,
      bankMapping: bankMapping,
    );
    final binding = resolve(request)
      ..instantiate(
        clk: clk,
        reset: reset,
        writePorts: writePorts,
        readPorts: readPorts,
        name: name,
      );
    return binding;
  }
}

/// Functor for the portable generalized multi-port register-backed memory.
void multiPortSynchronousMemoryBuilder({
  required Logic clk,
  required Logic reset,
  required List<DataPortInterface> writePorts,
  required List<SynchronousReadDataPortInterface> readPorts,
  required int entryCount,
  required int readLatency,
  required int writeLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
  required SynchronousMemoryBankConflictPolicy bankConflictPolicy,
  required int bankCount,
  required SynchronousMemoryBankMapping bankMapping,
  required String name,
  RegisterFileFunctor? storageImplementation,
}) {
  if (writeLatency != 0 ||
      bankCount != 1 ||
      bankMapping != SynchronousMemoryBankMapping.lowAddressBits) {
    throw ArgumentError(
      'The flat multi-port register backing supports zero write latency and '
      'one low-address-bit bank only.',
    );
  }
  MultiPortSynchronousMemory(
    clk: clk,
    reset: reset,
    writePorts: writePorts,
    readPorts: readPorts,
    entryCount: entryCount,
    readLatency: readLatency,
    conflictPolicy: bankConflictPolicy,
    readUnderWrite: readUnderWrite,
    storageImplementation: storageImplementation,
    name: name,
  );
}

/// Capability declaration for the portable generalized multi-port backing.
const multiPortSynchronousMemoryFunctor = MultiPortSynchronousMemoryFunctor(
  identity: 'multi_port_registers',
  capabilities: SynchronousMemoryCapabilities.immutable(
    supportsMaskedWrites: true,
    supportedReadUnderWrite: {
      SynchronousRamReadUnderWrite.readFirst,
      SynchronousRamReadUnderWrite.writeFirst,
      SynchronousRamReadUnderWrite.noChange,
    },
    supportedBankConflictPolicies: {
      SynchronousMemoryBankConflictPolicy.disallow,
      SynchronousMemoryBankConflictPolicy.lowestPortWins,
      SynchronousMemoryBankConflictPolicy.stall,
    },
    maximumBankCount: 1,
    resetBehavior: SynchronousMemoryResetBehavior.clearToZero,
    implementationKind: SynchronousMemoryImplementationKind.synthesizable,
  ),
  build: multiPortSynchronousMemoryBuilder,
);

/// Generalized multi-port memory with simulation-only sparse word storage.
///
/// The built-in backing connects actual ports without per-entry elaboration.
/// Uniform reset clears overrides and installs an implicit zero word.
const multiPortSynchronousMemoryModelFunctor =
    MultiPortSynchronousMemoryFunctor(
  identity: 'multi_port_model',
  capabilities: SynchronousMemoryCapabilities.immutable(
    supportsMaskedWrites: true,
    supportedReadUnderWrite: {
      SynchronousRamReadUnderWrite.readFirst,
      SynchronousRamReadUnderWrite.writeFirst,
      SynchronousRamReadUnderWrite.noChange,
    },
    supportedBankConflictPolicies: {
      SynchronousMemoryBankConflictPolicy.disallow,
      SynchronousMemoryBankConflictPolicy.lowestPortWins,
      SynchronousMemoryBankConflictPolicy.stall,
    },
    maximumBankCount: 1,
    resetBehavior: SynchronousMemoryResetBehavior.clearToZero,
    implementationKind: SynchronousMemoryImplementationKind.simulationOnly,
  ),
  build: _multiPortSynchronousMemoryModelBuilder,
);

void _multiPortSynchronousMemoryModelBuilder({
  required Logic clk,
  required Logic reset,
  required List<DataPortInterface> writePorts,
  required List<SynchronousReadDataPortInterface> readPorts,
  required int entryCount,
  required int readLatency,
  required int writeLatency,
  required SynchronousRamReadUnderWrite readUnderWrite,
  required SynchronousMemoryBankConflictPolicy bankConflictPolicy,
  required int bankCount,
  required SynchronousMemoryBankMapping bankMapping,
  required String name,
}) =>
    multiPortSynchronousMemoryBuilder(
      clk: clk,
      reset: reset,
      writePorts: writePorts,
      readPorts: readPorts,
      entryCount: entryCount,
      readLatency: readLatency,
      writeLatency: writeLatency,
      readUnderWrite: readUnderWrite,
      bankConflictPolicy: bankConflictPolicy,
      bankCount: bankCount,
      bankMapping: bankMapping,
      name: name,
      storageImplementation: registerFileModelFunctor,
    );
