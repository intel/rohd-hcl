// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_carry_save_multiplier.dart
// Credited operand and product boundaries for carry-save multiplication.
//
// 2026 December 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Two equally wide unsigned operands carried as one transaction.
/// {@category Arithmetic}
class CarrySaveOperandPair extends LogicStructure {
  /// First operand.
  Logic get multiplicand => elements[0];

  /// Second operand.
  Logic get multiplier => elements[1];

  /// Width of each operand, in bits.
  int get operandWidth => multiplicand.width;

  /// Declares a pair of operands with the given positive width.
  CarrySaveOperandPair({
    required int operandWidth,
    String name = 'carry_save_operand_pair',
  }) : super(_operands(operandWidth), name: name);

  static List<Logic> _operands(int width) {
    if (width < 1) {
      throw ArgumentError.value(width, 'operandWidth', 'Must be positive.');
    }
    return [
      Logic(name: 'multiplicand', width: width),
      Logic(name: 'multiplier', width: width),
    ];
  }

  @override
  CarrySaveOperandPair clone({String? name}) =>
      CarrySaveOperandPair(operandWidth: operandWidth, name: name ?? this.name);
}

/// An unsigned carry-save multiplier with two independent credit boundaries.
///
/// One input credit reserves a slot for a complete operand pair. That slot is
/// returned when the pair dispatches into the multiply pipeline, not when
/// its product is sent. The input FIFO has no empty bypass.
///
/// A product consumes one downstream credit, representing a slot in the
/// receiver. Products are emitted in order. With no available product credit,
/// a valid result holds and stalls the multiply pipeline; the operand FIFO
/// may still accept traffic in its reserved slots. Transfer eligibility
/// follows the product link's [CreditContract.sameCyclePolicy].
///
/// All ports share a clock and coordinated synchronous reset. Reset clears
/// queued and in-flight work and restores the configured credit balances; it
/// does not emit per-pair credit returns. There is no independent flush.
/// {@category Flow Control}
class CreditCarrySaveMultiplier extends Module {
  /// Number of slots for input operand pairs.
  final int operandDepth;

  /// Credited operand pairs accepted by the multiplier.
  late final CreditInterface<CarrySaveOperandPair> operands;

  /// Credited products, each twice as wide as one operand.
  late final CreditInterface<Logic> product;

  /// Number of queued pairs that have not yet dispatched.
  Logic get operandOccupancy => output('operandOccupancy');

  /// High when an unprovisioned operand transfer could not be stored.
  Logic get operandOverflow => output('operandOverflow');

  /// Credits currently available for product transfers.
  Logic get downstreamCredits => output('downstreamCredits');

  /// High when a returned product credit exceeds the provisioned capacity.
  Logic get downstreamCreditOverflow => output('downstreamCreditOverflow');

  /// Creates a multiplier with one input credit per slot of [operandDepth].
  ///
  /// Both links must provide explicit credit contracts. The operand link's
  /// initial and maximum balance must equal [operandDepth].
  CreditCarrySaveMultiplier({
    required Logic clk,
    required Logic reset,
    required CreditInterface<CarrySaveOperandPair> operands,
    required CreditInterface<Logic> product,
    required this.operandDepth,
    super.name = 'credit_carry_save_multiplier',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'CreditCarrySaveMultiplier_D${operandDepth}_'
            '${product.contract.configurationIdentity}_',
            [operands.data, product.data],
          ),
        ) {
    if (operandDepth < 1) {
      throw ArgumentError.value(
        operandDepth,
        'operandDepth',
        'Must be positive.',
      );
    }
    if (product.data.width != 2 * operands.data.operandWidth) {
      throw ArgumentError('Product width must be twice the operand width.');
    }
    if (!operands.contract.isSpecified) {
      throw ArgumentError('The operand link must specify its credit contract.');
    }
    operands.contract.requireConfiguration(
      initialCredits: operandDepth,
      maximumCredits: operandDepth,
      context: '$name operands',
    );
    final productContract = product.contract.resolve(context: '$name product');
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.operands = addPairInterface(
      operands,
      PairRole.consumer,
      uniquify: (signal) => 'operands_$signal',
    );
    this.product = addPairInterface(
      product,
      PairRole.provider,
      uniquify: (signal) => 'product_$signal',
    );

    final admission = CreditInterface(
      this.operands.data.cloneTyped(),
      contract: this.operands.contract,
    );
    admission.valid <= this.operands.valid & ~localReset;
    admission.data <= this.operands.data;
    this.operands.creditReturn <= admission.creditReturn & ~localReset;
    final buffered = IrrevocableReadyValidInterface(
      admission.data.cloneTyped(),
    );
    final input = CreditToReadyValidAdapter(
      clk: localClk,
      reset: localReset,
      upstream: admission,
      downstream: buffered,
      depth: operandDepth,
      name: '${name}_operand_queue',
    );
    addOutput('operandOccupancy', width: input.occupancy.width) <=
        input.occupancy;
    addOutput('operandOverflow') <= input.overflow;

    final multiplicand = ReadyAndValidInterface(
      buffered.data.multiplicand.clone(),
    );
    final multiplier = ReadyAndValidInterface(buffered.data.multiplier.clone());
    final pairOffered = buffered.valid & ~localReset;
    multiplicand.valid <= pairOffered;
    multiplier.valid <= pairOffered;
    multiplicand.data <= buffered.data.multiplicand;
    multiplier.data <= buffered.data.multiplier;
    buffered.ready <= multiplicand.ready & multiplier.ready;

    final result = IrrevocableReadyValidInterface(
      Logic(name: 'word', width: this.product.data.width),
    );
    ReadyValidCarrySaveMultiplier(
      clk: localClk,
      reset: localReset,
      multiplicand: multiplicand,
      multiplier: multiplier,
      product: result,
      name: '${name}_multiply',
    );
    final emit = Logic(name: '${name}_emit');
    final egress =
        CreditEgressAttachmentPolicy<Logic>(contract: productContract).attach(
      clk: localClk,
      reset: localReset,
      downstream: this.product,
      offerValid: result.valid & ~localReset,
      payload: result.data,
      emit: emit,
      name: '${name}_product',
    );
    result.ready <= emit;
    final counter = egress.counter;
    addOutput('downstreamCredits', width: counter.count.width) <= counter.count;
    addOutput('downstreamCreditOverflow') <= counter.overflow;
  }
}
