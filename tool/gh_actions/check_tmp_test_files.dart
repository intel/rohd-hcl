// Copyright (C) 2022-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// check_tmp_test_files.dart
// Reports VCD files unexpectedly left in the repository root.
//
// 2022 October 12
// Author: Chykon and Copilot

import 'dart:io';

void main() {
  if (Directory.current
      .listSync(followLinks: false)
      .any((entry) => entry.path.endsWith('.vcd'))) {
    stderr.writeln('Failure: VCD files found in the root directory!');
    exitCode = 1;
  } else {
    stdout.writeln('Success: no VCD files found in the root directory!');
  }
}
