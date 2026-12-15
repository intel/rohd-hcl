// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// icarus_test_utils_test.dart
// Tests packed Icarus replay semantics and mismatch reporting.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick and Copilot

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart'
    show checkPackedIcarusVectors;
import 'package:test/test.dart';

class _PackedReplayProbe extends Module {
  _PackedReplayProbe() {
    final data = addInput('data', Logic(width: 4), width: 4);
    addOutput('payload', width: 4) <= data;
  }
}

enum _Mode { zero, one, two, three }

class _EnumReplayProbe extends Module {
  _EnumReplayProbe() {
    final data = addInput('data', Logic(width: 2), width: 2);
    final mode = LogicEnum<_Mode>(_Mode.values)..gets(data);
    addOutput('payload', width: 2) <= mode;
  }
}

void main() {
  test('packed replay supports enums on Icarus without enum casts', () async {
    final dut = _EnumReplayProbe();
    await dut.build();
    await checkPackedIcarusVectors(dut, [
      Vector({'data': 1}, {'payload': 1}),
      Vector({'data': 2}, {'payload': 2}),
    ]);
  });

  test('packed replay holds absent inputs and skips absent checks', () async {
    final dut = _PackedReplayProbe();
    await dut.build();
    final mixed = LogicValue.ofString('10xz');
    await checkPackedIcarusVectors(dut, [
      Vector({'data': mixed}, {}),
      Vector({}, {'payload': mixed}),
      Vector({'data': 0}, {}),
      Vector({}, {'payload': 0}),
    ]);
  });

  test('packed replay reports the step when X differs from Z', () async {
    if (!canRunIcarus()) {
      return;
    }
    final dut = _PackedReplayProbe();
    await dut.build();
    await expectLater(
      checkPackedIcarusVectors(dut, [
        Vector({'data': LogicValue.ofString('10xz')}, {}),
        Vector({}, {'payload': LogicValue.ofString('10xx')}),
      ]),
      throwsA(isA<TestFailure>().having((error) => error.toString(),
          'diagnostic', contains('step 1 payload'))),
    );
  });
}
