// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_tag_allocator.dart
// Atomic ready/valid join of payload dispatch and tag allocation.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Atomically joins an untagged payload with an allocated tag.
///
/// Neither [upstream] nor [allocation] advances until [downstream] accepts the
/// combined transfer. The provider must supply an irrevocable allocation
/// offer, so a stalled downstream sees a stable tag.
/// {@category Flow Control}
class ReadyValidTagAllocator<LogicType extends Logic> extends Module {
  /// Untagged payload stream to dispatch.
  late final ReadyValidInterface<LogicType> upstream;

  /// Irrevocable tag-allocation stream joined to [upstream].
  late final IrrevocableReadyValidInterface<Logic> allocation;

  /// Tagged payload stream produced by the atomic join.
  late final IrrevocableReadyValidInterface<Tagged<LogicType>> downstream;

  /// Creates an atomic allocation and dispatch join.
  ReadyValidTagAllocator({
    required ReadyValidInterface<LogicType> upstream,
    required IrrevocableReadyValidInterface<Logic> allocation,
    required ReadyValidInterface<Tagged<LogicType>> downstream,
    super.name = 'ready_valid_tag_allocator',
  }) : super(
          definitionName: 'ReadyValidTagAllocator_'
              'W${upstream.data.width}_TW${allocation.data.width}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
        ) {
    if (downstream.data.tag.width != allocation.data.width ||
        !rohdPayloadsCompatible([upstream.data, downstream.data.data],
            ignoreConstantNames: true)) {
      throw ArgumentError('Downstream payload and tag widths must match the '
          'upstream payload and allocator index widths.');
    }
    upstream.requireProviderComposableWith(ReadyValidContract.validThenReady,
        consumerName: name);
    allocation.requireProviderComposableWith(ReadyValidContract.irrevocable,
        consumerName: '$name allocator');
    downstream.requireConsumerComposableWith(ReadyValidContract.readyAndValid,
        providerName: name);

    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.allocation = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<Logic>(
          cloneInterfacePayload(allocation.data)),
      allocation,
      PairRole.consumer,
      uniquify: (original) => 'allocation_$original',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<Tagged<LogicType>>(
          downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final joinedValid = (this.upstream.valid & this.allocation.valid)
        .named('${name}_joined_valid');
    final transferReady = this.downstream.ready;

    this.downstream.valid <= joinedValid;
    this.downstream.data.data <= this.upstream.data;
    this.downstream.data.tag <= this.allocation.data;
    this.upstream.ready <= this.allocation.valid & transferReady;
    this.allocation.ready <= this.upstream.valid & transferReady;
  }
}
