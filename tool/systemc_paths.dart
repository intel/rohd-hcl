// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_paths.dart
// Homebrew compiler paths for standalone SystemC harnesses.
//
// 2026 December 8
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';

/// Compiler search paths for a Homebrew SystemC installation, if present.
List<String> homebrewSystemCArguments() {
  if (!Platform.isMacOS) {
    return [];
  }
  for (final prefix in [
    '/opt/homebrew/opt/systemc',
    '/usr/local/opt/systemc'
  ]) {
    if (File('$prefix/include/systemc.h').existsSync() &&
        File('$prefix/lib/libsystemc.dylib').existsSync()) {
      return ['-I$prefix/include', '-L$prefix/lib'];
    }
  }
  return [];
}
