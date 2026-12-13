// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_memory_policy_test.dart
// Tests for Protected Memory Policy.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('selects independent protected lanes for masked writes', () {
    final request = SynchronousMemoryRequest(
      dataWidth: 64,
      addrWidth: 4,
      entryCount: 16,
      writePortCount: 1,
      readPortCount: 1,
      maskedWritePorts: const [true],
      readLatency: 1,
      readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
      protectedPartialWritePolicy: ProtectedPartialWritePolicy.independentLanes,
    );

    expect(request.protectedPartialWritePolicy,
        ProtectedPartialWritePolicy.independentLanes);

    final binding = synchronousRegisterFileFunctor.resolve(request);
    expect(binding.request.protectedPartialWritePolicy,
        ProtectedPartialWritePolicy.independentLanes);
  });

  test('rejects a protected partial-write policy without masks', () {
    expect(
      () => SynchronousMemoryRequest(
        dataWidth: 64,
        addrWidth: 4,
        entryCount: 16,
        writePortCount: 1,
        readPortCount: 1,
        maskedWritePorts: const [false],
        readLatency: 1,
        readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
        protectedPartialWritePolicy:
            ProtectedPartialWritePolicy.readModifyWrite,
      ),
      throwsArgumentError,
    );
  });

  test('keeps unprotected requests backward compatible', () {
    final request = SynchronousMemoryRequest(
      dataWidth: 32,
      addrWidth: 2,
      entryCount: 4,
      writePortCount: 1,
      readPortCount: 1,
      maskedWritePorts: const [false],
      readLatency: 1,
      readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
    );

    expect(
        request.protectedPartialWritePolicy, ProtectedPartialWritePolicy.none);
  });
}
