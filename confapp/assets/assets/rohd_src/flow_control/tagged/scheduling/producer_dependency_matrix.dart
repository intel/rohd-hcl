// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// producer_dependency_matrix.dart
// Indexed producer-column dependency state for scalable wakeup.
//
// 2026 September 4
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A dependency row loaded into a producer dependency matrix slot.
///
/// [dependencies] has one bit per producer identity. A set bit means that the
/// row cannot become ready until that producer is accepted on a wakeup input.
/// The row's [slot] is allocated by the surrounding issue-window policy.
/// {@category Flow Control}
class ProducerDependencyEntry extends LogicStructure {
  /// Physical dependency-matrix slot to replace.
  Logic get slot => elements[0];

  /// Producer columns retained by the row.
  Logic get dependencies => elements[1];

  /// Width of [slot].
  final int slotWidth;

  /// Number of producer columns.
  final int producerCount;

  /// Creates a dependency-row load payload.
  ProducerDependencyEntry({
    required this.slotWidth,
    required this.producerCount,
    String name = 'producer_dependency_entry',
  }) : super([
          Logic(name: 'slot', width: slotWidth),
          Logic(name: 'dependencies', width: producerCount),
        ], name: name) {
    if (slotWidth < 1 || producerCount < 1) {
      throw ArgumentError('Slot width and producer count must be positive.');
    }
  }

  ProducerDependencyEntry._clone(
      LogicStructure original, this.slotWidth, this.producerCount, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  ProducerDependencyEntry clone({String? name}) =>
      ProducerDependencyEntry._clone(this, slotWidth, producerCount, name);
}

String _producerDependencyMatrixDefinitionName(
        int capacity, int producerCount, int loadCount, int slotWidth) =>
    'ProducerDependencyMatrix_C${capacity}_P${producerCount}_'
    'L${loadCount}_S$slotWidth';

/// Stores producer columns and clears them on accepted wakeups.
///
/// This is the general dependency-matrix counterpart to broadcast tag
/// matching. Rows are directly indexed by an external issue-window slot.
/// Accepted [loads] replace rows, accepted wakeups clear the corresponding
/// producer column in every row, and an accepted [cancellationMask] removes
/// rows without making their slots reusable implicitly.
///
/// Load, wakeup, and cancellation channels are always consumed. A load and a
/// wakeup may occur on the same edge; the wakeup is applied to the newly loaded
/// row, enabling dispatch-to-wakeup bypass. Cancellation has final priority.
/// Slot allocation and issue selection remain separate policies.
/// {@category Flow Control}
class ProducerDependencyMatrix extends Module
    implements StateTransactionCapabilityProvider {
  /// Number of dependency rows.
  final int capacity;

  /// Number of producer identities represented by each row.
  final int producerCount;

  /// Number of ordered row-load lanes.
  final int loadLaneCount;

  /// Width of a row slot identity.
  final int slotWidth;

  /// Ordered row replacement requests.
  late final List<ReadyValidInterface<ProducerDependencyEntry>> loads;

  /// Accepted producer wakeup events.
  late final List<ReadyValidInterface<WakeupEvent<Logic>>> wakeups;

  /// Accepted mask clearing rows.
  late final ReadyValidInterface<Logic> cancellationMask;

  /// One bit per occupied dependency row.
  Logic get occupiedRows => output('occupiedRows');

  /// One bit per row with no remaining producer dependencies.
  Logic get readyRows => output('readyRows');

  /// Current producer columns for every row.
  late final List<Logic> dependencyRows;

  /// High for an accepted load targeting an out-of-range row.
  Logic get invalidLoads => output('invalidLoads');

  /// Requested cancellation bits without an occupied row.
  Logic get cancellationMisses => output('cancellationMisses');

  /// Dependency rows are internal hardware state without snapshot transport.
  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.unsupported;

  /// Creates an indexed producer dependency matrix.
  ProducerDependencyMatrix({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<ProducerDependencyEntry>> loads,
    required List<ReadyValidInterface<WakeupEvent<Logic>>> wakeups,
    required this.capacity,
    required this.producerCount,
    ReadyValidInterface<Logic>? cancellationMask,
    super.name = 'producer_dependency_matrix',
  })  : loadLaneCount = loads.length,
        slotWidth = loads.first.data.slotWidth,
        super(
          definitionName: _producerDependencyMatrixDefinitionName(capacity,
              producerCount, loads.length, loads.first.data.slotWidth),
        ) {
    if (capacity < 1 || producerCount < 1 || loads.isEmpty) {
      throw ArgumentError(
          'Capacity, producer count, and load lanes must be positive.');
    }
    final expectedSlotWidth = max(1, capacity.log2Ceil);
    if (slotWidth < expectedSlotWidth ||
        loads.any((load) =>
            load.data.slotWidth != slotWidth ||
            load.data.producerCount != producerCount)) {
      throw ArgumentError('All loads must describe the configured row space.');
    }
    if (wakeups.isEmpty ||
        wakeups.any((wakeup) =>
            wakeup.data.tagWidth < max(1, producerCount.log2Ceil))) {
      throw ArgumentError(
          'Wakeups must contain at least one lane and represent producers.');
    }
    for (final load in loads) {
      load.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }
    for (final wakeup in wakeups) {
      wakeup.requireProviderComposableWith(ReadyValidContract.readyAndValid,
          consumerName: name);
    }
    cancellationMask?.requireProviderComposableWith(
        ReadyValidContract.readyAndValid,
        consumerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.loads = [
      for (var lane = 0; lane < loads.length; lane++)
        addPairInterface(loads[lane], PairRole.consumer,
            uniquify: (original) => 'load_${lane}_$original')
    ];
    this.wakeups = [
      for (var lane = 0; lane < wakeups.length; lane++)
        addPairInterface(wakeups[lane], PairRole.consumer,
            uniquify: (original) => 'wakeup_${lane}_$original')
    ];
    if (cancellationMask == null) {
      this.cancellationMask = ReadyValidInterface(Logic(width: capacity));
      this.cancellationMask.valid <= Const(0);
      this.cancellationMask.data <= Const(0, width: capacity);
    } else {
      this.cancellationMask = addPairInterface(
          cancellationMask, PairRole.consumer,
          uniquify: (original) => 'cancellation_$original');
    }

    addOutput('occupiedRows', width: capacity);
    addOutput('readyRows', width: capacity);
    addOutput('invalidLoads');
    addOutput('cancellationMisses', width: capacity);
    dependencyRows = [
      for (var row = 0; row < capacity; row++)
        addOutput('dependencyRow$row', width: producerCount)
    ];
    for (final load in this.loads) {
      load.ready <= Const(1);
    }
    for (final wakeup in this.wakeups) {
      wakeup.ready <= Const(1);
    }
    this.cancellationMask.ready <= Const(1);

    final occupied = [
      for (var row = 0; row < capacity; row++)
        Logic(name: '${name}_occupied_$row')
    ];
    final dependencies = [
      for (var row = 0; row < capacity; row++)
        Logic(name: '${name}_dependencies_$row', width: producerCount)
    ];
    final validLoad = [
      for (final load in this.loads)
        load.accepted &
            load.data.slot
                .zeroExtend(max(slotWidth + 1, (capacity + 1).log2Ceil))
                .lt(Const(capacity,
                    width: max(slotWidth + 1, (capacity + 1).log2Ceil)))
    ];
    final invalidLoad = [
      for (var lane = 0; lane < this.loads.length; lane++)
        this.loads[lane].accepted & ~validLoad[lane]
    ].rconcat().or();
    final wakeupColumns = [
      for (var producer = 0; producer < producerCount; producer++)
        [
          for (final wakeup in this.wakeups)
            wakeup.accepted &
                wakeup.data.tag.eq(Const(producer, width: wakeup.data.tagWidth))
        ].rconcat().or()
    ];
    final cancellation = mux(this.cancellationMask.accepted,
        this.cancellationMask.data, Const(0, width: capacity));
    final cancellationMiss = [
      for (var row = 0; row < capacity; row++)
        cancellation[row] & ~occupied[row]
    ].rconcat();

    final nextOccupied = <Logic>[];
    final nextDependencies = <Logic>[];
    for (var row = 0; row < capacity; row++) {
      var rowOccupied = occupied[row];
      var rowDependencies = dependencies[row];
      for (var lane = 0; lane < this.loads.length; lane++) {
        final targetsRow = validLoad[lane] & this.loads[lane].data.slot.eq(row);
        rowOccupied = mux(targetsRow, Const(1), rowOccupied);
        rowDependencies = mux(
            targetsRow, this.loads[lane].data.dependencies, rowDependencies);
      }
      for (var producer = 0; producer < producerCount; producer++) {
        rowDependencies = mux(
            wakeupColumns[producer],
            rowDependencies &
                ~Const(LogicValue.filled(producerCount, LogicValue.zero)
                    .withSet(producer, LogicValue.one)),
            rowDependencies);
      }
      rowOccupied = mux(cancellation[row], Const(0), rowOccupied);
      rowDependencies = mux(
          cancellation[row], Const(0, width: producerCount), rowDependencies);
      nextOccupied.add(rowOccupied);
      nextDependencies.add(rowDependencies);
    }

    occupiedRows <= occupied.rconcat();
    readyRows <=
        [
          for (var row = 0; row < capacity; row++)
            (occupied[row] & dependencies[row].eq(0))
        ].rconcat();
    invalidLoads <= invalidLoad;
    cancellationMisses <= cancellationMiss;
    for (var row = 0; row < capacity; row++) {
      dependencyRows[row] <= dependencies[row];
    }

    Sequential(localClk, reset: localReset, resetValues: {
      for (var row = 0; row < capacity; row++) ...{
        occupied[row]: 0,
        dependencies[row]: 0,
      }
    }, [
      for (var row = 0; row < capacity; row++) ...[
        occupied[row] < nextOccupied[row],
        dependencies[row] < nextDependencies[row],
      ]
    ]);
  }
}
