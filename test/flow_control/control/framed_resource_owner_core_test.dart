// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// framed_resource_owner_core_test.dart
// Tests for the protocol-neutral framed resource owner core.
//
// 2026 December 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

// A beat is two bits: bit 0 marks the first beat and bit 1 the final beat.
Logic _first(Logic beat) => beat[0];
Logic _final(Logic beat) => beat[1];

class _Bench {
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic beatValid = Logic();
  final Logic beat = Logic(width: 2);
  final Logic transfer = Logic();
  final Logic allocate = Logic();
  final Logic allocatedResource = Logic(width: 2);
  final Logic takeRelease = Logic();
  final Logic cancel = Logic();
  final Logic completion = Logic();
  late final FramedResourceOwner<Logic> owner;

  _Bench({bool deferred = false}) {
    owner = FramedResourceOwner<Logic>(
      clk: clk,
      reset: reset,
      beatValid: beatValid,
      beat: beat,
      transfer: transfer,
      allocate: allocate,
      allocatedResource: allocatedResource,
      takeRelease: takeRelease,
      resourceCount: 4,
      isFirst: _first,
      isFinal: _final,
      cancel: cancel,
      completion: deferred ? completion : null,
    );
  }

  Future<void> start() async {
    await owner.build();
    unawaited(Simulator.run());
    reset.inject(1);
    for (final signal in [
      beatValid,
      beat,
      transfer,
      allocate,
      allocatedResource,
      takeRelease,
      cancel,
      completion,
    ]) {
      signal.inject(0);
    }
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);
  }

  void present({bool first = false, bool last = false}) {
    beatValid.put(1);
    beat.put((first ? 1 : 0) | (last ? 2 : 0));
  }

  void offerResource(int resource) {
    allocate.put(1);
    allocatedResource.put(resource);
  }

  /// Drives one cycle of actions and returns at the next negative edge.
  Future<void> step({bool move = false, bool free = false}) async {
    transfer.inject(move ? 1 : 0);
    takeRelease.inject(free ? 1 : 0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    transfer.put(0);
    takeRelease.put(0);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('owns one resource from the first beat until its release is taken',
      () async {
    final bench = _Bench();
    await bench.start();
    final owner = bench.owner;
    expect(owner.ownershipActive.value, LogicValue.zero);

    bench
      ..present(first: true)
      ..offerResource(2);
    expect(owner.canTransfer.value, LogicValue.one);
    expect(owner.resource.value.toInt(), 2);
    bench.transfer.put(1);
    expect(owner.acquireAccepted.value, LogicValue.one);
    await bench.step(move: true);
    expect(owner.ownershipActive.value, LogicValue.one);

    // A later offer neither replaces the retained resource nor is taken.
    bench
      ..present()
      ..offerResource(1);
    expect(owner.canAllocate.value, LogicValue.zero);
    expect(owner.resource.value.toInt(), 2);
    bench.transfer.put(1);
    expect(owner.acquireAccepted.value, LogicValue.zero);
    await bench.step(move: true);

    bench
      ..present(last: true)
      ..transfer.put(1);
    expect(owner.finalAccepted.value, LogicValue.one);
    await bench.step(move: true);
    expect(owner.releaseValid.value, LogicValue.one);
    expect(owner.releaseResource.value.toInt(), 2);
    expect(owner.ownershipActive.value, LogicValue.one);

    // The release offer is retained until it is taken.
    await bench.step();
    expect(owner.releaseValid.value, LogicValue.one);
    expect(owner.releaseResource.value.toInt(), 2);
    bench.takeRelease.put(1);
    expect(owner.releaseAccepted.value, LogicValue.one);
    await bench.step(free: true);
    expect(owner.ownershipActive.value, LogicValue.zero);
    expect(owner.releaseValid.value, LogicValue.zero);

    await Simulator.endSimulation();
  });

  test('ignores actions offered while their conditions are low', () async {
    final bench = _Bench();
    await bench.start();
    final owner = bench.owner;

    // An idle owner offers no release to take.
    await bench.step(free: true);
    expect(owner.ownershipActive.value, LogicValue.zero);

    // A body beat cannot start a frame, even with a resource offered.
    bench
      ..present()
      ..offerResource(1);
    expect(owner.canTransfer.value, LogicValue.zero);
    expect(owner.bodyWithoutOwnership.value, LogicValue.one);
    await bench.step(move: true);
    expect(owner.ownershipActive.value, LogicValue.zero);

    // A first beat cannot transfer without a resource.
    bench
      ..present(first: true)
      ..allocate.put(0);
    expect(owner.canAllocate.value, LogicValue.one);
    expect(owner.canTransfer.value, LogicValue.zero);
    await bench.step(move: true);
    expect(owner.ownershipActive.value, LogicValue.zero);

    // An offered resource is not taken without a presented beat.
    bench
      ..allocate.put(1)
      ..beatValid.put(0);
    expect(owner.canTransfer.value, LogicValue.one);
    expect(owner.transferValid.value, LogicValue.zero);
    await bench.step(move: true);
    expect(owner.ownershipActive.value, LogicValue.zero);

    bench.beatValid.put(1);
    await bench.step(move: true);
    expect(owner.ownershipActive.value, LogicValue.one);

    // Inside a frame, neither another first beat nor a release is taken.
    expect(owner.nestedFirst.value, LogicValue.one);
    expect(owner.canTransfer.value, LogicValue.zero);
    await bench.step(move: true, free: true);
    expect(owner.ownershipActive.value, LogicValue.one);
    expect(owner.releaseValid.value, LogicValue.zero);

    await Simulator.endSimulation();
  });

  test('a single-beat frame holds off the next frame until its release',
      () async {
    final bench = _Bench();
    await bench.start();
    final owner = bench.owner;

    bench
      ..present(first: true, last: true)
      ..offerResource(3)
      ..transfer.put(1);
    expect(owner.acquireAccepted.value, LogicValue.one);
    expect(owner.finalAccepted.value, LogicValue.one);
    await bench.step(move: true);
    expect(owner.releaseValid.value, LogicValue.one);
    expect(owner.releaseResource.value.toInt(), 3);

    // The next first beat and its resource wait for the release.
    bench.offerResource(0);
    expect(owner.canTransfer.value, LogicValue.zero);
    expect(owner.canAllocate.value, LogicValue.zero);
    expect(owner.resource.value.toInt(), 3);
    await bench.step(move: true, free: true);
    expect(owner.ownershipActive.value, LogicValue.zero);

    expect(owner.canTransfer.value, LogicValue.one);
    expect(owner.resource.value.toInt(), 0);
    await bench.step(move: true);
    expect(owner.releaseValid.value, LogicValue.one);
    expect(owner.releaseResource.value.toInt(), 0);

    await Simulator.endSimulation();
  });

  test('defers the release of a final beat until completion', () async {
    final bench = _Bench(deferred: true);
    await bench.start();
    final owner = bench.owner;

    bench
      ..present(first: true, last: true)
      ..offerResource(2);
    await bench.step(move: true);
    expect(owner.ownershipActive.value, LogicValue.one);
    expect(owner.releaseValid.value, LogicValue.zero);

    // No further beat transfers while the final beat is in flight.
    bench.present();
    expect(owner.canTransfer.value, LogicValue.zero);
    await bench.step(move: true);
    expect(owner.releaseValid.value, LogicValue.zero);

    bench.completion.inject(1);
    await bench.step();
    bench.completion.inject(0);
    expect(owner.releaseValid.value, LogicValue.one);
    expect(owner.releaseResource.value.toInt(), 2);
    await bench.step(free: true);
    expect(owner.ownershipActive.value, LogicValue.zero);

    // A completion in the cycle of the final beat releases without waiting.
    bench.present(first: true, last: true);
    bench.completion.inject(1);
    await bench.step(move: true);
    expect(owner.releaseValid.value, LogicValue.one);

    await Simulator.endSimulation();
  });

  test('cancel releases an owned resource without transferring a beat',
      () async {
    final bench = _Bench();
    await bench.start();
    final owner = bench.owner;

    // An idle owner has nothing to cancel, but takes no beat or resource.
    bench
      ..present(first: true)
      ..offerResource(1)
      ..cancel.put(1);
    expect(owner.canTransfer.value, LogicValue.zero);
    expect(owner.canAllocate.value, LogicValue.zero);
    expect(owner.cancelled.value, LogicValue.zero);
    bench.cancel.put(0);
    await bench.step(move: true);
    expect(owner.ownershipActive.value, LogicValue.one);

    bench
      ..present()
      ..cancel.put(1);
    expect(owner.transferValid.value, LogicValue.zero);
    expect(owner.cancelled.value, LogicValue.one);
    await bench.step(move: true);
    bench.cancel.put(0);
    expect(owner.cancelled.value, LogicValue.zero);
    expect(owner.releaseValid.value, LogicValue.one);
    expect(owner.releaseResource.value.toInt(), 1);

    await Simulator.endSimulation();
  });

  test('builds beneath a parent-owned hardware boundary', () async {
    final harness = _OwnerHarness();
    await harness.build();

    final core =
        harness.subModules.whereType<FramedResourceOwner<Logic>>().single;
    expect(
      core.inputs.keys,
      containsAll([
        'beatValid',
        'beat',
        'transfer',
        'allocate',
        'allocatedResource',
        'takeRelease',
      ]),
    );
    expect(
      harness.dumpSystemVerilog(),
      contains('module FramedResourceOwner_R4_NoCancel_Immediate_'),
    );
  });

  test('rejects a resource input that cannot name every resource', () {
    FramedResourceOwner<Logic> owner(
            {required int resourceCount, required int resourceWidth}) =>
        FramedResourceOwner<Logic>(
          clk: Logic(),
          reset: Logic(),
          beatValid: Logic(),
          beat: Logic(width: 2),
          transfer: Logic(),
          allocate: Logic(),
          allocatedResource: Logic(width: resourceWidth),
          takeRelease: Logic(),
          resourceCount: resourceCount,
          isFirst: _first,
          isFinal: _final,
        );

    expect(
        () => owner(resourceCount: 4, resourceWidth: 1), throwsArgumentError);
    expect(
        () => owner(resourceCount: 0, resourceWidth: 1), throwsArgumentError);
    expect(() => owner(resourceCount: 4, resourceWidth: 2), returnsNormally);
  });
}

class _OwnerHarness extends Module {
  _OwnerHarness() : super(definitionName: 'FramedResourceOwnerHarness') {
    final owner = FramedResourceOwner<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      beatValid: addInput('beatValid', Logic()),
      beat: addInput('beat', Logic(width: 2), width: 2),
      transfer: addInput('transfer', Logic()),
      allocate: addInput('allocate', Logic()),
      allocatedResource:
          addInput('allocatedResource', Logic(width: 2), width: 2),
      takeRelease: addInput('takeRelease', Logic()),
      resourceCount: 4,
      isFirst: _first,
      isFinal: _final,
    );
    for (final port in [
      owner.canTransfer,
      owner.transferValid,
      owner.canAllocate,
      owner.releaseValid,
      owner.releaseResource,
      owner.ownershipActive,
    ]) {
      addOutput(port.name, width: port.width) <= port;
    }
  }
}
