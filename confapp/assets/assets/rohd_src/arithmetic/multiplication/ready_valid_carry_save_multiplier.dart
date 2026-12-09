// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_carry_save_multiplier.dart
// Credit-backed ready/valid shell for a carry-save multiplier.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/arithmetic/multiplication/carry_save_multiplier.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_counter.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/valid_only_delay.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/valid_only_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/pipeline_timing_contract.dart';

/// Multiplies paired ready/valid operands with credit-backed admission.
///
/// An accepted operand pair debits one internal credit. A credit returns only
/// when its product is accepted, so every admitted operation has storage
/// through retirement. The multiplier and valid pipeline advance atomically;
/// consequently a blocked product stalls all in-flight operations.
/// {@category Arithmetic}
class ReadyValidCarrySaveMultiplier extends Module {
  /// Timing behavior of the wrapped multiplier.
  final PipelineTimingContract timing;

  /// Number of available in-flight result credits.
  Logic get credits => output('credits');

  late final ReadyValidInterface<Logic> _multiplicand;
  late final ReadyValidInterface<Logic> _multiplier;
  late final IrrevocableReadyValidInterface<Logic> _product;

  /// Creates a credit-backed ready/valid carry-save multiplier.
  ReadyValidCarrySaveMultiplier({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Logic> multiplicand,
    required ReadyValidInterface<Logic> multiplier,
    required ReadyValidInterface<Logic> product,
    Logic? flush,
    String name = 'ready_valid_carry_save_multiplier',
  })  : timing = PipelineTimingContract(
          latency: multiplicand.data.width + 1,
          initiationInterval: 1,
          stallability: PipelineStallability.globalAdvance,
          acceptsBubbles: true,
          supportsFlush: flush != null,
          maximumInFlight: multiplicand.data.width + 1,
        ),
        super(
          definitionName: 'ReadyValidCarrySaveMultiplier_W'
              '${multiplicand.data.width}_F${flush == null ? 0 : 1}',
          name: name,
        ) {
    if (multiplicand.data.width != multiplier.data.width ||
        product.data.width != multiplicand.data.width + multiplier.data.width) {
      throw ArgumentError(
          'Operand widths must match and product width must be their sum.');
    }

    multiplicand.requireProviderComposableWith(
        ReadyValidContract.validThenReady,
        consumerName: '$name multiplicand');
    multiplier.requireProviderComposableWith(ReadyValidContract.validThenReady,
        consumerName: '$name multiplier');
    product.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);

    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    flush = flush == null ? Const(0) : addInput('flush', flush);
    _multiplicand = addPairInterface(multiplicand, PairRole.consumer,
        uniquify: (original) => 'multiplicand_$original');
    _multiplier = addPairInterface(multiplier, PairRole.consumer,
        uniquify: (original) => 'multiplier_$original');
    _product = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<Logic>(product.data.clone()),
      product,
      PairRole.provider,
      uniquify: (original) => 'product_$original',
    );

    final advance = Logic(name: '${name}_advance');
    final accepted = Logic(name: '${name}_accepted');
    final productAccepted = Logic(name: '${name}_product_accepted');
    final hasCredit = Logic(name: '${name}_has_credit');
    final pairValid =
        (_multiplicand.valid & _multiplier.valid).named('${name}_pair_valid');

    final counter = CreditCounter(
      clk: clk,
      reset: reset,
      clear: flush,
      debit: accepted,
      creditReturn: productAccepted,
      maximumCredits: timing.maximumInFlight,
      initialCredits: timing.maximumInFlight,
      sameCyclePolicy: CreditSameCyclePolicy.atomicNet,
      name: '${name}_credits',
    );
    addOutput('credits', width: counter.count.width) <= counter.count;

    productAccepted <= _product.accepted;
    hasCredit <= counter.available | productAccepted;
    advance <= (~_product.valid | _product.ready) & ~flush;
    accepted <= pairValid & advance & hasCredit;
    _multiplicand.ready <= _multiplier.valid & advance & hasCredit & ~flush;
    _multiplier.ready <= _multiplicand.valid & advance & hasCredit & ~flush;

    final core = CarrySaveMultiplier(
      _multiplicand.data,
      _multiplier.data,
      clk: clk,
      reset: reset,
      enable: advance,
      name: '${name}_core',
    );
    final delayedInput = ValidOnlyInterface(Logic(name: '${name}_input_valid'));
    final delayedOutput =
        ValidOnlyInterface(Logic(name: '${name}_output_valid'));
    ValidOnlyDelay(
      clk: clk,
      reset: reset,
      upstream: delayedInput,
      downstream: delayedOutput,
      latency: timing.latency,
      advance: advance,
      flush: flush,
      name: '${name}_valid_delay',
    );
    delayedInput.data <= Const(0);
    delayedInput.valid <= accepted;
    _product.data <= core.product;
    _product.valid <= delayedOutput.valid;
  }
}
