// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_framed_resource_owner_test.dart
// Tests packet-scoped ownership of externally allocated resources.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _FramedBeat extends LogicStructure {
  Logic get data => elements[0];
  Logic get first => elements[1];
  Logic get last => elements[2];

  _FramedBeat({String name = 'framedBeat'})
      : super([
          Logic(name: 'data', width: 8),
          Logic(name: 'first'),
          Logic(name: 'last'),
        ], name: name);

  _FramedBeat._clone(LogicStructure original, {String? name})
      : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  _FramedBeat clone({String? name}) => _FramedBeat._clone(this, name: name);
}

class _Harness {
  final bool deferredCompletion;
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic cancel = Logic();
  final Logic completion = Logic();
  final IrrevocableReadyValidInterface<_FramedBeat> upstream =
      IrrevocableReadyValidInterface(_FramedBeat());
  final ReadyValidInterface<_FramedBeat> downstream =
      ReadyValidInterface(_FramedBeat());
  final IrrevocableReadyValidInterface<Logic> allocation =
      IrrevocableReadyValidInterface(Logic(name: 'resource', width: 2));
  final ReadyValidInterface<TagRelease> release =
      ReadyValidInterface(TagRelease(tagWidth: 2));
  late final ReadyValidFramedResourceOwner<_FramedBeat> owner =
      ReadyValidFramedResourceOwner(
    clk: clk,
    reset: reset,
    cancel: cancel,
    completion: deferredCompletion ? completion : null,
    upstream: upstream,
    downstream: downstream,
    allocation: allocation,
    release: release,
    resourceCount: 4,
    isFirst: (beat) => beat.first,
    isFinal: (beat) => beat.last,
  );

  _Harness({this.deferredCompletion = false});

  Future<void> start() async {
    await owner.build();
    unawaited(Simulator.run());
    reset.inject(1);
    cancel.inject(0);
    completion.inject(0);
    upstream
      ..valid.inject(0)
      ..data.data.inject(0)
      ..data.first.inject(0)
      ..data.last.inject(0);
    downstream.ready.inject(1);
    allocation
      ..valid.inject(0)
      ..data.inject(0);
    release.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> offerBeat(
      {required int data, required int first, required int last}) async {
    upstream
      ..valid.inject(1)
      ..data.data.inject(data)
      ..data.first.inject(first)
      ..data.last.inject(last);
    await Simulator.tick();
  }
}

void main() {
  tearDown(Simulator.reset);

  for (final stalledBeat in ['head', 'body', 'tail']) {
    test('defers pulsed cancellation until stalled $stalledBeat transfers',
        () async {
      final harness = _Harness(deferredCompletion: true);
      await harness.start();
      harness.allocation
        ..valid.inject(1)
        ..data.inject(2);
      if (stalledBeat != 'head') {
        await harness.offerBeat(data: 0x40, first: 1, last: 0);
        await harness.clk.nextPosedge;
        harness.allocation.valid.inject(0);
      }
      harness.downstream.ready.inject(0);
      await harness.offerBeat(
          data: 0x41,
          first: stalledBeat == 'head' ? 1 : 0,
          last: stalledBeat == 'tail' ? 1 : 0);
      await harness.clk.nextPosedge;
      final heldData = harness.downstream.data.value;
      harness.cancel.inject(1);
      await harness.clk.nextNegedge;
      expect(harness.downstream.valid.value, LogicValue.one);
      expect(harness.downstream.data.value, heldData);
      expect(harness.owner.cancelled.value, LogicValue.zero);
      expect(harness.release.valid.value, LogicValue.zero);
      await harness.clk.nextPosedge;
      harness.cancel.inject(0);
      for (var cycle = 0; cycle < 2; cycle++) {
        await harness.clk.nextPosedge;
        expect(harness.downstream.valid.value, LogicValue.one);
        expect(harness.downstream.data.value, heldData);
        expect(harness.release.valid.value, LogicValue.zero);
      }
      harness.downstream.ready.inject(1);
      await Simulator.tick();
      expect(harness.downstream.accepted.value, LogicValue.one);
      await harness.clk.nextPosedge;
      harness.allocation.valid.inject(0);
      await harness.offerBeat(data: 0x42, first: 0, last: 0);
      expect(harness.upstream.ready.value, LogicValue.zero);
      expect(harness.downstream.valid.value, LogicValue.zero);
      expect(harness.owner.cancelled.value, LogicValue.one);
      await harness.clk.nextPosedge;
      harness.upstream.valid.inject(0);
      expect(harness.release.valid.value, LogicValue.one);
      expect(harness.release.data.tag.value.toInt(), 2);
      harness.release.ready.inject(1);
      await harness.clk.nextPosedge;
      expect(harness.owner.ownershipActive.value, LogicValue.zero);
      await Simulator.endSimulation();
    });
  }

  test('retains one resource from head through tail and stalled release',
      () async {
    final harness = _Harness();
    await harness.start();

    harness.allocation
      ..valid.inject(1)
      ..data.inject(2);
    await harness.offerBeat(data: 0x10, first: 1, last: 0);
    expect(harness.upstream.ready.value, LogicValue.one);
    expect(harness.downstream.valid.value, LogicValue.one);
    expect(harness.owner.resource.value.toInt(), 2);
    await harness.clk.nextPosedge;
    harness.allocation
      ..valid.inject(0)
      ..data.inject(1);

    await harness.offerBeat(data: 0x11, first: 0, last: 0);
    expect(harness.owner.ownershipActive.value, LogicValue.one);
    expect(harness.owner.resource.value.toInt(), 2);
    await harness.clk.nextPosedge;

    await harness.offerBeat(data: 0x12, first: 0, last: 1);
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);
    expect(harness.release.valid.value, LogicValue.one);
    expect(harness.release.data.tag.value.toInt(), 2);
    expect(harness.owner.ownershipActive.value, LogicValue.one);

    await harness.clk.nextPosedge;
    expect(harness.release.valid.value, LogicValue.one,
        reason: 'Release identity must remain irrevocable while stalled.');
    harness.release.ready.inject(1);
    await harness.clk.nextPosedge;
    expect(harness.owner.ownershipActive.value, LogicValue.zero);
    expect(harness.release.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('supports a single-beat frame and waits for resource release', () async {
    final harness = _Harness();
    await harness.start();
    harness.allocation
      ..valid.inject(1)
      ..data.inject(3);
    await harness.offerBeat(data: 0x20, first: 1, last: 1);
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);
    harness.allocation.valid.inject(0);

    expect(harness.owner.acquireAccepted.previousValue, LogicValue.one);
    expect(harness.owner.finalAccepted.previousValue, LogicValue.one);
    expect(harness.release.valid.value, LogicValue.one);
    expect(harness.release.data.tag.value.toInt(), 3);
    await Simulator.endSimulation();
  });

  test('defers final release until downstream pipeline completion', () async {
    final harness = _Harness(deferredCompletion: true);
    await harness.start();
    harness.allocation
      ..valid.inject(1)
      ..data.inject(2);
    await harness.offerBeat(data: 0x28, first: 1, last: 1);
    await harness.clk.nextPosedge;
    harness.upstream.valid.inject(0);
    harness.allocation.valid.inject(0);

    expect(harness.owner.ownershipActive.value, LogicValue.one);
    expect(harness.release.valid.value, LogicValue.zero);
    await harness.clk.nextPosedge;
    expect(harness.release.valid.value, LogicValue.zero,
        reason: 'An accepted tail must retain its resource while in flight.');

    harness.completion.inject(1);
    await harness.clk.nextPosedge;
    harness.completion.inject(0);
    expect(harness.release.valid.value, LogicValue.one);
    expect(harness.release.data.tag.value.toInt(), 2);
    await Simulator.endSimulation();
  });

  test('backpressures malformed framing and cancellation releases ownership',
      () async {
    final harness = _Harness();
    await harness.start();

    await harness.offerBeat(data: 0x30, first: 0, last: 0);
    expect(harness.upstream.ready.value, LogicValue.zero);
    expect(harness.owner.bodyWithoutOwnership.value, LogicValue.one);

    harness.allocation
      ..valid.inject(1)
      ..data.inject(1);
    await harness.offerBeat(data: 0x31, first: 1, last: 0);
    await harness.clk.nextPosedge;
    harness.allocation.valid.inject(0);

    await harness.offerBeat(data: 0x32, first: 1, last: 0);
    expect(harness.upstream.ready.value, LogicValue.zero);
    expect(harness.owner.nestedFirst.value, LogicValue.one);

    harness.cancel.inject(1);
    await Simulator.tick();
    expect(harness.downstream.valid.value, LogicValue.zero);
    await harness.clk.nextPosedge;
    harness.cancel.inject(0);
    harness.upstream.valid.inject(0);
    expect(harness.release.valid.value, LogicValue.one);
    expect(harness.release.data.tag.value.toInt(), 1);

    harness.release.ready.inject(1);
    await harness.clk.nextPosedge;
    expect(harness.owner.ownershipActive.value, LogicValue.zero);
    await Simulator.endSimulation();
  });
}
