// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// external_register_file_test.dart
// Tests late-bound combinational register-file SystemVerilog instantiation.
//
// 2026 September 23
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _RegisterFileParent extends Module {
  _RegisterFileParent() : super(name: 'register_file_parent') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final writes = [
      for (var port = 0; port < 2; port++)
        addInterface(
          DataPortInterface(32, 6),
          inputTags: {DataPortGroup.control, DataPortGroup.data},
          outputTags: <DataPortGroup>{},
          uniquify: (original) => 'write_${port}_$original',
        )
    ];
    final reads = [
      for (var port = 0; port < 4; port++)
        addInterface(
          DataPortInterface(32, 6),
          inputTags: {DataPortGroup.control},
          outputTags: {DataPortGroup.data},
          uniquify: (original) => 'read_${port}_$original',
        )
    ];
    ExternalRegisterFile(
      clk: clk,
      reset: reset,
      writePorts: writes,
      readPorts: reads,
      entryCount: 64,
      readUnderWrite: RegisterFileReadUnderWrite.writeFirst,
      definitionName: 'target_register_file_4r2w',
    );
  }
}

void main() {
  test('emits parameterized external register-file instantiation', () async {
    final parent = _RegisterFileParent();
    await parent.build();

    final systemVerilog = parent.dumpSystemVerilog();

    expect(systemVerilog, contains('target_register_file_4r2w #('));
    expect(systemVerilog, contains('.DEPTH(64)'));
    expect(systemVerilog, contains('.WIDTH(32)'));
    expect(systemVerilog, contains('.WRITE_PORTS(2)'));
    expect(systemVerilog, contains('.READ_PORTS(4)'));
    expect(systemVerilog, contains('.READ_UNDER_WRITE("writeFirst")'));
    expect(systemVerilog, contains('.read_3_data('));
    expect(
      RegExp(r'module\s+target_register_file_4r2w').hasMatch(systemVerilog),
      isFalse,
    );
  });
}
