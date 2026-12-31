// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_invalidate_memory.dart
// Associative memory with key lookup and synchronous invalidate-by-key.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/associative/associative_invalidate_memory_model_systemc.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';
import 'package:rohd_hcl/src/memory/contracts/memory_backing.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';
import 'package:rohd_hcl/src/models/sparse_memory_storage.dart';

String _backingName(MemoryConfiguration? memoryConfiguration) =>
    resolveMemoryConfiguration(memoryConfiguration).backing.name;

/// A combinational key lookup with synchronous invalidate-by-key.
class AssociativeInvalidateLookupPort extends Interface<DataPortGroup> {
  /// Width of the lookup key.
  final int keyWidth;

  /// Width of the selected entry index.
  final int indexWidth;

  /// Key to look up.
  Logic get key => port('key');

  /// Invalidates all valid entries matching [key] at the next clock edge.
  Logic get invalidate => port('invalidate');

  /// Index of the first matching entry, or zero on a miss.
  Logic get index => port('index');

  /// Whether a matching entry was found.
  Logic get hit => port('hit');

  /// Creates a lookup port.
  AssociativeInvalidateLookupPort(
      {required this.indexWidth, required this.keyWidth}) {
    if (indexWidth < 1 || keyWidth < 1) {
      throw ArgumentError('Key and index widths must be positive.');
    }
    setPorts([Logic.port('key', keyWidth), Logic.port('invalidate')],
        [DataPortGroup.control]);
    setPorts([Logic.port('index', indexWidth), Logic.port('hit')],
        [DataPortGroup.data]);
  }

  @override
  AssociativeInvalidateLookupPort clone() => AssociativeInvalidateLookupPort(
      indexWidth: indexWidth, keyWidth: keyWidth);
}

/// Parallel, zero-cycle associative lookup with invalidate-by-key.
///
/// The synchronous reset clears keys and validity. Invalidation uses the
/// pre-edge contents, clears every matching valid entry, and wins over writes.
/// For compatibility with ATCB CamInvalidate, *any* enabled write selecting an
/// entry writes the data of the first write port, even when that port is
/// disabled or addresses another entry. Lookup uses ROHD's default [Case]
/// semantics, including pessimistic propagation for unknown case expressions
/// and item values. Generated SystemVerilog uses ordinary `case`.
///
/// [MemoryConfigurationScope] selects flop (default) or behavioral backing.
/// An explicit configuration overrides the scope; synchronous SRAM is not
/// compatible with this zero-cycle interface. A model-backed instance
/// simulates in Dart, provides a [componentModel] for SystemC export, and
/// emits behavioral SystemVerilog from [definitionVerilog], so an enclosing
/// generated design simulates the model in place of the RTL.
class AssociativeInvalidateMemory extends Module
    with SystemVerilog
    implements
        ComponentModel,
        ComponentModelProvider,
        ComponentModelVerilogProvider {
  /// Number of stored entries.
  final int entryCount;

  /// Whether validity summary outputs are provided.
  final bool enableValidTracking;

  /// Selected backing.
  final MemoryBacking backing;

  /// Number of valid entries, if tracking is enabled.
  Logic? get validCount => enableValidTracking ? output('valid_count') : null;

  /// Whether all entries are valid, if tracking is enabled.
  Logic? get full => enableValidTracking ? output('full') : null;

  /// Whether all entries are invalid, if tracking is enabled.
  Logic? get empty => enableValidTracking ? output('empty') : null;

  /// Lookup is combinational.
  int get readLatency => 0;

  @override
  late final AssociativeInvalidateMemoryModelDescription description;

  @override
  ComponentModel? get componentModel =>
      backing == MemoryBacking.model ? this : null;

  @override
  ComponentModelVerilog? get componentModelVerilog =>
      backing == MemoryBacking.model ? description : null;

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) =>
      description.generateSystemC(className: className, options: options);

  /// Emits behavioral Verilog for a model, so enclosing designs simulate it.
  @override
  String? definitionVerilog(String definitionType) =>
      backing == MemoryBacking.model
          ? modelVerilogDefinition(description, definitionType)
          : null;

  /// Creates the memory using indexed writes and invalidate lookup ports.
  AssociativeInvalidateMemory(
    Logic clk,
    Logic reset,
    List<DataPortInterface> writePorts,
    List<AssociativeInvalidateLookupPort> lookupPorts, {
    this.entryCount = 8,
    this.enableValidTracking = false,
    MemoryConfiguration? memoryConfiguration,
    super.name = 'associative_invalidate_memory',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  })  : backing = resolveMemoryConfiguration(memoryConfiguration).backing,
        super(
          definitionName: definitionName ??
              'AssociativeInvalidate_W${writePorts.length}'
                  '_L${lookupPorts.length}_E$entryCount'
                  '_K${lookupPorts.isEmpty ? 0 : lookupPorts.first.keyWidth}'
                  '_I${lookupPorts.isEmpty ? 0 : lookupPorts.first.indexWidth}'
                  '_T${enableValidTracking ? 1 : 0}'
                  '_${_backingName(memoryConfiguration)}',
        ) {
    if (entryCount < 1 || lookupPorts.isEmpty) {
      throw ArgumentError(
          'Positive entry count and a lookup port are required.');
    }
    final config = resolveMemoryConfiguration(memoryConfiguration);
    if (backing == MemoryBacking.sram ||
        (backing == MemoryBacking.automatic && config.sramFunctor != null)) {
      throw UnsupportedError('Synchronous SRAM cannot provide CAM lookups.');
    }
    final keyWidth = lookupPorts.first.keyWidth;
    final indexWidth = lookupPorts.first.indexWidth;
    if (indexWidth < (entryCount - 1).bitLength ||
        lookupPorts
            .any((p) => p.keyWidth != keyWidth || p.indexWidth != indexWidth) ||
        writePorts
            .any((p) => p.dataWidth != keyWidth || p.addrWidth != indexWidth)) {
      throw ArgumentError(
          'CAM port widths must match and address all entries.');
    }
    description = AssociativeInvalidateMemoryModelDescription(
      entryCount: entryCount,
      keyWidth: keyWidth,
      indexWidth: indexWidth,
      writeCount: writePorts.length,
      lookupCount: lookupPorts.length,
      trackValidity: enableValidTracking,
    );
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final writes = [
      for (var i = 0; i < writePorts.length; i++)
        addInterfacePorts(writePorts[i],
            inputTags: {DataPortGroup.control, DataPortGroup.data},
            uniquify: (s) => 'write_${s}_$i'),
    ];
    final lookups = [
      for (var i = 0; i < lookupPorts.length; i++)
        addInterfacePorts(lookupPorts[i],
            inputTags: {DataPortGroup.control},
            outputTags: {DataPortGroup.data},
            uniquify: (s) => 'lookup_${s}_$i'),
    ];
    if (enableValidTracking) {
      addOutput('valid_count', width: (entryCount + 1).log2Ceil);
      addOutput('full');
      addOutput('empty');
    }
    if (backing == MemoryBacking.model) {
      _buildModel(localClk, localReset, writes, lookups, keyWidth, indexWidth);
    } else {
      _buildRtl(localClk, localReset, writes, lookups, keyWidth, indexWidth);
    }
  }

  void _buildRtl(
      Logic clk,
      Logic reset,
      List<DataPortInterface> writes,
      List<AssociativeInvalidateLookupPort> lookups,
      int keyWidth,
      int indexWidth) {
    final entries = List.generate(
        entryCount, (i) => Logic(name: 'entry_$i', width: keyWidth + 1));
    for (final lookup in lookups) {
      Combinational([
        Case([Const(1), lookup.key].concat(), [
          for (var i = 0; i < entryCount; i++)
            CaseItem(entries[i], [
              lookup.index < Const(i, width: indexWidth),
              lookup.hit < Const(1),
            ]),
        ], defaultItem: [
          lookup.index < Const(0, width: indexWidth),
          lookup.hit < Const(0),
        ]),
      ]);
    }
    if (enableValidTracking) {
      validCount! <=
          entries
              .map((e) => e[keyWidth].zeroExtend(validCount!.width))
              .reduce((a, b) => a + b);
      full! <= validCount!.eq(entryCount);
      empty! <= validCount!.eq(0);
    }
    final next = <Logic>[];
    for (var i = 0; i < entryCount; i++) {
      final writeConditions = [
        for (final w in writes) w.en & w.addr.eq(i),
      ];
      final write = writeConditions.isEmpty
          ? Const(0)
          : writeConditions.reduce((a, b) => a | b);
      final writeData = writes.isEmpty
          ? Const(0, width: keyWidth + 1)
          : [Const(1), writes.first.data].concat();
      final invalidate = [
        for (final l in lookups)
          l.invalidate & entries[i].eq([Const(1), l.key].concat()),
      ].reduce((a, b) => a | b);
      next.add(mux(
          invalidate,
          [Const(0), entries[i].slice(keyWidth - 1, 0)].concat(),
          mux(write, writeData, entries[i])));
    }
    Sequential(clk, [
      If(reset, then: [
        for (final entry in entries) entry < Const(0, width: keyWidth + 1),
      ], orElse: [
        for (var i = 0; i < entryCount; i++) entries[i] < next[i],
      ]),
    ]);
  }

  void _buildModel(
      Logic clk,
      Logic reset,
      List<DataPortInterface> writes,
      List<AssociativeInvalidateLookupPort> lookups,
      int keyWidth,
      int indexWidth) {
    final unknown = LogicValue.filled(keyWidth + 1, LogicValue.x);
    final invalidEntry = LogicValue.ofInt(0, keyWidth + 1);
    LogicValue tagValue(LogicValue valid, LogicValue key) =>
        LogicValue.of([...List.generate(keyWidth, (i) => key[i]), valid]);

    // Keep the exact-key directory while state is known. Symbolic effects
    // retain invalid keys: later uncertain writes can expose them.
    final validKeys = <int, BigInt>{};
    final keyIndices = <BigInt, SplayTreeSet<int>>{};
    final entries = SparseMemoryStorage(
        addrWidth: indexWidth,
        dataWidth: keyWidth + 1,
        preserveHighImpedance: true)
      ..resetToDefault(entryCount: entryCount, value: unknown);
    var symbolic = true;
    LogicValue address(int index) => LogicValue.ofInt(index, indexWidth);
    int firstIndex(LogicValue pattern) {
      var first = 0;
      for (var bit = 0; bit < pattern.width; bit++) {
        if (pattern[bit] == LogicValue.one) {
          first |= 1 << bit;
        }
      }
      return first;
    }

    Iterable<({LogicValue pattern, LogicValue value, int count})> regions(
            [Iterable<LogicValue> splitPatterns = const []]) =>
        entries.implicitWordRegions(
            pattern: LogicValue.filled(indexWidth, LogicValue.x),
            entryCount: entryCount,
            fallback: unknown,
            splitPatterns: splitPatterns);

    void addValid(int index, BigInt key) {
      validKeys[index] = key;
      (keyIndices[key] ??= SplayTreeSet<int>()).add(index);
    }

    void removeValid(int index) {
      final key = validKeys.remove(index);
      if (key != null) {
        final indices = keyIndices[key]!..remove(index);
        if (indices.isEmpty) {
          keyIndices.remove(key);
        }
      }
    }

    void clearSparse() {
      validKeys.clear();
      keyIndices.clear();
      symbolic = false;
    }

    void makeUnknown() {
      clearSparse();
      entries.resetToDefault(entryCount: entryCount, value: unknown);
      symbolic = true;
    }

    void refreshLookup(AssociativeInvalidateLookupPort lookup) {
      final key = lookup.key.value;
      var index = LogicValue.ofInt(0, indexWidth);
      var hit = LogicValue.zero;
      if (!key.isValid) {
        index = LogicValue.filled(indexWidth, LogicValue.x);
        hit = LogicValue.x;
      } else if (!symbolic) {
        final indices = keyIndices[key.toBigInt()];
        if (indices != null) {
          index = LogicValue.ofInt(indices.first, indexWidth);
          hit = LogicValue.one;
        }
      } else {
        final query = tagValue(LogicValue.one, key);
        var best = entryCount;
        void consider(int candidate, LogicValue value) {
          if (candidate < best && (!value.isValid || query == value)) {
            best = candidate;
            index = value.isValid
                ? address(candidate)
                : LogicValue.filled(indexWidth, LogicValue.x);
            hit = value.isValid ? LogicValue.one : LogicValue.x;
          }
        }

        for (final stored in entries.addresses) {
          consider(stored.toInt(), entries.getData(stored)!);
        }
        for (final region in regions()) {
          consider(firstIndex(region.pattern), region.value);
        }
      }
      lookup.index.put(index);
      lookup.hit.put(hit);
    }

    void refresh() {
      lookups.forEach(refreshLookup);
      if (enableValidTracking) {
        var count = LogicValue.ofInt(validKeys.length, validCount!.width);
        if (symbolic) {
          count = LogicValue.ofInt(0, validCount!.width);
          for (final stored in entries.addresses) {
            count += entries.getData(stored)![keyWidth].zeroExtend(count.width);
          }
          for (final region in regions()) {
            count += LogicValue.ofInt(region.count, count.width) *
                region.value[keyWidth].zeroExtend(count.width);
          }
        }
        validCount!.put(count);
        full!.put(count.eq(LogicValue.ofInt(entryCount, count.width)));
        empty!.put(count.eq(LogicValue.ofInt(0, count.width)));
      }
    }

    // Applies a non-reset edge to the sparse form, or returns false when an
    // unknown control could affect the result.
    bool applyKnownEdge() {
      final written = <int>{};
      for (final w in writes) {
        final enable = w.en.previousValue!;
        if (!enable.isValid) {
          return false;
        }
        if (enable == LogicValue.one) {
          final address = w.addr.previousValue!;
          if (!address.isValid) {
            return false;
          }
          final entry = address.toBigInt();
          if (entry < BigInt.from(entryCount)) {
            written.add(entry.toInt());
          }
        }
      }
      BigInt? writeKey;
      if (written.isNotEmpty) {
        final data = writes.first.data.previousValue!;
        if (!data.isValid) {
          return false;
        }
        writeKey = data.toBigInt();
      }
      final invalidated = <int>{};
      for (final lookup in lookups) {
        final invalidate = lookup.invalidate.previousValue!;
        if (!invalidate.isValid) {
          return false;
        }
        if (invalidate == LogicValue.one) {
          final key = lookup.key.previousValue!;
          if (!key.isValid) {
            return false;
          }
          invalidated.addAll(keyIndices[key.toBigInt()] ?? const <int>{});
        }
      }
      // Invalidation uses pre-edge contents and wins over writes.
      for (final entry in invalidated) {
        removeValid(entry);
        final old = entries.getData(address(entry))!;
        entries.setData(address(entry),
            tagValue(LogicValue.zero, old.getRange(0, keyWidth)));
      }
      for (final entry in written) {
        if (!invalidated.contains(entry)) {
          removeValid(entry);
          addValid(entry, writeKey!);
          entries.setData(
              address(entry),
              tagValue(
                  LogicValue.one, LogicValue.ofBigInt(writeKey, keyWidth)));
        }
      }
      return true;
    }

    for (final lookup in lookups) {
      lookup.key.glitch.listen((_) => refreshLookup(lookup));
    }
    clk.changed.listen((event) {
      if (!event.previousValue.isValid || !event.newValue.isValid) {
        makeUnknown();
        refresh();
        return;
      }
      if (event.previousValue != LogicValue.zero ||
          event.newValue != LogicValue.one) {
        return;
      }
      final resetValue = reset.previousValue!;
      if (resetValue == LogicValue.one) {
        clearSparse();
        entries.resetToDefault(entryCount: entryCount, value: invalidEntry);
      } else if (resetValue != LogicValue.zero) {
        makeUnknown();
      } else if (symbolic || !applyKnownEdge()) {
        for (final write in writes) {
          final addr = write.addr.previousValue!;
          if (write.en.previousValue != LogicValue.zero &&
              addr.isValid &&
              addr.toBigInt() < BigInt.from(entryCount)) {
            entries.setData(addr, entries.getData(addr)!);
          }
        }
        final implicit = regions([
          for (final write in writes)
            if (write.en.previousValue != LogicValue.zero &&
                !write.addr.previousValue!.isValid)
              write.addr.previousValue!,
        ]).toList();
        LogicValue next(int index, LogicValue old) {
          var write = LogicValue.zero;
          for (final w in writes) {
            write |=
                w.en.previousValue! & w.addr.previousValue!.eq(address(index));
          }
          var invalidate = LogicValue.zero;
          for (final l in lookups) {
            invalidate |= l.invalidate.previousValue! &
                old.eq(tagValue(LogicValue.one, l.key.previousValue!));
          }
          final writeData = writes.isEmpty
              ? LogicValue.ofInt(0, keyWidth + 1)
              : tagValue(LogicValue.one, writes.first.data.previousValue!);
          final invalidData =
              tagValue(LogicValue.zero, old.slice(keyWidth - 1, 0));
          return selectLogicValue(
              invalidate, invalidData, selectLogicValue(write, writeData, old));
        }

        for (final stored in entries.addresses) {
          entries.setData(
              stored, next(stored.toInt(), entries.getData(stored)!));
        }
        final transforms = <MemoryWriteTransform>[];
        for (final region in implicit) {
          final value = next(firstIndex(region.pattern), region.value);
          if (value == region.value) {
            continue;
          }
          transforms.add(MemoryWriteTransform(region.pattern,
              zero: value, one: value, unknown: value, highImpedance: value));
        }
        if (transforms.isNotEmpty) {
          entries.writeSimultaneous(SimultaneousMemoryWrite(
              addrWidth: indexWidth,
              entryCount: entryCount,
              fallback: unknown,
              writes: transforms));
        }
        validKeys.clear();
        keyIndices.clear();
        symbolic = true;
      }
      refresh();
    });
    // State is unknown until the first reset, as in RTL.
    Simulator.injectAction(refresh);
  }
}
