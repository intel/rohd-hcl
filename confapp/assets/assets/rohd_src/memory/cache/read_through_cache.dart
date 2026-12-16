// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// read_through_cache.dart
// Blocking read-through cache for an untagged backing memory.
//
// 2026 December 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Read-only, blocking read-through composition for an untagged backing port.
///
/// Both ports address lines (one payload per address). A client read is
/// accepted on `en & requestReady`. A hit responds one cycle later. A miss
/// issues one backing read and blocks admission through the refill edge.
/// Backing memory must accept each enable and return exactly one valid line
/// at least one cycle later. Neither response port supports backpressure.
/// Reset both peers together. Invalidate resident lines after backing writes.
/// {@category Memory}
@experimental
class ReadThroughCache<T extends Logic> extends Module {
  /// Whether a client request may transfer at this edge.
  Logic get requestReady => output('requestReady');

  /// Unsolicited backing response or a return that could not be installed.
  Logic get protocolError => output('protocolError');

  /// Creates a cache with [setCount] sets and [waysPerSet] ways per set.
  /// [invalidate] blocks admission and clears all lines at the edge. Prior
  /// requests still respond exactly once, but cannot repopulate the cache.
  ReadThroughCache({
    required Logic clk,
    required Logic reset,
    required SynchronousReadDataPortInterface<T> client,
    required SynchronousReadDataPortInterface<T> backing,
    required int setCount,
    Logic? invalidate,
    int waysPerSet = 1,
    super.name = 'read_through_cache',
  }) : super(
            definitionName: widthQualifiedDefinitionName(
                'ReadThroughCache_S${setCount}_W${waysPerSet}_'
                'A${client.addrWidth}_${invalidate == null ? "" : "INV_"}',
                [client.data])) {
    if (client.addrWidth != backing.addrWidth ||
        !rohdPayloadsCompatible([client.data, backing.data])) {
      throw ArgumentError('Client and backing line ports must match.');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    final clear =
        invalidate == null ? Const(0) : addInput('invalidate', invalidate);
    final request = addInterface(client,
        inputTags: {DataPortGroup.control},
        outputTags: {DataPortGroup.data},
        uniquify: (n) => 'client_$n');
    final memory = addInterface(backing,
        inputTags: {DataPortGroup.data},
        outputTags: {DataPortGroup.control},
        uniquify: (n) => 'backing_$n');
    final lookup =
        CacheLookupPort(addrWidth: client.addrWidth, dataSchema: client.data);
    final fill =
        CacheFillPort(addrWidth: client.addrWidth, dataSchema: client.data);
    Cache(
        clk: clk,
        reset: reset | clear,
        lookup: lookup,
        fill: fill,
        setCount: setCount,
        waysPerSet: waysPerSet);

    final miss = ReadResponseTracker(
        clk: clk,
        reset: reset,
        requestIssued: memory.en,
        requestMetadata: request.addr,
        responseValid: memory.valid,
        maximumOutstanding: 1);
    addOutput('requestReady') <= ~clear & lookup.ready & miss.outstanding.eq(0);
    lookup.valid <= request.en & requestReady;
    lookup.address <= request.addr;
    memory.en <= lookup.valid & ~lookup.hit;
    memory.addr <= request.addr;
    final hitValid = flop(clk, lookup.valid & lookup.hit, reset: reset);
    final hitData = flop(clk, lookup.data.packed);

    fill.evictionReady <= Const(1); // All victims are clean.
    final stale = Logic(name: 'stale_refill');
    if (invalidate == null) {
      stale <= Const(0);
    } else {
      stale <=
          flop(
              clk,
              (clear | stale) &
                  miss.outstanding.neq(0) &
                  ~miss.trackedResponseValid,
              reset: reset);
    }
    final discardFill = stale | clear;
    fill.valid <= miss.trackedResponseValid & ~discardFill;
    fill.address <= miss.responseMetadata;
    fill.data <= memory.data;
    request.valid <=
        ~reset &
            (hitValid |
                (miss.trackedResponseValid & (discardFill | fill.ready)));
    connectPackedPayload(
        request.data, mux(hitValid, hitData, memory.data.packed));
    addOutput('protocolError') <=
        miss.unexpectedResponse | (fill.valid & ~fill.ready);
  }
}
