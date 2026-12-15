// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// systemc_two_state_adapter.dart
// Two-state SystemC port boundary around a four-state behavioral model.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';

/// Wraps a four-state SystemC model with two-state ports of the same names.
///
/// [coreSource] defines `coreClassName`, whose ports are named and sized by
/// [inputPorts] and [outputPorts]: `sc_logic` for one-bit ports and `sc_lv`
/// otherwise. The generated `className` module exposes `bool`, `sc_uint`, or
/// `sc_biguint` ports and converts at the boundary. An unknown output is
/// reported as a SystemC error, except until the first rising [clock] edge
/// that samples [reset] high has settled when [options] selects
/// [SystemCUnknownOutputPolicy.zeroUntilReset]; a suppressed unknown output
/// is driven as zero. Settling takes one time resolution after that edge, so
/// a core may update its outputs over any number of delta cycles. An output
/// named in [qualifiedBy] is a payload qualified by
/// the named one-bit output: while that output is not one, the payload's
/// unknown bits are don't-cares and are driven as zero. The core remains
/// accessible as the `core` member.
String generateTwoStateSystemCAdapter({
  required String className,
  required String coreClassName,
  required String coreSource,
  required Map<String, int> inputPorts,
  required Map<String, int> outputPorts,
  required SystemCModelOptions options,
  Map<String, String> qualifiedBy = const {},
  String clock = 'clk',
  String reset = 'reset',
}) {
  if (!inputPorts.containsKey(clock) || !inputPorts.containsKey(reset)) {
    throw ArgumentError('The adapter requires $clock and $reset inputs.');
  }
  if (qualifiedBy.entries.any((entry) =>
      !outputPorts.containsKey(entry.key) || outputPorts[entry.value] != 1)) {
    throw ArgumentError('Qualified payloads and their qualifiers must be '
        'outputs, and qualifiers must be one bit wide.');
  }
  String outerType(int width) => width == 1
      ? 'bool'
      : width <= 64
          ? 'sc_dt::sc_uint<$width>'
          : 'sc_dt::sc_biguint<$width>';
  String innerType(int width) =>
      width == 1 ? 'sc_dt::sc_logic' : 'sc_dt::sc_lv<$width>';
  final allowUnknown =
      options.unknownOutputs == SystemCUnknownOutputPolicy.zeroUntilReset
          ? '!resetObserved.read()'
          : 'false';
  final output = StringBuffer()
    ..writeln(coreSource)
    ..writeln('SC_MODULE($className) {');
  for (final (ports, direction) in [(inputPorts, 'in'), (outputPorts, 'out')]) {
    for (final port in ports.entries) {
      output
        ..writeln('  sc_core::sc_$direction<${outerType(port.value)}> '
            '${port.key}{"${port.key}"};')
        ..writeln('  sc_core::sc_signal<${innerType(port.value)}> '
            'internal_${port.key}{"internal_${port.key}"};');
    }
  }
  output
    ..writeln('  sc_core::sc_signal<bool> resetObserved{"resetObserved"};')
    ..writeln('  $coreClassName core{"core"};')
    ..writeln('  void convert_inputs() {');
  for (final port in inputPorts.entries) {
    output.writeln('    internal_${port.key}.write('
        '${innerType(port.value)}(${port.key}.read()));');
  }
  output
    ..writeln('  }')
    ..writeln('  sc_core::sc_event resetSettled;')
    ..writeln('  void observe_reset() {')
    ..writeln('    if($reset.read()) '
        'resetSettled.notify(sc_core::sc_get_time_resolution());')
    ..writeln('  }')
    ..writeln('  void settle_reset() { resetObserved.write(true); }')
    ..writeln('  void convert_outputs() {');
  for (final port in outputPorts.entries) {
    final conversion = port.value == 1
        ? 'value==sc_dt::SC_LOGIC_1'
        : '${outerType(port.value)}(value)';
    output.writeln('''
    {
      auto value=internal_${port.key}.read();
      if(!value.is_01() && !($allowUnknown)${qualifiedBy[port.key] == null ? '' : ' && internal_${qualifiedBy[port.key]}.read()==sc_dt::SC_LOGIC_1'})
        SC_REPORT_ERROR("$className", "Unknown ${port.key} at two-state boundary");
      if(value.is_01()) ${port.key}.write($conversion);
      else ${port.key}.write(0);
    }''');
  }
  output
    ..writeln('  }')
    ..writeln('  SC_CTOR($className) {');
  for (final port in [...inputPorts.keys, ...outputPorts.keys]) {
    output.writeln('    core.$port(internal_$port);');
  }
  output.writeln('    SC_METHOD(convert_inputs); sensitive');
  for (final port in inputPorts.keys) {
    output.writeln('      << $port');
  }
  output
    ..writeln('      ;')
    // Unknown outputs are allowed until the delta cycles of the first edge
    // sampling reset have settled, however many the core takes to update.
    ..writeln('    SC_METHOD(observe_reset); sensitive << $clock.pos();')
    ..writeln('    dont_initialize();')
    ..writeln('    SC_METHOD(settle_reset); sensitive << resetSettled;')
    ..writeln('    dont_initialize();')
    ..writeln('    SC_METHOD(convert_outputs); sensitive << resetObserved');
  for (final port in outputPorts.keys) {
    output.writeln('      << internal_$port');
  }
  output
    ..writeln('      ; dont_initialize();')
    ..writeln('  }')
    ..writeln('};');
  return output.toString();
}
