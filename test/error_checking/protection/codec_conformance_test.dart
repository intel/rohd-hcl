// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// codec_conformance_test.dart
// Tests for Codec Conformance.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('validates reusable framed software conformance vectors', () {
    final vector = CodecConformanceVector(
      input: [
        CodecOracleBeat(data: BigInt.from(3), start: true),
        CodecOracleBeat(data: BigInt.from(7), last: true),
      ],
      output: [
        CodecOracleBeat(data: BigInt.from(5), start: true, last: true),
      ],
      status: const CodecOracleStatus(corrected: true, iterationCount: 2),
      dataWidth: 4,
    );

    expect(vector.input, hasLength(2));
    expect(vector.output.single.last, isTrue);
    expect(vector.status.corrected, isTrue);
  });

  test('rejects malformed frame boundaries and oversized data', () {
    expect(
      () => CodecConformanceVector(
        input: [
          CodecOracleBeat(data: BigInt.from(16), start: true, last: true)
        ],
        output: [CodecOracleBeat(data: BigInt.zero, start: true, last: true)],
        status: const CodecOracleStatus(),
        dataWidth: 4,
      ),
      throwsArgumentError,
    );
    expect(
      () => CodecConformanceVector(
        input: [CodecOracleBeat(data: BigInt.zero)],
        output: [CodecOracleBeat(data: BigInt.zero, start: true, last: true)],
        status: const CodecOracleStatus(),
        dataWidth: 1,
      ),
      throwsArgumentError,
    );
  });
}
