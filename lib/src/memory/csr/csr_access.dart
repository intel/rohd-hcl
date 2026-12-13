// Copyright (C) 2025-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// csr_access.dart
// Access enums and exceptions for CSRs.
//
// 2025 May 28
// Author: Max Korbel <max.korbel@intel.com>

/// Exception raised when a CSR configuration is invalid.
class CsrValidationException implements Exception {
  /// Message associated with the Exception.
  final String message;

  /// Public constructor.
  CsrValidationException(this.message);

  @override
  String toString() => message;
}

/// Definitions for various register field access patterns.
/// {@category Memory}
enum CsrFieldAccess {
  /// Register field is read only.
  readOnly,

  /// Register field can be read and written.
  readWrite,

  /// Writing 1's to the field triggers some other action,
  /// but the field itself is read only.
  writeOnesClear,

  /// Only legal values can be written
  readWriteLegal,

  /// Register field is write only; frontdoor reads always return the
  /// reset value, and backdoor reads pulse the written value for one
  /// cycle.
  writeOnly,
}

/// Definitions for various register access patterns.
/// {@category Memory}
enum CsrAccess {
  /// Register is read only.
  readOnly,

  /// Register can be read and written.
  readWrite,
}
