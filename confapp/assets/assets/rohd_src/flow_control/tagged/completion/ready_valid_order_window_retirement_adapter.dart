// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_order_window_retirement_adapter.dart
// Irrevocable oldest-token adapter for rewindable order windows.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Adapts the oldest entry of a rewindable window to an irrevocable token.
///
/// The adapter captures lane zero of `headWindow`, holds it until [order] is
/// accepted, then emits a retained one-entry [retire] transaction. It does not
/// capture another head until retirement is accepted, so the same order entry
/// cannot be offered twice.
///
/// While quiesce is requested, no new head is captured. Existing order and
/// retirement offers remain irrevocable; [quiesced] asserts only after both
/// drain. A recovery barrier can therefore wait for [quiesced] before rewinding
/// the underlying window without revoking a stalled order token.
/// {@category Flow Control}
class ReadyValidOrderWindowRetirementAdapter<LogicType extends Logic>
    extends Module {
  /// Irrevocable stream carrying the oldest retained order entry.
  late final IrrevocableReadyValidInterface<LogicType> order;

  /// Irrevocable one-entry retirement-count stream.
  late final IrrevocableReadyValidInterface<Logic> retire;

  /// High while an order token or retirement transaction is retained.
  Logic get busy => output('busy');

  /// High when quiesce is requested and no transaction remains retained.
  Logic get quiesced => output('quiesced');

  /// Creates an oldest-token adapter for a rewindable order window.
  ReadyValidOrderWindowRetirementAdapter(
      {required Logic clk,
      required Logic reset,
      required Logic quiesce,
      required CompactedLanes<LogicType> headWindow,
      required ReadyValidInterface<LogicType> order,
      required ReadyValidInterface<Logic> retire,
      super.name = 'ready_valid_order_window_retirement_adapter'})
      : super(
            definitionName: 'ReadyValidOrderWindowRetirementAdapter_'
                'L${headWindow.laneCount}_W${headWindow.lanes.elementWidth}_'
                'R${retire.data.width}_'
                '${payloadShapesIdentity([headWindow, order.data])}') {
    if (headWindow.laneCount < 1 ||
        retire.data.width < headWindow.validCount.width) {
      throw ArgumentError(
          'The head window must have a lane and retirement count must '
          'represent its valid count.');
    }
    if (!rohdPayloadsCompatible(
        [headWindow.lanes.arrayElements.first, order.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('The head and order payloads must be compatible.');
    }
    order.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);
    retire.requireConsumerComposableWith(ReadyValidContract.irrevocable,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localQuiesce = addInput('quiesce', quiesce);
    final localHeadWindow = addTypedInput('headWindow', headWindow);
    this.order = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(order.data.cloneTyped()),
      order,
      PairRole.provider,
      uniquify: (original) => 'order_$original',
    );
    this.retire = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<Logic>(cloneInterfacePayload(retire.data)),
      retire,
      PairRole.provider,
      uniquify: (original) => 'retire_$original',
    );
    addOutput('busy');
    addOutput('quiesced');

    final orderOccupied = Logic(name: '${name}_order_occupied');
    final retirePending = Logic(name: '${name}_retire_pending');
    final retainedOrder =
        this.order.data.cloneTyped(name: '${name}_retained_order');
    final headAvailable = localHeadWindow.validCount.neq(0);
    final captureHead =
        ~localQuiesce & ~orderOccupied & ~retirePending & headAvailable;

    this.order.valid <= orderOccupied;
    this.order.data <= retainedOrder;
    this.retire.valid <= retirePending;
    this.retire.data <= Const(1, width: this.retire.data.width);
    busy <= orderOccupied | retirePending;
    quiesced <= localQuiesce & ~orderOccupied & ~retirePending;

    Sequential(localClk, reset: localReset, resetValues: {
      orderOccupied: 0,
      retirePending: 0,
      retainedOrder: 0
    }, [
      If(captureHead, then: [
        orderOccupied < 1,
        retainedOrder < localHeadWindow.lanes.arrayElements.first
      ]),
      If(this.order.accepted, then: [orderOccupied < 0, retirePending < 1]),
      If(this.retire.accepted, then: [retirePending < 0])
    ]);
  }
}
