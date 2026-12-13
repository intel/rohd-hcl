// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// uncached_memory_payload_test.dart
// Tests for uncached memory payload.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('uncached payloads retain caller metadata and beat geometry', () {
    final metadata = GenerationalTag(tagWidth: 4, generationWidth: 2);
    final request = UncachedMemoryReadRequest(
      metadata,
      addressWidth: 64,
      byteCount: 8,
    );
    final response = UncachedMemoryReadResponse(
      metadata.clone(name: 'responseMetadata'),
      addressWidth: 64,
      byteCount: 8,
      dataWidth: 64,
    );
    final write = UncachedMemoryWriteRequest(
      metadata.clone(name: 'writeMetadata'),
      addressWidth: 64,
      dataWidth: 64,
    );

    expect(request.metadata, isA<GenerationalTag>());
    expect(request.access.address.width, 64);
    expect(request.access.byteEnable.width, 8);
    expect(response.metadata, isA<GenerationalTag>());
    expect(response.access.address.width, 64);
    expect(response.access.byteEnable.width, 8);
    expect(response.data.width, 64);
    expect(write.metadata, isA<GenerationalTag>());
    expect(write.access.byteEnable.width, 8);
    expect(write.data.width, 64);
    expect(request.clone(), isA<UncachedMemoryReadRequest<GenerationalTag>>());
    expect(
        response.clone(), isA<UncachedMemoryReadResponse<GenerationalTag>>());
    expect(write.clone(), isA<UncachedMemoryWriteRequest<GenerationalTag>>());
  });
}
