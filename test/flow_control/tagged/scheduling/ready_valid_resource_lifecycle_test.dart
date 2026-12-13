// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_resource_lifecycle_test.dart
// AXI4-read-shaped resource attribution integration test.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';
import 'package:test/test.dart';

class _Axi4ReadAddress extends LogicStructure {
  Logic get address => elements[0];
  Logic get length => elements[1];

  _Axi4ReadAddress()
      : super([
          Logic(name: 'araddr', width: 16),
          Logic(name: 'arlen', width: 8),
        ], name: 'axi4_read_address');

  _Axi4ReadAddress._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _Axi4ReadAddress clone({String? name}) =>
      _Axi4ReadAddress._clone(this, name: name);
}

class _Axi4ReadData extends LogicStructure {
  Logic get data => elements[0];
  Logic get response => elements[1];
  Logic get last => elements[2];

  _Axi4ReadData()
      : super([
          Logic(name: 'rdata', width: 32),
          Logic(name: 'rresp', width: 2),
          Logic(name: 'rlast'),
        ], name: 'axi4_read_data');

  _Axi4ReadData._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _Axi4ReadData clone({String? name}) => _Axi4ReadData._clone(this, name: name);
}

List<Logic> _axiReadAddressRegions(
    {required _Axi4ReadAddress request,
    required int resourceCount,
    required String name}) {
  if (resourceCount != 2) {
    throw ArgumentError.value(resourceCount, 'resourceCount', 'Must be two.');
  }
  return [
    request.address.lt(Const(0x8000, width: request.address.width)),
    ~request.address.lt(Const(0x8000, width: request.address.width)),
  ];
}

Logic _axiReadResponseComplete(_Axi4ReadData response) => response.last;

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('tracks AXI4 read IDs through target attribution and response credits',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final ar = ReadyAndValidInterface<Tagged<_Axi4ReadAddress>>(
        Tagged(_Axi4ReadAddress(), tagWidth: 2));
    final classified = ReadyAndValidInterface<
            ResourceTransaction<_Axi4ReadAddress>>(
        ResourceTransaction(_Axi4ReadAddress(), tagWidth: 2, resourceCount: 2));
    final targetAr = ReadyAndValidInterface<
            ResourceTransaction<_Axi4ReadAddress>>(
        ResourceTransaction(_Axi4ReadAddress(), tagWidth: 2, resourceCount: 2));
    final targetR = ReadyAndValidInterface<Tagged<_Axi4ReadData>>(
        Tagged(_Axi4ReadData(), tagWidth: 2));
    final r = ReadyAndValidInterface<ResourceTransaction<_Axi4ReadData>>(
        ResourceTransaction(_Axi4ReadData(), tagWidth: 2, resourceCount: 2));
    final classifier = ReadyValidResourceClassifier<_Axi4ReadAddress>(
        upstream: ar,
        downstream: classified,
        resourceCount: 2,
        selectionGenerator: _axiReadAddressRegions,
        selectionName: 'axiReadAddressRegions');
    final tracker = ReadyValidResourceTracker<_Axi4ReadAddress, _Axi4ReadData>(
        clk: clk,
        reset: reset,
        upstreamRequests: classified,
        downstreamRequests: targetAr,
        downstreamResponses: targetR,
        upstreamResponses: r,
        resourceCount: 2,
        maxTrackedKeys: 4,
        responseCompletion: _axiReadResponseComplete);
    await classifier.build();
    await tracker.build();
    unawaited(Simulator.run());
    final lifecycle = KeyedTransactionLifecycleChecker<int, int>();

    reset.inject(1);
    ar.valid.inject(0);
    targetAr.ready.inject(1);
    targetR.valid.inject(0);
    r.ready.inject(1);
    await clk.nextPosedge;
    reset.inject(0);

    // ARID 1 targets the low address region, represented by resource 0.
    ar.data.tag.inject(1);
    ar.data.data.address.inject(0x1000);
    ar.data.data.length.inject(3);
    ar.valid.inject(1);
    await clk.nextPosedge;
    expect(targetAr.valid.previousValue, LogicValue.one);
    expect(targetAr.data.tag.previousValue, LogicValue.ofInt(1, 2));
    expect(targetAr.data.resource.previousValue, LogicValue.zero);
    lifecycle.observeRequest(key: 1, resource: 0, cycle: 1);

    // A second request with the same ARID is blocked until the final R beat.
    ar.data.data.address.inject(0x9000);
    await clk.nextPosedge;
    expect(ar.ready.previousValue, LogicValue.zero);
    expect(tracker.duplicateRequest.previousValue, LogicValue.one);
    ar.valid.inject(0);

    targetR.data.tag.inject(1);
    targetR.data.data.data.inject(0xdeadbeef);
    targetR.data.data.response.inject(0);
    targetR.data.data.last.inject(0);
    targetR.valid.inject(1);
    await clk.nextPosedge;
    expect(r.valid.previousValue, LogicValue.one);
    expect(r.data.tag.previousValue, LogicValue.ofInt(1, 2));
    expect(r.data.resource.previousValue, LogicValue.zero);
    expect(tracker.creditReturn.previousValue, LogicValue.ofInt(0, 2));
    expect(lifecycle.observeResponse(key: 1, completes: false, cycle: 3), 0);

    // The non-final R beat retains ARID 1 and its low-region resource.
    targetR.valid.inject(0);
    ar.data.data.address.inject(0x9000);
    ar.valid.inject(1);
    await clk.nextPosedge;
    expect(ar.ready.previousValue, LogicValue.zero);
    expect(tracker.duplicateRequest.previousValue, LogicValue.one);
    ar.valid.inject(0);

    targetR.data.data.data.inject(0xfacecafe);
    targetR.data.data.last.inject(1);
    targetR.valid.inject(1);
    ar.data.tag.inject(1);
    ar.data.data.address.inject(0x9000);
    ar.valid.inject(1);
    await clk.nextPosedge;
    expect(r.valid.previousValue, LogicValue.one);
    expect(r.data.resource.previousValue, LogicValue.zero);
    expect(tracker.creditReturn.previousValue, LogicValue.ofInt(1, 2));
    expect(lifecycle.observeResponse(key: 1, completes: true, cycle: 5), 0);
    expect(targetAr.valid.previousValue, LogicValue.one);
    expect(targetAr.data.tag.previousValue, LogicValue.ofInt(1, 2));
    expect(targetAr.data.resource.previousValue, LogicValue.one);
    lifecycle.observeRequest(key: 1, resource: 1, cycle: 5);

    // ARID 2 targets the high address region and returns that region's credit.
    targetR.valid.inject(0);
    ar.valid.inject(0);
    ar.data.tag.inject(2);
    ar.data.data.address.inject(0x9000);
    ar.valid.inject(1);
    await clk.nextPosedge;
    expect(targetAr.data.resource.previousValue, LogicValue.one);
    lifecycle.observeRequest(key: 2, resource: 1, cycle: 6);
    ar.valid.inject(0);
    targetR.data.tag.inject(2);
    targetR.data.data.data.inject(0xcafef00d);
    targetR.valid.inject(1);
    await clk.nextPosedge;
    expect(r.data.resource.previousValue, LogicValue.one);
    expect(tracker.creditReturn.previousValue, LogicValue.ofInt(2, 2));
    expect(lifecycle.observeResponse(key: 2, completes: true, cycle: 7), 1);
    expect(lifecycle.failures, isEmpty);
    expect(lifecycle.outstanding, {1: 1});
    expect(classifier.noMatch.value, LogicValue.zero);
    expect(classifier.multipleMatch.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('quarantines a canceled resource until its stale response completes',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final cancellation =
        ReadyAndValidInterface<TagCancel>(TagCancel(tagWidth: 2));
    final upstreamRequests =
        ReadyAndValidInterface<ResourceTransaction<_Axi4ReadAddress>>(
      ResourceTransaction(_Axi4ReadAddress(), tagWidth: 2, resourceCount: 2),
    );
    final downstreamRequests =
        ReadyAndValidInterface<ResourceTransaction<_Axi4ReadAddress>>(
      ResourceTransaction(_Axi4ReadAddress(), tagWidth: 2, resourceCount: 2),
    );
    final downstreamResponses = ReadyAndValidInterface<Tagged<_Axi4ReadData>>(
      Tagged(_Axi4ReadData(), tagWidth: 2),
    );
    final upstreamResponses =
        ReadyAndValidInterface<ResourceTransaction<_Axi4ReadData>>(
      ResourceTransaction(_Axi4ReadData(), tagWidth: 2, resourceCount: 2),
    );
    final tracker = ReadyValidResourceTracker<_Axi4ReadAddress, _Axi4ReadData>(
      clk: clk,
      reset: reset,
      upstreamRequests: upstreamRequests,
      downstreamRequests: downstreamRequests,
      downstreamResponses: downstreamResponses,
      upstreamResponses: upstreamResponses,
      resourceCount: 2,
      maxTrackedKeys: 4,
      cancellation: cancellation,
      responseCompletion: _axiReadResponseComplete,
    );
    await tracker.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstreamRequests.valid.inject(0);
    downstreamRequests.ready.inject(1);
    downstreamResponses.valid.inject(0);
    upstreamResponses.ready.inject(0);
    cancellation.valid.inject(0);
    cancellation.data.tag.inject(0);
    cancellation.data.reason.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstreamRequests.data.tag.inject(1);
    upstreamRequests.data.resource.inject(1);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    upstreamRequests.valid.inject(0);

    cancellation.data.tag.inject(1);
    cancellation.valid.inject(1);
    await clk.nextPosedge;
    expect(tracker.cancelAccepted.previousValue, LogicValue.one);
    cancellation.valid.inject(0);

    // Cancellation quarantines rather than frees the key. A replacement using
    // that same tag must remain blocked until the stale response completes.
    upstreamRequests.data.tag.inject(1);
    upstreamRequests.data.resource.inject(0);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    expect(upstreamRequests.ready.previousValue, LogicValue.zero);
    expect(tracker.duplicateRequest.previousValue, LogicValue.one);
    upstreamRequests.valid.inject(0);

    downstreamResponses.data.tag.inject(1);
    downstreamResponses.data.data.last.inject(0);
    downstreamResponses.valid.inject(1);
    await clk.nextPosedge;
    expect(tracker.canceledResponse.previousValue, LogicValue.one);
    expect(upstreamResponses.valid.value, LogicValue.zero);
    expect(tracker.creditReturn.previousValue, LogicValue.ofInt(0, 2));

    downstreamResponses.data.data.last.inject(1);
    await clk.nextPosedge;
    expect(tracker.canceledResponse.previousValue, LogicValue.one);
    expect(tracker.creditReturn.previousValue, LogicValue.ofInt(2, 2));

    downstreamResponses.valid.inject(0);
    upstreamRequests.data.resource.inject(0);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;
    expect(downstreamRequests.valid.previousValue, LogicValue.one);
    expect(downstreamRequests.data.resource.previousValue, LogicValue.zero);

    upstreamRequests.valid.inject(0);
    upstreamResponses.ready.inject(1);
    cancellation.valid.inject(1);
    downstreamResponses.data.data.last.inject(1);
    downstreamResponses.valid.inject(1);
    await clk.nextPosedge;
    expect(tracker.cancelAccepted.previousValue, LogicValue.zero,
        reason: 'A same-edge terminal response owns the lifecycle completion.');
    await Simulator.endSimulation();
  });

  test('holds a terminal response and key until the restored response accepts',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstreamRequests =
        ReadyAndValidInterface<ResourceTransaction<_Axi4ReadAddress>>(
      ResourceTransaction(_Axi4ReadAddress(), tagWidth: 1, resourceCount: 1),
    );
    final downstreamRequests =
        ReadyAndValidInterface<ResourceTransaction<_Axi4ReadAddress>>(
      ResourceTransaction(_Axi4ReadAddress(), tagWidth: 1, resourceCount: 1),
    );
    final downstreamResponses = ReadyAndValidInterface<Tagged<_Axi4ReadData>>(
      Tagged(_Axi4ReadData(), tagWidth: 1),
    );
    final upstreamResponses =
        ReadyAndValidInterface<ResourceTransaction<_Axi4ReadData>>(
      ResourceTransaction(_Axi4ReadData(), tagWidth: 1, resourceCount: 1),
    );
    final tracker = ReadyValidResourceTracker<_Axi4ReadAddress, _Axi4ReadData>(
      clk: clk,
      reset: reset,
      upstreamRequests: upstreamRequests,
      downstreamRequests: downstreamRequests,
      downstreamResponses: downstreamResponses,
      upstreamResponses: upstreamResponses,
      resourceCount: 1,
      maxTrackedKeys: 1,
      responseCompletion: _axiReadResponseComplete,
    );
    await tracker.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstreamRequests.valid.inject(0);
    downstreamRequests.ready.inject(1);
    downstreamResponses.valid.inject(0);
    upstreamResponses.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstreamRequests.data.tag.inject(0);
    upstreamRequests.data.resource.inject(0);
    upstreamRequests.valid.inject(1);
    await clk.nextPosedge;

    // The terminal response and a replacement request arrive together, but
    // the restored-response consumer stalls. Neither credit nor key reuse may
    // occur until this response handshake actually completes.
    downstreamResponses.data.tag.inject(0);
    downstreamResponses.data.data.last.inject(1);
    downstreamResponses.valid.inject(1);
    await clk.nextPosedge;
    expect(upstreamResponses.valid.value, LogicValue.one);
    expect(upstreamRequests.ready.previousValue, LogicValue.zero);
    expect(tracker.creditReturn.previousValue, LogicValue.zero);
    expect(tracker.duplicateRequest.previousValue, LogicValue.one);

    // Accepting the terminal response returns its resource and admits the held
    // replacement in the same cycle, exercising retirement and allocation.
    upstreamResponses.ready.inject(1);
    await clk.nextPosedge;
    expect(tracker.creditReturn.previousValue, LogicValue.one);
    expect(upstreamRequests.ready.previousValue, LogicValue.one);
    expect(downstreamRequests.valid.previousValue, LogicValue.one);
    await Simulator.endSimulation();
  });
}
