// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// nonblocking_cache_test.dart
// Checks nonblocking cache transactions and cycle-equivalent model backends.
//
// 2026 December 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart'
    show checkPackedIcarusVectors;
import 'package:test/test.dart';

import '../backend_miter_utils.dart';

class _Device extends MiterDevice {
  _Device(
      {bool model = false,
      int slots = 2,
      int merges = 3,
      int ways = 1,
      int readLatency = 1,
      Logic? backingData})
      : super('NonblockingCacheHarness') {
    final word = CacheBackingLine(
        dataSchema: Logic(width: 8), lineMetadataSchema: Logic(width: 8));
    final port = CacheTransactionPort<Logic, Logic, Logic, Logic>(
        addrWidth: 4,
        tokenWidth: 3,
        operationWidth: 3,
        dataSchema: word,
        writeMaskWidth: 2,
        lineMetadataSchema: Logic(width: 2),
        contextSchema: Logic(width: 3),
        resultSchema: Logic());
    final backing = CacheRefillPorts(
        addrWidth: 4,
        tagWidth: 1,
        dataSchema: backingData ?? word,
        lineMetadataSchema: Logic(width: 2));
    final req = port.requests;
    req.valid <= stimulate('reqValid', 1);
    req.data.operation <= stimulate('op', 3);
    req.data.address <= stimulate('addr', 4);
    req.data.token <= stimulate('token', 3);
    req.data.context <= stimulate('ctx', 3);
    req.data.data <= stimulate('dataIn', 16);
    req.data.writeMask <= stimulate('mask', 2);
    req.data.lineMetadata <= stimulate('meta', 2);
    port.responses.ready <= stimulate('respReady', 1);
    port.evictions.ready <= stimulate('evictReady', 1);
    backing.requests.ready <= stimulate('issueReady', 1);
    final refill = backing.responses;
    refill.valid <= stimulate('refillValid', 1);
    refill.data.tag <= stimulate('refillTag', 1);
    refill.data.data.data <= stimulate('refillData', 16);
    refill.data.data.lineMetadata <= stimulate('refillMeta', 2);
    final cache = NonblockingCache(
        clk: clk,
        reset: reset,
        port: port,
        backing: backing,
        acceptRefill: stimulate('allowRefill', 1),
        setCount: 4,
        waysPerSet: ways,
        missCapacity: slots,
        maximumMerges: merges,
        dataMemory: switch (readLatency) {
          0 => registerFileArray<Logic>(),
          1 => null,
          _ => synchronousRegisterFileArray<Logic>(readLatency: readLatency),
        },
        memoryConfiguration: MemoryConfiguration(
            backing: model ? MemoryBacking.model : MemoryBacking.flop));
    observe('reqReady', req.ready);
    observe('tokenConflict', port.tokenConflict);
    observe('refillReady', refill.ready);
    observe('unexpectedRefill', cache.unexpectedRefill);
    observe('issueValid', backing.requests.valid);
    observe('issueTag', backing.requests.data.tag);
    observe('issueAddr', backing.requests.data.data);
    final resp = port.responses;
    observe('respValid', resp.valid);
    observe('respToken', resp.data.token);
    observe('respStatus', resp.data.status);
    observe('respResult', resp.data.result);
    observe('respData', resp.data.data);
    observe('respMeta', resp.data.lineMetadata);
    observe('respCtx', resp.data.context);
    final ev = port.evictions;
    observe('evictValid', ev.valid);
    observe('evictToken', ev.data.token);
    observe('evictCause', ev.data.cause);
    observe('evictAddr', ev.data.address);
    observe('evictData', ev.data.data);
    observe('evictMeta', ev.data.lineMetadata);
    observe('evictCtx', ev.data.context);
  }
}

class _Driver {
  final _Device dut;
  final drive = <String, int>{};
  final vectors = <Vector>[];
  final issued = <int, int>{};
  late Map<String, int> sample;

  _Driver(this.dut);

  Future<void> start() async {
    await dut.build();
    drive.addAll({for (final key in dut.stimulus.keys) key: 0, 'reset': 1});
    await cycle();
    drive.addAll({'reset': 0, 'issueReady': 1, 'allowRefill': 1});
  }

  Future<void> _step(Map<String, int> inputs) async {
    Simulator.registerAction(Simulator.time + 1, () {
      for (final entry in inputs.entries) {
        dut.input(entry.key).put(entry.value);
      }
    });
    await Simulator.tick();
  }

  // Sample settled outputs *before* the transfer edge. Ignore idle payloads:
  // only the three outgoing offers and their handshakes are observable.
  Future<void> cycle() async {
    final low = {'clk': 0, ...drive};
    await _step(low);
    bool visible(String name) {
      for (final prefix in ['resp', 'evict', 'issue']) {
        if (name.startsWith(prefix) && name != '${prefix}Valid') {
          return dut.output('${prefix}Valid').value == LogicValue.one;
        }
      }
      return true;
    }

    sample = {
      for (final entry in dut.outputs.entries)
        if (visible(entry.key) && entry.value.value.isValid)
          entry.key: entry.value.value.toInt(),
    };
    if (drive['reset'] == 0 &&
        drive['issueReady'] == 1 &&
        sample['issueValid'] == 1) {
      final addr = sample['issueAddr']!;
      expect(issued.containsKey(addr), isFalse,
          reason: 'Unexpected second backing request for block $addr');
      issued[addr] = sample['issueTag']!;
    }
    vectors
      ..add(Vector(low, vectors.isEmpty ? {} : sample))
      ..add(Vector({'clk': 1}, {}));
    await _step({'clk': 1});
  }

  Future<void> until(String event, bool Function() transferred) async {
    for (var n = 0; n < 128; n++) {
      await cycle();
      if (transferred()) {
        return;
      }
    }
    fail('Timed out waiting for $event; inputs=$drive outputs=$sample');
  }

  void offer(int op, int addr, int token,
          {int data = 0, int mask = 3, int meta = 0}) =>
      drive.addAll({
        'reqValid': 1,
        'op': op,
        'addr': addr,
        'token': token,
        'ctx': token ^ 5,
        'dataIn': data,
        'mask': mask,
        'meta': meta,
      });

  Future<void> request(int op, int addr, int token,
      {int data = 0, int mask = 3, int meta = 0}) async {
    offer(op, addr, token, data: data, mask: mask, meta: meta);
    await until('request $token for $addr', () => sample['reqReady'] == 1);
    drive['reqValid'] = 0;
  }

  Future<void> refill(int addr, int data, int meta,
      {bool stall = false}) async {
    drive.addAll({
      'refillValid': 1,
      'refillTag': issued[addr]!,
      'refillData': data,
      'refillMeta': meta,
    });
    if (stall) {
      drive['allowRefill'] = 0;
      await cycle();
      expect(sample['refillReady'], 0);
      drive['allowRefill'] = 1;
    }
    await until('refill for $addr', () => sample['refillReady'] == 1);
    drive['refillValid'] = 0;
  }

  Future<void> response(int token, CacheTransactionStatus status,
      {int? data, int? meta}) async {
    drive['respReady'] = 1;
    await until('response $token', () => sample['respValid'] == 1);
    expect(sample['respToken'], token);
    expect(sample['respCtx'], token ^ 5);
    expect(sample['respStatus'], status.code);
    if (data != null) {
      expect(sample['respData'], data);
    }
    if (meta != null) {
      expect(sample['respMeta'], meta);
    }
    drive['respReady'] = 0;
  }

  Future<void> eviction(int token, CacheTransactionEvictionCause cause,
      int addr, int data, int meta) async {
    await until('eviction $token', () => sample['evictValid'] == 1);
    for (final ready in [0, 0, 1]) {
      drive['evictReady'] = ready;
      await cycle();
      expect(sample['respValid'], 0, reason: 'Eviction must precede response');
      expect([
        for (final key in [
          'Valid',
          'Token',
          'Cause',
          'Addr',
          'Data',
          'Meta',
          'Ctx'
        ])
          sample['evict$key']
      ], [
        1,
        token,
        cause.code,
        addr,
        data,
        meta,
        token ^ 5
      ]);
    }
    drive['evictReady'] = 0;
  }
}

final _read = CacheBackingOperation.readThrough.code;
final _write = CacheBackingOperation.writeAllocate.code;
final _fill = CacheTransactionOperation.fill.code;
final _lookup = CacheTransactionOperation.lookup.code;
const _hit = CacheTransactionStatus.hit;
const _miss = CacheTransactionStatus.miss;

// Two backing reads in flight. A resident hit and the later refill both
// finish before block 4 returns; its queued operations then see prior writes.
Future<List<Vector>> _reverseRefills() async {
  final d = _Driver(_Device());
  await d.start();
  await d.request(_fill, 2, 0, data: 0xeffe, meta: 2);
  await d.response(0, CacheTransactionStatus.completed);
  await d.request(_read, 4, 1);
  await d.request(_write, 5, 2, data: 0xbbaa, mask: 1, meta: 3);
  await d.until('both backing requests', () => d.issued.length == 2);
  expect(d.issued.keys, unorderedEquals([4, 5]));
  expect(d.issued[4], isNot(d.issued[5]));
  await d.request(_write, 4, 3, data: 0xcca1, mask: 2, meta: 2);
  await d.request(_read, 4, 4);
  await d.request(_lookup, 2, 5);
  await d.response(5, _hit, data: 0xeffe, meta: 2);
  await d.refill(5, 0x1278, 1, stall: true);
  await d.response(2, _miss, data: 0x1278, meta: 1);
  await d.request(_lookup, 5, 6);
  await d.response(6, _hit, data: 0x12aa, meta: 3);
  await d.refill(4, 0x3456, 0);
  await d.response(1, _miss, data: 0x3456, meta: 0);
  await d.response(3, _hit, data: 0x3456, meta: 0);
  await d.response(4, _hit, data: 0xcc56, meta: 2);
  await d.request(_fill, 8, 0, data: 0xfeed, meta: 3);
  await d.eviction(0, CacheTransactionEvictionCause.replacement, 4, 0xcc56, 2);
  await d.response(0, CacheTransactionStatus.completed);
  expect(d.issued, hasLength(2));
  return d.vectors;
}

typedef _Line = ({int addr, int data, int meta});

// Each wave targets two distinct direct-mapped sets. Thus we can predict the
// final contents on acceptance, without predicting the order between sets or
// depending on the implementation's allocation of tags.
class _Scoreboard {
  final resident = <int, _Line>{};
  final responses = <int, ({_Line before, CacheTransactionStatus status})>{};
  final victims = <int, _Line>{};
  final reads = <int>{};
  final returned = <int>{};

  void accept(Map<String, int> request, _Line backing) {
    final token = request['token']!;
    final set = backing.addr % 4;
    final prior = resident[set];
    final hit = prior?.addr == backing.addr;
    final before = hit ? prior! : backing;
    if (!hit) {
      expect(reads.add(backing.addr), isTrue);
      if (prior != null) {
        victims[token] = prior;
      }
    }
    responses[token] = (before: before, status: hit ? _hit : _miss);
    final mask = request['mask']!;
    final bits = (mask.isOdd ? 0xff : 0) | (mask >= 2 ? 0xff00 : 0);
    resident[set] = request['op'] == _write
        ? (
            addr: backing.addr,
            data: (before.data & ~bits) | (request['dataIn']! & bits),
            meta: request['meta']!
          )
        : before;
  }

  void check(_Driver d) {
    final s = d.sample;
    expect(s['unexpectedRefill'], 0);
    if (s['issueValid'] == 1) {
      expect(reads, contains(s['issueAddr']));
    }
    if (s['evictValid'] == 1) {
      final token = s['evictToken']!;
      final line = victims[token];
      expect(line, isNotNull, reason: 'Unexpected eviction for token $token');
      expect(returned, contains(responses[token]!.before.addr));
      expect(s['respToken'], isNot(token),
          reason: 'Eviction must precede its response');
      expect((s['evictAddr'], s['evictData'], s['evictMeta']),
          (line!.addr, line.data, line.meta));
      expect(s['evictCause'], CacheTransactionEvictionCause.replacement.code);
      expect(s['evictCtx'], token ^ 5);
      if (d.drive['evictReady'] == 1) {
        victims.remove(token);
      }
    }
    if (s['respValid'] == 1) {
      final token = s['respToken']!;
      final expected = responses[token];
      expect(expected, isNotNull, reason: 'Unexpected response $token');
      final (:before, :status) = expected!;
      expect(returned, contains(before.addr));
      expect(victims.containsKey(token), isFalse);
      expect(
          responses.entries
              .firstWhere((e) => e.value.before.addr == before.addr)
              .key,
          token,
          reason: 'Same-line requests must retire in acceptance order');
      expect((
        s['respStatus'],
        s['respData'],
        s['respMeta'],
        s['respCtx'],
        s['respResult']
      ), (
        status.code,
        before.data,
        before.meta,
        token ^ 5,
        0
      ));
      if (d.drive['respReady'] == 1) {
        responses.remove(token);
      }
    }
  }
}

enum _Abort { none, eviction, replay }

Future<List<Vector>> _seededReplay(int latency) async {
  final d = _Driver(_Device(readLatency: latency));
  await d.start();
  final random = Random(0x5ca1e);
  final stalls = <String>{};
  final board = _Scoreboard();

  Future<void> wave(int base, {_Abort abort = _Abort.none}) async {
    final backing = {
      for (final addr in [base, base + 1])
        addr: (
          addr: addr,
          data: random.nextInt(65536),
          meta: random.nextInt(4)
        ),
    };
    d.issued.clear();
    board.reads.clear();
    board.returned.clear();
    final requestCount = abort == _Abort.none ? 7 : 6;
    var sent = 0;
    var aborted = false;
    var held = <String, int>{};
    for (var cycle = 0; cycle < 256; cycle++) {
      // Independent request bubbles, backing issue backpressure, refill
      // bubbles/gating, and consumer stalls. Hold each offer until accepted.
      if (sent < requestCount &&
          (sent < 6 || board.returned.isNotEmpty) &&
          d.drive['reqValid'] == 0 &&
          random.nextBool()) {
        // While the younger group replays, offer a lookup behind the older
        // group's writes. It must not bypass those waiters or issue a read.
        final op =
            sent == 6 ? _lookup : ([1, 2, 3].contains(sent) ? _write : _read);
        d.offer(op, base + sent % 2, sent,
            data: random.nextInt(65536),
            mask: 1 + random.nextInt(2),
            meta: random.nextInt(4));
      }
      d.drive.addAll({
        'issueReady': random.nextInt(3) == 0 ? 1 : 0,
        'allowRefill': random.nextBool() ? 1 : 0,
        'respReady': abort != _Abort.replay || board.responses.containsKey(1)
            ? (random.nextBool() ? 1 : 0)
            : 0,
        'evictReady': abort != _Abort.eviction && random.nextBool() ? 1 : 0,
      });
      if (sent >= 6 &&
          d.issued.length == 2 &&
          d.drive['refillValid'] == 0 &&
          random.nextBool()) {
        expect(d.issued.values.toSet(), hasLength(2));
        // Return the younger miss first. Delay the older one until the younger
        // first waiter has demonstrably made independent progress.
        final addr = board.returned.isEmpty ? base + 1 : base;
        if (!board.returned.contains(addr) &&
            (addr != base || !board.responses.containsKey(1))) {
          final line = backing[addr]!;
          d.drive.addAll({
            'refillValid': 1,
            'refillTag': d.issued[addr]!,
            'refillData': line.data,
            'refillMeta': line.meta
          });
        }
      }
      await d.cycle();
      for (final entry in held.entries) {
        expect(d.sample[entry.key], entry.value,
            reason: 'Stalled ${entry.key}');
      }
      board.check(d);
      held = {};
      for (final (valid, ready) in [
        ('reqValid', 'reqReady'),
        ('issueValid', 'issueReady'),
        ('refillValid', 'refillReady'),
        ('respValid', 'respReady'),
        ('evictValid', 'evictReady')
      ]) {
        if ((d.drive[valid] ?? d.sample[valid]) == 1 &&
            (d.drive[ready] ?? d.sample[ready]) == 0) {
          stalls.add(valid);
          if (d.sample.containsKey(valid)) {
            final prefix = valid.replaceFirst('Valid', '');
            held.addEntries(
                d.sample.entries.where((e) => e.key.startsWith(prefix)));
          }
        }
      }
      if (d.drive['reqValid'] == 1 && d.sample['reqReady'] == 1) {
        board.accept(d.drive, backing[d.drive['addr']]!);
        d.drive['reqValid'] = 0;
        sent++;
      }
      if (d.drive['refillValid'] == 1 && d.sample['refillReady'] == 1) {
        expect(d.drive['allowRefill'], 1);
        board.returned.add(d.issued.entries
            .singleWhere((e) => e.value == d.drive['refillTag'])
            .key);
        d.drive['refillValid'] = 0;
      }
      if ((abort == _Abort.eviction && held['evictValid'] == 1) ||
          (abort == _Abort.replay && held['respToken'] == 3)) {
        expect(board.responses, contains(5), reason: 'Another waiter is live');
        d.drive.addAll({'reset': 1, 'reqValid': 0, 'refillValid': 0});
        await d.cycle();
        for (final key in [
          'reqReady',
          'issueValid',
          'refillReady',
          'respValid',
          'evictValid'
        ]) {
          expect(d.sample[key], 0, reason: '$key on reset');
        }
        d.drive['reset'] = 0;
        board.resident.clear();
        board.responses.clear();
        board.victims.clear();
        aborted = true;
        break;
      }
      if (sent == requestCount && board.responses.isEmpty) {
        break;
      }
    }
    expect(sent, requestCount);
    expect(d.issued.keys, unorderedEquals(backing.keys));
    expect(aborted, abort != _Abort.none, reason: 'Expected reset at $abort');
    expect(board.responses, isEmpty, reason: 'Undrained wave at $base');
    expect(board.victims, isEmpty);
    if (!aborted) {
      expect(board.returned, unorderedEquals(backing.keys));
    }
  }

  await wave(0);
  await wave(4); // Both installs evict a line modified by masked writes.
  await wave(0, abort: _Abort.eviction);
  await wave(4, abort: _Abort.replay);
  await wave(4); // Reuse cancelled tokens and tags; both addresses must miss.
  expect(
      stalls,
      containsAll([
        'reqValid',
        'issueValid',
        'refillValid',
        'respValid',
        'evictValid'
      ]));

  // On an isolated hit there is one ingress stage, one resident probe, the
  // selected array's actual read latency, then the response offer.
  final line = board.resident[0]!;
  await d.request(_lookup, line.addr, 7);
  final accepted = d.vectors.length;
  await d.response(7, _hit, data: line.data, meta: line.meta);
  expect((d.vectors.length - accepted) ~/ 2, latency + 3);
  return d.vectors;
}

void main() {
  tearDown(Simulator.reset);

  test('rejects equal-width backing data with a different declared shape', () {
    final structured = CacheBackingLine(
        dataSchema: Logic(width: 12), lineMetadataSchema: Logic(width: 4));
    expect(() => _Device(backingData: structured), throwsArgumentError);
  });

  test('a single miss tag and single waiter can be reclaimed and reused',
      () async {
    final d = _Driver(_Device(slots: 1, merges: 1));
    await d.start();
    for (final addr in [1, 2]) {
      await d.request(_read, addr, 0);
      await d.until(
          'sole tag issued for $addr', () => d.issued.containsKey(addr));
      expect(d.issued[addr], 0);
      await d.refill(addr, 0x1000 + addr, addr);
      await d.response(0, _miss, data: 0x1000 + addr, meta: addr);
    }
  });

  test('a distinct miss awaiting a free tag does not block replay', () async {
    final d = _Driver(_Device(slots: 1, merges: 2));
    await d.start();
    await d.request(_read, 0, 0);
    await d.until('first read', () => d.issued.containsKey(0));
    await d.request(_read, 1, 1);
    await d.request(_lookup, 0, 2);
    for (var i = 0; i < 10; i++) {
      await d.cycle();
      expect(d.issued, hasLength(1));
    }
    await d.refill(0, 0xabcd, 1);
    await d.response(0, _miss, data: 0xabcd, meta: 1);
    await d.until('second read', () => d.issued.containsKey(1));
    await d.response(2, _hit, data: 0xabcd, meta: 1);
    await d.refill(1, 0xef01, 2);
    await d.response(1, _miss, data: 0xef01, meta: 2);
  });

  test('two same-set misses use separate ways and a same-line lookup waits',
      () async {
    final d = _Driver(_Device(ways: 2));
    await d.start();
    await d.request(_read, 0, 0);
    await d.request(_read, 4, 1);
    await d.until('both reads', () => d.issued.length == 2);
    await d.request(_lookup, 0, 2);
    await d.refill(4, 0x4444, 1);
    await d.response(1, _miss, data: 0x4444, meta: 1);
    await d.refill(0, 0xaaaa, 2);
    await d.response(0, _miss, data: 0xaaaa, meta: 2);
    await d.response(2, _hit, data: 0xaaaa, meta: 2);
    await d.request(_lookup, 4, 3);
    await d.response(3, _hit, data: 0x4444, meta: 1);
  });

  for (final (name, record, latency) in [
    ('reverse refills and same-line replay', _reverseRefills, 1),
    for (final latency in [0, 1, 2])
      ('seeded replay latency $latency', () => _seededReplay(latency), latency),
  ]) {
    group(name, () {
      late List<Vector> trace;
      setUpAll(() async {
        trace = await record();
        await Simulator.reset();
      });
      test('generated RTL matches the transaction trace', () async {
        final rtl = _Device(readLatency: latency);
        await rtl.build();
        await checkPackedIcarusVectors(rtl, trace);
      }, timeout: const Timeout(Duration(minutes: 3)));
      for (final backend in ['Dart', 'Icarus', 'SystemC']) {
        test('cycle matches modeled $backend', () async {
          final modeled = _Device(model: true, readLatency: latency);
          await modeled.build();
          switch (backend) {
            case 'Dart':
              await SimCompare.checkFunctionalVector(modeled, trace);
            case 'Icarus':
              await checkPackedIcarusVectors(modeled, trace);
            case 'SystemC':
              final leaves = <Module>{};
              await checkMiterSystemC(modeled, trace, select: (m) {
                if (m is CacheModel ||
                    m is MemoryModel ||
                    m is InferredSram ||
                    (m is Fifo && m.behavioralControl)) {
                  leaves.add(m);
                  return true;
                }
                return false;
              });
              expect(leaves.whereType<CacheModel>(), isNotEmpty);
              expect(leaves.whereType<MemoryModel>(), isNotEmpty);
              expect(leaves.whereType<Fifo>(), isNotEmpty);
          }
        }, timeout: const Timeout(Duration(minutes: 3)));
      }
    });
  }

  test('replacement and invalidation hold old line until eviction transfer',
      () async {
    final d = _Driver(_Device());
    await d.start();
    await d.request(_fill, 0, 0, data: 0xabcd, meta: 3);
    await d.response(0, CacheTransactionStatus.completed);
    await d.request(_read, 4, 1);
    await d.until('backing request', () => d.issued.containsKey(4));
    await d.refill(4, 0x4321, 1);
    await d.eviction(
        1, CacheTransactionEvictionCause.replacement, 0, 0xabcd, 3);
    await d.response(1, _miss, data: 0x4321, meta: 1);
    await d.request(CacheTransactionOperation.update.code, 4, 2,
        data: 0xffaa, mask: 1, meta: 2);
    await d.response(2, _hit, data: 0x4321, meta: 1);
    await d.request(CacheTransactionOperation.invalidate.code, 4, 3);
    await d.eviction(
        3, CacheTransactionEvictionCause.invalidation, 4, 0x43aa, 2);
    await d.response(3, _hit, data: 0x43aa, meta: 2);
    await d.request(_lookup, 4, 4);
    await d.response(4, _miss);
    await d.request(_lookup, 0, 5);
    await d.response(5, _miss);
  });

  test('token remains live through response transfer; reset discards a miss',
      () async {
    final d = _Driver(_Device());
    await d.start();
    await d.request(_read, 1, 6);
    await d.until('issued read', () => d.issued.containsKey(1));
    d.offer(_lookup, 1, 6);
    await d.cycle();
    expect(d.sample['reqReady'], 0);
    expect(d.sample['tokenConflict'], 1);
    await d.refill(1, 0xfedc, 2);
    expect(d.sample['reqReady'], 0);
    await d.until('held response', () {
      expect(d.sample['reqReady'], 0);
      return d.sample['respValid'] == 1;
    });
    await d.cycle();
    expect(d.sample['respValid'], 1);
    expect(d.sample['reqReady'], 0);
    await d.response(6, _miss, data: 0xfedc, meta: 2);
    expect(d.sample['reqReady'], 0);
    await d.until('reused token', () => d.sample['reqReady'] == 1);
    d.drive['reqValid'] = 0;
    await d.response(6, _hit, data: 0xfedc, meta: 2);
    await d.request(_read, 2, 7);
    await d.until('issued before reset', () => d.issued.containsKey(2));
    d.drive['reset'] = 1;
    await d.cycle();
    d.drive['reset'] = 0;
    await d.request(_lookup, 1, 7);
    await d.response(7, _miss);
  });
}
