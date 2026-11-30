// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// csr_implementation.dart
// CSR implementation strategy definitions.
//
// 2026 October 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd_hcl/src/memory/contracts/memory_backing.dart';

/// Implementation of a CSR container, independent of its register map.
enum CsrImplementation {
  /// Synthesizable register and decode logic (the existing default).
  rtl,

  /// Software state with configurable hardware ports.
  software,
}

/// Elaboration policy for a CSR top or block binding.
class CsrImplementationConfiguration {
  /// Storage and execution implementation.
  final CsrImplementation implementation;

  /// Hardware-connected registers, named `block/register`.
  ///
  /// An empty set exposes none. `null` exposes all architecturally accessible
  /// registers. This does not affect software inspection or frontdoor access.
  final Set<String>? hardwareRegisters;

  /// Creates an implementation policy.
  const CsrImplementationConfiguration({
    this.implementation = CsrImplementation.rtl,
    this.hardwareRegisters,
  });

  /// Software implementation with no per-register hardware connections.
  static const software = CsrImplementationConfiguration(
    implementation: CsrImplementation.software,
    hardwareRegisters: {},
  );
}

/// Scoped construction policy for CSR tops and block bindings.
abstract final class CsrImplementationScope {
  static final Object _key = Object();

  /// Policy used when a constructor does not provide an explicit override.
  ///
  /// Without an enclosing [run], a [MemoryConfigurationScope] requesting
  /// [MemoryBacking.model] selects the software implementation with every
  /// hardware register connected, so ports match the RTL; otherwise the RTL
  /// implementation is used.
  static CsrImplementationConfiguration get current =>
      Zone.current[_key] as CsrImplementationConfiguration? ??
      (MemoryConfigurationScope.current.backing == MemoryBacking.model
          ? const CsrImplementationConfiguration(
              implementation: CsrImplementation.software)
          : const CsrImplementationConfiguration());

  /// Constructs [body] under [configuration], without changing global state.
  static T run<T>(
    CsrImplementationConfiguration configuration,
    T Function() body,
  ) =>
      runZoned(body, zoneValues: {_key: configuration});
}
