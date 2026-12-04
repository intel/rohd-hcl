// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// associative_invalidate_memory.dart
// Associative memory with key lookup and synchronous invalidate-by-key.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/associative/associative_invalidate_memory_model_systemc.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';
import 'package:rohd_hcl/src/memory/contracts/memory_backing.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';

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
    var entries = List.filled(entryCount, unknown);
    LogicValue tagValue(LogicValue valid, LogicValue key) =>
        LogicValue.of([...List.generate(keyWidth, (i) => key[i]), valid]);

    void refreshLookup(AssociativeInvalidateLookupPort lookup) {
      final query = tagValue(LogicValue.one, lookup.key.value);
      var index = LogicValue.ofInt(0, indexWidth);
      var hit = LogicValue.zero;
      if (!query.isValid) {
        index = LogicValue.filled(indexWidth, LogicValue.x);
        hit = LogicValue.x;
      } else {
        for (var i = 0; i < entryCount; i++) {
          if (!entries[i].isValid) {
            index = LogicValue.filled(indexWidth, LogicValue.x);
            hit = LogicValue.x;
            break;
          }
          if (query == entries[i]) {
            index = LogicValue.ofInt(i, indexWidth);
            hit = LogicValue.one;
            break;
          }
        }
      }
      lookup.index.put(index);
      lookup.hit.put(hit);
    }

    void refresh() {
      lookups.forEach(refreshLookup);
      if (enableValidTracking) {
        var count = LogicValue.ofInt(0, validCount!.width);
        for (final entry in entries) {
          count += entry[keyWidth].zeroExtend(validCount!.width);
        }
        validCount!.put(count);
        full!.put(count.eq(LogicValue.ofInt(entryCount, count.width)));
        empty!.put(count.eq(LogicValue.ofInt(0, count.width)));
      }
    }

    for (final lookup in lookups) {
      lookup.key.glitch.listen((_) => refreshLookup(lookup));
    }
    clk.changed.listen((event) {
      if (!event.previousValue.isValid || !event.newValue.isValid) {
        entries = List.filled(entryCount, unknown);
        refresh();
        return;
      }
      if (event.previousValue != LogicValue.zero ||
          event.newValue != LogicValue.one) {
        return;
      }
      final resetValue = reset.previousValue!;
      if (resetValue == LogicValue.one) {
        entries = List.filled(entryCount, LogicValue.ofInt(0, keyWidth + 1));
      } else if (resetValue != LogicValue.zero) {
        entries = List.filled(entryCount, unknown);
      } else {
        final next = <LogicValue>[];
        for (var i = 0; i < entryCount; i++) {
          var write = LogicValue.zero;
          for (final w in writes) {
            write |= w.en.previousValue! &
                w.addr.previousValue!.eq(LogicValue.ofInt(i, indexWidth));
          }
          var invalidate = LogicValue.zero;
          for (final l in lookups) {
            invalidate |= l.invalidate.previousValue! &
                entries[i].eq(tagValue(LogicValue.one, l.key.previousValue!));
          }
          final writeData = writes.isEmpty
              ? LogicValue.ofInt(0, keyWidth + 1)
              : tagValue(LogicValue.one, writes.first.data.previousValue!);
          final invalidData =
              tagValue(LogicValue.zero, entries[i].slice(keyWidth - 1, 0));
          next.add(selectLogicValue(invalidate, invalidData,
              selectLogicValue(write, writeData, entries[i])));
        }
        entries = next;
      }
      refresh();
    });
    Simulator.injectAction(refresh);
  }
}
