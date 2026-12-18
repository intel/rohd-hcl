// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// automatic_memory_mapper.dart
// Chooses a memory implementation and the mappings a request needs.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';

/// A memory implementation that an [AutomaticMemoryMapper] may build on.
class MemoryMacroOption {
  /// The implementation, such as an external macro functor.
  final SynchronousMemoryFunctor functor;

  /// The cost of one instance with `entryCount` words of `dataWidth` bits.
  ///
  /// A technology supplies this, for example from a table of macro areas.
  /// The default, [storedBits], favors the mapping that stores the fewest
  /// bits.
  final double Function(int entryCount, int dataWidth) instanceCost;

  /// Creates an option for [functor] with an [instanceCost].
  const MemoryMacroOption(this.functor, {this.instanceCost = storedBits});

  /// The number of bits an instance stores.
  static double storedBits(int entryCount, int dataWidth) =>
      entryCount * dataWidth.toDouble();
}

/// The mapping an [AutomaticMemoryMapper] built for one option.
class MemoryMappingPlan {
  /// The option the mapping builds on.
  final MemoryMacroOption option;

  /// The option's functor with [mappings] applied.
  final SynchronousMemoryFunctor functor;

  /// The mappings applied to the option, innermost first.
  final List<String> mappings;

  /// The number of instances of the option's implementation.
  final int instanceCount;

  /// The entry count of the deepest instance.
  final int instanceEntryCount;

  /// The data width of the widest instance.
  final int instanceDataWidth;

  /// [instanceCount] times the option's cost of one instance.
  final double cost;

  MemoryMappingPlan._(this.option, this.functor, List<String> mappings,
      this.instanceCount, this.instanceEntryCount, this.instanceDataWidth)
      : mappings = List.unmodifiable(mappings),
        cost = instanceCount *
            option.instanceCost(instanceEntryCount, instanceDataWidth);

  @override
  String toString() => '${functor.identity}: $instanceCount x '
      '$instanceEntryCount entries of $instanceDataWidth bits, cost $cost';
}

/// Chooses, for each request, one of several memory implementations and the
/// mappings that make it serve the request.
///
/// For every option the mapper applies only the mappings the request needs,
/// in a fixed order from the implementation outward:
///
/// 1. `maskAdapted` when the request's mask segments are not the option's.
/// 2. `widthTiled` and `depthTiled` when the word or depth is too large.
/// 3. `banked` when the request promises
///    [SynchronousMemoryAccess.distinctBanks] and has more ports than the
///    option; otherwise `replicated` for read ports and `multiWritten` for
///    write ports.
/// 4. `outputRegistered` when the request's read latency is longer than the
///    option provides.
///
/// It keeps the options whose mapping accepts the request and chooses the
/// lowest [MemoryMappingPlan.cost], preferring the earlier option on a tie.
/// The cost counts instances of the option at their largest geometry; it
/// does not count the logic of the mappings or a live value table.
///
/// [functor] is an ordinary [SynchronousMemoryFunctor], so it can be the
/// `sramFunctor` of a `MemoryConfiguration`. Its `simulationModel` makes the
/// same choice over the options' models.
class AutomaticMemoryMapper {
  /// The implementations to choose from, in order of preference.
  final List<MemoryMacroOption> options;

  /// Stable SystemVerilog-safe identity of [functor].
  final String identity;

  /// Creates a mapper over [options].
  ///
  /// Every option must have the same storage reset behavior, implementation
  /// kind and write latency, because [functor] advertises one of each.
  AutomaticMemoryMapper(List<MemoryMacroOption> options,
      {this.identity = 'automatic'})
      : options = List.unmodifiable(options) {
    if (options.isEmpty) {
      throw ArgumentError('At least one memory option is required.');
    }
    final first = options.first.functor.capabilities;
    if (options.any((option) =>
        option.functor.capabilities.resetBehavior != first.resetBehavior ||
        option.functor.capabilities.implementationKind !=
            first.implementationKind ||
        option.functor.capabilities.writeLatency != first.writeLatency)) {
      throw ArgumentError('Memory options must share a storage reset '
          'behavior, an implementation kind and a write latency.');
    }
  }

  /// The lowest-cost mapping that serves [request].
  ///
  /// Throws an [ArgumentError] naming why each option was refused when none
  /// can serve it.
  MemoryMappingPlan plan(SynchronousMemoryRequest request) {
    MemoryMappingPlan? best;
    final refusals = <String>[];
    for (final option in options) {
      try {
        final candidate = _planFor(option, request);
        if (best == null || candidate.cost < best.cost) {
          best = candidate;
        }
      } on Object catch (error) {
        if (error is! ArgumentError) {
          rethrow;
        }
        refusals.add('${option.functor.identity}: ${error.message}');
      }
    }
    return best ??
        (throw ArgumentError('No memory option serves the request. '
            '${refusals.join(' ')}'));
  }

  /// The functor that builds the chosen mapping for each request.
  late final SynchronousMemoryFunctor functor = _functor();

  SynchronousMemoryFunctor _functor() {
    final first = options.first.functor.capabilities;
    return SynchronousMemoryFunctor(
        identity: identity,
        capabilities: SynchronousMemoryCapabilities(
            supportsMaskedWrites: true,
            supportedReadUnderWrite: {
              for (final option in options)
                ...option.functor.capabilities.supportedReadUnderWrite,
            },
            // An option with a write-port limit may be given more ports
            // by a live value table.
            distinctWriteAddresses: options.any((option) =>
                option.functor.capabilities.distinctWriteAddresses ||
                option.functor.capabilities.maximumWritePorts != null),
            supportsSeparateReadClock: options.any((option) =>
                option.functor.capabilities.supportsSeparateReadClock),
            resetBehavior: first.resetBehavior,
            implementationKind: first.implementationKind,
            writeLatency: first.writeLatency),
        simulationModel: () => AutomaticMemoryMapper([
              for (final option in options)
                MemoryMacroOption(option.functor.simulationModel,
                    instanceCost: option.instanceCost),
            ], identity: '${identity}_model')
                .functor,
        resolve: (request) {
          plan(request);
          return SynchronousMemoryContract(
              readLatency: request.readLatency,
              writeLatency: first.writeLatency,
              readUnderWrite: request.readUnderWrite,
              resetBehavior: first.resetBehavior,
              implementationKind: first.implementationKind);
        },
        build: (
            {required clk,
            required reset,
            required writePorts,
            required readPorts,
            required entryCount,
            required readLatency,
            required writeLatency,
            required readUnderWrite,
            required name}) {
          final request = SynchronousMemoryBuildScope.request!;
          plan(request).functor(
              clk: clk,
              reset: reset,
              writePorts: writePorts,
              readPorts: readPorts,
              entryCount: entryCount,
              readLatency: readLatency,
              writeLatency: writeLatency,
              readUnderWrite: readUnderWrite,
              access: request.access,
              name: name);
        });
  }

  /// Applies the mappings [request] needs to [option] and checks the result.
  static MemoryMappingPlan _planFor(
      MemoryMacroOption option, SynchronousMemoryRequest request) {
    final limits = option.functor.capabilities;
    final mappings = <String>[];
    var functor = option.functor;
    var instances = 1;
    var entryCount = request.entryCount;
    var dataWidth = request.dataWidth;

    bool exceeds(int needed, int? limit) => limit != null && needed > limit;
    final writes = request.writePortCount;
    final reads = request.readPortCount;
    final demand = request.access.demand(readPorts: reads, writePorts: writes);
    final moreWrites = exceeds(writes, limits.maximumWritePorts);
    final moreReads = exceeds(reads, limits.maximumReadPorts);
    final moreAccesses =
        exceeds(demand.accesses, limits.maximumConcurrentAccesses);
    final bankCount = moreWrites || moreReads || moreAccesses
        ? request.access.distinctBankCount
        : null;
    if (bankCount != null) {
      // Banking is outermost, so the mappings inside serve one bank.
      entryCount = SynchronousMemoryBankTopology(
              bankCount: bankCount,
              mapping: request.access.distinctBankMapping,
              entryCount: entryCount)
          .bankEntryCount(0);
      instances *= bankCount;
    }

    var segments =
        (request.maskSegmentWidths ?? const <int?>[]).whereType<int>().toSet();
    if (request.maskedWritePorts.contains(true)) {
      if (!limits.supportsMaskedWrites && segments.length == 1) {
        functor = functor.maskAdapted();
        mappings.add('maskAdapted()');
        instances *= dataWidth ~/ segments.single;
        dataWidth = segments.single;
        // Each slice is now written whole, so it can be divided further.
        segments = {};
      } else if (limits.maskSegmentWidth != null &&
          segments.any((segment) => segment != limits.maskSegmentWidth)) {
        functor = functor.maskAdapted();
        mappings.add('maskAdapted()');
      }
    }

    final widest = limits.maximumDataWidth;
    if (widest != null && dataWidth > widest) {
      // A slice holds whole mask segments.
      final segment = segments.fold(1, _leastCommonMultiple);
      final slice = widest - widest % segment;
      if (slice < 1) {
        throw ArgumentError('Its $widest-bit words are narrower than a '
            '$segment-bit mask segment.');
      }
      functor = functor.widthTiled(sliceWidth: slice);
      mappings.add('widthTiled(sliceWidth: $slice)');
      instances *= (dataWidth + slice - 1) ~/ slice;
      dataWidth = slice;
    }

    final deepest = limits.maximumEntryCount;
    if (deepest != null && entryCount > deepest) {
      final tile = 1 << (deepest.bitLength - 1);
      functor = functor.depthTiled(tileEntryCount: tile);
      mappings.add('depthTiled(tileEntryCount: $tile)');
      instances *= (entryCount + tile - 1) ~/ tile;
      entryCount = tile;
    }

    if (bankCount != null) {
      final mapping = request.access.distinctBankMapping;
      functor = functor.banked(bankCount: bankCount, mapping: mapping);
      mappings.add('banked(bankCount: $bankCount, mapping: ${mapping.name})');
    } else {
      if (moreReads) {
        final perCopy = limits.maximumReadPorts!;
        functor = functor.replicated();
        mappings.add('replicated()');
        instances *= (reads + perCopy - 1) ~/ perCopy;
      }
      if (moreWrites) {
        functor = functor.multiWritten();
        mappings.add('multiWritten()');
        instances *= writes;
      }
    }

    final longest = limits.maximumReadLatency;
    if (longest != null && request.readLatency > longest) {
      final stages = request.readLatency - longest;
      functor = functor.outputRegistered(stages: stages);
      mappings.add('outputRegistered(stages: $stages)');
    }

    functor.resolve(request);
    return MemoryMappingPlan._(
        option, functor, mappings, instances, entryCount, dataWidth);
  }

  static int _leastCommonMultiple(int left, int right) =>
      left ~/ left.gcd(right) * right;
}
