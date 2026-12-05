// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_memory_write_request_test.dart
// Tests for Protected Memory Write Request.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('provides a typed ready/valid write payload', () {
    final request = ProtectedMemoryWriteRequest(
      dataWidth: 32,
      addrWidth: 8,
      laneCount: 4,
    );

    final channel = ReadyValidInterface<ProtectedMemoryWriteRequest>(request);
    expect(channel.data.addr.width, 8);
    expect(channel.data.data.width, 32);
    expect(channel.data.laneMask.width, 4);
  });

  test('clones the payload shape', () {
    final request = ProtectedMemoryWriteRequest(
      dataWidth: 16,
      addrWidth: 6,
      laneCount: 2,
    );

    final clone = request.clone(name: 'copy');
    expect(clone.name, 'copy');
    expect(clone.addr.width, 6);
    expect(clone.data.width, 16);
    expect(clone.laneMask.width, 2);
  });
}
