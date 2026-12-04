// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_read_data_port_test.dart
// Tests for Protected Read Data Port.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('preserves typed decoder status fields when cloned', () {
    final port = ProtectedSynchronousReadDataPortInterface(
      32,
      8,
      syndromeWidth: 5,
      correctionCountWidth: 2,
    );
    final clone = port.clone();

    expect(clone.dataWidth, 32);
    expect(clone.addrWidth, 8);
    expect(clone.syndrome.width, 5);
    expect(clone.correctionCount.width, 2);
  });
}
