// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// icarus_policy_fixture.dart
// Fixture for isolated Icarus backend policy tests.
//
// 2026 December 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

enum _ProbeMode { zero, one }

class _Probe extends Module {
  _Probe() {
    final input = addInput('value', Logic());
    final mode = LogicEnum<_ProbeMode>(_ProbeMode.values)..gets(input);
    addOutput('out') <= mode;
  }
}

void main() {
  test('optional comparison continues subsequent assertions', () async {
    assert(
      Platform.environment['ICARUS_POLICY_ASSERT'] != '1',
      'intentional policy fixture assertion',
    );
    final dut = _Probe();
    await dut.build();
    SimCompare.checkIverilogVector(
      dut,
      [
        Vector({'value': 0}, {'out': 0})
      ],
      buildOnly: Platform.environment['ICARUS_POLICY_BUILD_ONLY'] == '1',
      iverilogExtraArgs: const ['-Wall'],
    );
    File(Platform.environment['ICARUS_POLICY_MARKER']!).writeAsStringSync('ok');
    expect(Platform.environment['ICARUS_POLICY_FAIL'], isNot('1'));
  });

  test('direct checks honor required policy', () {
    if (!SimCompare.canRunIcarus()) {
      return;
    }
  });
}
