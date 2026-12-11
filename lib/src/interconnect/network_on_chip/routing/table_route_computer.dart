// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// table_route_computer.dart
// Address-range / ID-table route computer (system address map).
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

/// One inclusive address or ID range mapped to a destination output port.
/// {@category Interconnect}
class RouteTableEntry {
  /// Inclusive lower bound of the matched address range.
  final BigInt start;

  /// Inclusive upper bound of the matched address range.
  final BigInt end;

  /// Destination output port index in `0 .. outputCount - 1`.
  final int outputPort;

  /// Creates an inclusive route-table rule.
  RouteTableEntry({
    required this.start,
    required this.end,
    required this.outputPort,
  }) {
    if (start.isNegative || end < start) {
      throw ArgumentError('RouteTableEntry requires 0 <= start <= end.');
    }
    if (outputPort < 0) {
      throw ArgumentError.value(
          outputPort, 'outputPort', 'Must be non-negative.');
    }
  }

  /// Convenience constructor using integer bounds.
  factory RouteTableEntry.range({
    required int start,
    required int end,
    required int outputPort,
  }) =>
      RouteTableEntry(
        start: BigInt.from(start),
        end: BigInt.from(end),
        outputPort: outputPort,
      );
}

/// Combinational system address map / route-table lookup.
///
/// Evaluates `address` against [entries] and produces an [outputMask] (one bit
/// per output port) as well as the lowest-indexed matching [outputPort].
/// Asserts [noMatch] when no entry matches and [multipleMatch] when two or more
/// entries match simultaneously.
/// {@category Interconnect}
class TableRouteComputer extends Module {
  /// Number of destination output ports.
  final int outputCount;

  /// Configured route-table rules.
  final List<RouteTableEntry> entries;

  /// Lowest-indexed matched output port, or zero when [noMatch] is asserted.
  Logic get outputPort => output('outputPort');

  /// Bitmask of matched output ports (`width == outputCount`).
  Logic get outputMask => output('outputMask');

  /// Asserted when `address` matches no rule in [entries].
  Logic get noMatch => output('noMatch');

  /// Asserted when `address` matches more than one rule in [entries].
  Logic get multipleMatch => output('multipleMatch');

  /// Creates a combinational table route computer.
  TableRouteComputer({
    required Logic address,
    required this.outputCount,
    required List<RouteTableEntry> entries,
    super.name = 'table_route_computer',
  })  : entries = List.unmodifiable(entries),
        super(
          definitionName:
              'TableRouteComputer_W${address.width}_O${outputCount}_'
              'E${entries.length}',
        ) {
    if (outputCount < 1) {
      throw ArgumentError.value(outputCount, 'outputCount', 'Must be >= 1.');
    }
    if (address.width < 1) {
      throw ArgumentError.value(address.width, 'address.width', 'Must be >= 1');
    }
    final maxAddr = (BigInt.one << address.width) - BigInt.one;
    for (final entry in entries) {
      if (entry.outputPort >= outputCount) {
        throw ArgumentError(
          'Entry outputPort ${entry.outputPort} out of range for '
          'outputCount $outputCount.',
        );
      }
      if (entry.end > maxAddr) {
        throw ArgumentError(
          'Entry end ${entry.end} exceeds ${address.width}-bit address space.',
        );
      }
    }

    final addr = addInput('address', address, width: address.width);
    final portWidth = max(1, (outputCount - 1).bitLength);
    addOutput('outputPort', width: portWidth);
    addOutput('outputMask', width: outputCount);
    addOutput('noMatch');
    addOutput('multipleMatch');

    final entryMatches = <Logic>[];
    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final startConst = Const(entry.start, width: addr.width);
      final endConst = Const(entry.end, width: addr.width);
      final match = (addr.gte(startConst) & addr.lte(endConst))
          .named('${name}_entry_${i}_match');
      entryMatches.add(match);
    }

    final maskBits = <Logic>[];
    for (var port = 0; port < outputCount; port++) {
      final matchesForPort = [
        for (var i = 0; i < entries.length; i++)
          if (entries[i].outputPort == port) entryMatches[i],
      ];
      maskBits.add(
        matchesForPort.isEmpty ? Const(0) : matchesForPort.rconcat().or(),
      );
    }
    outputMask <= maskBits.rconcat();

    if (entryMatches.isEmpty) {
      noMatch <= Const(1);
      multipleMatch <= Const(0);
      outputPort <= Const(0, width: portWidth);
    } else {
      final anyMatch = entryMatches.rconcat().or();
      noMatch <= ~anyMatch;

      Logic seenOne = Const(0);
      Logic seenTwo = Const(0);
      for (final match in entryMatches) {
        seenTwo = seenTwo | (seenOne & match);
        seenOne = seenOne | match;
      }
      multipleMatch <= seenTwo;

      Logic selected = Const(0, width: portWidth);
      for (var i = entries.length - 1; i >= 0; i--) {
        selected = mux(
          entryMatches[i],
          Const(entries[i].outputPort, width: portWidth),
          selected,
        );
      }
      outputPort <= selected;
    }
  }
}
