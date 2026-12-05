// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_recovery_context_latch.dart
// Typed recovery context retention and scalar phase trigger adaptation.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Retains typed recovery context while adapting start to a scalar trigger.
///
/// The context is captured only when [trigger] accepts the corresponding start.
/// It remains stable until the clear input is asserted so phase coordinators
/// and recovery participants can consume it throughout quiesce, cancel, and
/// restore.
class ReadyValidRecoveryContextLatch<ContextType extends Logic> extends Module {
  /// Typed recovery request.
  late final ReadyValidInterface<ContextType> start;

  /// Scalar trigger consumed by a phase coordinator.
  late final ReadyValidInterface<Logic> trigger;

  /// Context retained for the active recovery.
  late final ContextType activeContext;

  /// High while a recovery context is retained.
  Logic get busy => output('busy');

  /// Creates a typed recovery context latch.
  ReadyValidRecoveryContextLatch({
    required Logic clk,
    required Logic reset,
    required Logic clear,
    required ReadyValidInterface<ContextType> start,
    required ReadyValidInterface<Logic> trigger,
    super.name = 'ready_valid_recovery_context_latch',
  }) : super(
          definitionName: 'ReadyValidRecoveryContextLatch_'
              'W${start.data.width}_${start.data.name}_'
              '${payloadShapeIdentity(start.data)}',
        ) {
    start.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    trigger.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localClear = addInput('clear', clear);
    this.start = addPairInterface(start, PairRole.consumer,
        uniquify: (original) => 'start_$original');
    this.trigger = addPairInterface(trigger, PairRole.provider,
        uniquify: (original) => 'trigger_$original');
    activeContext = addTypedPayloadOutput(this, 'activeContext', start.data);
    addOutput('busy');

    this.trigger.valid <= this.start.valid & ~busy;
    this.trigger.data <= Const(1);
    this.start.ready <= this.trigger.ready & ~busy;

    Sequential(localClk, reset: localReset, resetValues: {
      busy: 0,
      activeContext: 0,
    }, [
      If(this.start.accepted, then: [
        busy < 1,
        activeContext < this.start.data,
      ]),
      If(localClear, then: [busy < 0]),
    ]);
  }
}
