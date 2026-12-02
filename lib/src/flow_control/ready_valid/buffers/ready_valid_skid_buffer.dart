// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_skid_buffer.dart
// A one-entry ready/valid skid buffer with no ready combinational path.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A one-entry ready/valid skid buffer with no ready combinational path.
///
/// An empty buffer forwards an offer combinationally. If downstream
/// backpressure prevents that offer from being accepted, it is captured on the
/// next clock edge. Upstream ready depends only on the registered occupancy
/// allowing this buffer to break a downstream-ready timing path.
///
/// [LogicType] may be a scalar [Logic] or a typed [LogicStructure].
/// {@category Memory}
class ReadyValidSkidBuffer<LogicType extends Logic> extends Module
    implements ReadyValidStorageStatus {
  /// Upstream interface accepted by this buffer.
  late final ReadyValidInterface<LogicType> upstream;

  /// Downstream interface driven by this buffer.
  late final IrrevocableReadyValidInterface<LogicType> downstream;

  /// Optional admission enable for new upstream offers.
  ///
  /// A low value prevents a new upstream transfer while allowing an already
  /// occupied entry to remain available downstream.
  @protected
  late final Logic? admission;

  /// Whether the skid entry currently stores an offer.
  Logic get occupied => output('occupied');

  @override
  int get capacity => 1;

  @override
  Logic get occupancy => output('occupancy');

  @override
  Logic get empty => output('empty');

  @override
  Logic get full => output('full');

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Creates a one-entry skid buffer.
  ReadyValidSkidBuffer(
      {required Logic clk,
      required Logic reset,
      required ReadyValidInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      Logic? admission,
      String name = 'ready_valid_skid_buffer'})
      : super(
            definitionName: 'ReadyValidSkidBuffer_A${admission == null ? 0 : 1}'
                '_I${upstream.data.name}_O${downstream.data.name}_'
                '${payloadShapesIdentity([upstream.data, downstream.data])}',
            name: name) {
    downstream.validatePayloadCompatibility(upstream.data);
    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    this.admission =
        admission == null ? null : addInput('admission', admission);
    addOutput('occupied');
    addOutput('occupancy');
    addOutput('empty');
    addOutput('full');

    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final storedData = this.upstream.data.cloneTyped();
    configureSingleEntryBuffer(
      clk: this.clk,
      reset: this.reset,
      occupied: occupied,
      upstream: this.upstream,
      downstream: this.downstream,
      storedData: storedData,
      mode: SingleEntryBufferMode.skid,
      admission: this.admission,
      name: name,
    );
    occupancy <= occupied;
    empty <= ~occupied;
    full <= occupied;
  }
}
