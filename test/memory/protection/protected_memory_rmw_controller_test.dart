// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_memory_rmw_controller_test.dart
// Tests for Protected Memory Rmw Controller.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('builds a one-entry ready/valid RMW controller', () async {
    final codec = ProtectionCodec<Logic, Logic>(
      identity: 'identity',
      logicalWidth: 8,
      protectedWidth: 8,
      encode: (input) => input,
      decode: (input) => input,
    );
    final layout = ProtectedMemoryLayout(
      laneCodec: codec,
      laneCount: 4,
      partialWritePolicy: ProtectedPartialWritePolicy.readModifyWrite,
    );
    final request = ProtectedMemoryWriteRequest(
      dataWidth: 32,
      addrWidth: 4,
      laneCount: 4,
    );
    final controller = ProtectedMemoryRmwController(
      clk: Logic(),
      reset: Logic(),
      request: ReadyValidInterface(request),
      memoryRead: SynchronousReadDataPortInterface(32, 4),
      memoryWrite: DataPortInterface(32, 4),
      layout: layout,
      readLatency: 1,
    );

    await controller.build();
    expect(controller.request.data.data.width, 32);
  });
}
