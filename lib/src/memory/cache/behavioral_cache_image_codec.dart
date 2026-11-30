// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// behavioral_cache_image_codec.dart
// Portable Dart execution images for the transactional cache.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

part of 'behavioral_cache.dart';

const _cacheImageVersion = 'RHCL_CACHE_EXEC_V2';
const _legacyCacheImageVersion = 'RHCL_CACHE_EXEC_V1';
final _cacheMaxSafeInteger = BigInt.from(0x1fffffffffffff);

Object _cacheCycleJsonValue(BigInt cycle) => cycle <= _cacheMaxSafeInteger
    ? cycle.toInt()
    : cycle.toString();

BehavioralCacheRoundRobin _portableCachePolicy(
    BehavioralCache<Logic, Logic, Logic, Logic> cache) {
  final policy = cache.replacement;
  if (policy is! BehavioralCacheRoundRobin || !cache._portableConfiguration) {
    throw UnsupportedError('Portable cache images require built-in round-robin '
        'and backing store, with plain Logic payloads.');
  }
  if (Simulator.phase != SimulatorPhase.outOfTick ||
      !cache.input('clk').value.isValid) {
    throw StateError('Portable cache images require a settled, known clock.');
  }
  return policy;
}

Object? _encodeCacheLine(_Line? line) => line == null
    ? null
    : [
        line.address.toRadixString(16),
        MemoryValueCodec.binary(line.data),
        MemoryValueCodec.binary(line.metadata),
      ];

String _encodeCacheImage(BehavioralCache<Logic, Logic, Logic, Logic> cache) {
  _portableCachePolicy(cache);
  final image = cache.snapshot();
  final replacement = image._replacementState;
  if (replacement is! List<int>) {
    throw StateError('Invalid built-in replacement state.');
  }
  final addresses = image.backing.entries.keys.toList()..sort();
  return jsonEncode([
    _cacheImageVersion,
    image._configuration,
    MemoryValueCodec.binary(cache.input('clk').value),
    _cacheCycleJsonValue(image._cycle),
    replacement,
    [
      for (final set in image._lines)
        [for (final line in set) _encodeCacheLine(line)]
    ],
    [
      for (final txn in image._transactions)
        [
          txn.port,
          txn.operation,
          txn.address.toRadixString(16),
          MemoryValueCodec.binary(txn.token),
          MemoryValueCodec.binary(txn.data),
          MemoryValueCodec.binary(txn.mask),
          MemoryValueCodec.binary(txn.metadata),
          MemoryValueCodec.binary(txn.context),
          _cacheCycleJsonValue(txn.eligibleCycle),
          _encodeCacheLine(txn.eviction),
          txn.evictionCause,
          if (txn.pending case final pending?)
            [
              pending.way,
              pending.hit,
              if (pending.beforeData case final value?)
                MemoryValueCodec.binary(value)
              else
                null,
              if (pending.beforeMetadata case final value?)
                MemoryValueCodec.binary(value)
              else
                null,
            ]
          else
            null,
          txn.status,
          if (txn.responseData case final value?)
            MemoryValueCodec.binary(value)
          else
            null,
          if (txn.responseMetadata case final value?)
            MemoryValueCodec.binary(value)
          else
            null,
        ]
    ],
    image._evictionOffers,
    [
      for (final address in addresses)
        [
          address.toRadixString(16),
          MemoryValueCodec.binary(image.backing.entries[address]!.data),
          MemoryValueCodec.binary(image.backing.entries[address]!.metadata),
        ]
    ],
    if (image._serializedRegisters case final registers?) registers,
  ]);
}

List<Object?> _cacheArray(Object? value, [int? length]) {
  if (value is! List || (length != null && value.length != length)) {
    throw const FormatException('Invalid cache image array.');
  }
  return List<Object?>.from(value);
}

int _cacheInt(Object? value, int min, int max) {
  if (value is! int || value < min || value > max) {
    throw const FormatException('Invalid cache image integer.');
  }
  return value;
}

BigInt _cacheCycle(Object? value) {
  final BigInt? cycle;
  if (value is int) {
    cycle = BigInt.from(value);
  } else if (value is String &&
      RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(value)) {
    cycle = BigInt.tryParse(value);
  } else {
    cycle = null;
  }
  if (cycle == null || cycle < BigInt.zero || cycle > _cacheMaxCycle) {
    throw const FormatException('Invalid cache image cycle.');
  }
  return cycle;
}

BigInt _cacheAddress(Object? value, int width) {
  if (value is! String ||
      value.length > (width + 3) ~/ 4 ||
      !RegExp(r'^(0|[1-9a-f][0-9a-f]*)$').hasMatch(value)) {
    throw const FormatException('Invalid cache image address.');
  }
  final address = BigInt.parse(value, radix: 16);
  if (address >= (BigInt.one << width)) {
    throw const FormatException('Cache image address out of range.');
  }
  return address;
}

LogicValue _cacheBits(Object? value, int width, {bool stored = false}) {
  if (value is! String ||
      value.length != width ||
      !RegExp(stored ? r'^[01xX]+$' : r'^[01xXzZ]+$').hasMatch(value)) {
    throw const FormatException('Invalid cache image value.');
  }
  return LogicValue.ofString(value.toLowerCase());
}

_Line? _decodeCacheLine(Object? value, BehavioralCacheBackingStore backing) {
  if (value == null) {
    return null;
  }
  final fields = _cacheArray(value, 3);
  return _Line(
      _cacheAddress(fields[0], backing.addressWidth),
      _cacheBits(fields[1], backing.dataWidth, stored: true),
      _cacheBits(fields[2], backing.metadataWidth, stored: true));
}

void _decodeCacheImage(
    BehavioralCache<Logic, Logic, Logic, Logic> cache, String text) {
  final policy = _portableCachePolicy(cache);
  final serialized = cache.timing == BehavioralCacheTiming.serialized;
  final root = _cacheArray(jsonDecode(text), serialized ? 10 : 9);
  if ((root[0] != _cacheImageVersion &&
          root[0] != _legacyCacheImageVersion) ||
      root[1] != cache._configuration ||
      (root[2] != '0' && root[2] != '1')) {
    throw const FormatException('Invalid cache execution image header.');
  }
  if (root[2] != MemoryValueCodec.binary(cache.input('clk').value)) {
    throw StateError('Cache execution image clock phase does not match.');
  }
  final cycle = _cacheCycle(root[3]);
  final replacement = [
    for (final value in _cacheArray(root[4], cache.setCount))
      _cacheInt(value, 0, cache.waysPerSet - 1),
  ];
  final backing = cache.backingStore;
  final lines = <List<_Line?>>[];
  for (final (setIndex, setValue)
      in _cacheArray(root[5], cache.setCount).indexed) {
    final set = [
      for (final line in _cacheArray(setValue, cache.waysPerSet))
        _decodeCacheLine(line, backing)
    ];
    final addresses = <BigInt>{};
    for (final line in set) {
      if (line != null &&
          ((line.address % BigInt.from(cache.setCount)).toInt() != setIndex ||
              !addresses.add(line.address))) {
        throw const FormatException('Invalid resident cache address.');
      }
    }
    lines.add(set);
  }
  final request = cache.ports.first.requests.data;
  final transactionValues = _cacheArray(root[6]);
  if (transactionValues.length > cache.capabilities.maxOutstanding) {
    throw const FormatException('Too many cache transactions.');
  }
  final transactions = <_Transaction>[];
  final tokens = <String>{};
  for (final value in transactionValues) {
    final fields = _cacheArray(value, 15);
    final port = _cacheInt(fields[0], 0, cache.ports.length - 1);
    final token = _cacheBits(fields[3], request.token.width);
    if (!token.isValid ||
        !tokens.add('$port:${MemoryValueCodec.binary(token)}')) {
      throw const FormatException('Invalid or duplicate cache token.');
    }
    final txn = _Transaction(
      port: port,
      operation: _cacheInt(fields[1], -1, 5),
      address: _cacheAddress(fields[2], backing.addressWidth),
      token: token,
      data: _cacheBits(fields[4], backing.dataWidth),
      mask: _cacheBits(fields[5], request.writeMask.width),
      metadata: _cacheBits(fields[6], backing.metadataWidth),
      context: _cacheBits(fields[7], request.context.width),
      eligibleCycle: _cacheCycle(fields[8]),
    )
      ..eviction = _decodeCacheLine(fields[9], backing)
      ..evictionCause = fields[10] == null ? null : _cacheInt(fields[10], 0, 1);
    if (fields[11] != null) {
      final pending = _cacheArray(fields[11], 4);
      if (pending[1] is! bool) {
        throw const FormatException('Invalid cache pending hit.');
      }
      txn.pending = _PendingCommit(
        way: _cacheInt(pending[0], 0, cache.waysPerSet - 1),
        hit: pending[1]! as bool,
        beforeData: pending[2] == null
            ? null
            : _cacheBits(pending[2], backing.dataWidth),
        beforeMetadata: pending[3] == null
            ? null
            : _cacheBits(pending[3], backing.metadataWidth),
      );
    }
    txn
      ..status = fields[12] == null ? null : _cacheInt(fields[12], 0, 3)
      ..responseData =
          fields[13] == null ? null : _cacheBits(fields[13], backing.dataWidth)
      ..responseMetadata = fields[14] == null
          ? null
          : _cacheBits(fields[14], backing.metadataWidth);
    if ((txn.eviction != null && txn.evictionCause == null) ||
        (txn.eviction == null &&
            txn.evictionCause != null &&
            txn.status == null) ||
        (txn.eviction == null) != (txn.pending == null) ||
        (txn.status == null) != (txn.responseData == null) ||
        (txn.status == null) != (txn.responseMetadata == null) ||
        (txn.status != null && txn.pending != null) ||
        (txn.pending != null &&
            (txn.operation == -1 ||
                txn.operation == 0 ||
                ((txn.operation == 2 ||
                        txn.operation == 4 ||
                        txn.operation == 5 ||
                        txn.pending!.hit) &&
                    (txn.pending!.beforeData == null ||
                        txn.pending!.beforeMetadata == null))))) {
      throw const FormatException('Inconsistent cache transaction state.');
    }
    if (txn.eviction case final victim?) {
      final set = (txn.address % BigInt.from(cache.setCount)).toInt();
      if (txn.eligibleCycle > cycle ||
          transactions.any((earlier) =>
              !earlier.complete &&
              (earlier.address % BigInt.from(cache.setCount)).toInt() == set)) {
        throw const FormatException('Invalid cache operation ordering.');
      }
      final resident = lines[set][txn.pending!.way];
      if (resident == null ||
          resident.address != victim.address ||
          resident.data != victim.data ||
          resident.metadata != victim.metadata ||
          (txn.evictionCause == 1 &&
              (txn.operation != CacheTransactionOperation.invalidate.code ||
                  !txn.pending!.hit ||
                  victim.address != txn.address)) ||
          (txn.evictionCause == 0 &&
              (txn.pending!.hit ||
                  victim.address == txn.address ||
                  ![
                    CacheTransactionOperation.fill.code,
                    CacheBackingOperation.readThrough.code,
                    CacheBackingOperation.writeAllocate.code,
                  ].contains(txn.operation)))) {
        throw const FormatException('Invalid cache eviction state.');
      }
    }
    transactions.add(txn);
  }
  final offered = <int>{};
  final offers = <List<int>>[];
  for (final (port, values)
      in _cacheArray(root[7], cache.ports.length).indexed) {
    final indices = <int>[];
    for (final value in _cacheArray(values)) {
      final index = _cacheInt(value, 0, transactions.length - 1);
      if (!offered.add(index) ||
          transactions[index].port != port ||
          transactions[index].eviction == null) {
        throw const FormatException('Invalid cache eviction offer.');
      }
      indices.add(index);
    }
    offers.add(indices);
  }
  if (transactions.indexed.any(
      (entry) => (entry.$2.eviction != null) != offered.contains(entry.$1))) {
    throw const FormatException('Missing cache eviction offer.');
  }
  final entries = <BigInt, BehavioralCacheBlock>{};
  for (final value in _cacheArray(root[8])) {
    final line = _decodeCacheLine(value, backing);
    if (line == null || entries.containsKey(line.address)) {
      throw const FormatException('Invalid cache backing entry.');
    }
    entries[line.address] = (data: line.data, metadata: line.metadata);
  }
  cache.restore(BehavioralCacheImage._(
    configuration: cache._configuration,
    portSchemas: [
      for (final schema in cache._portSchemas) cloneTypedPayload(schema),
    ],
    replacementType: policy.runtimeType,
    replacementState: replacement,
    lines: lines,
    transactions: transactions,
    evictionOffers: offers,
    cycle: cycle,
    backing: BehavioralCacheBackingStoreImage(
      addressWidth: backing.addressWidth,
      dataWidth: backing.dataWidth,
      metadataWidth: backing.metadataWidth,
      entries: entries,
    ),
    serializedRegisters: serialized ? _cacheArray(root[9]) : null,
  ));
}
