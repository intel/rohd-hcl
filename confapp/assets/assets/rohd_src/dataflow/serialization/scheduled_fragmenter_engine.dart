// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_fragmenter_engine.dart
// Protocol-neutral scheduled typed fragmentation.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Generates one fragment from a retained transaction and zero-based index.
typedef FragmentPayloadGenerator<InputLogicType extends Logic,
        OutputLogicType extends Logic>
    = OutputLogicType Function(InputLogicType input, Logic fragmentIndex);

/// Expands a retained typed transaction under explicit schedule actions.
///
/// A valid [load] captures [transaction] and [fragmentCount]. [advance]
/// consumes the currently generated [data]. A valid load takes precedence over
/// advance, so a completed sequence may be replaced without an idle cycle.
/// [clear] discards the retained transaction. This module has no ready/valid
/// ownership semantics.
///
/// The `fragmentGenerator` callback remains the protocol-neutral payload
/// policy. The
/// reusable extraction is the capture/count/index schedule rather than an
/// additional transport abstraction around callback plumbing.
/// {@category Dataflow}
class ScheduledFragmenterEngine<InputLogicType extends Logic,
    OutputLogicType extends Logic> extends Module {
  /// Typed transaction input port sampled by [load].
  late final InputLogicType transaction;

  /// Requested number of generated fragments.
  late final Logic fragmentCount;

  /// Transaction load action input port.
  late final Logic load;

  /// Current-fragment consumption action input port.
  late final Logic advance;

  /// Clear action input port.
  late final Logic clear;

  /// Generated fragment output port.
  late final OutputLogicType data;

  /// High while a transaction is being fragmented.
  Logic get active => output('active');

  /// Current zero-based fragment index.
  Logic get fragmentIndex => output('fragmentIndex');

  /// High when [data] is the final generated fragment.
  Logic get last => output('last');

  /// High when a load declares zero or too many fragments.
  Logic get invalidFragmentCount => output('invalidFragmentCount');

  /// Maximum fragments generated from one transaction.
  final int maximumFragments;

  /// Creates an explicitly scheduled typed fragmenter.
  ///
  /// [generatorName] must be a stable SystemVerilog identifier unique to the
  /// generator's behavior and output schema.
  ScheduledFragmenterEngine({
    required Logic clk,
    required Logic reset,
    required InputLogicType transaction,
    required Logic fragmentCount,
    required Logic load,
    required Logic advance,
    required Logic clear,
    required this.maximumFragments,
    required FragmentPayloadGenerator<InputLogicType, OutputLogicType>
        fragmentGenerator,
    required String generatorName,
    String name = 'scheduled_fragmenter_engine',
  }) : super(
          definitionName: 'ScheduledFragmenterEngine_M$maximumFragments'
              '_C${fragmentCount.width}_G${generatorName}_'
              '${payloadShapeIdentity(transaction)}',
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
    final requiredCountWidth = widthFor(maximumFragments + 1);
    if (fragmentCount.width < requiredCountWidth) {
      throw ArgumentError.value(
        fragmentCount.width,
        'fragmentCount',
        'Must represent every count through $maximumFragments.',
      );
    }

    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    this.transaction = addTypedInput('transaction', transaction);
    this.fragmentCount = addInput(
      'fragmentCount',
      fragmentCount,
      width: fragmentCount.width,
    );
    this.load = addInput('load', load);
    this.advance = addInput('advance', advance);
    this.clear = addInput('clear', clear);
    addOutput('active');
    addOutput(
      'fragmentIndex',
      width: widthFor(maximumFragments),
    );
    addOutput('last');
    addOutput('invalidFragmentCount');

    final storedInput =
        this.transaction.cloneTyped(name: '${name}_stored_input');
    final storedCount = Logic(
      name: '${name}_stored_count',
      width: requiredCountWidth,
    );
    final countIsValid =
        this.fragmentCount.neq(0) & this.fragmentCount.lte(maximumFragments);
    final validLoad =
        (this.load & countIsValid & ~this.clear).named('${name}_valid_load');
    final localLast = active &
        fragmentIndex.eq(
          (storedCount - Const(1, width: storedCount.width))
              .getRange(0, fragmentIndex.width),
        );
    final generated = fragmentGenerator(storedInput, fragmentIndex);
    data = addTypedPayloadOutput(this, 'data', generated);

    data <= generated;
    last <= localLast;
    invalidFragmentCount <= this.load & ~countIsValid;

    Sequential(clk, reset: reset, resetValues: {
      active: 0,
      fragmentIndex: 0,
      storedCount: 0,
    }, [
      If(this.clear, then: [
        active < 0,
        fragmentIndex < 0,
        storedCount < 0,
      ], orElse: [
        If(validLoad, then: [
          storedInput < this.transaction,
          storedCount < this.fragmentCount.getRange(0, requiredCountWidth),
          fragmentIndex < 0,
          active < 1,
        ]),
        If(this.advance & active & ~validLoad, then: [
          If(localLast, then: [
            active < 0,
            fragmentIndex < 0,
          ], orElse: [
            fragmentIndex <
                fragmentIndex + Const(1, width: fragmentIndex.width),
          ]),
        ]),
      ]),
    ]);
  }
}
