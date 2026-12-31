// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// write_back_cache_model.dart
// Cycle-equivalent software model of WriteBackCache.
//
// 2026 December 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// What a [WriteBackCacheModel] does on the next edge with its current
/// inputs.
class _Step {
  final int address;
  final int set;
  final bool isWrite;
  final bool hit;
  final int hitWay;
  final LogicValue? hitData;
  final bool responseTaken;
  final bool storeTaken;
  final bool storeCanAccept;
  final bool storeAccepted;
  final bool readDone;
  final int slotSet;
  final int slotWay;
  final int? slotTag;
  final LogicValue? slotData;
  final bool replacesDirty;
  final bool accepted;
  final bool cleans;
  final bool advanceScan;

  const _Step({
    required this.address,
    required this.set,
    required this.isWrite,
    required this.hit,
    required this.hitWay,
    required this.hitData,
    required this.responseTaken,
    required this.storeTaken,
    required this.storeCanAccept,
    required this.storeAccepted,
    required this.readDone,
    required this.slotSet,
    required this.slotWay,
    required this.slotTag,
    required this.slotData,
    required this.replacesDirty,
    required this.accepted,
    required this.cleans,
    required this.advanceScan,
  });

  bool get readMiss => accepted && !isWrite && !hit;
  bool get writes => accepted && isWrite;
  bool get writeMiss => writes && !hit;
  bool get writesBack => (writeMiss || readDone) && replacesDirty;
  bool get storeLoad => readMiss || writesBack || cleans;
  bool get responseLoad => readDone || (accepted && (hit || isWrite));
}

/// A Dart model of `WriteBackCache` with the same cycle behavior.
///
/// The model is a plain object: assign the inputs, call [evaluate] to
/// refresh the outputs that depend on them, and call [clockEdge] for each
/// rising edge. [lines] models the cache's `SetAssociativeCacheSidecars`,
/// and this class adds the cache's own registers: which words have changed,
/// each set's next way, the write-back scan position, the held response and
/// store request, and the read miss in flight.
///
/// State is unknown until an edge samples [reset] high. After that, an
/// unknown control that matters makes [requestAccepted],
/// [storeResponseCanAccept], and [unexpectedStoreResponse] unknown, and at an
/// edge makes all state unknown until the next reset. The controls that
/// matter are [reset], [requestOffer], [storeResponseOffer], the kind and
/// address of an offered request, and a service input while its offer is
/// held. Other inputs are payloads, which are stored and returned as given.
/// {@category Memory}
@experimental
class WriteBackCacheModel implements ClockedSoftwareModel {
  /// Number of sets; a power of two.
  final int setCount;

  /// Number of words in each set.
  final int waysPerSet;

  /// Width of word addresses; at most 64.
  final int addrWidth;

  /// Width of each word.
  final int dataWidth;

  /// Width of the request context.
  final int contextWidth;

  /// Whether requests for other words are accepted during a read miss.
  final bool hitUnderMiss;

  /// When changed words are written back in the background.
  final CacheWriteBackSchedule writeBack;

  /// Tags, words, and validity of the cached words.
  final SetAssociativeCacheSidecarModel<LogicValue> lines;

  /// Sampled reset.
  LogicValue reset = LogicValue.x;

  /// Whether a request is offered.
  LogicValue requestOffer = LogicValue.x;

  /// High when the offered request is a write.
  LogicValue requestWrite = LogicValue.x;

  /// Word address of the offered request.
  LogicValue requestAddress;

  /// Word of an offered write.
  LogicValue requestData;

  /// Context of the offered request.
  LogicValue requestContext;

  /// Whether the offered response is taken on this edge.
  LogicValue responseService = LogicValue.x;

  /// Whether the offered store request is taken on this edge.
  LogicValue storeRequestService = LogicValue.x;

  /// Whether the store offers a response.
  LogicValue storeResponseOffer = LogicValue.x;

  /// Word of an offered store response to a read.
  LogicValue storeResponseData;

  late final int _setBits = (setCount - 1).bitLength;
  late final LogicValue _zeroWord =
      LogicValue.filled(dataWidth, LogicValue.zero);
  late final LogicValue _zeroContext =
      LogicValue.filled(contextWidth, LogicValue.zero);

  bool _known = false;
  _Step? _step;

  late final List<bool> _dirty = List.filled(setCount * waysPerSet, false);
  int _dirtyCount = 0;
  late final List<int> _nextWay = List.filled(setCount, 0);
  int _scanSet = 0;
  int _scanWay = 0;

  bool _responseValid = false;
  late LogicValue _responseData = _zeroWord;
  late LogicValue _responseContext = _zeroContext;

  bool _storeValid = false;
  bool _storeBusy = false;
  bool _storeReading = false;
  bool _storeWrite = false;
  int _storeAddress = 0;
  late LogicValue _storeData = _zeroWord;

  bool _missPending = false;
  int _missAddress = 0;
  late LogicValue _missContext = _zeroContext;

  /// Creates a model of a cache with this configuration.
  WriteBackCacheModel({
    required this.setCount,
    required this.addrWidth,
    required this.dataWidth,
    required this.contextWidth,
    this.waysPerSet = 1,
    this.hitUnderMiss = true,
    this.writeBack = CacheWriteBackSchedule.whenStoreFree,
  })  : lines = SetAssociativeCacheSidecarModel<LogicValue>(
            setCount: setCount, wayCount: waysPerSet),
        requestAddress = LogicValue.filled(addrWidth, LogicValue.x),
        requestData = LogicValue.filled(dataWidth, LogicValue.x),
        requestContext = LogicValue.filled(contextWidth, LogicValue.x),
        storeResponseData = LogicValue.filled(dataWidth, LogicValue.x) {
    if ((setCount & (setCount - 1)) != 0 ||
        addrWidth <= _setBits ||
        addrWidth > 64 ||
        dataWidth < 1 ||
        contextWidth < 1) {
      throw ArgumentError(
        'setCount must be a power of two, the address must be wider than '
        'the set index and at most 64 bits, and the word and context must '
        'not be empty.',
      );
    }
  }

  /// Whether the state is known.
  bool get known => _known;

  /// Whether the offered request transfers on this edge; `null` if unknown.
  bool? get requestAccepted => _step?.accepted;

  /// Whether an offered store response transfers on this edge; `null` if
  /// unknown.
  bool? get storeResponseCanAccept => _step?.storeCanAccept;

  /// Whether the store offers a response with no operation outstanding;
  /// `null` if unknown.
  bool? get unexpectedStoreResponse =>
      _step == null ? null : storeResponseOffer.toBool() && !_storeBusy;

  /// Whether a response is offered; `null` if unknown.
  bool? get responseAvailable => _known ? _responseValid : null;

  /// Word of the offered response: the word read, or zero for a write.
  LogicValue get responseData =>
      _known ? _responseData : LogicValue.filled(dataWidth, LogicValue.x);

  /// Context of the offered response.
  LogicValue get responseContext =>
      _known ? _responseContext : LogicValue.filled(contextWidth, LogicValue.x);

  /// Whether a store request is offered; `null` if unknown.
  bool? get storeRequestAvailable => _known ? _storeValid : null;

  /// Whether the offered store request is a write; `null` if unknown.
  bool? get storeRequestWrite => _known ? _storeWrite : null;

  /// Word address of the offered store request; `null` if unknown.
  int? get storeRequestAddress => _known ? _storeAddress : null;

  /// Word of the offered store request; zero for a read.
  LogicValue get storeRequestData =>
      _known ? _storeData : LogicValue.filled(dataWidth, LogicValue.x);

  /// Whether no request is unanswered and no accepted write is unstored;
  /// `null` if unknown.
  bool? get idle => _known
      ? !_responseValid &&
          !_storeValid &&
          !_storeBusy &&
          !_missPending &&
          _dirtyCount == 0
      : null;

  /// Whether the word in [way] of [set] has changed since the store last
  /// received it.
  bool isDirty({required int set, required int way}) => _dirty[_slot(set, way)];

  int _slot(int set, int way) => set * waysPerSet + way;

  @override
  void evaluate() => _step = _known ? _decide() : null;

  @override
  void invalidate() {
    _known = false;
    _step = null;
  }

  @override
  void clockEdge() {
    final resetValue = reset.knownBool;
    if (resetValue == null) {
      invalidate();
    } else if (resetValue) {
      _resetState();
      _known = true;
      evaluate();
    } else if (_known) {
      evaluate();
      final step = _step;
      if (step == null) {
        invalidate();
      } else {
        _apply(step);
        evaluate();
      }
    }
  }

  void _resetState() {
    lines.reset();
    _dirty.fillRange(0, _dirty.length, false);
    _dirtyCount = 0;
    _nextWay.fillRange(0, setCount, 0);
    _scanSet = 0;
    _scanWay = 0;
    _responseValid = false;
    _responseData = _zeroWord;
    _responseContext = _zeroContext;
    _storeValid = false;
    _storeBusy = false;
    _storeReading = false;
    _storeWrite = false;
    _storeAddress = 0;
    _storeData = _zeroWord;
    _missPending = false;
    _missAddress = 0;
    _missContext = _zeroContext;
  }

  /// The decisions for the current inputs, or `null` if a control that
  /// matters is unknown.
  _Step? _decide() {
    final offer = requestOffer.knownBool;
    final storeOffer = storeResponseOffer.knownBool;
    if (offer == null || storeOffer == null) {
      return null;
    }
    var isWrite = false;
    var address = 0;
    if (offer) {
      final write = requestWrite.knownBool;
      if (write == null || !requestAddress.isValid) {
        return null;
      }
      isWrite = write;
      address = requestAddress.toInt();
    }
    var responseTaken = false;
    if (_responseValid) {
      final taken = responseService.knownBool;
      if (taken == null) {
        return null;
      }
      responseTaken = taken;
    }
    var storeTaken = false;
    if (_storeValid) {
      final taken = storeRequestService.knownBool;
      if (taken == null) {
        return null;
      }
      storeTaken = taken;
    }

    final set = address & (setCount - 1);
    final found = offer
        ? lines.lookup(set: set, tag: address >>> _setBits)
        : (hit: false, way: 0, data: null);

    // The store performs one operation at a time. Its response completes
    // the operation and, for a read, becomes the answer to the miss.
    final responseFree = !_responseValid || responseTaken;
    final storeCanAccept = _storeBusy && (!_storeReading || responseFree);
    final storeAccepted = storeOffer && storeCanAccept;
    final readDone = storeAccepted && _storeReading;
    final storeFree = (!_storeValid && !_storeBusy) || storeAccepted;

    // One slot is read by position: the slot that a returning read or a new
    // written word replaces, or else the next slot to consider writing back.
    final missSet = _missAddress & (setCount - 1);
    final allocates = offer && isWrite && !found.hit;
    final scanning = !readDone && !allocates;
    final slotSet = readDone
        ? missSet
        : allocates
            ? set
            : _scanSet;
    final slotWay = scanning ? _scanWay : _nextWay[slotSet];
    final slot = lines.read(set: slotSet, way: slotWay);
    final slotDirty = _dirty[_slot(slotSet, slotWay)];
    final replacesDirty = slot.valid && slotDirty;

    // A request for the word being read waits for it, so the returning word
    // never replaces a newer one.
    final blocked = readDone ||
        (_missPending && (!hitUnderMiss || address == _missAddress));
    final accepted = offer &&
        !blocked &&
        (found.hit
            ? responseFree
            : isWrite
                ? responseFree && (!replacesDirty || storeFree)
                : storeFree && !_missPending);
    final readMiss = accepted && !isWrite && !found.hit;

    // Background write-back of the scanned slot.
    final quiet = switch (writeBack) {
      CacheWriteBackSchedule.whenStoreFree => true,
      CacheWriteBackSchedule.whenQuiet => !offer && !_missPending,
    };
    final cleans = scanning && slotDirty && storeFree && !readMiss && quiet;

    return _Step(
      address: address,
      set: set,
      isWrite: isWrite,
      hit: found.hit,
      hitWay: found.way,
      hitData: found.data,
      responseTaken: responseTaken,
      storeTaken: storeTaken,
      storeCanAccept: storeCanAccept,
      storeAccepted: storeAccepted,
      readDone: readDone,
      slotSet: slotSet,
      slotWay: slotWay,
      slotTag: slot.tag,
      slotData: slot.data,
      replacesDirty: replacesDirty,
      accepted: accepted,
      cleans: cleans,
      advanceScan: scanning && (!slotDirty || cleans),
    );
  }

  /// Commits [step], which was decided from the state before this edge.
  void _apply(_Step step) {
    // A cleaned slot is the scanned one; a written word stays changed even
    // when the same edge sends its previous value to the store.
    void setDirty(int set, int way, {required bool dirty}) {
      final slot = _slot(set, way);
      if (_dirty[slot] != dirty) {
        _dirty[slot] = dirty;
        _dirtyCount += dirty ? 1 : -1;
      }
    }

    if (step.cleans) {
      setDirty(step.slotSet, step.slotWay, dirty: false);
    }

    // Installing a word: a returning read, or a write.
    if (step.readDone) {
      lines.update(
        set: step.slotSet,
        way: step.slotWay,
        tag: _missAddress >>> _setBits,
        data: storeResponseData,
        valid: true,
      );
      setDirty(step.slotSet, step.slotWay, dirty: false);
    } else if (step.writes) {
      final way = step.hit ? step.hitWay : step.slotWay;
      lines.update(
        set: step.set,
        way: way,
        tag: step.address >>> _setBits,
        data: requestData,
        valid: true,
      );
      setDirty(step.set, way, dirty: true);
    }
    if (step.readDone || step.writeMiss) {
      _nextWay[step.slotSet] =
          step.slotWay == waysPerSet - 1 ? 0 : step.slotWay + 1;
    }

    // The write-back scan visits slots in order and waits at a changed one.
    if (step.advanceScan) {
      if (_scanWay == waysPerSet - 1) {
        _scanWay = 0;
        _scanSet = _scanSet == setCount - 1 ? 0 : _scanSet + 1;
      } else {
        _scanWay++;
      }
    }

    // Response register.
    if (step.responseLoad) {
      _responseData = step.readDone
          ? storeResponseData
          : step.isWrite
              ? _zeroWord
              : step.hitData!;
      _responseContext = step.readDone ? _missContext : requestContext;
    }
    _responseValid =
        step.responseLoad || (_responseValid && !step.responseTaken);

    // Store request register.
    _storeBusy =
        (_storeValid && step.storeTaken) || (_storeBusy && !step.storeAccepted);
    _storeValid = step.storeLoad || (_storeValid && !step.storeTaken);
    if (step.storeLoad) {
      _storeReading = step.readMiss;
      _storeWrite = !step.readMiss;
      _storeAddress = step.readMiss
          ? step.address
          : (step.slotTag! << _setBits) | step.slotSet;
      _storeData = step.readMiss ? _zeroWord : step.slotData!;
    }

    // The miss in flight.
    _missPending = step.readMiss || (_missPending && !step.readDone);
    if (step.readMiss) {
      _missAddress = step.address;
      _missContext = requestContext;
    }
  }
}
