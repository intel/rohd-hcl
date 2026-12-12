// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_model_serialized.dart
// Serialized-timing engine of the behavioral cache.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

part of 'cache_model.dart';

enum _SerializedState { idle, probe, waitData, evict, fetch, write, respond }

/// Reproduces the `SerializedCache` controller with a backing store.
///
/// State is updated from values sampled before each rising clock edge, as the
/// RTL's flops are, and the combinational ready and token-conflict outputs
/// follow the request inputs.
class _SerializedCacheEngine {
  final CacheModel<Logic, Logic, Logic, Logic> cache;
  final Logic clk;
  final Logic reset;
  final List<CacheTransactionPort<Logic, Logic, Logic, Logic>> ports;
  final List<List<_Line?>> lines;

  late final int _addressWidth = ports.first.requests.data.address.width;
  late final int _dataWidth = ports.first.requests.data.data.width;
  late final int _metadataWidth = ports.first.requests.data.lineMetadata.width;

  _SerializedState _state = _SerializedState.idle;
  int _owner = 0;
  late LogicValue _operation;
  late LogicValue _address;
  late LogicValue _token;
  late LogicValue _data;
  late LogicValue _mask;
  late LogicValue _metadata;
  late LogicValue _context;
  int _savedWay = 0;
  BigInt _savedVictim = BigInt.zero;
  late LogicValue _oldData;
  late LogicValue _oldMetadata;
  LogicValue? _pendingRead;
  int _status = 0;
  bool _fillMiss = false;
  int _count = 0;
  int _fetchCount = 0;

  /// Whether a transaction is in progress.
  bool get busy => _state != _SerializedState.idle;

  _SerializedCacheEngine(
      this.cache, this.clk, this.reset, this.ports, this.lines) {
    _clearRegisters();
    clk.posedge.listen((_) => _edge());
    for (final port in ports) {
      port.requests.valid.glitch.listen((_) => refresh());
      port.requests.data.token.glitch.listen((_) => refresh());
    }
    reset.glitch.listen((_) => refresh());
    Simulator.injectAction(refresh);
  }

  LogicValue _zero(int width) => LogicValue.filled(width, LogicValue.zero);

  void _clearRegisters() {
    final request = ports.first.requests.data;
    _state = _SerializedState.idle;
    _owner = 0;
    _operation = _zero(request.operation.width);
    _address = _zero(_addressWidth);
    _token = _zero(request.token.width);
    _data = _zero(_dataWidth);
    _mask = _zero(request.writeMask.width);
    _metadata = _zero(_metadataWidth);
    _context = _zero(request.context.width);
    _savedWay = 0;
    _savedVictim = BigInt.zero;
    _oldData = _zero(_dataWidth);
    _oldMetadata = _zero(_metadataWidth);
    _pendingRead = null;
    _status = 0;
    _fillMiss = false;
    _count = 0;
    _fetchCount = 0;
  }

  static LogicValue _bits(Logic signal, {bool previous = false}) {
    LogicValue read(Logic leaf) => previous ? leaf.previousValue! : leaf.value;
    return signal is LogicStructure
        ? signal.leafElements.map(read).toList().rconcat()
        : read(signal);
  }

  static void _drive(Logic signal, LogicValue value) {
    if (signal is LogicStructure) {
      var offset = 0;
      for (final leaf in signal.leafElements) {
        leaf.put(value.getRange(offset, offset + leaf.width));
        offset += leaf.width;
      }
    } else {
      signal.put(value);
    }
  }

  int get _op => _operation.isValid ? _operation.toInt() : -1;
  bool get _isLookup => _op == CacheTransactionOperation.lookup.code;
  bool get _isFill => _op == CacheTransactionOperation.fill.code;
  bool get _isUpdate => _op == CacheTransactionOperation.update.code;
  bool get _isInvalidate => _op == CacheTransactionOperation.invalidate.code;
  bool get _isReadThrough => _op == CacheBackingOperation.readThrough.code;
  bool get _isWriteAllocate => _op == CacheBackingOperation.writeAllocate.code;
  bool get _allocates => _isFill || _isReadThrough || _isWriteAllocate;
  bool get _readsHit => _isLookup || _isReadThrough;
  bool get _merges => _isUpdate || _isWriteAllocate;
  bool get _supported => _isLookup || _allocates || _isUpdate || _isInvalidate;
  int get _set => (_address.toBigInt() % BigInt.from(cache.setCount)).toInt();

  LogicValue _merged() {
    final unitWidth = _dataWidth ~/ _mask.width;
    return [
      for (var bit = 0; bit < _dataWidth; bit++)
        if (_mask[bit ~/ unitWidth] == LogicValue.zero)
          _oldData[bit]
        else if (_mask[bit ~/ unitWidth] == LogicValue.one)
          _data[bit]
        else if (_oldData[bit] == _data[bit] && _oldData[bit].isValid)
          _oldData[bit]
        else
          LogicValue.x,
    ].rconcat();
  }

  bool _handshake(Logic valid, Logic ready) {
    final readyValue = ready.previousValue!;
    if (valid.previousValue == LogicValue.one && !readyValue.isValid) {
      throw StateError('Behavioral cache sampled an unknown ready.');
    }
    return valid.previousValue == LogicValue.one &&
        readyValue == LogicValue.one;
  }

  void _edge() {
    final resetValue = reset.previousValue!;
    if (!resetValue.isValid) {
      throw StateError('Behavioral cache sampled an unknown reset.');
    }
    if (resetValue == LogicValue.one) {
      _clearRegisters();
      for (final ways in lines) {
        ways.fillRange(0, ways.length, null);
      }
      cache.replacement.reset();
      refresh();
      return;
    }
    switch (_state) {
      case _SerializedState.idle:
        for (final (index, port) in ports.indexed) {
          final valid = port.requests.valid.previousValue!;
          if (!valid.isValid) {
            throw StateError('Behavioral cache sampled an unknown valid.');
          }
          if (valid == LogicValue.one) {
            final request = port.requests.data;
            _owner = index;
            _operation = _bits(request.operation, previous: true);
            _address = _bits(request.address, previous: true);
            _token = _bits(request.token, previous: true);
            _data = _bits(request.data, previous: true);
            _mask = _bits(request.writeMask, previous: true);
            _metadata = _bits(request.lineMetadata, previous: true);
            _context = _bits(request.context, previous: true);
            if (!_operation.isValid || !_address.isValid) {
              throw StateError('Behavioral cache requires a known operation '
                  'and address at request acceptance.');
            }
            _state = _SerializedState.probe;
            break;
          }
        }
      case _SerializedState.probe:
        _probe();
      case _SerializedState.waitData:
        if (_count == 0) {
          _completeRead(_pendingRead!);
          _pendingRead = null;
        } else {
          _count--;
        }
      case _SerializedState.evict:
        final port = ports[_owner].evictions;
        if (_handshake(port.valid, port.ready)) {
          cache.backingStore.write(
              _isInvalidate ? _address.toBigInt() : _savedVictim,
              data: _oldData,
              metadata: _oldMetadata);
          _state = _fillMiss && !_isFill
              ? _SerializedState.fetch
              : _SerializedState.write;
        }
      case _SerializedState.fetch:
        if (_fetchCount == cache.backingReadLatency) {
          final fetched = cache.backingStore.read(_address.toBigInt());
          _oldData = fetched.data;
          _oldMetadata = fetched.metadata;
          _fetchCount = 0;
          _state = _SerializedState.write;
        } else {
          _fetchCount++;
        }
      case _SerializedState.write:
        _write();
        _state = _SerializedState.respond;
      case _SerializedState.respond:
        final port = ports[_owner].responses;
        if (_handshake(port.valid, port.ready)) {
          _state = _SerializedState.idle;
        }
    }
    refresh();
  }

  void _probe() {
    final set = _set;
    final ways = lines[set];
    final address = _address.toBigInt();
    final hitWay =
        _supported ? ways.indexWhere((line) => line?.address == address) : -1;
    final hit = hitWay >= 0;
    if (hit) {
      cache.replacement.access(set, hitWay);
    }
    final allocationWay = cache.replacement
        .select(set, List.unmodifiable(ways.map((line) => line != null)));
    final victim = ways[allocationWay];
    final way = hit ? hitWay : allocationWay;
    final needsRead = ((_readsHit || _merges || _isInvalidate) && hit) ||
        (_allocates && !hit && victim != null);
    _savedWay = way;
    if (victim != null) {
      _savedVictim = victim.address;
    }
    _fillMiss = _allocates && !hit;
    if (needsRead) {
      final line = ways[way]!;
      _oldMetadata = line.metadata;
      if (cache.dataReadLatency == 0) {
        _completeRead(line.data);
      } else {
        _pendingRead = line.data;
        _count = cache.dataReadLatency - 1;
        _state = _SerializedState.waitData;
      }
      return;
    }
    final canFetch = (_isReadThrough || _isWriteAllocate) && !hit;
    _status = _isFill
        ? CacheTransactionStatus.completed.code
        : _supported
            ? CacheTransactionStatus.miss.code
            : CacheTransactionStatus.error.code;
    _state = _isFill
        ? _SerializedState.write
        : canFetch
            ? _SerializedState.fetch
            : _SerializedState.respond;
  }

  void _completeRead(LogicValue data) {
    _oldData = data;
    _status = _isFill
        ? CacheTransactionStatus.completed.code
        : _fillMiss
            ? CacheTransactionStatus.miss.code
            : CacheTransactionStatus.hit.code;
    _state = _readsHit && !_fillMiss
        ? _SerializedState.respond
        : _merges && !_fillMiss
            ? _SerializedState.write
            : _SerializedState.evict;
  }

  void _write() {
    final set = _set;
    final ways = lines[set];
    if (_isInvalidate) {
      ways[_savedWay] = null;
      return;
    }
    if (!_allocates && !_merges) {
      return;
    }
    final data = _merges
        ? _merged()
        : _isReadThrough
            ? _oldData
            : _data;
    final metadata = _isReadThrough ? _oldMetadata : _metadata;
    ways[_savedWay] = _Line(_address.toBigInt(), normalizeStoredValue(data),
        normalizeStoredValue(metadata));
    if (_allocates && _fillMiss) {
      cache.replacement.allocate(set, _savedWay);
    }
  }

  /// Registers in portable-image order, as JSON-compatible values.
  List<Object?> encodeRegisters() => [
        _state.index,
        _owner,
        MemoryValueCodec.binary(_operation),
        MemoryValueCodec.binary(_address),
        MemoryValueCodec.binary(_token),
        MemoryValueCodec.binary(_data),
        MemoryValueCodec.binary(_mask),
        MemoryValueCodec.binary(_metadata),
        MemoryValueCodec.binary(_context),
        _savedWay,
        _savedVictim.toRadixString(16),
        MemoryValueCodec.binary(_oldData),
        MemoryValueCodec.binary(_oldMetadata),
        if (_pendingRead case final value?)
          MemoryValueCodec.binary(value)
        else
          null,
        _status,
        if (_fillMiss) 1 else 0,
        _count,
        _fetchCount,
      ];

  /// Validates [registers] from [encodeRegisters] without changing state.
  void Function() decodeRegisters(List<Object?> registers) {
    final fields = _cacheArray(registers, 18);
    final request = ports.first.requests.data;
    final state = _SerializedState
        .values[_cacheInt(fields[0], 0, _SerializedState.values.length - 1)];
    final owner = _cacheInt(fields[1], 0, ports.length - 1);
    final operation = _cacheBits(fields[2], request.operation.width);
    final address = _cacheBits(fields[3], _addressWidth);
    final token = _cacheBits(fields[4], request.token.width);
    final data = _cacheBits(fields[5], _dataWidth);
    final mask = _cacheBits(fields[6], request.writeMask.width);
    final metadata = _cacheBits(fields[7], _metadataWidth);
    final context = _cacheBits(fields[8], request.context.width);
    final savedWay = _cacheInt(fields[9], 0, cache.waysPerSet - 1);
    final victim = _cacheAddress(fields[10], _addressWidth);
    final oldData = _cacheBits(fields[11], _dataWidth);
    final oldMetadata = _cacheBits(fields[12], _metadataWidth);
    final pending =
        fields[13] == null ? null : _cacheBits(fields[13], _dataWidth);
    final status = _cacheInt(fields[14], 0, 3);
    final fillMiss = _cacheInt(fields[15], 0, 1) == 1;
    final count = _cacheInt(fields[16], 0, max(0, cache.dataReadLatency - 1));
    final fetchCount = _cacheInt(fields[17], 0, cache.backingReadLatency);
    if (state != _SerializedState.idle &&
        (!operation.isValid || !address.isValid)) {
      throw const FormatException('Unknown serialized cache request.');
    }
    if ((state == _SerializedState.waitData) != (pending != null) ||
        (pending != null && cache.dataReadLatency == 0)) {
      throw const FormatException('Inconsistent serialized cache read.');
    }
    return () {
      _state = state;
      _owner = owner;
      _operation = operation;
      _address = address;
      _token = token;
      _data = data;
      _mask = mask;
      _metadata = metadata;
      _context = context;
      _savedWay = savedWay;
      _savedVictim = victim;
      _oldData = oldData;
      _oldMetadata = oldMetadata;
      _pendingRead = pending;
      _status = status;
      _fillMiss = fillMiss;
      _count = count;
      _fetchCount = fetchCount;
    };
  }

  /// Drives every output from the registered state and current inputs.
  void refresh() {
    final resetValue = reset.value;
    final notReset = ~resetValue;
    final idle = LogicValue.ofBool(_state == _SerializedState.idle);
    var earlierValid = LogicValue.zero;
    final respondsWithData = _status == CacheTransactionStatus.hit.code ||
        (_status == CacheTransactionStatus.miss.code &&
            (_isReadThrough || _isWriteAllocate));
    for (final (index, port) in ports.indexed) {
      final valid = port.requests.valid.value;
      final owned = LogicValue.ofBool(_owner == index);
      port.requests.ready.put(notReset & idle & ~earlierValid);
      earlierValid = earlierValid | valid;
      port.tokenConflict.put(notReset &
          ~idle &
          owned &
          valid &
          _bits(port.requests.data.token).eq(_token));
      port.responses.valid.put(notReset &
          LogicValue.ofBool(_state == _SerializedState.respond) &
          owned);
      port.evictions.valid.put(notReset &
          LogicValue.ofBool(_state == _SerializedState.evict) &
          owned);

      final response = port.responses.data;
      _drive(response.token, _token);
      _drive(response.status, LogicValue.ofInt(_status, 2));
      _drive(response.data, respondsWithData ? _oldData : _zero(_dataWidth));
      _drive(response.lineMetadata,
          respondsWithData ? _oldMetadata : _zero(_metadataWidth));
      _drive(response.context, _context);
      _drive(response.result, _zero(response.result.width));

      final eviction = port.evictions.data;
      _drive(eviction.token, _token);
      _drive(
          eviction.cause,
          LogicValue.ofInt(
              _isInvalidate
                  ? CacheTransactionEvictionCause.invalidation.code
                  : CacheTransactionEvictionCause.replacement.code,
              eviction.cause.width));
      _drive(
          eviction.address,
          _isInvalidate
              ? _address
              : LogicValue.ofBigInt(_savedVictim, _addressWidth));
      _drive(eviction.data, _oldData);
      _drive(eviction.lineMetadata, _oldMetadata);
      _drive(eviction.context, _context);
    }
  }
}
