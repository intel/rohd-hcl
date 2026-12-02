// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// configurator_boundary.dart
// Boundary choice for components with an action core and protocol shell.
//
// 2026 November 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Boundary exposed by a component with a protocol-neutral action core and a
/// ready/valid shell.
/// {@category Component Config}
enum ConfiguratorBoundary {
  /// Explicit synchronous actions without a transport protocol.
  actions,

  /// The ready/valid attachment shell.
  readyValid,
}
