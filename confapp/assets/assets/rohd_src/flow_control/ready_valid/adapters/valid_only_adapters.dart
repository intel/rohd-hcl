// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// valid_only_adapters.dart
// Adaptors between valid-only and ready/valid traffic.
//
// 2026 July 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

void _validatePayloads(Logic upstream, Logic downstream) {
  if (!rohdPayloadsCompatible([upstream, downstream],
      ignoreConstantNames: true)) {
    throw ArgumentError('Adapter payload shapes must be compatible.');
  }
}

/// Adapts a ready-only source to a one-entry ready/valid channel.
///
/// The adapter backpressures the ready-only source when its item is blocked
/// downstream, so this conversion is lossless. There is intentionally no
/// generic ready/valid-to-ready-only adapter: a ready/valid source can have no
/// item while a ready-only consumer expects one on every ready cycle.
/// {@category Flow Control}
class ReadyOnlyToReadyValidAdapter<LogicType extends Logic> extends Module {
  /// Ready-only input from the source.
  late final ReadyOnlyInterface<LogicType> upstream;

  /// Irrevocable ready/valid output to the consumer.
  late final IrrevocableReadyValidInterface<LogicType> downstream;

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Creates a one-entry lossless ready-only source adapter.
  ReadyOnlyToReadyValidAdapter(
      {required Logic clk,
      required Logic reset,
      required ReadyOnlyInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      String name = 'ready_only_to_ready_valid_adapter'})
      : super(
            definitionName: 'ReadyOnlyToReadyValidAdapter_'
                '${payloadShapesIdentity([upstream.data, downstream.data])}',
            name: name) {
    _validatePayloads(upstream.data, downstream.data);
    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);

    this.upstream = addPairInterfaceFrom(
      ReadyOnlyInterface<LogicType>(cloneInterfacePayload(upstream.data)),
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(
          cloneInterfacePayload(downstream.data)),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final occupied = Logic(name: '${name}_occupied');
    final storedData = Logic(width: this.upstream.data.width);
    final readAccepted = Logic(name: '${name}_read_accepted');

    readAccepted <= occupied & this.downstream.ready;
    this.upstream.ready <= ~occupied | readAccepted;
    this.downstream.valid <= occupied | this.upstream.ready;
    connectPackedPayload(this.downstream.data,
        mux(occupied, storedData, this.upstream.data.packed));
    final capture = (this.upstream.ready & (occupied | ~this.downstream.ready))
        .named('${name}_capture');
    final nextOccupied =
        ((occupied & ~readAccepted) | capture).named('${name}_next_occupied');

    Sequential(this.clk, reset: this.reset, resetValues: {
      occupied: 0
    }, [
      If(capture, then: [storedData < this.upstream.data.packed]),
      occupied < nextOccupied
    ]);
  }
}

/// Adapts a valid-only source to a one-entry ready/valid channel.
///
/// A valid-only source cannot observe backpressure. The adapter retains one
/// item and asserts [dropped] for each source-valid cycle that arrives while
/// its entry remains blocked downstream.
/// {@category Flow Control}
class ValidOnlyToReadyValidDropAdapter<LogicType extends Logic> extends Module {
  /// Valid-only input from the source.
  late final ValidOnlyInterface<LogicType> upstream;

  /// Irrevocable ready/valid output to the consumer.
  late final IrrevocableReadyValidInterface<LogicType> downstream;

  /// Indicates that a valid-only source item could not be retained.
  Logic get dropped => output('dropped');

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Creates a one-entry, drop-on-overflow valid-only source adapter.
  ValidOnlyToReadyValidDropAdapter(
      {required Logic clk,
      required Logic reset,
      required ValidOnlyInterface<LogicType> upstream,
      required ReadyValidInterface<LogicType> downstream,
      String name = 'valid_only_to_ready_valid_drop_adapter'})
      : super(
            definitionName: 'ValidOnlyToReadyValidDropAdapter_'
                '${payloadShapesIdentity([upstream.data, downstream.data])}',
            name: name) {
    _validatePayloads(upstream.data, downstream.data);
    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    addOutput('dropped');

    this.upstream = addPairInterfaceFrom(
      ValidOnlyInterface<LogicType>(cloneInterfacePayload(upstream.data)),
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(
          cloneInterfacePayload(downstream.data)),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final occupied = Logic(name: '${name}_occupied');
    final storedData = Logic(width: this.upstream.data.width);
    final readAccepted = Logic(name: '${name}_read_accepted');
    final inputAccepted = Logic(name: '${name}_input_accepted');
    final canStore = Logic(name: '${name}_can_store');

    readAccepted <= occupied & this.downstream.ready;
    canStore <= ~occupied | readAccepted;
    inputAccepted <= this.upstream.valid & canStore;
    dropped <= this.upstream.valid & ~canStore;
    this.downstream.valid <= occupied;
    connectPackedPayload(this.downstream.data, storedData);
    final nextOccupied = (inputAccepted | (occupied & ~readAccepted))
        .named('${name}_next_occupied');

    Sequential(this.clk, reset: this.reset, resetValues: {
      occupied: 0
    }, [
      If(inputAccepted, then: [storedData < this.upstream.data.packed]),
      occupied < nextOccupied
    ]);
  }
}

/// Adapts a ready/valid source to a valid-only consumer.
///
/// The valid-only consumer accepts every asserted-valid cycle, so this adapter
/// keeps the ready/valid input ready at all times.
/// {@category Flow Control}
class ReadyValidToValidOnlyAdapter<LogicType extends Logic> extends Module {
  /// Ready/valid input from the source.
  late final ReadyValidInterface<LogicType> upstream;

  /// Valid-only output to the consumer.
  late final ValidOnlyInterface<LogicType> downstream;

  /// Creates a ready/valid to valid-only adapter.
  ReadyValidToValidOnlyAdapter(
      {required ReadyValidInterface<LogicType> upstream,
      required ValidOnlyInterface<LogicType> downstream,
      super.name = 'ready_valid_to_valid_only_adapter'})
      : super(
            definitionName: 'ReadyValidToValidOnlyAdapter_'
                '${payloadShapesIdentity([upstream.data, downstream.data])}') {
    _validatePayloads(upstream.data, downstream.data);
    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterfaceFrom(
      ValidOnlyInterface<LogicType>(cloneInterfacePayload(downstream.data)),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    this.upstream.ready <= Const(1);
    this.downstream.valid <= this.upstream.valid;
    connectPackedPayload(this.downstream.data, this.upstream.data.packed);
  }
}
