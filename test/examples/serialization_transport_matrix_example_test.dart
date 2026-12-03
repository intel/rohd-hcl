// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// serialization_transport_matrix_example_test.dart
// Tests for serialization transport matrix.
//
// 2026 October 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:test/test.dart';

import '../../example/deserialization_transport_matrix_example.dart'
    as deserialization_example;
import '../../example/serialization_transport_matrix_example.dart'
    as serialization_example;

void main() {
  test('serialization and deserialization transport examples run checked paths',
      () async {
    await serialization_example.main(noPrint: true);
    await deserialization_example.main(noPrint: true);
  });
}
