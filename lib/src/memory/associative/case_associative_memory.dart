// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// case_associative_memory.dart
// Exact-case associative memory compatible with legacy CAM lookups.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/memory/associative/associative_memory.dart';
import 'package:rohd_hcl/src/memory/associative/case_associative_memory_model_systemc.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/contracts/memory.dart';
import 'package:rohd_hcl/src/memory/contracts/memory_backing.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';
import 'package:rohd_hcl/src/models/sparse_memory_storage.dart';

String _backingName(MemoryConfiguration? configuration) =>
    resolveMemoryConfiguration(configuration).backing.name;

/// Indexed updates and exact-case associative lookups compatible with `Cam`.
///
/// Lookup is combinational and ignores [AssociativeLookupPortInterface.en].
/// It selects the lowest entry whose validity and key match exactly, including
/// X and Z key bits. The optional lookup match vector is not supported.
///
/// Synchronous reset clears keys and validity. Otherwise, each enabled update
/// writes its key and entry validity. For collisions the highest-numbered
/// update port wins. X/Z stored key and validity bits are normalized to X.
/// Unknown reset and update selections follow the deprecated `Cam` semantics.
///
/// This is distinct from `AssociativeInvalidateMemory`: it has indexed
/// validity updates and no invalidate-by-key operation. The active
/// [MemoryConfigurationScope] or explicit configuration selects flop RTL
/// or a model. A model-backed instance simulates in Dart, provides a
/// [componentModel] for SystemC export, and emits behavioral SystemVerilog
/// from [definitionVerilog], so an enclosing generated design simulates the
/// model in place of the RTL.
class CaseAssociativeMemory extends Module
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
  late final CaseAssociativeMemoryModelDescription description;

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

  /// Creates a legacy-compatible CAM with associative role-specific ports.
  CaseAssociativeMemory(
    Logic clk,
    Logic reset,
    List<AssociativeUpdatePortInterface> updates,
    List<AssociativeLookupPortInterface> lookups, {
    this.entryCount = 8,
    this.enableValidTracking = false,
    MemoryConfiguration? memoryConfiguration,
    super.name = 'case_associative_memory',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  })  : backing = resolveMemoryConfiguration(memoryConfiguration).backing,
        super(
          definitionName: definitionName ??
              widthQualifiedDefinitionName(
                'CaseAssociative_U${updates.length}_'
                'L${lookups.length}_E${entryCount}_',
                [if (lookups.isNotEmpty) lookups.first.key],
                suffix: '_I${[
                  ...updates.map((p) => p.indexWidth),
                  ...lookups.map((p) => p.indexWidth),
                ].join('_')}'
                    '_T${enableValidTracking ? 1 : 0}'
                    '_${_backingName(memoryConfiguration)}',
              ),
        ) {
    if (entryCount < 1 || lookups.isEmpty) {
      throw ArgumentError(
          'Positive entry count and a lookup port are required.');
    }
    final config = resolveMemoryConfiguration(memoryConfiguration);
    if (backing == MemoryBacking.sram ||
        (backing == MemoryBacking.automatic && config.sramFunctor != null)) {
      throw UnsupportedError('Synchronous SRAM cannot provide CAM lookups.');
    }
    final keySchema = lookups.first.key;
    for (final port in <AssociativePortInterface>[...updates, ...lookups]) {
      if (!sameRohdPayloadShape(keySchema, port.key) ||
          port.indexWidth < (entryCount - 1).bitLength) {
        throw ArgumentError('CAM keys must have matching shapes and indices '
            'must address every entry.');
      }
    }
    if (lookups.any((port) => port.matchVector != null)) {
      throw ArgumentError('Exact-case CAM does not provide a match vector.');
    }
    description = CaseAssociativeMemoryModelDescription(
      entryCount: entryCount,
      keyWidth: keySchema.width,
      updateIndexWidths: [for (final port in updates) port.indexWidth],
      lookupIndexWidths: [for (final port in lookups) port.indexWidth],
      trackValidity: enableValidTracking,
    );
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localUpdates = [
      for (var i = 0; i < updates.length; i++)
        addInterfacePorts(updates[i],
            inputTags: {DataPortGroup.control, DataPortGroup.data},
            uniquify: (s) => 'update_${s}_$i'),
    ];
    final localLookups = [
      for (var i = 0; i < lookups.length; i++)
        addInterfacePorts(lookups[i],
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
      _buildModel(
          localClk, localReset, localUpdates, localLookups, keySchema.width);
    } else {
      _buildRtl(
          localClk, localReset, localUpdates, localLookups, keySchema.width);
    }
  }

  void _buildRtl(
      Logic clk,
      Logic reset,
      List<AssociativeUpdatePortInterface> updates,
      List<AssociativeLookupPortInterface> lookups,
      int keyWidth) {
    final keys = List.generate(
        entryCount, (i) => Logic(name: 'key_$i', width: keyWidth));
    final valid = List.generate(entryCount, (i) => Logic(name: 'valid_$i'));
    for (final lookup in lookups) {
      Combinational([
        Case(
          [Const(1), lookup.key].concat(),
          [
            for (var i = 0; i < entryCount; i++)
              CaseItem([valid[i], keys[i]].concat(), [
                lookup.index < Const(i, width: lookup.indexWidth),
                lookup.hit < Const(1),
              ]),
          ],
          exactMatch: true,
          defaultItem: [
            lookup.index < Const(0, width: lookup.indexWidth),
            lookup.hit < Const(0),
          ],
        ),
      ]);
    }
    if (enableValidTracking) {
      validCount! <=
          valid
              .map((v) => v.zeroExtend(validCount!.width))
              .reduce((a, b) => a + b);
      full! <= validCount!.eq(entryCount);
      empty! <= validCount!.eq(0);
    }
    Sequential(clk, [
      If(reset, then: [
        for (final key in keys) key < Const(0, width: keyWidth),
        for (final bit in valid) bit < Const(0),
      ], orElse: [
        for (var i = 0; i < entryCount; i++)
          for (final update in updates)
            Case(
              update.en & storedIndexMatches(update.index, i),
              [
                CaseItem(Const(0), []),
                CaseItem(Const(1), [
                  keys[i] < normalizeStoredLogic(update.key),
                  valid[i] < normalizeStoredLogic(update.entryValid),
                ]),
              ],
              exactMatch: true,
              defaultItem: [
                keys[i] < Const(LogicValue.filled(keyWidth, LogicValue.x)),
                valid[i] < Const(LogicValue.x),
              ],
            ),
      ]),
    ]);
  }

  void _buildModel(
      Logic clk,
      Logic reset,
      List<AssociativeUpdatePortInterface> updates,
      List<AssociativeLookupPortInterface> lookups,
      int keyWidth) {
    final width = entryCount == 1 ? 1 : (entryCount - 1).bitLength;
    final unknown = LogicValue.filled(keyWidth + 1, LogicValue.x);
    final zero = LogicValue.ofInt(0, keyWidth + 1);
    final entries =
        SparseMemoryStorage(addrWidth: width, dataWidth: keyWidth + 1)
          ..resetToDefault(entryCount: entryCount, value: unknown);

    void refreshLookup(AssociativeLookupPortInterface lookup) {
      var index = 0;
      var hit = false;
      for (final address in entries.addresses) {
        final entry = entries.getData(address)!;
        if (entry[keyWidth] == LogicValue.one &&
            entry.getRange(0, keyWidth) == lookup.key.value &&
            (!hit || address.toInt() < index)) {
          index = address.toInt();
          hit = true;
        }
      }
      lookup.index.put(index);
      lookup.hit.put(hit ? 1 : 0);
    }

    void refresh() {
      lookups.forEach(refreshLookup);
      if (enableValidTracking) {
        var count = LogicValue.ofInt(0, validCount!.width);
        for (final address in entries.addresses) {
          count += entries.getData(address)![keyWidth].zeroExtend(count.width);
        }
        for (final region in entries.implicitWordRegions(
            pattern: LogicValue.filled(width, LogicValue.x),
            entryCount: entryCount,
            fallback: unknown)) {
          count += LogicValue.ofInt(region.count, count.width) *
              region.value[keyWidth].zeroExtend(count.width);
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
        entries.resetToDefault(entryCount: entryCount, value: unknown);
        refresh();
        return;
      }
      if (event.previousValue != LogicValue.zero ||
          event.newValue != LogicValue.one) {
        return;
      }
      final resetValue = reset.previousValue!;
      if (resetValue == LogicValue.one) {
        entries.resetToDefault(entryCount: entryCount, value: zero);
      } else if (resetValue != LogicValue.zero) {
        entries.resetToDefault(entryCount: entryCount, value: unknown);
      } else {
        for (final update in updates) {
          final enable = update.en.previousValue!;
          if (enable == LogicValue.zero) {
            continue;
          }
          final address = update.index.previousValue!;
          if (address.isValid) {
            if (address.toBigInt() >= BigInt.from(entryCount)) {
              continue;
            }
            entries.setData(
                LogicValue.ofBigInt(address.toBigInt(), width),
                enable == LogicValue.one
                    ? normalizeStoredValue(LogicValue.of([
                        update.key.previousValue!,
                        update.entryValid.previousValue!
                      ]))
                    : unknown);
          } else if (![
            for (var bit = width; bit < address.width; bit++) address[bit]
          ].contains(LogicValue.one)) {
            entries.writeSimultaneous(SimultaneousMemoryWrite(
                addrWidth: width,
                entryCount: entryCount,
                fallback: unknown,
                writes: [
                  MemoryWriteTransform(address.getRange(0, width),
                      zero: unknown,
                      one: unknown,
                      unknown: unknown,
                      highImpedance: unknown)
                ]));
          }
        }
      }
      refresh();
    });
    Simulator.injectAction(refresh);
  }
}
