// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_parallel_associative_memory_test.dart
// Common-contract tests for synchronous parallel associative memories.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/memory/associative/parallel_associative_memory.dart';
import 'package:rohd_hcl/memory/associative/synchronous_associative_lookup_port_interface.dart';
import 'package:rohd_hcl/rohd_hcl.dart'
    hide ParallelAssociativeMemory, SynchronousAssociativeLookupPortInterface;
import 'package:test/test.dart';

class _Key extends LogicStructure {
  _Key({String name = 'key'})
      : super([Logic(name: 'bank', width: 3), Logic(name: 'line', width: 5)],
            name: name);

  @override
  _Key clone({String? name}) => _Key(name: name ?? this.name);
}

Future<void> _awaitResponse(Logic clk,
    SynchronousAssociativeLookupPortInterface lookup, int latency) async {
  await clk.nextPosedge;
  await clk.nextNegedge;
  lookup.en.inject(0);
  for (var cycle = 1; cycle < latency; cycle++) {
    await clk.nextPosedge;
    await clk.nextNegedge;
  }
}

Future<void> _runLookupAfterUpdateScenario(
    AssociativeMemoryFunctor functor) async {
  const latency = 2;
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final updates = [
    TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 2),
    TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 2),
  ];
  final lookup = SynchronousAssociativeLookupPortInterface(Logic(width: 8),
      indexWidth: 2, matchEntryCount: 4);
  final binding = functor(
    clk: clk,
    reset: reset,
    updatePorts: updates,
    lookupPorts: [lookup],
    entryCount: 4,
    lookupLatency: latency,
    duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
    matchSelection: AssociativeMatchSelection.highestIndex,
    resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
    lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
    updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
    requiredResetBehavior: AssociativeMemoryResetBehavior.clearValidity,
    name: '${functor.identity}_after_update',
  );
  await binding.memory!.build();
  unawaited(Simulator.run());
  lookup.en.inject(0);
  for (final update in updates) {
    update.en.inject(0);
  }
  reset.inject(1);
  await clk.nextPosedge;
  await clk.nextNegedge;
  reset.inject(0);

  for (final index in [1, 3]) {
    updates[0]
      ..en.inject(1)
      ..index.inject(index)
      ..key.inject(0x5a)
      ..entryValid.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
  }
  updates[0].en.inject(0);
  lookup
    ..en.inject(1)
    ..key.inject(0x5a);
  await _awaitResponse(clk, lookup, latency);
  expect(lookup.valid.value, LogicValue.one);
  expect(lookup.hit.value, LogicValue.one);
  expect(lookup.index.value.toInt(), 3);
  expect(lookup.matchVector!.value.toInt(), 0xa);

  for (var port = 0; port < updates.length; port++) {
    updates[port]
      ..en.inject(1)
      ..index.inject(2)
      ..key.inject(0x70 + port)
      ..entryValid.inject(1);
  }
  lookup
    ..en.inject(1)
    ..key.inject(0x71);
  await _awaitResponse(clk, lookup, latency);
  for (final update in updates) {
    update.en.inject(0);
  }
  expect(lookup.valid.value, LogicValue.one);
  expect(lookup.hit.value, LogicValue.one,
      reason: '${functor.identity} must observe same-edge updates');
  expect(lookup.index.value.toInt(), 2);
  await Simulator.endSimulation();
}

void main() {
  tearDown(Simulator.reset);

  for (final functor in [
    synchronousParallelAssociativeMemoryFunctor,
    behavioralSynchronousAssociativeMemoryFunctor,
  ]) {
    test('${functor.identity} conforms for pipelined lookup-after-update',
        () async {
      await _runLookupAfterUpdateScenario(functor);
    });
  }

  test('lookup-before-update captures pre-update state', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final update =
        TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 2);
    final lookup = SynchronousAssociativeLookupPortInterface(Logic(width: 8),
        indexWidth: 2);
    final binding = synchronousParallelAssociativeMemoryFunctor(
      clk: clk,
      reset: reset,
      updatePorts: [update],
      lookupPorts: [lookup],
      entryCount: 4,
      lookupLatency: 1,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.highestIndex,
      resultShape: AssociativeResultShape.selectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupBeforeUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      requiredResetBehavior: AssociativeMemoryResetBehavior.clearValidity,
      name: 'synchronous_before_update',
    );
    await binding.memory!.build();
    unawaited(Simulator.run());
    update.en.inject(0);
    lookup.en.inject(0);
    reset.inject(1);
    await clk.nextPosedge;
    await clk.nextNegedge;
    reset.inject(0);

    update
      ..en.inject(1)
      ..index.inject(2)
      ..key.inject(0xa5)
      ..entryValid.inject(1);
    lookup
      ..en.inject(1)
      ..key.inject(0xa5);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(lookup.valid.value, LogicValue.one);
    expect(lookup.hit.value, LogicValue.zero);

    update.en.inject(0);
    await clk.nextPosedge;
    await clk.nextNegedge;
    expect(lookup.valid.value, LogicValue.one);
    expect(lookup.hit.value, LogicValue.one);
    expect(lookup.index.value.toInt(), 2);
    await Simulator.endSimulation();
  });

  test('a structured key reaches the parallel key storage', () async {
    final lookup = SynchronousAssociativeLookupPortInterface(_Key(),
        indexWidth: 2, matchEntryCount: 4);
    final binding = synchronousParallelAssociativeMemoryFunctor(
      clk: Logic(),
      reset: Logic(),
      updatePorts: [TypedAssociativeUpdatePortInterface(_Key(), indexWidth: 2)],
      lookupPorts: [lookup],
      entryCount: 4,
      lookupLatency: 1,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      requiredResetBehavior: AssociativeMemoryResetBehavior.clearValidity,
      name: 'structured_key',
    );
    final memory = binding.memory!;
    await memory.build();
    final storage = memory.subModules.whereType<ParallelAssociativeMemory>();
    expect(storage, hasLength(1));
    expect(storage.single.inputs.values.whereType<_Key>(), hasLength(2));
  });
}
