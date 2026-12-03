// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_register_slice.dart
// Two-entry timing-cut ready/valid register slice.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A two-entry ready/valid register slice that cuts both timing directions.
///
/// Downstream `valid` and data come only from the registered output entry.
/// Upstream `ready` depends only on the registered skid-entry occupancy and
/// [flush], so there is no combinational path from downstream `ready` to
/// upstream `ready`. With an empty skid entry and no flush, an occupied
/// output accepts a replacement on the same edge that it drains and sustains
/// one transfer per cycle.
///
/// [flush] blocks new inputs and synchronously discards retained entries.
/// An already presented item can still transfer on the flush edge.
/// {@category Memory}
class ReadyValidRegisterSlice<LogicType extends Logic> extends Module
    implements ReadyValidStorageStatus {
  /// Upstream interface accepted by this slice.
  late final ReadyValidInterface<LogicType> upstream;

  /// Downstream interface driven by this slice.
  late final IrrevocableReadyValidInterface<LogicType> downstream;

  @override
  int get capacity => 2;

  @override
  Logic get occupancy => output('occupancy');

  @override
  Logic get empty => output('empty');

  @override
  Logic get full => output('full');

  /// Whether the output entry currently retains an offer.
  Logic get outputOccupied => output('outputOccupied');

  /// Whether the skid entry currently retains an offer.
  Logic get skidOccupied => output('skidOccupied');

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Destructive synchronous flush.
  @protected
  late final Logic flush;

  /// Creates a two-entry timing-cut register slice.
  ReadyValidRegisterSlice({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<LogicType> upstream,
    required ReadyValidInterface<LogicType> downstream,
    Logic? flush,
    super.name = 'ready_valid_register_slice',
  }) : super(
          definitionName: 'ReadyValidRegisterSlice_F${flush == null ? 0 : 1}'
              '_I${upstream.data.name}_O${downstream.data.name}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
        ) {
    downstream.validatePayloadCompatibility(upstream.data);
    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    this.flush = flush == null ? Const(0) : addInput('flush', flush);
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    addOutput('occupancy', width: 2);
    addOutput('empty');
    addOutput('full');
    addOutput('outputOccupied');
    addOutput('skidOccupied');

    final outputData =
        this.upstream.data.cloneTyped(name: '${name}_output_data');
    final skidData = this.upstream.data.cloneTyped(name: '${name}_skid_data');
    final outputOccupiedReg = Logic(name: '${name}_output_occupied');
    final skidOccupiedReg = Logic(name: '${name}_skid_occupied');
    final inputAccepted =
        this.upstream.accepted.named('${name}_input_accepted');
    final outputAccepted =
        this.downstream.accepted.named('${name}_output_accepted');

    this.upstream.ready <= ~skidOccupiedReg & ~this.flush;
    this.downstream.valid <= outputOccupiedReg;
    this.downstream.data <= outputData;
    outputOccupied <= outputOccupiedReg;
    skidOccupied <= skidOccupiedReg;
    occupancy <=
        outputOccupiedReg.zeroExtend(2) + skidOccupiedReg.zeroExtend(2);
    empty <= ~outputOccupiedReg;
    full <= skidOccupiedReg;

    final storageReset =
        (this.reset | this.flush).named('${name}_storage_reset');
    Sequential(this.clk, reset: storageReset, resetValues: {
      outputOccupiedReg: 0,
      skidOccupiedReg: 0,
    }, [
      If(outputAccepted, then: [
        If(skidOccupiedReg, then: [
          outputData < skidData,
          skidOccupiedReg < 0,
        ], orElse: [
          If(inputAccepted, then: [
            outputData < this.upstream.data,
            outputOccupiedReg < 1,
          ], orElse: [
            outputOccupiedReg < 0,
          ]),
        ]),
      ], orElse: [
        If(~outputOccupiedReg & inputAccepted, then: [
          outputData < this.upstream.data,
          outputOccupiedReg < 1,
        ]),
        If(outputOccupiedReg & inputAccepted, then: [
          skidData < this.upstream.data,
          skidOccupiedReg < 1,
        ]),
      ]),
    ]);
  }
}
