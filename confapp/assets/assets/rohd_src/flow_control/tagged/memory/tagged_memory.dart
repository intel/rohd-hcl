// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_memory.dart
// Protocol-neutral tagged memory-ordering payloads.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

void _requirePositive(int value, String name) {
  if (value < 1) {
    throw ArgumentError.value(value, name, 'Must be positive.');
  }
}

/// Address and byte coverage for one memory access.
/// {@category Flow Control}
class MemoryAccess extends LogicStructure {
  /// Byte address of the access.
  Logic get address => elements[0];

  /// One bit per accessed byte.
  Logic get byteEnable => elements[1];

  /// Creates a memory-access descriptor.
  MemoryAccess({
    required int addressWidth,
    required int byteCount,
    String? name,
  }) : super([
          Logic(name: 'address', width: addressWidth),
          Logic(name: 'byteEnable', width: byteCount),
        ], name: name ?? 'memory_access') {
    _requirePositive(addressWidth, 'addressWidth');
    _requirePositive(byteCount, 'byteCount');
  }

  MemoryAccess._clone(LogicStructure original, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  MemoryAccess clone({String? name}) => MemoryAccess._clone(this, name);
}

/// One metadata-qualified read sent to an uncached memory boundary.
///
/// The access uses byte addressing. The response must return one complete data
/// beat whose byte lanes correspond to its byte enables, and must preserve
/// [metadata] unchanged so an out-of-order consumer can validate ownership.
/// {@category Flow Control}
class UncachedMemoryReadRequest<MetadataType extends Logic>
    extends LogicStructure {
  /// Caller-defined transaction identity returned with the response.
  MetadataType get metadata => elements[0] as MetadataType;

  /// Byte address and requested byte lanes.
  MemoryAccess get access => elements[1] as MemoryAccess;

  /// Creates an uncached memory read request.
  UncachedMemoryReadRequest(
    MetadataType metadata, {
    required int addressWidth,
    required int byteCount,
    String? name,
  }) : super([
          metadata,
          MemoryAccess(
            addressWidth: addressWidth,
            byteCount: byteCount,
            name: 'access',
          ),
        ], name: name ?? '${metadata.name}_uncached_read_request');

  UncachedMemoryReadRequest._clone(
    LogicStructure original,
    String? name,
  ) : super(
          original.elements.map((element) => element.cloneTyped()).toList(),
          name: name ?? original.name,
        );

  @override
  UncachedMemoryReadRequest<MetadataType> clone({String? name}) =>
      UncachedMemoryReadRequest<MetadataType>._clone(this, name);
}

/// One metadata-qualified response from an uncached memory boundary.
///
/// [data] is one complete memory beat. Its byte lanes correspond to the
/// request byte enables; consumers perform architectural extraction and
/// extension using the unchanged [metadata].
/// {@category Flow Control}
class UncachedMemoryReadResponse<MetadataType extends Logic>
    extends LogicStructure {
  /// Transaction identity copied from the matching request.
  MetadataType get metadata => elements[0] as MetadataType;

  /// Byte address and requested byte lanes copied from the request.
  MemoryAccess get access => elements[1] as MemoryAccess;

  /// Complete returned memory data beat.
  Logic get data => elements[2];

  /// Width of [data].
  final int dataWidth;

  /// Creates an uncached memory read response.
  UncachedMemoryReadResponse(
    MetadataType metadata, {
    required int addressWidth,
    required int byteCount,
    required this.dataWidth,
    String? name,
  }) : super([
          metadata,
          MemoryAccess(
            addressWidth: addressWidth,
            byteCount: byteCount,
            name: 'access',
          ),
          Logic(name: 'data', width: dataWidth),
        ], name: name ?? '${metadata.name}_uncached_read_response') {
    _requirePositive(dataWidth, 'dataWidth');
    if (dataWidth % 8 != 0) {
      throw ArgumentError.value(
        dataWidth,
        'dataWidth',
        'Must contain a whole number of bytes.',
      );
    }
  }

  UncachedMemoryReadResponse._clone(
    LogicStructure original,
    this.dataWidth,
    String? name,
  ) : super(
          original.elements.map((element) => element.cloneTyped()).toList(),
          name: name ?? original.name,
        );

  @override
  UncachedMemoryReadResponse<MetadataType> clone({String? name}) =>
      UncachedMemoryReadResponse<MetadataType>._clone(this, dataWidth, name);
}

/// One metadata-qualified write sent to an uncached memory boundary.
///
/// [data] is already aligned to the lanes selected by the access byte enables.
/// Acceptance is the completion of this fire-and-forget write transaction.
/// {@category Flow Control}
class UncachedMemoryWriteRequest<MetadataType extends Logic>
    extends LogicStructure {
  /// Caller-defined identity for the draining store.
  MetadataType get metadata => elements[0] as MetadataType;

  /// Byte address and written byte lanes.
  MemoryAccess get access => elements[1] as MemoryAccess;

  /// Data aligned to [access].
  Logic get data => elements[2];

  /// Width of [data].
  final int dataWidth;

  /// Creates an uncached memory write request.
  UncachedMemoryWriteRequest(
    MetadataType metadata, {
    required int addressWidth,
    required this.dataWidth,
    String? name,
  }) : super([
          metadata,
          MemoryAccess(
            addressWidth: addressWidth,
            byteCount: dataWidth ~/ 8,
            name: 'access',
          ),
          Logic(name: 'data', width: dataWidth),
        ], name: name ?? '${metadata.name}_uncached_write_request') {
    _requirePositive(dataWidth, 'dataWidth');
    if (dataWidth % 8 != 0) {
      throw ArgumentError.value(
        dataWidth,
        'dataWidth',
        'Must contain a whole number of bytes.',
      );
    }
  }

  UncachedMemoryWriteRequest._clone(
    LogicStructure original,
    this.dataWidth,
    String? name,
  ) : super(
          original.elements.map((element) => element.cloneTyped()).toList(),
          name: name ?? original.name,
        );

  @override
  UncachedMemoryWriteRequest<MetadataType> clone({String? name}) =>
      UncachedMemoryWriteRequest<MetadataType>._clone(this, dataWidth, name);
}

/// One valid byte-masked store available for data forwarding.
///
/// [address] is a byte address. [data] is already aligned to the byte lanes
/// selected by [byteEnable].
/// {@category Flow Control}
class ByteMaskedStore extends LogicStructure {
  /// Byte address of the store.
  Logic get address => elements[0];

  /// Store data aligned to [byteEnable].
  Logic get data => elements[1];

  /// One bit per byte lane in [data].
  Logic get byteEnable => elements[2];

  /// High when this store is a forwarding candidate.
  Logic get valid => elements[3];

  /// Width of [address].
  final int addressWidth;

  /// Width of [data].
  final int dataWidth;

  /// Number of byte lanes in [data].
  int get byteCount => dataWidth ~/ 8;

  /// Creates a byte-masked store forwarding candidate.
  ByteMaskedStore({
    required this.addressWidth,
    required this.dataWidth,
    String? name,
  }) : super([
          Logic(name: 'address', width: addressWidth),
          Logic(name: 'data', width: dataWidth),
          Logic(name: 'byteEnable', width: dataWidth ~/ 8),
          Logic(name: 'valid'),
        ], name: name ?? 'byte_masked_store') {
    _requirePositive(addressWidth, 'addressWidth');
    _requirePositive(dataWidth, 'dataWidth');
    if (dataWidth % 8 != 0) {
      throw ArgumentError.value(
        dataWidth,
        'dataWidth',
        'Must contain a whole number of bytes.',
      );
    }
  }

  ByteMaskedStore._clone(
    LogicStructure original,
    this.addressWidth,
    this.dataWidth,
    String? name,
  ) : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  ByteMaskedStore clone({String? name}) =>
      ByteMaskedStore._clone(this, addressWidth, dataWidth, name);
}

/// One load or store request entering a shared memory-order queue.
///
/// [data] and [dataValid] are meaningful for stores. [destinationTag] is
/// meaningful for loads. Keeping both fields in one request establishes one
/// explicit allocation order across load and store queue spaces.
/// {@category Flow Control}
class MemoryQueueRequest<MetadataType extends Logic> extends LogicStructure {
  /// Caller-defined operation metadata.
  MetadataType get metadata => elements[0] as MetadataType;

  /// High for a store and low for a load.
  Logic get isStore => elements[1];

  /// Store data.
  Logic get data => elements[2];

  /// Byte address and coverage.
  MemoryAccess get access => elements[3] as MemoryAccess;

  /// Load completion or destination identity.
  Logic get destinationTag => elements[4];

  /// High when [access] is resolved at allocation.
  Logic get addressValid => elements[5];

  /// High when store [data] is available at allocation.
  Logic get dataValid => elements[6];

  /// Width of [destinationTag].
  final int destinationTagWidth;

  /// Creates a shared load/store allocation request.
  MemoryQueueRequest(
    MetadataType metadata, {
    required int dataWidth,
    required int addressWidth,
    required int byteCount,
    required this.destinationTagWidth,
    String? name,
  }) : super([
          metadata,
          Logic(name: 'isStore'),
          Logic(name: 'data', width: dataWidth),
          MemoryAccess(
              addressWidth: addressWidth, byteCount: byteCount, name: 'access'),
          Logic(name: 'destinationTag', width: destinationTagWidth),
          Logic(name: 'addressValid'),
          Logic(name: 'dataValid'),
        ], name: name ?? '${metadata.name}_memory_queue_request') {
    _requirePositive(dataWidth, 'dataWidth');
    _requirePositive(destinationTagWidth, 'destinationTagWidth');
  }

  MemoryQueueRequest._clone(
      LogicStructure original, this.destinationTagWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  MemoryQueueRequest<MetadataType> clone({String? name}) =>
      MemoryQueueRequest<MetadataType>._clone(this, destinationTagWidth, name);
}

/// Accepted memory request with allocated queue and sequence identities.
/// {@category Flow Control}
class AllocatedMemoryOperation<MetadataType extends Logic>
    extends LogicStructure {
  /// Original memory request.
  MemoryQueueRequest<MetadataType> get request =>
      elements[0] as MemoryQueueRequest<MetadataType>;

  /// Slot in the load or store queue selected by `request.isStore`.
  Logic get queueTag => elements[1];

  /// Sequence shared across loads and stores.
  Logic get memorySequence => elements[2];

  /// Sequence local to the selected queue.
  Logic get queueSequence => elements[3];

  /// Width of [queueTag].
  final int queueTagWidth;

  /// Width of both sequence identities.
  final int sequenceWidth;

  /// Creates an allocated memory operation.
  AllocatedMemoryOperation(
    MemoryQueueRequest<MetadataType> request, {
    required this.queueTagWidth,
    required this.sequenceWidth,
    String? name,
  }) : super([
          request,
          Logic(name: 'queueTag', width: queueTagWidth),
          Logic(name: 'memorySequence', width: sequenceWidth),
          Logic(name: 'queueSequence', width: sequenceWidth),
        ], name: name ?? '${request.name}_allocated') {
    _requirePositive(queueTagWidth, 'queueTagWidth');
    _requirePositive(sequenceWidth, 'sequenceWidth');
  }

  AllocatedMemoryOperation._clone(LogicStructure original, this.queueTagWidth,
      this.sequenceWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  AllocatedMemoryOperation<MetadataType> clone({String? name}) =>
      AllocatedMemoryOperation<MetadataType>._clone(
          this, queueTagWidth, sequenceWidth, name);
}

/// Load selected for forwarding or an external memory request.
///
/// [forwarded] distinguishes the two actions. [data] is meaningful only for a
/// forwarded load; otherwise the consumer issues [entry]'s access to memory.
/// {@category Flow Control}
class ConservativeLoadIssue<MetadataType extends Logic> extends LogicStructure {
  /// Retained load state.
  LoadQueueEntry<MetadataType> get entry =>
      elements[0] as LoadQueueEntry<MetadataType>;

  /// Data selected from a fully covering older store.
  Logic get data => elements[1];

  /// High when [data] should complete the load without a memory request.
  Logic get forwarded => elements[2];

  /// Creates a conservative load issue decision.
  ConservativeLoadIssue(
    LoadQueueEntry<MetadataType> entry, {
    required int dataWidth,
    String? name,
  }) : super([
          entry,
          Logic(name: 'data', width: dataWidth),
          Logic(name: 'forwarded'),
        ], name: name ?? '${entry.name}_issue') {
    _requirePositive(dataWidth, 'dataWidth');
  }

  ConservativeLoadIssue._clone(LogicStructure original, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  ConservativeLoadIssue<MetadataType> clone({String? name}) =>
      ConservativeLoadIssue<MetadataType>._clone(this, name);
}

/// State retained for one in-flight load.
///
/// Global [memorySequence] establishes order relative to stores, while
/// [loadSequence] permits independent load-queue allocation and reclamation.
/// {@category Flow Control}
class LoadQueueEntry<MetadataType extends Logic> extends LogicStructure {
  /// Caller-defined metadata retained with the load.
  MetadataType get metadata => elements[0] as MetadataType;

  /// Byte address of the access.
  Logic get address => elements[1];

  /// One bit per accessed byte.
  Logic get byteEnable => elements[2];

  /// Sequence shared by loads and stores.
  Logic get memorySequence => elements[3];

  /// Sequence local to the load queue.
  Logic get loadSequence => elements[4];

  /// Completion or destination identity.
  Logic get destinationTag => elements[5];

  /// High once [address] and [byteEnable] are resolved.
  Logic get addressValid => elements[6];

  /// High once the load has issued to forwarding or memory.
  Logic get executed => elements[7];

  /// High while the load awaits a cache miss response.
  Logic get waitingForMiss => elements[8];

  /// Width of [memorySequence].
  final int memorySequenceWidth;

  /// Width of [loadSequence].
  final int loadSequenceWidth;

  /// Width of [destinationTag].
  final int destinationTagWidth;

  /// Creates load-queue state.
  LoadQueueEntry(
    MetadataType metadata, {
    required int addressWidth,
    required int byteCount,
    required this.memorySequenceWidth,
    required this.loadSequenceWidth,
    required this.destinationTagWidth,
    String? name,
  }) : super([
          metadata,
          Logic(name: 'address', width: addressWidth),
          Logic(name: 'byteEnable', width: byteCount),
          Logic(name: 'memorySequence', width: memorySequenceWidth),
          Logic(name: 'loadSequence', width: loadSequenceWidth),
          Logic(name: 'destinationTag', width: destinationTagWidth),
          Logic(name: 'addressValid'),
          Logic(name: 'executed'),
          Logic(name: 'waitingForMiss'),
        ], name: name ?? '${metadata.name}_load_queue_entry') {
    _requirePositive(addressWidth, 'addressWidth');
    _requirePositive(byteCount, 'byteCount');
    _requirePositive(memorySequenceWidth, 'memorySequenceWidth');
    _requirePositive(loadSequenceWidth, 'loadSequenceWidth');
    _requirePositive(destinationTagWidth, 'destinationTagWidth');
  }

  LoadQueueEntry._clone(LogicStructure original, this.memorySequenceWidth,
      this.loadSequenceWidth, this.destinationTagWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  LoadQueueEntry<MetadataType> clone({String? name}) =>
      LoadQueueEntry<MetadataType>._clone(this, memorySequenceWidth,
          loadSequenceWidth, destinationTagWidth, name);
}

/// State retained for one in-flight store.
///
/// Global [memorySequence] orders the store against loads, while
/// [storeSequence] permits independent store-queue allocation and draining.
/// {@category Flow Control}
class StoreQueueEntry<MetadataType extends Logic> extends LogicStructure {
  /// Caller-defined metadata retained with the store.
  MetadataType get metadata => elements[0] as MetadataType;

  /// Store data.
  Logic get data => elements[1];

  /// Byte address of the access.
  Logic get address => elements[2];

  /// One bit per written byte.
  Logic get byteEnable => elements[3];

  /// Sequence shared by loads and stores.
  Logic get memorySequence => elements[4];

  /// Sequence local to the store queue.
  Logic get storeSequence => elements[5];

  /// High once [address] and [byteEnable] are resolved.
  Logic get addressValid => elements[6];

  /// High once [data] is available for forwarding or drain.
  Logic get dataValid => elements[7];

  /// High once retirement permits the store to become externally visible.
  Logic get committed => elements[8];

  /// High while the committed store is draining to memory.
  Logic get draining => elements[9];

  /// Width of [memorySequence].
  final int memorySequenceWidth;

  /// Width of [storeSequence].
  final int storeSequenceWidth;

  /// Creates store-queue state.
  StoreQueueEntry(
    MetadataType metadata, {
    required int dataWidth,
    required int addressWidth,
    required int byteCount,
    required this.memorySequenceWidth,
    required this.storeSequenceWidth,
    String? name,
  }) : super([
          metadata,
          Logic(name: 'data', width: dataWidth),
          Logic(name: 'address', width: addressWidth),
          Logic(name: 'byteEnable', width: byteCount),
          Logic(name: 'memorySequence', width: memorySequenceWidth),
          Logic(name: 'storeSequence', width: storeSequenceWidth),
          Logic(name: 'addressValid'),
          Logic(name: 'dataValid'),
          Logic(name: 'committed'),
          Logic(name: 'draining'),
        ], name: name ?? '${metadata.name}_store_queue_entry') {
    _requirePositive(dataWidth, 'dataWidth');
    _requirePositive(addressWidth, 'addressWidth');
    _requirePositive(byteCount, 'byteCount');
    _requirePositive(memorySequenceWidth, 'memorySequenceWidth');
    _requirePositive(storeSequenceWidth, 'storeSequenceWidth');
  }

  StoreQueueEntry._clone(LogicStructure original, this.memorySequenceWidth,
      this.storeSequenceWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  StoreQueueEntry<MetadataType> clone({String? name}) =>
      StoreQueueEntry<MetadataType>._clone(
          this, memorySequenceWidth, storeSequenceWidth, name);
}

/// State associated with one outstanding cache-line miss.
/// {@category Flow Control}
class MissStatusEntry<MetadataType extends Logic> extends LogicStructure {
  /// Caller-defined miss metadata.
  MetadataType get metadata => elements[0] as MetadataType;

  /// Cache-line address associated with the miss.
  Logic get lineAddress => elements[1];

  /// Internal transaction tag owning the external request.
  Logic get transactionTag => elements[2];

  /// Number of requests merged into this miss.
  ///
  /// A `CombinationalMissStatusTable` owns this value. The field is ignored on
  /// acquire and populated on lookup.
  Logic get mergeCount => elements[3];

  /// High after an external request has been issued.
  Logic get issued => elements[4];

  /// High after the miss response has arrived.
  Logic get completed => elements[5];

  /// Width of [transactionTag].
  final int transactionTagWidth;

  /// Creates miss-status state.
  MissStatusEntry(
    MetadataType metadata, {
    required int lineAddressWidth,
    required this.transactionTagWidth,
    required int mergeCountWidth,
    String? name,
  }) : super([
          metadata,
          Logic(name: 'lineAddress', width: lineAddressWidth),
          Logic(name: 'transactionTag', width: transactionTagWidth),
          Logic(name: 'mergeCount', width: mergeCountWidth),
          Logic(name: 'issued'),
          Logic(name: 'completed'),
        ], name: name ?? '${metadata.name}_miss_status_entry') {
    _requirePositive(lineAddressWidth, 'lineAddressWidth');
    _requirePositive(transactionTagWidth, 'transactionTagWidth');
    _requirePositive(mergeCountWidth, 'mergeCountWidth');
  }

  MissStatusEntry._clone(
      LogicStructure original, this.transactionTagWidth, String? name)
      : super(original.elements.map((element) => element.cloneTyped()).toList(),
            name: name ?? original.name);

  @override
  MissStatusEntry<MetadataType> clone({String? name}) =>
      MissStatusEntry<MetadataType>._clone(this, transactionTagWidth, name);
}
