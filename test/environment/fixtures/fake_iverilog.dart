// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// fake_iverilog.dart
// Shell-independent Icarus stand-in for isolated policy tests.
//
// 2026 December 15
// Author: Desmond A. Kirkpatrick and Copilot

import 'dart:collection';
import 'dart:io';

void main(List<String> arguments) {
  final environment = Platform.environment;
  bool enabled(String flag) => environment['ICARUS_POLICY_$flag'] == '1';

  void probeFailure(String diagnostic) {
    stderr.writeln(diagnostic);
    exitCode = 1;
  }

  if (environment['ICARUS_POLICY_FAIL_COMPILE_MARKER'] case final marker?) {
    if (arguments.length != 1 || arguments.single != '-V') {
      File(marker).writeAsStringSync('called');
      probeFailure('intentional Icarus compile failure');
    }
    return;
  }

  final log = File(environment['ICARUS_TOOL_LOG']!)
    ..writeAsStringSync('${arguments.join(' ')}\n', mode: FileMode.append);

  // This fake's compile result depends on the environment, not just the input
  // source. Leave it unversioned so ROHD does not cache those results.
  if (arguments.length == 1 && arguments.single == '-V') {
    return;
  }

  final sourcePath =
      arguments.where((argument) => argument.endsWith('.sv')).lastOrNull;
  final source = sourcePath == null ? null : File(sourcePath);
  switch (source?.uri.pathSegments.last) {
    case 'hcl_packed_probe.sv':
      if (enabled('PACKED_PROBE_ERROR')) {
        probeFailure('unexpected packed probe failure');
      }
      return;
    case 'hcl_enum_cast_probe.sv':
      if (enabled('PROBE_ERROR')) {
        probeFailure('unexpected probe failure');
      } else if (enabled('UNSUPPORTED_ENUM')) {
        probeFailure('sorry: This cast operation is not yet supported.');
      } else if (enabled('IMPLICIT_ENUM')) {
        probeFailure('error: This assignment requires an explicit cast.');
      }
      return;
  }

  if (source != null && source.readAsStringSync().contains('typedef enum')) {
    log.writeAsStringSync('enum generated\n', mode: FileMode.append);
  }
  final outputIndex = arguments.indexOf('-o');
  if (outputIndex != -1) {
    File(arguments[outputIndex + 1]).writeAsStringSync('');
  }
  if (enabled('WARNING')) {
    stderr.writeln('test.sv:1: sorry: constant selects in always_* processes '
        'are not fully supported (the process will be sensitive to all bits '
        "in 'value').");
  }
  if (enabled('ERROR')) {
    stderr.writeln('test.sv:2: error: a real compiler error');
  }
}
