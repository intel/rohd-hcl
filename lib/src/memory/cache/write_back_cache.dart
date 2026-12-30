// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// write_back_cache.dart
// A write-back word cache in front of a slower ordered store.
//
// 2026 December 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// When a [WriteBackCache] writes a changed word to its store without being
/// forced to by a replacement.
enum CacheWriteBackSchedule {
  /// Whenever the store is free, including while requests arrive.
  whenStoreFree,

  /// Only in a cycle with no offered request and no outstanding read miss,
  /// so that repeated writes of one word reach the store once.
  whenQuiet,
}

/// One read or write of a word through a [WriteBackCache].
/// {@category Memory}
@experimental
class WriteBackCacheRequest<T extends Logic, C extends Logic>
    extends LogicStructure {
  /// High for a write and low for a read.
  Logic get write => elements[0];

  /// Word address.
  Logic get address => elements[1];

  /// Word to store; ignored for a read.
  T get data => elements[2] as T;

  /// Caller data returned unchanged with the response.
  C get context => elements[3] as C;

  /// Creates a request whose [data] and [context] preserve the schemas of
  /// `dataSchema` and `contextSchema`.
  WriteBackCacheRequest(
      {required int addrWidth,
      required T dataSchema,
      required C contextSchema,
      String name = 'writeBackCacheRequest'})
      : super([
          Logic(name: 'write'),
          Logic(name: 'address', width: addrWidth),
          cloneTypedPayload(dataSchema, name: 'data'),
          cloneTypedPayload(contextSchema, name: 'requestContext'),
        ], name: name);

  @override
  WriteBackCacheRequest<T, C> clone({String? name}) =>
      WriteBackCacheRequest<T, C>(
          addrWidth: address.width,
          dataSchema: data,
          contextSchema: context,
          name: name ?? this.name);
}

/// The completion of one [WriteBackCacheRequest].
/// {@category Memory}
@experimental
class WriteBackCacheResponse<T extends Logic, C extends Logic>
    extends LogicStructure {
  /// Word read; zero for a write.
  T get data => elements[0] as T;

  /// The request's context.
  C get context => elements[1] as C;

  /// Creates a response whose [data] and [context] preserve the schemas of
  /// `dataSchema` and `contextSchema`.
  WriteBackCacheResponse(
      {required T dataSchema,
      required C contextSchema,
      String name = 'writeBackCacheResponse'})
      : super([
          cloneTypedPayload(dataSchema, name: 'data'),
          cloneTypedPayload(contextSchema, name: 'requestContext'),
        ], name: name);

  @override
  WriteBackCacheResponse<T, C> clone({String? name}) =>
      WriteBackCacheResponse<T, C>(
          dataSchema: data, contextSchema: context, name: name ?? this.name);
}

/// One read or write that a [WriteBackCache] issues to its store.
/// {@category Memory}
@experimental
class WriteBackCacheStoreRequest<T extends Logic> extends LogicStructure {
  /// High for a write and low for a read.
  Logic get write => elements[0];

  /// Word address.
  Logic get address => elements[1];

  /// Word to store; zero for a read.
  T get data => elements[2] as T;

  /// Creates a store request whose [data] preserves `dataSchema`'s schema.
  WriteBackCacheStoreRequest(
      {required int addrWidth,
      required T dataSchema,
      String name = 'writeBackCacheStoreRequest'})
      : super([
          Logic(name: 'write'),
          Logic(name: 'address', width: addrWidth),
          cloneTypedPayload(dataSchema, name: 'data'),
        ], name: name);

  @override
  WriteBackCacheStoreRequest<T> clone({String? name}) =>
      WriteBackCacheStoreRequest<T>(
          addrWidth: address.width, dataSchema: data, name: name ?? this.name);
}

/// A set-associative write-back cache of words in front of a slower store.
///
/// A read of a cached word and every write complete from the cache: the
/// response is offered in the cycle after the request is accepted, and one
/// request can be accepted per cycle. A write marks its word changed instead
/// of going to the store. A read of a word that is not cached issues one
/// store read, answers the request with the returned word, and caches it.
///
/// Changed words reach the store in two ways. Replacing a changed word
/// writes it back first. Otherwise [writeBack] selects when the cache writes
/// changed words back in the background. [idle] is high once every accepted
/// request has been answered and the store holds every accepted write.
///
/// The cache issues one store operation at a time and waits for its response
/// before issuing the next, so the store sees each word's reads and writes
/// in order. The store answers every operation, read or write, with one
/// response no earlier than the cycle after it takes the request; the
/// response to a write carries no data.
///
/// With [hitUnderMiss], requests for other words are accepted while a read
/// miss is outstanding, so responses can leave in a different order from
/// their requests: match them by [WriteBackCacheResponse.context]. Without
/// it, a read miss blocks new requests and responses keep request order.
/// Either way only one read miss is outstanding at a time, and a request for
/// the word being read waits for it.
///
/// This is the protocol-neutral core. An offer is a one-bit input with its
/// payload; the matching output says whether it transfers on this edge, and
/// `requestAccepted` depends on the offered request. Response and store
/// request offers are held unchanged until their service inputs take them.
/// Service inputs are ignored while nothing is offered. Synchronous reset
/// empties the cache and drops outstanding work; reset the store with it or
/// let it finish first. [ReadyValidWriteBackCache] adds ready/valid ports.
///
/// With a [MemoryBacking.model] backing, a [WriteBackCacheModel] with the
/// same ports and cycle behavior simulates in place of the hardware.
/// {@category Memory}
@experimental
class WriteBackCache<T extends Logic, C extends Logic> extends Module
    with SystemVerilog
    implements ComponentModelProvider, ComponentModelVerilogProvider {
  /// Number of sets; a power of two.
  final int setCount;

  /// Number of words in each set.
  final int waysPerSet;

  /// Whether requests for other words are accepted during a read miss.
  final bool hitUnderMiss;

  /// When changed words are written back in the background.
  final CacheWriteBackSchedule writeBack;

  /// High when the offered request transfers on this edge.
  Logic get requestAccepted => output('requestAccepted');

  /// High while a response is offered.
  Logic get responseAvailable => output('responseAvailable');

  /// The offered response.
  late final WriteBackCacheResponse<T, C> responseData;

  /// High while a store request is offered.
  Logic get storeRequestAvailable => output('storeRequestAvailable');

  /// The offered store request.
  late final WriteBackCacheStoreRequest<T> storeRequestData;

  /// High when an offered store response transfers on this edge.
  Logic get storeResponseCanAccept => output('storeResponseCanAccept');

  /// High when no request is unanswered and no accepted write is unstored.
  Logic get idle => output('idle');

  /// High when the store offers a response with no operation outstanding.
  Logic get unexpectedStoreResponse => output('unexpectedStoreResponse');

  /// Whether a [WriteBackCacheModel] simulates in place of the hardware.
  final bool behavioralControl;

  /// Whether this cache is a simulation-only [model].
  bool get isModel => behavioralControl;

  /// The model that simulates this cache, or null for hardware.
  WriteBackCacheModel? get model => _model;
  WriteBackCacheModel? _model;

  @override
  DefinitionGenerationType get generatedDefinitionType => isModel
      ? DefinitionGenerationType.custom
      : DefinitionGenerationType.standard;

  @override
  String? definitionVerilog(String definitionType) => isModel
      ? modelVerilogDefinition(componentModelVerilog!, definitionType)
      : null;

  @override
  ComponentModel? get componentModel {
    final description = _modelDescription;
    return description == null ? null : WriteBackCacheModelSystemC(description);
  }

  @override
  ComponentModelVerilog? get componentModelVerilog {
    final description = _modelDescription;
    return description == null ? null : WriteBackCacheModelVerilog(description);
  }

  WriteBackCacheModelDescription? get _modelDescription {
    final model = _model;
    return model == null
        ? null
        : WriteBackCacheModelDescription(
            setCount: model.setCount,
            waysPerSet: model.waysPerSet,
            addrWidth: model.addrWidth,
            dataWidth: model.dataWidth,
            contextWidth: model.contextWidth,
            hitUnderMiss: model.hitUnderMiss,
            writeBack: model.writeBack,
          );
  }

  /// The definition name of a core with this configuration.
  ///
  /// It names the geometry, the address and payload widths, the two
  /// policies, and whether the cache is a [model], so equally configured
  /// caches share one generated definition.
  static String definitionNameFor(
    WriteBackCacheRequest<Logic, Logic> requestPayload, {
    required int setCount,
    required int waysPerSet,
    required bool hitUnderMiss,
    required CacheWriteBackSchedule writeBack,
    bool model = false,
  }) =>
      widthQualifiedDefinitionName(
        'WriteBackCache_S${setCount}_W${waysPerSet}_'
        'A${requestPayload.address.width}_'
        '${hitUnderMiss ? 'HitUnderMiss' : 'Blocking'}_'
        '${writeBack.name}${model ? '_Model' : ''}_',
        [requestPayload.data, requestPayload.context],
      );

  /// Creates the action-driven cache core.
  ///
  /// `storeResponsePayload` uses the same schema as the request's data. The
  /// address must be wider than the set index.
  ///
  /// `memoryConfiguration` selects the backing, defaulting to
  /// [MemoryConfigurationScope.current]. With a [MemoryBacking.model]
  /// backing the cache is a [WriteBackCacheModel], which needs an address of
  /// at most 64 bits; pass [behavioralControl] as `false` to keep the
  /// hardware control around model tag and word storage. Other backings
  /// select the tag and word storage as for [SetAssociativeCacheSidecars].
  WriteBackCache({
    required Logic clk,
    required Logic reset,
    required Logic requestOffer,
    required WriteBackCacheRequest<T, C> requestPayload,
    required Logic responseService,
    required Logic storeRequestService,
    required Logic storeResponseOffer,
    required T storeResponsePayload,
    required this.setCount,
    this.waysPerSet = 1,
    this.hitUnderMiss = true,
    this.writeBack = CacheWriteBackSchedule.whenStoreFree,
    MemoryConfiguration? memoryConfiguration,
    bool? behavioralControl,
    super.name = 'write_back_cache',
  })  : behavioralControl = behavioralControl ??
            resolveMemoryConfiguration(memoryConfiguration).backing ==
                MemoryBacking.model,
        super(
          definitionName: definitionNameFor(
            requestPayload,
            setCount: setCount,
            waysPerSet: waysPerSet,
            hitUnderMiss: hitUnderMiss,
            writeBack: writeBack,
            model: behavioralControl ??
                resolveMemoryConfiguration(memoryConfiguration).backing ==
                    MemoryBacking.model,
          ),
        ) {
    final addrWidth = requestPayload.address.width;
    final setBits = (setCount - 1).bitLength;
    if (setCount < 1 ||
        (setCount & (setCount - 1)) != 0 ||
        waysPerSet < 1 ||
        addrWidth <= setBits) {
      throw ArgumentError(
        'setCount must be a power of two, waysPerSet must be positive, and '
        'the address must be wider than the set index.',
      );
    }
    if ([
      requestOffer,
      responseService,
      storeRequestService,
      storeResponseOffer,
    ].any((control) => control.width != 1)) {
      throw ArgumentError('Every cache action and offer must be one bit.');
    }
    if (!rohdPayloadsCompatible([requestPayload.data, storeResponsePayload],
        allowRenamedClones: true)) {
      throw ArgumentError(
          'The store response and request data schemas must match.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final offer = addInput('requestOffer', requestOffer);
    final request = addTypedInput('requestPayload', requestPayload);
    final responseTaken = addInput('responseService', responseService);
    final storeTaken = addInput('storeRequestService', storeRequestService);
    final storeOffer = addInput('storeResponseOffer', storeResponseOffer);
    final storeWord =
        addTypedInput('storeResponsePayload', storeResponsePayload);
    addOutput('requestAccepted');
    addOutput('responseAvailable');
    addOutput('storeRequestAvailable');
    addOutput('storeResponseCanAccept');
    addOutput('idle');
    addOutput('unexpectedStoreResponse');
    responseData = addTypedOutput(
        'responseData',
        ({name = 'responseData'}) => WriteBackCacheResponse<T, C>(
            dataSchema: request.data,
            contextSchema: request.context,
            name: name));
    storeRequestData = addTypedOutput(
        'storeRequestData',
        ({name = 'storeRequestData'}) => WriteBackCacheStoreRequest<T>(
            addrWidth: addrWidth, dataSchema: request.data, name: name));

    final dataWidth = request.data.width;
    final contextWidth = request.context.width;
    if (isModel) {
      _buildModel(
        clk: localClk,
        reset: localReset,
        offer: offer,
        request: request,
        responseTaken: responseTaken,
        storeTaken: storeTaken,
        storeOffer: storeOffer,
        storeWord: storeWord,
      );
      return;
    }
    // A one-set layout still has a one-bit set field, which is held at zero;
    // widening the layout's address keeps the whole address in the tag.
    final layout = SetAssociativeCacheLayout(
      addrWidth: setBits == 0 ? addrWidth + 1 : addrWidth,
      setCount: setCount,
      wayCount: waysPerSet,
      lineWidth: dataWidth,
    );
    final wayWidth = waysPerSet == 1 ? 1 : (waysPerSet - 1).bitLength;
    Logic setOf(Logic address) =>
        setBits == 0 ? Const(0) : address.getRange(0, setBits);
    Logic tagOf(Logic address) =>
        setBits == 0 ? address : address.getRange(setBits);
    Logic bySet(List<Logic> values, Logic set) {
      var selected = values.last;
      for (var index = setCount - 2; index >= 0; index--) {
        selected = mux(set.eq(index), values[index], selected);
      }
      return selected;
    }

    // State.
    final responseValid = Logic(name: 'response_valid');
    final storeValid = Logic(name: 'store_request_valid');
    final storeBusy = Logic(name: 'store_busy');
    final storeReading = Logic(name: 'store_reading');
    final missPending = Logic(name: 'miss_pending');
    final missAddress = Logic(name: 'miss_address', width: addrWidth);
    final missContext = Logic(name: 'miss_context', width: contextWidth);
    final dirty = [
      for (var set = 0; set < setCount; set++)
        [
          for (var way = 0; way < waysPerSet; way++)
            Logic(name: 'dirty_${set}_$way'),
        ],
    ];
    final nextWay = [
      for (var set = 0; set < setCount; set++)
        if (waysPerSet == 1)
          Const(0)
        else
          Logic(name: 'next_way_$set', width: wayWidth),
    ];
    final scanSet = setBits == 0
        ? Const(0)
        : Logic(name: 'scan_set', width: layout.setWidth);
    final scanWay =
        waysPerSet == 1 ? Const(0) : Logic(name: 'scan_way', width: wayWidth);
    Logic dirtyAt(Logic set, Logic way) => bySet([
          for (final ways in dirty)
            () {
              var selected = ways.last;
              for (var index = waysPerSet - 2; index >= 0; index--) {
                selected = mux(way.eq(index), ways[index], selected);
              }
              return selected;
            }(),
        ], set);

    // The offered request and the miss in flight.
    final address = request.address;
    final set = setOf(address);
    final tag = tagOf(address);
    final missSet = setOf(missAddress);
    // The way that the next word installed in a set will take.
    Logic wayFor(Logic set) => waysPerSet == 1 ? Const(0) : bySet(nextWay, set);
    final isWrite = request.write;

    // Tags, words, and validity.
    final update = Logic(name: 'line_update');
    final updateRequest = SetAssociativeCacheUpdate<T>(layout, request.data,
        name: 'line_update_request');
    final lookupRequest =
        SetAssociativeCacheLookup(layout, name: 'line_lookup_request');
    final slotRequest =
        SetAssociativeCacheSlot(layout, name: 'slot_read_request');
    final lines = SetAssociativeCacheSidecars<T>(
      clk: localClk,
      reset: localReset,
      update: update,
      updateRequest: updateRequest,
      lookup: offer,
      lookupRequest: lookupRequest,
      invalidateAll: Const(0),
      slotReadRequest: slotRequest,
      layout: layout,
      memoryConfiguration: memoryConfiguration,
      name: 'lines',
    );
    lookupRequest.set <= set;
    lookupRequest.tag <= tag;
    final hit = lines.lookupResult.hit.named('request_hit');
    final hitWay = lines.lookupResult.way;

    // The store performs one operation at a time. Its response completes the
    // operation and, for a read, becomes the answer to the miss.
    final responseFree =
        (~responseValid | responseTaken).named('response_free');
    final storeCanAccept =
        (storeBusy & (~storeReading | responseFree)).named('store_can_accept');
    final storeAccepted = (storeOffer & storeCanAccept).named('store_accepted');
    final readDone = (storeAccepted & storeReading).named('read_done');
    final storeFree =
        ((~storeValid & ~storeBusy) | storeAccepted).named('store_free');

    // One slot is read by position each cycle: the slot that a returning
    // read or a new written word will replace, or else the next slot to
    // consider writing back.
    final allocates = (offer & isWrite & ~hit).named('request_allocates');
    final scanning = (~readDone & ~allocates).named('scanning');
    final slotSet = setBits == 0
        ? Const(0)
        : mux(readDone, missSet, mux(allocates, set, scanSet))
            .named('slot_set');
    final slotWay = waysPerSet == 1
        ? Const(0)
        : mux(readDone, wayFor(missSet), mux(allocates, wayFor(set), scanWay))
            .named('slot_way');
    slotRequest.set <= slotSet;
    slotRequest.way <= slotWay;
    final slot = lines.slotContents!;
    final slotDirty = dirtyAt(slotSet, slotWay).named('slot_dirty');
    final replacesDirty = (slot.entryValid & slotDirty).named('replaces_dirty');
    final slotAddress =
        (setBits == 0 ? slot.tag : [slotSet, slot.tag].rconcat())
            .named('slot_address');

    // A request for the word being read waits for it, so the returning word
    // never replaces a newer one.
    final blocked = (readDone |
            (missPending & (hitUnderMiss ? address.eq(missAddress) : Const(1))))
        .named('request_blocked');
    final accepted = (offer &
            ~blocked &
            mux(
                hit,
                responseFree,
                mux(isWrite, responseFree & (~replacesDirty | storeFree),
                    storeFree & ~missPending)))
        .named('request_accepted');
    final readMiss = (accepted & ~isWrite & ~hit).named('read_miss');
    final writes = (accepted & isWrite).named('request_writes');

    // Background write-back of the scanned slot.
    final quiet = switch (writeBack) {
      CacheWriteBackSchedule.whenStoreFree => Const(1),
      CacheWriteBackSchedule.whenQuiet => ~offer & ~missPending,
    };
    final cleans =
        (scanning & slotDirty & storeFree & ~readMiss & quiet).named('cleans');
    final advanceScan =
        (scanning & (~slotDirty | cleans)).named('scan_advance');

    // Store request register.
    final writesBack =
        (((writes & ~hit) | readDone) & replacesDirty).named('writes_back');
    final storeLoad = (readMiss | writesBack | cleans).named('store_load');
    storeValid <=
        flop(localClk, storeLoad | (storeValid & ~storeTaken),
            reset: localReset);
    storeBusy <=
        flop(localClk, (storeValid & storeTaken) | (storeBusy & ~storeAccepted),
            reset: localReset);
    storeReading <= flop(localClk, readMiss, en: storeLoad, reset: localReset);
    storeRequestData.write <=
        flop(localClk, ~readMiss, en: storeLoad, reset: localReset);
    storeRequestData.address <=
        flop(localClk, mux(readMiss, address, slotAddress),
            en: storeLoad, reset: localReset);
    connectPackedPayload(
        storeRequestData.data,
        flop(localClk,
            mux(readMiss, Const(0, width: dataWidth), slot.data.packed),
            en: storeLoad, reset: localReset));

    // The miss in flight.
    missPending <=
        flop(localClk, readMiss | (missPending & ~readDone), reset: localReset);
    missAddress <= flop(localClk, address, en: readMiss, reset: localReset);
    missContext <=
        flop(localClk, request.context.packed, en: readMiss, reset: localReset);

    // Response register.
    final responseLoad =
        (readDone | (accepted & (hit | isWrite))).named('response_load');
    responseValid <=
        flop(localClk, responseLoad | (responseValid & ~responseTaken),
            reset: localReset);
    connectPackedPayload(
        responseData.data,
        flop(
            localClk,
            mux(
                readDone,
                storeWord.packed,
                mux(isWrite, Const(0, width: dataWidth),
                    lines.lookupResult.data.packed)),
            en: responseLoad,
            reset: localReset));
    connectPackedPayload(
        responseData.context,
        flop(localClk, mux(readDone, missContext, request.context.packed),
            en: responseLoad, reset: localReset));

    // Installing a word: a returning read, or a write.
    final updateWay = waysPerSet == 1
        ? Const(0)
        : mux(readDone, wayFor(missSet), mux(hit, hitWay, wayFor(set)))
            .named('update_way');
    update <= readDone | writes;
    updateRequest.set <=
        (setBits == 0 ? Const(0) : mux(readDone, missSet, set));
    updateRequest.way <= updateWay;
    updateRequest.tag <= mux(readDone, tagOf(missAddress), tag);
    connectPackedPayload(updateRequest.data,
        mux(readDone, storeWord.packed, request.data.packed));
    updateRequest.entryValid <= Const(1);

    for (var index = 0; index < setCount; index++) {
      final installs = (readDone & missSet.eq(index)).named('installs_$index');
      if (waysPerSet > 1) {
        final pointer = nextWay[index];
        pointer <=
            flop(
                localClk,
                mux(pointer.eq(waysPerSet - 1), Const(0, width: wayWidth),
                    pointer + 1),
                en: installs | (writes & ~hit & set.eq(index)),
                reset: localReset);
      }
      for (var way = 0; way < waysPerSet; way++) {
        final written = writes & set.eq(index) & updateWay.eq(way);
        final cleaned = (installs & updateWay.eq(way)) |
            (cleans & scanSet.eq(index) & scanWay.eq(way));
        dirty[index][way] <=
            flop(localClk, written | (dirty[index][way] & ~cleaned),
                reset: localReset);
      }
    }

    // The write-back scan visits slots in order and waits at a changed one.
    final lastWay = scanWay.eq(waysPerSet - 1);
    if (waysPerSet > 1) {
      scanWay <=
          flop(localClk, mux(lastWay, Const(0, width: wayWidth), scanWay + 1),
              en: advanceScan, reset: localReset);
    }
    if (setBits > 0) {
      scanSet <=
          flop(localClk, scanSet + 1,
              en: advanceScan & lastWay, reset: localReset);
    }

    requestAccepted <= accepted;
    responseAvailable <= responseValid;
    storeRequestAvailable <= storeValid;
    storeResponseCanAccept <= storeCanAccept;
    unexpectedStoreResponse <= storeOffer & ~storeBusy;
    idle <=
        ~responseValid &
            ~storeValid &
            ~storeBusy &
            ~missPending &
            ~[for (final ways in dirty) ...ways].rconcat().or();
  }

  /// Simulates a [WriteBackCacheModel] in place of the hardware.
  void _buildModel({
    required Logic clk,
    required Logic reset,
    required Logic offer,
    required WriteBackCacheRequest<T, C> request,
    required Logic responseTaken,
    required Logic storeTaken,
    required Logic storeOffer,
    required T storeWord,
  }) {
    final model = _model = WriteBackCacheModel(
      setCount: setCount,
      waysPerSet: waysPerSet,
      addrWidth: request.address.width,
      dataWidth: request.data.width,
      contextWidth: request.context.width,
      hitUnderMiss: hitUnderMiss,
      writeBack: writeBack,
    );
    void loadControls(SoftwareModelSignalReader read) => model
      ..requestOffer = read(offer)
      ..requestWrite = read(request.write)
      ..requestAddress = read(request.address)
      ..responseService = read(responseTaken)
      ..storeRequestService = read(storeTaken)
      ..storeResponseOffer = read(storeOffer);
    LogicValue bit({required bool? value}) =>
        value == null ? LogicValue.x : LogicValue.ofBool(value);
    final addrWidth = request.address.width;
    runClockedSoftwareModel(
      model,
      clk: clk,
      combinationalInputs: [
        offer,
        request.write,
        request.address,
        responseTaken,
        storeTaken,
        storeOffer,
      ],
      loadCombinationalInputs: loadControls,
      loadEdgeInputs: (read) {
        loadControls(read);
        model
          ..reset = read(reset)
          ..requestData = read(request.data)
          ..requestContext = read(request.context)
          ..storeResponseData = read(storeWord);
      },
      driveOutputs: (drive) {
        final address = model.storeRequestAddress;
        drive(requestAccepted, bit(value: model.requestAccepted));
        drive(storeResponseCanAccept, bit(value: model.storeResponseCanAccept));
        drive(
            unexpectedStoreResponse, bit(value: model.unexpectedStoreResponse));
        drive(responseAvailable, bit(value: model.responseAvailable));
        drive(responseData.data, model.responseData);
        drive(responseData.context, model.responseContext);
        drive(storeRequestAvailable, bit(value: model.storeRequestAvailable));
        drive(storeRequestData.write, bit(value: model.storeRequestWrite));
        drive(
            storeRequestData.address,
            address == null
                ? LogicValue.filled(addrWidth, LogicValue.x)
                : LogicValue.ofInt(address, addrWidth));
        drive(storeRequestData.data, model.storeRequestData);
        drive(idle, bit(value: model.idle));
      },
    );
  }
}
