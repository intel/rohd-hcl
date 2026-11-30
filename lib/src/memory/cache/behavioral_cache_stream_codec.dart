// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// behavioral_cache_stream_codec.dart
// Stream representation of the shared whole-cache image.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

part of 'behavioral_cache.dart';

String _cacheJsonToStream(String json) {
  final root = _cacheArray(jsonDecode(json));
  if (root.length != 9 && root.length != 10) {
    throw const FormatException('Invalid cache image array.');
  }
  final out = <String>[
    'RHCL_CACHE_EXEC_V2',
    root[1]! as String,
    root[2]! as String,
    '${root[3]}'
  ];
  void line(Object? value) {
    out.add(value == null ? '0' : '1');
    if (value != null) {
      out.addAll(_cacheArray(value, 3).cast<String>());
    }
  }

  out.addAll(_cacheArray(root[4]).map((v) => '$v'));
  for (final set in _cacheArray(root[5])) {
    _cacheArray(set).forEach(line);
  }
  final txns = _cacheArray(root[6]);
  out.add('${txns.length}');
  for (final value in txns) {
    final txn = _cacheArray(value, 15);
    out.addAll(txn.take(9).map((v) => '$v'));
    line(txn[9]);
    out
      ..add('${txn[10] ?? -1}')
      ..add(txn[11] == null ? '0' : '1');
    if (txn[11] != null) {
      final pending = _cacheArray(txn[11], 4);
      out.addAll([
        '${pending[0]}',
        if (pending[1] == true) '1' else '0',
        '${pending[2] ?? '-'}',
        '${pending[3] ?? '-'}',
      ]);
    }
    out.addAll([
      '${txn[12] ?? -1}',
      '${txn[13] ?? '-'}',
      '${txn[14] ?? '-'}',
    ]);
  }
  for (final value in _cacheArray(root[7])) {
    final offers = _cacheArray(value);
    out
      ..add('${offers.length}')
      ..addAll(offers.map((v) => '$v'));
  }
  final backing = _cacheArray(root[8]);
  out.add('${backing.length}');
  for (final value in backing) {
    out.addAll(_cacheArray(value, 3).cast<String>());
  }
  if (root.length == 10) {
    out.addAll(_cacheArray(root[9]).map((value) => '${value ?? '-'}'));
  }
  return '${out.join('\n')}\n';
}

String _cacheStreamToJson(
    BehavioralCache<Logic, Logic, Logic, Logic> cache, String text) {
  final tokens = text.trim().split(RegExp(r'\s+'));
  var cursor = 0;
  String take() {
    if (cursor >= tokens.length) {
      throw const FormatException('Truncated cache execution stream.');
    }
    return tokens[cursor++];
  }

  int number(int min, int max) {
    final token = take();
    if (!RegExp(r'^(0|-?[1-9][0-9]*)$').hasMatch(token)) {
      throw const FormatException('Invalid cache execution integer.');
    }
    return _cacheInt(int.tryParse(token), min, max);
  }

  Object cycleNumber() {
    final token = take();
    if (!RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(token)) {
      throw const FormatException('Invalid cache execution cycle.');
    }
    return _cacheCycleJsonValue(_cacheCycle(token));
  }

  List<String> storedLine() => [take(), take(), take()];
  List<String>? line() => number(0, 1) == 0 ? null : storedLine();
  String? optionalBits() {
    final value = take();
    return value == '-' ? null : value;
  }

  if (take() != 'RHCL_CACHE_EXEC_V2') {
    throw const FormatException('Invalid cache execution stream version.');
  }
  final identity = take();
  final phase = take();
  final cycle = cycleNumber();
  final replacement = [
    for (var i = 0; i < cache.setCount; i++) number(0, cache.waysPerSet - 1)
  ];
  final lines = [
    for (var s = 0; s < cache.setCount; s++)
      [for (var w = 0; w < cache.waysPerSet; w++) line()]
  ];
  final count = number(0, cache.capabilities.maxOutstanding);
  final transactions = <List<Object?>>[];
  for (var i = 0; i < count; i++) {
    final txn = <Object?>[
      number(0, cache.ports.length - 1),
      number(-1, 5),
      take(),
      take(),
      take(),
      take(),
      take(),
      take(),
      cycleNumber(),
      line(),
    ];
    final cause = number(-1, 1);
    txn
      ..add(cause == -1 ? null : cause)
      ..add(number(0, 1) == 0
          ? null
          : [
              number(0, cache.waysPerSet - 1),
              number(0, 1) == 1,
              optionalBits(),
              optionalBits(),
            ]);
    final status = number(-1, 3);
    txn.addAll([
      if (status == -1) null else status,
      optionalBits(),
      optionalBits(),
    ]);
    transactions.add(txn);
  }
  final offers = [
    for (var p = 0; p < cache.ports.length; p++)
      [for (var i = number(0, count); i > 0; i--) number(0, count - 1)]
  ];
  // Every entry consumes at least three tokens, bounding malformed counts.
  final backingCount = number(0, (tokens.length - cursor) ~/ 3);
  final backing = [for (var i = 0; i < backingCount; i++) storedLine()];
  final serialized = cache.timing == BehavioralCacheTiming.serialized;
  final registers = serialized
      ? [
          number(0, 6),
          number(0, cache.ports.length - 1),
          for (var i = 0; i < 7; i++) take(),
          number(0, cache.waysPerSet - 1),
          take(),
          take(),
          take(),
          optionalBits(),
          number(0, 3),
          number(0, 1),
          number(0, cache.dataReadLatency - 1),
          number(0, cache.backingReadLatency),
        ]
      : null;
  if (cursor != tokens.length) {
    throw const FormatException('Trailing cache execution stream data.');
  }
  return jsonEncode([
    _cacheImageVersion,
    identity,
    phase,
    cycle,
    replacement,
    lines,
    transactions,
    offers,
    backing,
    if (registers != null) registers,
  ]);
}
