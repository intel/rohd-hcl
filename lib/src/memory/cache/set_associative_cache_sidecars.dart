// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// set_associative_cache_sidecars.dart
// Tag, payload, and validity sidecars for set-associative storage.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

int _setAssociativeWayWidth(SetAssociativeCacheLayout layout) =>
    layout.wayCount == 1 ? 1 : (layout.wayCount - 1).bitLength;

/// One `[set, way]` slot of a [SetAssociativeCacheLayout].
/// {@category Memory}
class SetAssociativeCacheSlot extends LogicStructure {
  /// Selected set.
  Logic get set => elements[0];

  /// Selected way.
  Logic get way => elements[1];

  /// Geometry that sizes [set] and [way].
  final SetAssociativeCacheLayout layout;

  /// Creates a slot selection shape for [layout].
  SetAssociativeCacheSlot(this.layout,
      {String name = 'setAssociativeCacheSlot'})
      : super([
          Logic(name: 'set', width: layout.setWidth),
          Logic(name: 'way', width: _setAssociativeWayWidth(layout)),
        ], name: name);

  @override
  SetAssociativeCacheSlot clone({String? name}) =>
      SetAssociativeCacheSlot(layout, name: name ?? this.name);
}

/// A tag lookup within one set of a [SetAssociativeCacheLayout].
/// {@category Memory}
class SetAssociativeCacheLookup extends LogicStructure {
  /// Set to search.
  Logic get set => elements[0];

  /// Tag to match.
  Logic get tag => elements[1];

  /// Geometry that sizes [set] and [tag].
  final SetAssociativeCacheLayout layout;

  /// Creates a lookup request shape for [layout].
  SetAssociativeCacheLookup(this.layout,
      {String name = 'setAssociativeCacheLookup'})
      : super([
          Logic(name: 'set', width: layout.setWidth),
          Logic(name: 'tag', width: layout.tagWidth),
        ], name: name);

  @override
  SetAssociativeCacheLookup clone({String? name}) =>
      SetAssociativeCacheLookup(layout, name: name ?? this.name);
}

/// A write of one `[set, way]` slot's tag, payload, and validity.
/// {@category Memory}
class SetAssociativeCacheUpdate<DataType extends Logic> extends LogicStructure {
  /// Set to write.
  Logic get set => elements[0];

  /// Way to write.
  Logic get way => elements[1];

  /// Tag to store.
  Logic get tag => elements[2];

  /// Payload to store, preserving the schema given at construction.
  DataType get data => elements[3] as DataType;

  /// Validity to store.
  Logic get entryValid => elements[4];

  /// Geometry that sizes [set], [way], and [tag].
  final SetAssociativeCacheLayout layout;

  /// Creates an update shape for [layout] whose [data] preserves the schema
  /// of `data`, which is a schema rather than a driver.
  SetAssociativeCacheUpdate(this.layout, DataType data,
      {String name = 'setAssociativeCacheUpdate'})
      : super([
          Logic(name: 'set', width: layout.setWidth),
          Logic(name: 'way', width: _setAssociativeWayWidth(layout)),
          Logic(name: 'tag', width: layout.tagWidth),
          cloneTypedPayload(data, name: 'data'),
          Logic(name: 'entryValid'),
        ], name: name);

  @override
  SetAssociativeCacheUpdate<DataType> clone({String? name}) =>
      SetAssociativeCacheUpdate<DataType>(layout, data,
          name: name ?? this.name);
}

/// The result of a [SetAssociativeCacheLookup].
/// {@category Memory}
class SetAssociativeCacheLookupResult<DataType extends Logic>
    extends LogicStructure {
  /// High when a valid entry in the set matched the tag.
  Logic get hit => elements[0];

  /// Lowest matching way, or zero on a miss.
  Logic get way => elements[1];

  /// Payload of the matching way, or zero on a miss.
  DataType get data => elements[2] as DataType;

  /// Geometry that sizes [way].
  final SetAssociativeCacheLayout layout;

  /// Creates a lookup result shape whose [data] preserves `data`'s schema.
  SetAssociativeCacheLookupResult(this.layout, DataType data,
      {String name = 'setAssociativeCacheLookupResult'})
      : super([
          Logic(name: 'hit'),
          Logic(name: 'way', width: _setAssociativeWayWidth(layout)),
          cloneTypedPayload(data, name: 'data'),
        ], name: name);

  @override
  SetAssociativeCacheLookupResult<DataType> clone({String? name}) =>
      SetAssociativeCacheLookupResult<DataType>(layout, data,
          name: name ?? this.name);
}

/// The stored contents of one `[set, way]` slot, whatever its tag.
/// {@category Memory}
class SetAssociativeCacheSlotContents<DataType extends Logic>
    extends LogicStructure {
  /// High when the slot holds a valid entry.
  Logic get entryValid => elements[0];

  /// Stored tag; meaningful only while [entryValid] is high.
  Logic get tag => elements[1];

  /// Stored payload; meaningful only while [entryValid] is high.
  DataType get data => elements[2] as DataType;

  /// Geometry that sizes [tag].
  final SetAssociativeCacheLayout layout;

  /// Creates a slot-contents shape whose [data] preserves `data`'s schema.
  SetAssociativeCacheSlotContents(this.layout, DataType data,
      {String name = 'setAssociativeCacheSlotContents'})
      : super([
          Logic(name: 'entryValid'),
          Logic(name: 'tag', width: layout.tagWidth),
          cloneTypedPayload(data, name: 'data'),
        ], name: name);

  @override
  SetAssociativeCacheSlotContents<DataType> clone({String? name}) =>
      SetAssociativeCacheSlotContents<DataType>(layout, data,
          name: name ?? this.name);
}

/// Set-associative tag/data/valid sidecar storage.
///
/// This module owns sidecar state and lookup/update timing, but deliberately
/// leaves replacement selection and cache refill policy to its caller.
///
/// Each action is an offer with a request structure. An offered `update`
/// writes `updateRequest` into its slot on the next clock edge. An offered
/// `invalidate` clears the validity of `invalidateRequest`'s slot, and
/// `invalidateAll` clears every slot. An offered `lookup` combinationally
/// reports [lookupResult] for the stored state; a same-cycle update is not
/// visible until the next cycle. The stored payload schema comes from
/// `updateRequest.data`, and [lookupResult] preserves it.
///
/// A lookup finds an entry by its tag. To read an entry by position instead,
/// supply `slotReadRequest`: [slotContents] then combinationally reports the
/// stored validity, tag, and payload of that slot, with the same visibility
/// as a lookup. A caller that owns replacement or write-back uses it to learn
/// which entry a victim slot holds. No port is added without it.
///
/// Validity is always held in flops, so reset and `invalidateAll` take effect
/// on one edge. Tags and payloads use flops by default; `memoryConfiguration`
/// or the active [MemoryConfigurationScope] can instead select one
/// combinational-read register file per way, indexed by set, as described by
/// `resolveRegisterFileImplementation`.
/// {@category Memory}
class SetAssociativeCacheSidecars<DataType extends Logic> extends Module {
  /// Shared cache geometry.
  final SetAssociativeCacheLayout layout;

  /// Stored payload width.
  final int dataWidth;

  /// Result of the offered lookup.
  late final SetAssociativeCacheLookupResult<DataType> lookupResult;

  /// Stored contents of the slot selected by `slotReadRequest`, or null when
  /// no slot read was requested at construction.
  late final SetAssociativeCacheSlotContents<DataType>? slotContents;

  /// Creates set-associative sidecar storage.
  SetAssociativeCacheSidecars({
    required Logic clk,
    required Logic reset,
    required Logic update,
    required SetAssociativeCacheUpdate<DataType> updateRequest,
    required Logic lookup,
    required SetAssociativeCacheLookup lookupRequest,
    required Logic invalidateAll,
    required this.layout,
    Logic? invalidate,
    SetAssociativeCacheSlot? invalidateRequest,
    SetAssociativeCacheSlot? slotReadRequest,
    MemoryConfiguration? memoryConfiguration,
    super.name = 'set_associative_cache_sidecars',
  })  : dataWidth = updateRequest.data.width,
        super(
          definitionName: widthQualifiedDefinitionName(
              'SetAssociativeCacheSidecars'
              '_S${layout.setCount}_W${layout.wayCount}'
              '_T${layout.tagWidth}'
              '${slotReadRequest == null ? '' : '_SlotRead'}'
              '${_storageSuffix(memoryConfiguration)}_',
              [updateRequest.data]),
        ) {
    if (dataWidth < 1) {
      throw ArgumentError('Data width must be positive.');
    }
    if ((invalidate == null) != (invalidateRequest == null)) {
      throw ArgumentError(
          'invalidate and invalidateRequest must be supplied together.');
    }
    final requests = <LogicStructure>[
      updateRequest,
      lookupRequest,
      if (invalidateRequest != null) invalidateRequest,
      if (slotReadRequest != null) slotReadRequest,
    ];
    final reference = [
      SetAssociativeCacheUpdate<DataType>(layout, updateRequest.data),
      SetAssociativeCacheLookup(layout),
      if (invalidateRequest != null) SetAssociativeCacheSlot(layout),
      if (slotReadRequest != null) SetAssociativeCacheSlot(layout),
    ];
    for (var index = 0; index < requests.length; index++) {
      if (!rohdPayloadsCompatible([requests[index], reference[index]],
          allowRenamedClones: true)) {
        throw ArgumentError(
            '${requests[index].name} does not match the cache layout.');
      }
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localUpdate = addInput('update', update);
    final localLookup = addInput('lookup', lookup);
    final localInvalidateAll = addInput('invalidateAll', invalidateAll);
    final localInvalidate = addInput('invalidate', invalidate ?? Const(0));
    final localUpdateRequest = addTypedInput('updateRequest', updateRequest);
    final localLookupRequest = addTypedInput('lookupRequest', lookupRequest);
    final slotSchema = SetAssociativeCacheSlot(layout);
    final localInvalidateRequest = addTypedInput(
        'invalidateRequest',
        invalidateRequest ??
            (slotSchema.clone(name: 'invalidateRequestDefault')
              ..gets(Const(0, width: slotSchema.width))));
    final localSlotReadRequest = slotReadRequest == null
        ? null
        : addTypedInput('slotReadRequest', slotReadRequest);
    slotContents = localSlotReadRequest == null
        ? null
        : addTypedOutput(
            'slotContents',
            ({name = 'slotContents'}) =>
                SetAssociativeCacheSlotContents<DataType>(
                    layout, localUpdateRequest.data,
                    name: name));
    lookupResult = addTypedOutput(
        'lookupResult',
        ({name = 'lookupResult'}) => SetAssociativeCacheLookupResult<DataType>(
            layout, localUpdateRequest.data,
            name: name));

    final wayWidth = _setAssociativeWayWidth(layout);
    final tags = <List<Logic>>[];
    final data = <List<Logic>>[];
    final valid = <List<Logic>>[];
    final storage = resolveRegisterFileImplementation(
        memoryConfiguration: memoryConfiguration);
    // With a register file, each way stores packed {data, tag} by set and is
    // read at the lookup set; only that set's entries are compared.
    final wayReads = <Logic>[];
    final waySlotReads = <Logic>[];
    if (storage != null) {
      final entryWidth = layout.tagWidth + dataWidth;
      for (var way = 0; way < layout.wayCount; way++) {
        final write = DataPortInterface(entryWidth, layout.setWidth);
        final read = DataPortInterface(entryWidth, layout.setWidth);
        write.en <= localUpdate & localUpdateRequest.way.eq(way);
        write.addr <= localUpdateRequest.set;
        write.data <=
            [localUpdateRequest.tag, localUpdateRequest.data.packed].rconcat();
        read.en <= Const(1);
        read.addr <= localLookupRequest.set;
        final slotRead = localSlotReadRequest == null
            ? null
            : (DataPortInterface(entryWidth, layout.setWidth)
              ..en.gets(Const(1))
              ..addr.gets(localSlotReadRequest.set));
        if (slotRead != null) {
          waySlotReads.add(slotRead.data);
        }
        storage(
          clk: localClk,
          reset: localReset,
          writePorts: [write],
          readPorts: [read, if (slotRead != null) slotRead],
          entryCount: layout.setCount,
          readUnderWrite: RegisterFileReadUnderWrite.readFirst,
          name: 'way_$way',
        );
        wayReads.add(read.data);
      }
    }
    for (var set = 0; set < layout.setCount; set++) {
      tags.add([]);
      data.add([]);
      valid.add([]);
      for (var way = 0; way < layout.wayCount; way++) {
        final updateEntry = localUpdate &
            localUpdateRequest.set.eq(set) &
            localUpdateRequest.way.eq(way);
        if (storage == null) {
          tags[set].add(flop(localClk, localUpdateRequest.tag,
                  en: updateEntry, reset: localReset)
              .named('stored_tag_${set}_$way'));
          data[set].add(flop(localClk, localUpdateRequest.data.packed,
                  en: updateEntry, reset: localReset)
              .named('stored_data_${set}_$way'));
        } else {
          tags[set].add(wayReads[way].getRange(0, layout.tagWidth));
          data[set].add(wayReads[way].getRange(layout.tagWidth));
        }
        valid[set].add(flop(
          localClk,
          localUpdateRequest.entryValid,
          en: updateEntry,
          reset: localReset |
              localInvalidateAll |
              (localInvalidate &
                  localInvalidateRequest.set.eq(set) &
                  localInvalidateRequest.way.eq(way)),
        ).named('stored_valid_${set}_$way'));
      }
    }

    final matches = <Logic>[];
    Logic waySelection = Const(0, width: wayWidth);
    Logic dataSelection = Const(0, width: dataWidth);
    for (var set = layout.setCount - 1; set >= 0; set--) {
      for (var way = layout.wayCount - 1; way >= 0; way--) {
        final match = (localLookup &
                localLookupRequest.set.eq(set) &
                valid[set][way] &
                tags[set][way].eq(localLookupRequest.tag))
            .named('lookup_match_${set}_$way');
        matches.add(match);
        waySelection = mux(match, Const(way, width: wayWidth), waySelection);
        dataSelection = mux(match, data[set][way], dataSelection);
      }
    }
    lookupResult.hit <= matches.rconcat().or();
    lookupResult.way <= waySelection;
    connectPackedPayload(lookupResult.data, dataSelection);

    if (localSlotReadRequest != null) {
      // With a register file, each way was already read at the requested set,
      // so only the way remains to be selected.
      Logic validSelection = Const(0);
      Logic tagSelection = Const(0, width: layout.tagWidth);
      Logic slotDataSelection = Const(0, width: dataWidth);
      for (var set = layout.setCount - 1; set >= 0; set--) {
        for (var way = layout.wayCount - 1; way >= 0; way--) {
          final selected = (localSlotReadRequest.set.eq(set) &
                  localSlotReadRequest.way.eq(way))
              .named('slot_read_${set}_$way');
          validSelection = mux(selected, valid[set][way], validSelection);
          if (storage == null) {
            tagSelection = mux(selected, tags[set][way], tagSelection);
            slotDataSelection =
                mux(selected, data[set][way], slotDataSelection);
          }
        }
      }
      if (storage != null) {
        for (var way = layout.wayCount - 1; way >= 0; way--) {
          final selected = localSlotReadRequest.way.eq(way);
          tagSelection = mux(selected,
              waySlotReads[way].getRange(0, layout.tagWidth), tagSelection);
          slotDataSelection = mux(selected,
              waySlotReads[way].getRange(layout.tagWidth), slotDataSelection);
        }
      }
      slotContents!.entryValid <= validSelection;
      slotContents!.tag <= tagSelection;
      connectPackedPayload(slotContents!.data, slotDataSelection);
    }
  }
}

String _storageSuffix(MemoryConfiguration? configuration) {
  final storage =
      resolveRegisterFileImplementation(memoryConfiguration: configuration);
  return storage == null ? '' : '_${storage.identity}';
}
