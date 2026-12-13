// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// legacy_names.dart
// Resolution of configuration values given by deprecated parameter names.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Resolves a required value given by its [name] or deprecated [legacyName].
///
/// Exactly one of [value] and [legacy] must be non-null.
T resolveRenamedArgument<T extends Object>(
    T? value, T? legacy, String name, String legacyName) {
  if (value != null && legacy != null) {
    throw ArgumentError('Specify $name or its deprecated former name '
        '$legacyName, not both.');
  }
  final resolved = value ?? legacy;
  if (resolved == null) {
    throw ArgumentError('$name is required.');
  }
  return resolved;
}

/// Resolves an address width given by `addrWidth` or `addressWidth`.
int resolveAddrWidth(int? addrWidth, int? addressWidth) =>
    resolveRenamedArgument(
        addrWidth, addressWidth, 'addrWidth', 'addressWidth');
