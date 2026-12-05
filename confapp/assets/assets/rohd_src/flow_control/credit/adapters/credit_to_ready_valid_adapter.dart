// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_to_ready_valid_adapter.dart
// Single-clock buffered conversion from returned credits to ready/valid.
//
// 2026 July 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Converts a single-pool credit channel to a buffered ready/valid channel.
///
/// The adapter has [depth] storage entries. Each accepted credit-channel item
/// occupies one entry, and every accepted downstream item produces one
/// [CreditInterface.creditReturn] pulse. Credit provisioning is external: the
/// upstream provider must begin with enough credits for the advertised
/// capacity and must not assert valid while the adapter is full.
///
/// The downstream offer is irrevocable. [overflow] flags an upstream valid
/// cycle received while the adapter is full; the item is not retained and no
/// credit is returned for it.
/// {@category Flow Control}
class CreditToReadyValidAdapter<LogicType extends Logic> extends Module {
  /// Credit-controlled upstream input.
  late final CreditInterface<LogicType> upstream;

  /// Irrevocable ready/valid downstream output.
  late final IrrevocableReadyValidInterface<LogicType> downstream;

  /// Number of stored items.
  Logic get occupancy => output('occupancy');

  /// High for an invalid upstream transfer while full.
  Logic get overflow => output('overflow');

  /// Configured receiver capacity and expected initial credit provisioning.
  final int depth;

  /// Module clock.
  @protected
  late final Logic clk;

  /// Module reset.
  @protected
  late final Logic reset;

  /// Creates a buffered credit-to-ready-valid adapter.
  CreditToReadyValidAdapter({
    required Logic clk,
    required Logic reset,
    required CreditInterface<LogicType> upstream,
    required ReadyValidInterface<LogicType> downstream,
    required this.depth,
    String name = 'credit_to_ready_valid_adapter',
  }) : super(
          definitionName: 'CreditToReadyValidAdapter_D$depth'
              '_${upstream.data.name}_${payloadShapeIdentity(upstream.data)}_'
              '${payloadShapeIdentity(downstream.data)}',
          name: name,
        ) {
    if (depth < 1) {
      throw ArgumentError.value(depth, 'depth', 'Must be at least one.');
    }
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        ignoreConstantNames: true)) {
      throw ArgumentError('Adapter payload shapes must be compatible.');
    }
    downstream.requireConsumerComposableWith(
      ReadyValidContract.irrevocable,
      providerName: name,
    );

    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    addOutput('occupancy', width: (depth + 1).log2Ceil);
    addOutput('overflow');
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<LogicType>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final writeData = this.upstream.data.cloneTyped();
    final writeEnable = Logic(name: '${name}_write_enable');
    final readEnable = Logic(name: '${name}_read_enable');
    final core = FifoCoreFunctor<LogicType>(
      depth: depth,
      generateOccupancy: true,
    );
    final binding = core.construct(
      FifoCoreRequest<LogicType>(
        clk: this.clk,
        reset: this.reset,
        enqueue: writeEnable,
        dequeue: readEnable,
        payload: writeData,
      ),
      name: '${name}_fifo',
    );
    CreditIngressAttachmentPolicy<LogicType>(
      capacity: depth,
      allowUnspecifiedContract: true,
    ).attach(
      upstream: this.upstream,
      canAccept: binding.canEnqueue,
      slotReleased: binding.slotReleased,
      accept: writeEnable,
      payload: writeData,
      overflow: overflow,
      name: '$name upstream',
    );
    ReadyValidEgressAttachmentPolicy<LogicType>().attach(
      downstream: this.downstream,
      offerValid: binding.outputValid,
      payload: binding.output,
      transfer: readEnable,
    );
    occupancy <= binding.occupancy!;
  }
}
