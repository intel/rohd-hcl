// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_reassembler_engine.dart
// Protocol-neutral scheduled typed reassembly.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Reconstructs one typed transaction from retained fragments.
typedef ReassemblyPayloadGenerator<FragmentLogicType extends Logic,
        OutputLogicType extends Logic>
    = OutputLogicType Function(
        List<FragmentLogicType> fragments, Logic fragmentCount);

/// Collects and reconstructs framed fragments under explicit actions.
///
/// [write] stores [fragment] and samples [last]. A completed transaction is
/// retained in [data] until [release]. A simultaneous release and terminal
/// write replaces the completed transaction without an idle cycle. Frames
/// that reach [maximumFragments] without a terminal marker are dropped and
/// pulse [framingError]. This module has no ready/valid ownership semantics.
///
/// The `reassemblyGenerator` callback remains the protocol-neutral payload
/// policy. The reusable extraction is fragment collection and completion
/// scheduling, not an extra transport layer around callback plumbing.
/// {@category Dataflow}
class ScheduledReassemblerEngine<FragmentLogicType extends Logic,
    OutputLogicType extends Logic> extends Module {
  /// Fragment input port sampled by [write].
  late final FragmentLogicType fragment;

  /// Terminal marker input port sampled by [write].
  late final Logic last;

  /// Fragment write action input port.
  late final Logic write;

  /// Completed-transaction release action input port.
  late final Logic release;

  /// Clear action input port.
  late final Logic clear;

  /// Reconstructed transaction output port.
  late final OutputLogicType data;

  /// High while [data] contains a completed transaction.
  Logic get outputAvailable => output('outputAvailable');

  /// Whether a fragment may be written in the current cycle.
  Logic get canWrite => output('canWrite');

  /// Number of fragments in the completed transaction.
  Logic get fragmentCount => output('fragmentCount');

  /// Pulses when a frame exceeds [maximumFragments].
  Logic get framingError => output('framingError');

  /// Maximum fragments retained for one transaction.
  final int maximumFragments;

  /// Creates an explicitly scheduled typed reassembler.
  ///
  /// [generatorName] must be a stable SystemVerilog identifier unique to the
  /// generator's behavior and output schema.
  ScheduledReassemblerEngine({
    required Logic clk,
    required Logic reset,
    required FragmentLogicType fragment,
    required Logic last,
    required Logic write,
    required Logic release,
    required Logic clear,
    required this.maximumFragments,
    required ReassemblyPayloadGenerator<FragmentLogicType, OutputLogicType>
        reassemblyGenerator,
    required String generatorName,
    String name = 'scheduled_reassembler_engine',
  }) : super(
          definitionName: 'ScheduledReassemblerEngine_M$maximumFragments'
              '_G${generatorName}_${payloadShapeIdentity(fragment)}',
          name: name,
        ) {
    if (maximumFragments < 1) {
      throw ArgumentError.value(
        maximumFragments,
        'maximumFragments',
        'Must be at least one.',
      );
    }
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(generatorName)) {
      throw ArgumentError.value(generatorName, 'generatorName',
          'Must be a valid SystemVerilog identifier fragment.');
    }

    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    this.fragment = addTypedInput('fragment', fragment);
    this.last = addInput('last', last);
    this.write = addInput('write', write);
    this.release = addInput('releaseAction', release);
    this.clear = addInput('clear', clear);
    addOutput('outputAvailable');
    addOutput('canWrite');
    final countWidth = widthFor(maximumFragments + 1);
    addOutput('fragmentCount', width: countWidth);
    addOutput('framingError');

    final storedFragments = List<FragmentLogicType>.generate(
      maximumFragments,
      (index) =>
          this.fragment.cloneTyped(name: '${name}_stored_fragment_$index'),
    );
    final collectingCount = Logic(
      name: '${name}_collecting_count',
      width: countWidth,
    );
    final completedCount = Logic(
      name: '${name}_completed_count',
      width: countWidth,
    );
    final finalSlot = collectingCount.eq(
      Const(maximumFragments - 1, width: collectingCount.width),
    );
    final localCanWrite = ~outputAvailable | this.release;
    final effectiveWrite = (this.write & localCanWrite & ~this.clear).named(
      '${name}_effective_write',
    );
    final generated = reassemblyGenerator(storedFragments, completedCount);
    data = addTypedPayloadOutput(this, 'data', generated);

    data <= generated;
    canWrite <= localCanWrite;
    fragmentCount <= completedCount;

    Sequential(clk, reset: reset, resetValues: {
      collectingCount: 0,
      completedCount: 0,
      outputAvailable: 0,
      framingError: 0,
    }, [
      If(this.clear, then: [
        collectingCount < 0,
        completedCount < 0,
        outputAvailable < 0,
        framingError < 0,
      ], orElse: [
        framingError < 0,
        If(this.release, then: [
          outputAvailable < 0,
          completedCount < 0,
        ]),
        for (var index = 0; index < maximumFragments; index++)
          If(effectiveWrite & collectingCount.eq(index), then: [
            storedFragments[index] < this.fragment,
          ]),
        If(effectiveWrite & this.last, then: [
          completedCount <
              collectingCount.zeroExtend(countWidth) +
                  Const(1, width: countWidth),
          collectingCount < 0,
          outputAvailable < 1,
        ], orElse: [
          If(effectiveWrite & finalSlot, then: [
            collectingCount < 0,
            framingError < 1,
          ], orElse: [
            If(effectiveWrite, then: [
              collectingCount <
                  collectingCount.zeroExtend(countWidth) +
                      Const(1, width: countWidth),
            ]),
          ]),
        ]),
      ]),
    ]);
  }
}
