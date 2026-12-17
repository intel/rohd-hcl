// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_access_violation_reporter.dart
// Simulation-time reporting of accesses that break a memory restriction.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_vf/rohd_vf.dart' as vf;

/// Immutable configuration of a [MemoryAccessViolationReporter].
class MemoryAccessViolationReporterDescription
    implements ComponentModelDescription {
  /// The reported messages, in port order.
  final List<String> messages;

  /// Creates a description for [messages].
  MemoryAccessViolationReporterDescription(List<String> messages)
      : messages = List.unmodifiable(messages);

  @override
  String get kind => 'memoryAccessViolationReporter';

  @override
  Map<String, int> get inputPorts => Map.unmodifiable({
        'clk': 1,
        'reset': 1,
        for (var index = 0; index < messages.length; index++)
          'violation_$index': 1,
      });

  @override
  Map<String, int> get outputPorts => const {};

  /// Generates SystemC that reports each violation with `SC_REPORT_ERROR`.
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) {
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(className)) {
      throw ArgumentError.value(
          className, 'className', 'Invalid C++ identifier.');
    }
    final twoState = options.portType == SystemCModelPortType.twoState;
    final type = twoState ? 'bool' : 'sc_dt::sc_logic';
    String isLevel(String port, {required bool high}) => twoState
        ? '${high ? '' : '!'}$port.read()'
        : '$port.read()==sc_dt::SC_LOGIC_${high ? 1 : 0}';
    final source = StringBuffer()
      ..writeln('#pragma once')
      ..writeln('#include <systemc>')
      ..writeln('SC_MODULE($className) {');
    for (final port in inputPorts.keys) {
      source.writeln('  sc_core::sc_in<$type> $port{"$port"};');
    }
    source
      ..writeln('  void check() {')
      ..writeln('    if(!(${isLevel('reset', high: false)})) return;');
    for (final (index, message) in messages.indexed) {
      source.writeln('    if(${isLevel('violation_$index', high: true)}) '
          'SC_REPORT_ERROR("$className", "$message");');
    }
    source
      ..writeln('  }')
      ..writeln('  SC_CTOR($className) {')
      ..writeln('    SC_METHOD(check); sensitive << clk.pos(); '
          'dont_initialize();')
      ..writeln('  }')
      ..writeln('};');
    return source.toString();
  }
}

/// Reports each cycle in which a memory access breaks a restriction.
///
/// Every entry of the supplied violations pairs a message with a one-bit
/// condition sampled at the rising clock edge while reset is low. In Dart
/// simulation each violation calls [onViolation]. Generated SystemVerilog
/// reports the same message with `$error`, guarded by `SYNTHESIS`. The module
/// has no outputs and adds no synthesized logic.
///
/// The reporter has only a custom SystemVerilog definition, so a SystemC
/// hierarchy must select it as a behavioral leaf. Its SystemC model reports
/// with `SC_REPORT_ERROR`, which stops simulation unless the report handler
/// is configured otherwise.
/// {@category Memory}
class MemoryAccessViolationReporter extends Module
    with SystemVerilog
    implements ComponentModel, ComponentModelProvider {
  /// The reported messages, in port order.
  final List<String> messages;

  /// Called with [reportedName] and the message of each Dart violation.
  final void Function(String message) onViolation;

  /// The name that prefixes each Dart message: the instance name unless
  /// another was given.
  final String reportedName;

  @override
  late final MemoryAccessViolationReporterDescription description =
      MemoryAccessViolationReporterDescription(messages);

  @override
  ComponentModel get componentModel => this;

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) =>
      description.generateSystemC(className: className, options: options);

  /// Creates a reporter for [violations], keyed by message.
  ///
  /// By default a violation is logged as severe to the active ROHD-VF test,
  /// or printed when no test is active. [reportedName] identifies a
  /// reporter whose instance name is shared by other instances.
  MemoryAccessViolationReporter(
    Logic clk,
    Logic reset,
    Map<String, Logic> violations, {
    void Function(String message)? onViolation,
    String? reportedName,
    super.name = 'memory_access_violation_reporter',
  })  : messages = List.unmodifiable(violations.keys),
        reportedName = reportedName ?? name,
        onViolation = onViolation ?? _defaultOnViolation,
        super(
            definitionName: 'MemoryAccessViolationReporter_'
                '${_signature(violations.keys)}') {
    if (violations.isEmpty) {
      throw ArgumentError('At least one violation condition is required.');
    }
    if (violations.values.any((condition) => condition.width != 1) ||
        messages.any((message) => message.contains(RegExp(r'["\\%\n]')))) {
      throw ArgumentError('Violation conditions must be one bit wide, and '
          'messages cannot contain quotes, backslashes, percent signs or '
          'line breaks.');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    final conditions = [
      for (final (index, condition) in violations.values.indexed)
        addInput('violation_$index', condition),
    ];
    clk.posedge.listen((_) {
      if (reset.previousValue != LogicValue.zero) {
        return;
      }
      for (final (index, condition) in conditions.indexed) {
        if (condition.previousValue == LogicValue.one) {
          this.onViolation('${this.reportedName}: ${messages[index]}');
        }
      }
    });
  }

  // Distinct message lists need distinct module definitions.
  static String _signature(Iterable<String> messages) {
    var hash = 0x811c9dc5;
    for (final unit in messages.join('\n').codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return '${messages.length}_${hash.toRadixString(16)}';
  }

  static void _defaultOnViolation(String message) {
    if (vf.Test.instance case final test?) {
      test.logger.severe(message);
    } else {
      // Keep the error visible without a configured logger.
      // ignore: avoid_print
      print('ERROR: $message');
    }
  }

  @override
  String definitionVerilog(String definitionType) => '''
module $definitionType (
  input logic clk, input logic reset${[
        for (var index = 0; index < messages.length; index++)
          ',\n  input logic violation_$index',
      ].join()}
);
`ifndef SYNTHESIS
  always @(posedge clk) begin
    if (reset === 1'b0) begin
${[
        for (final (index, message) in messages.indexed)
          '      if (violation_$index === 1\'b1) \$error("%m: $message");',
      ].join('\n')}
    end
  end
`endif
endmodule
''';
}
