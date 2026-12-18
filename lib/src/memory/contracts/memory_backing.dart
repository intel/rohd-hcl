// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_backing.dart
// Backing policy and scoped resolution for synchronous memories.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';
import 'package:rohd_hcl/src/memory/contracts/memory_array.dart';
import 'package:rohd_hcl/src/memory/contracts/synchronous_memory.dart';
import 'package:rohd_hcl/src/memory/storage/banked_memory_layout.dart';
import 'package:rohd_hcl/src/memory/storage/logical_synchronous_memory.dart';
import 'package:rohd_hcl/src/memory/storage/memory_array_factories.dart';
import 'package:rohd_hcl/src/memory/storage/register_file.dart';
import 'package:rohd_hcl/src/models/memory/memory_model.dart';

/// Logical storage implementation selected for a memory component.
enum MemoryBacking {
  /// Simulate a sparse model and choose the implementation at output.
  ///
  /// A synchronous memory is a `LogicalSynchronousMemory`: generated
  /// SystemVerilog is synthesizable, using the configured SRAM functor or
  /// otherwise an inferable array, and a `MemoryService` can select another
  /// view. Combinational-read storage keeps its built-in flops.
  automatic,

  /// Elaborate synthesizable flop/register storage.
  flop,

  /// Use a software behavioral memory model.
  ///
  /// With a configured SRAM functor, the model is that functor's
  /// `simulationModel`: it has the same limits, latency, collision behavior
  /// and storage reset as the SRAM binding. Without one, the unrestricted
  /// sparse model is used.
  model,

  /// Stop generated RTL at the configured external SRAM boundary.
  ///
  /// The selected functor emits an instance but does not emit its module
  /// definition. The target simulation or synthesis flow supplies the
  /// compatible implementation.
  sram,
}

/// Physical technology and banking identity for a logical memory binding.
class MemoryBindingIdentity {
  /// Technology or macro family name.
  final String technology;

  /// Number of physical banks.
  final int bankCount;

  /// Flat-address mapping policy across banks.
  final MemoryBankingPolicy bankingPolicy;

  /// Creates a validated physical binding identity.
  const MemoryBindingIdentity({
    required this.technology,
    this.bankCount = 1,
    this.bankingPolicy = MemoryBankingPolicy.interleaved,
  })  : assert(technology != '', 'Technology must not be empty.'),
        assert(bankCount > 0, 'Bank count must be positive.');

  /// Stable serialized identity used in manifests and diagnostics.
  String get identity =>
      '$technology;banks=$bankCount;mapping=${bankingPolicy.name}';
}

/// Selects a memory backing without changing the logical component.
///
/// Synchronous and combinational-read components resolve this policy through
/// their respective functors and reject incompatible SRAM bindings.
class MemoryConfiguration {
  /// The requested physical or simulation backing.
  final MemoryBacking backing;

  /// Optional external SRAM boundary used when [backing] is
  /// [MemoryBacking.sram], and modeled when it is [MemoryBacking.model].
  final SynchronousMemoryFunctor? sramFunctor;

  /// Optional physical technology and banking identity.
  final MemoryBindingIdentity? binding;

  /// Creates a memory configuration.
  const MemoryConfiguration({
    this.backing = MemoryBacking.automatic,
    this.sramFunctor,
    this.binding,
  }) : assert(
          backing != MemoryBacking.sram || sramFunctor != null,
          'An SRAM backing requires a configured SRAM functor.',
        );

  /// Default configuration: [MemoryBacking.automatic] without an SRAM.
  static const defaultConfiguration = MemoryConfiguration();

  SynchronousMemoryFunctor get _modelFunctor =>
      sramFunctor?.simulationModel ?? synchronousMemoryModelFunctor;

  /// Stable identity of the selected implementation when known.
  String get implementationIdentity => switch (backing) {
        MemoryBacking.automatic => sramFunctor?.identity ?? 'registers',
        MemoryBacking.flop => synchronousRegisterFileFunctor.identity,
        MemoryBacking.model => _modelFunctor.identity,
        MemoryBacking.sram => sramFunctor!.identity,
      };

  /// Stable identity combining the selected implementation and binding.
  String get configurationIdentity => [
        implementationIdentity,
        if (binding != null) binding!.identity,
      ].join(';');

  /// Resolves this policy to an implementation after capability checking.
  SynchronousMemoryBinding resolve(SynchronousMemoryRequest request) =>
      selectFunctor(request).resolve(request);

  /// The implementation this policy selects, before capability checking.
  SynchronousMemoryFunctor get functor => switch (backing) {
        MemoryBacking.automatic =>
          logicalSynchronousMemoryFunctor(sramFunctor: sramFunctor),
        MemoryBacking.flop => synchronousRegisterFileFunctor,
        MemoryBacking.model => _modelFunctor,
        MemoryBacking.sram => sramFunctor!,
      };

  /// Selects the implementation for [request] after capability checking.
  SynchronousMemoryFunctor selectFunctor(SynchronousMemoryRequest request) {
    final functor = this.functor;
    if (!functor.capabilities.supports(request)) {
      throw ArgumentError(
          'Memory backing ${functor.identity} does not support the request.');
    }
    return functor;
  }

  /// Selects a combinational-read register-file implementation.
  ///
  /// A synchronous SRAM binding cannot satisfy this interface without changing
  /// the component's read timing. Use a compatible register-file functor
  /// directly when an external asynchronous-read implementation is needed.
  RegisterFileFunctor selectRegisterFileFunctor() => switch (backing) {
        MemoryBacking.automatic when sramFunctor == null =>
          flopRegisterFileFunctor,
        MemoryBacking.flop => flopRegisterFileFunctor,
        MemoryBacking.model => registerFileModelFunctor,
        MemoryBacking.automatic || MemoryBacking.sram => throw UnsupportedError(
            'A synchronous SRAM binding cannot provide combinational '
            'register-file reads.'),
      };

  /// Selects the corresponding typed, combinational-read array factory.
  ///
  /// As with [selectRegisterFileFunctor], synchronous SRAM is incompatible.
  /// Array consumers still validate their own port and collision requirements.
  MemoryArrayFunctor<T> selectRegisterFileArray<T extends Logic>() {
    selectRegisterFileFunctor();
    return backing == MemoryBacking.model
        ? registerFileModelArray<T>()
        : registerFileArray<T>();
  }
}

/// Provides a scoped default [MemoryConfiguration] during elaboration.
abstract final class MemoryConfigurationScope {
  static final Object _zoneKey = Object();

  /// The configuration active in the current Dart zone.
  static MemoryConfiguration get current =>
      Zone.current[_zoneKey] as MemoryConfiguration? ??
      MemoryConfiguration.defaultConfiguration;

  /// Runs [body] with [configuration] as the scoped default.
  static T run<T>(MemoryConfiguration configuration, T Function() body) =>
      runZoned(body, zoneValues: {_zoneKey: configuration});
}

/// Resolves an optional component override against the active scope.
MemoryConfiguration resolveMemoryConfiguration(
        [MemoryConfiguration? configuration]) =>
    configuration ?? MemoryConfigurationScope.current;

/// Builds a synchronous memory on the given ports, using
/// [memoryConfiguration] or otherwise the active [MemoryConfigurationScope].
///
/// By default the memory simulates as a sparse model, whatever its depth,
/// and generates synthesizable SystemVerilog: the configured SRAM functor
/// through a `MemoryService`, and otherwise an inferable array. Read data
/// and `valid` follow an enabled read by [readLatency] cycles, and a read of
/// a word written in the same cycle follows [readUnderWrite], which
/// defaults to returning the stored word. State an
/// [access] promise when an implementation with fewer ports should serve
/// the memory.
///
/// With [readClk] and [readReset], the read ports are sampled on that clock
/// and [clk] and [reset] serve the write ports. The clocks need no
/// relation, so [readUnderWrite] is then
/// [SynchronousRamReadUnderWrite.undefined]: the client must not sample a
/// read while a write to its word is enabled, and simulation returns
/// unknown data when it does.
///
/// The returned binding provides the memory's logical `contents` and
/// describes the rules its client must respect.
SynchronousMemoryBinding configuredSynchronousMemory(
  Logic clk,
  Logic reset,
  List<DataPortInterface> writePorts,
  List<SynchronousReadDataPortInterface> readPorts, {
  required int entryCount,
  required String name,
  int readLatency = 1,
  SynchronousRamReadUnderWrite? readUnderWrite,
  SynchronousMemoryAccess access = const SynchronousMemoryAccess.unrestricted(),
  MemoryConfiguration? memoryConfiguration,
  Logic? readClk,
  Logic? readReset,
}) =>
    resolveMemoryConfiguration(memoryConfiguration).functor(
        clk: clk,
        reset: reset,
        writePorts: writePorts,
        readPorts: readPorts,
        entryCount: entryCount,
        readLatency: readLatency,
        readUnderWrite: readUnderWrite ??
            (readClk == null
                ? SynchronousRamReadUnderWrite.readFirst
                : SynchronousRamReadUnderWrite.undefined),
        access: access,
        readClk: readClk,
        readReset: readReset,
        name: name);

/// Resolves a combinational-read storage choice for a component.
///
/// An explicit [memoryConfiguration] or [implementation] wins. Otherwise a
/// scoped [MemoryBacking.flop] or [MemoryBacking.model] selects the
/// corresponding register file. Returns null, preserving the component's
/// built-in storage, for an automatic scope or an SRAM scope, which cannot
/// provide combinational reads.
RegisterFileFunctor? resolveRegisterFileImplementation({
  MemoryConfiguration? memoryConfiguration,
  RegisterFileFunctor? implementation,
}) {
  if (memoryConfiguration != null && implementation != null) {
    throw ArgumentError(
        'Specify either a memory configuration or a register-file functor.');
  }
  if (memoryConfiguration != null || implementation != null) {
    return memoryConfiguration?.selectRegisterFileFunctor() ?? implementation;
  }
  final scoped = MemoryConfigurationScope.current;
  return switch (scoped.backing) {
    MemoryBacking.flop ||
    MemoryBacking.model =>
      scoped.selectRegisterFileFunctor(),
    MemoryBacking.automatic || MemoryBacking.sram => null,
  };
}

/// Builds a combinational-read register file using the resolved storage.
///
/// Uses [resolveRegisterFileImplementation] with [memoryConfiguration] and
/// [implementation], falling back to a [RegisterFile] with
/// [RegisterFileReadUnderWrite.readFirst] behavior when neither an explicit
/// choice nor a flop or model scope applies.
Memory configuredRegisterFile(
  Logic clk,
  Logic reset,
  List<DataPortInterface> writePorts,
  List<DataPortInterface> readPorts, {
  required int entryCount,
  required String name,
  MemoryConfiguration? memoryConfiguration,
  RegisterFileFunctor? implementation,
}) {
  final functor = resolveRegisterFileImplementation(
      memoryConfiguration: memoryConfiguration, implementation: implementation);
  if (functor == null) {
    return RegisterFile(clk, reset, writePorts, readPorts,
        entryCount: entryCount, name: name);
  }
  return functor(
    clk: clk,
    reset: reset,
    writePorts: writePorts,
    readPorts: readPorts,
    entryCount: entryCount,
    readUnderWrite: RegisterFileReadUnderWrite.readFirst,
    name: name,
  ).memory;
}
