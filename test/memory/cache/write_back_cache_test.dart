// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// write_back_cache_test.dart
// Checks the write-back word cache against a sequential memory reference
// under stalls, in simulation and in generated RTL.
//
// 2026 December 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

const _addrWidth = 5;
const _dataWidth = 8;
const _contextWidth = 4;

class _Word extends LogicStructure {
  _Word({String name = 'word'})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name);

  @override
  _Word clone({String? name}) => _Word(name: name ?? this.name);
}

/// A cache with flat ports, so one pin-level trace can be checked in the
/// ROHD simulator and replayed against generated RTL.
class _Harness<T extends Logic> extends Module {
  static const inputNames = [
    'reqValid', 'reqWrite', 'reqAddr', 'reqData', 'reqCtx', 'rspReady', //
    'storeReqReady', 'storeRspValid', 'storeRspData',
  ];
  static const outputNames = [
    'reqReady', 'rspValid', 'rspData', 'rspCtx', 'storeReqValid', //
    'storeReqWrite', 'storeReqAddr', 'storeReqData', 'storeRspReady', 'idle',
    'unexpected',
  ];

  late final ReadyValidWriteBackCache<T, Logic> cache;

  _Harness(
    Logic clk,
    Logic reset,
    T dataSchema, {
    required int sets,
    required int ways,
    bool hitUnderMiss = true,
    CacheWriteBackSchedule writeBack = CacheWriteBackSchedule.whenStoreFree,
    MemoryConfiguration? memoryConfiguration,
    bool? behavioralControl,
    String cacheName = 'cache',
  }) : super(name: 'harness', definitionName: 'WriteBackCacheHarness') {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    Logic pin(String name, [int width = 1]) =>
        addInput(name, Logic(width: width), width: width);
    final requests = ValidThenReadyInterface(WriteBackCacheRequest<T, Logic>(
        addrWidth: _addrWidth,
        dataSchema: dataSchema,
        contextSchema: Logic(width: _contextWidth)));
    final responses = IrrevocableReadyValidInterface(
        WriteBackCacheResponse<T, Logic>(
            dataSchema: dataSchema,
            contextSchema: Logic(width: _contextWidth)));
    final storeRequests = IrrevocableReadyValidInterface(
        WriteBackCacheStoreRequest<T>(
            addrWidth: _addrWidth, dataSchema: dataSchema));
    final storeResponses =
        ReadyAndValidInterface(dataSchema.clone(name: 'store_word') as T);
    requests.valid <= pin('reqValid');
    requests.data.write <= pin('reqWrite');
    requests.data.address <= pin('reqAddr', _addrWidth);
    requests.data.data <= pin('reqData', _dataWidth);
    requests.data.context <= pin('reqCtx', _contextWidth);
    responses.ready <= pin('rspReady');
    storeRequests.ready <= pin('storeReqReady');
    storeResponses.valid <= pin('storeRspValid');
    storeResponses.data <= pin('storeRspData', _dataWidth);
    cache = ReadyValidWriteBackCache<T, Logic>(
      clk: clk,
      reset: reset,
      requests: requests,
      responses: responses,
      storeRequests: storeRequests,
      storeResponses: storeResponses,
      setCount: sets,
      waysPerSet: ways,
      hitUnderMiss: hitUnderMiss,
      writeBack: writeBack,
      memoryConfiguration: memoryConfiguration,
      behavioralControl: behavioralControl,
      name: cacheName,
    );
    addOutput('reqReady') <= requests.ready;
    addOutput('rspValid') <= responses.valid;
    addOutput('rspData', width: _dataWidth) <= responses.data.data.packed;
    addOutput('rspCtx', width: _contextWidth) <= responses.data.context;
    addOutput('storeReqValid') <= storeRequests.valid;
    addOutput('storeReqWrite') <= storeRequests.data.write;
    addOutput('storeReqAddr', width: _addrWidth) <= storeRequests.data.address;
    addOutput('storeReqData', width: _dataWidth) <=
        storeRequests.data.data.packed;
    addOutput('storeRspReady') <= storeResponses.ready;
    addOutput('idle') <= cache.idle;
    addOutput('unexpected') <= cache.unexpectedStoreResponse;
  }
}

/// Two equally configured caches with different instance names.
class _Pair extends Module {
  _Pair() : super(name: 'pair', definitionName: 'WriteBackCachePair') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final idle = [
      for (final name in ['first', 'second'])
        () {
          final harness = _Harness<Logic>(clk, reset, Logic(width: _dataWidth),
              sets: 4, ways: 2, cacheName: name);
          for (final pin in _Harness.inputNames) {
            final source = harness.inputSource(pin);
            source <= Const(0, width: source.width);
          }
          return harness.output('idle');
        }(),
    ];
    addOutput('idle') <= idle.first & idle.last;
  }
}

/// What one run observed.
class _Run {
  final vectors = <Vector>[];
  final failures = <String>[];
  int reads = 0;
  int writes = 0;
  int storeReads = 0;
  int storeWrites = 0;
  int overtakes = 0;
  int cycles = 0;
}

/// Drives random traffic through a cache whose store is a slow memory, and
/// checks every response against a memory that applies requests in the
/// order they were accepted.
Future<_Run> _exercise({
  required int sets,
  required int ways,
  required int seed,
  bool hitUnderMiss = true,
  CacheWriteBackSchedule writeBack = CacheWriteBackSchedule.whenStoreFree,
  MemoryConfiguration? memoryConfiguration,
  bool? behavioralControl,
  int requests = 400,
  int addresses = 12,
  int responseStall = 30,
  int storeStall = 30,
  int maxStoreLatency = 4,
}) async {
  final random = Random(seed);
  final run = _Run();
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic(name: 'reset');
  final dut = _Harness<Logic>(clk, reset, Logic(width: _dataWidth),
      sets: sets,
      ways: ways,
      hitUnderMiss: hitUnderMiss,
      writeBack: writeBack,
      memoryConfiguration: memoryConfiguration,
      behavioralControl: behavioralControl);
  await dut.build();
  expect(dut.cache.core.isModel,
      behavioralControl ?? memoryConfiguration?.backing == MemoryBacking.model);

  final drive = {for (final name in _Harness.inputNames) name: 0};
  void apply() {
    for (final MapEntry(key: name, :value) in drive.entries) {
      dut.inputSource(name).inject(value);
    }
  }

  int seen(String name) => dut.output(name).previousValue!.toInt();

  // The reference applies each request when it is accepted.
  final store = {
    for (var address = 0; address < 1 << _addrWidth; address++)
      address: random.nextInt(1 << _dataWidth)
  };
  final reference = Map.of(store);
  final expected = <int, int>{};
  final order = <int>[];
  (bool write, int address, int data, int context)? offered;
  var issued = 0;
  // Store: free, working for a number of cycles, or holding its response.
  var storeWork = 0;
  int? storeResult;
  (bool write, int address, int data)? storeOp;
  Map<String, int>? held;

  reset.inject(1);
  apply();
  Simulator.setMaxSimTime(10 * (requests * 60 + 4000));
  unawaited(Simulator.run());
  for (var i = 0; i < 2; i++) {
    await clk.nextNegedge;
    run.vectors
      ..add(Vector({'clk': 0, 'reset': 1, ...drive}, {}))
      ..add(Vector({'clk': 1}, {}));
  }
  reset.inject(0);

  var idleCycles = 0;
  while (idleCycles < 4) {
    // Choose this cycle's inputs.
    if (offered == null && issued < requests && random.nextInt(4) != 0) {
      final free = [
        for (var context = 0; context < 1 << _contextWidth; context++)
          if (!expected.containsKey(context)) context
      ];
      if (free.length > 8) {
        offered = (
          random.nextInt(3) == 0,
          random.nextInt(addresses) * 5 % (1 << _addrWidth),
          random.nextInt(1 << _dataWidth),
          free[random.nextInt(free.length)],
        );
      }
    }
    drive
      ..['reqValid'] = offered == null ? 0 : 1
      ..['reqWrite'] = (offered?.$1 ?? false) ? 1 : 0
      ..['reqAddr'] = offered?.$2 ?? 0
      ..['reqData'] = offered?.$3 ?? 0
      ..['reqCtx'] = offered?.$4 ?? 0
      ..['rspReady'] = random.nextInt(100) < responseStall ? 0 : 1
      ..['storeReqReady'] =
          storeOp == null && random.nextInt(100) >= storeStall ? 1 : 0
      ..['storeRspValid'] = storeResult == null ? 0 : 1
      ..['storeRspData'] = storeResult ?? 0;
    apply();
    await clk.nextPosedge;
    run.cycles++;
    final outputs = {for (final name in _Harness.outputNames) name: seen(name)};
    run.vectors
      ..add(Vector({'clk': 0, 'reset': 0, ...drive}, outputs))
      ..add(Vector({'clk': 1}, {}));
    void fail(String message) =>
        run.failures.add('cycle ${run.cycles}: $message');

    // An offer that was not taken must still be there, unchanged.
    final offers = {
      if (outputs['rspValid'] == 1 && drive['rspReady'] == 0)
        for (final name in ['rspValid', 'rspData', 'rspCtx'])
          name: outputs[name]!,
      if (outputs['storeReqValid'] == 1 && drive['storeReqReady'] == 0)
        for (final name in _Harness.outputNames
            .where((name) => name.startsWith('storeReq')))
          name: outputs[name]!,
    };
    for (final MapEntry(key: name, :value)
        in (held ?? const <String, int>{}).entries) {
      if (outputs[name] != value) {
        fail('stalled $name changed from $value to ${outputs[name]}');
      }
    }
    held = offers;
    if (outputs['unexpected'] == 1) {
      fail('the cache reported an unexpected store response');
    }

    // `idle` describes the state before this edge's transfers.
    if (outputs['idle'] == 1 &&
        (expected.isNotEmpty ||
            store.keys
                .any((address) => store[address] != reference[address]))) {
      fail('idle while work or unstored writes remain');
    }
    if (offered != null && outputs['reqReady'] == 1) {
      final (write, address, data, context) = offered;
      if (write) {
        reference[address] = data;
        run.writes++;
      } else {
        run.reads++;
      }
      expected[context] = write ? 0 : reference[address]!;
      order.add(context);
      offered = null;
      issued++;
    }
    if (outputs['rspValid'] == 1 && drive['rspReady'] == 1) {
      final context = outputs['rspCtx']!;
      final want = expected.remove(context);
      if (want == null) {
        fail('response for context $context, which is not outstanding');
      } else if (want != outputs['rspData']) {
        fail('context $context returned ${outputs['rspData']}, not $want');
      }
      if (order.isNotEmpty && order.first != context) {
        run.overtakes++;
      }
      order.remove(context);
    }

    // The store takes one operation, works on it, then holds its response.
    if (storeResult != null && outputs['storeRspReady'] == 1) {
      storeResult = null;
      storeOp = null;
    }
    if (storeOp != null && storeResult == null && --storeWork == 0) {
      final (write, address, data) = storeOp;
      if (write) {
        store[address] = data;
      }
      storeResult = write ? 0 : store[address];
    }
    if (outputs['storeReqValid'] == 1 && drive['storeReqReady'] == 1) {
      storeOp = (
        outputs['storeReqWrite'] == 1,
        outputs['storeReqAddr']!,
        outputs['storeReqData']!,
      );
      storeOp.$1 ? run.storeWrites++ : run.storeReads++;
      storeWork = 1 + random.nextInt(maxStoreLatency);
    }

    final done = issued == requests && offered == null && expected.isEmpty;
    idleCycles = done && outputs['idle'] == 1 ? idleCycles + 1 : 0;
    if (run.cycles > requests * 60 + 3000) {
      fail('did not become idle');
      break;
    }
    await clk.nextNegedge;
  }
  await Simulator.endSimulation();
  return run;
}

void main() {
  tearDown(Simulator.reset);

  final configurations = <String,
      ({
    int sets,
    int ways,
    bool hitUnderMiss,
    CacheWriteBackSchedule writeBack,
    MemoryConfiguration? memory,
    bool? behavioralControl,
  })>{
    'direct-mapped, hits under misses': (
      sets: 4,
      ways: 1,
      hitUnderMiss: true,
      writeBack: CacheWriteBackSchedule.whenStoreFree,
      memory: null,
      behavioralControl: null,
    ),
    'two-way, quiet write-back': (
      sets: 2,
      ways: 2,
      hitUnderMiss: true,
      writeBack: CacheWriteBackSchedule.whenQuiet,
      memory: null,
      behavioralControl: null,
    ),
    'one set of three, blocking': (
      sets: 1,
      ways: 3,
      hitUnderMiss: false,
      writeBack: CacheWriteBackSchedule.whenStoreFree,
      memory: null,
      behavioralControl: null,
    ),
    'direct-mapped, blocking, quiet write-back': (
      sets: 8,
      ways: 1,
      hitUnderMiss: false,
      writeBack: CacheWriteBackSchedule.whenQuiet,
      memory: null,
      behavioralControl: null,
    ),
    'two-way as a behavioral model': (
      sets: 4,
      ways: 2,
      hitUnderMiss: true,
      writeBack: CacheWriteBackSchedule.whenQuiet,
      memory: const MemoryConfiguration(backing: MemoryBacking.model),
      behavioralControl: null,
    ),
    'two-way with structural control of behavioral storage': (
      sets: 4,
      ways: 2,
      hitUnderMiss: true,
      writeBack: CacheWriteBackSchedule.whenQuiet,
      memory: const MemoryConfiguration(backing: MemoryBacking.model),
      behavioralControl: false,
    ),
    'two-way in register files': (
      sets: 4,
      ways: 2,
      hitUnderMiss: true,
      writeBack: CacheWriteBackSchedule.whenStoreFree,
      memory: const MemoryConfiguration(backing: MemoryBacking.flop),
      behavioralControl: null,
    ),
  };

  for (final MapEntry(key: name, value: config) in configurations.entries) {
    test('behaves as one memory under stalls: $name', () async {
      for (final seed in [1, 2, 3]) {
        final run = await _exercise(
            sets: config.sets,
            ways: config.ways,
            seed: seed,
            hitUnderMiss: config.hitUnderMiss,
            writeBack: config.writeBack,
            memoryConfiguration: config.memory,
            behavioralControl: config.behavioralControl);
        expect(run.failures, isEmpty, reason: 'seed $seed');
        // Cached reads do not reach the store, and repeated writes of one
        // word are merged before they do.
        expect(run.storeReads, lessThan(run.reads), reason: 'seed $seed');
        expect(run.storeWrites, lessThan(run.writes), reason: 'seed $seed');
        if (config.hitUnderMiss) {
          expect(run.overtakes, greaterThan(0), reason: 'seed $seed');
        } else {
          expect(run.overtakes, 0, reason: 'seed $seed');
        }
        await Simulator.reset();
      }
    });
  }

  test('generated RTL follows the same pin-level trace', () async {
    for (final (sets, ways, hitUnderMiss) in [(4, 1, true), (2, 2, false)]) {
      final run = await _exercise(
          sets: sets,
          ways: ways,
          seed: 7,
          hitUnderMiss: hitUnderMiss,
          requests: 150);
      expect(run.failures, isEmpty);
      await Simulator.reset();
      final dut = _Harness<Logic>(Logic(), Logic(), Logic(width: _dataWidth),
          sets: sets, ways: ways, hitUnderMiss: hitUnderMiss);
      await dut.build();
      SimCompare.checkIverilogVector(dut, run.vectors);
    }
  });

  test('reads each cached word from the store once', () async {
    final run = await _exercise(
        sets: 4,
        ways: 1,
        seed: 5,
        requests: 300,
        addresses: 3,
        responseStall: 0,
        storeStall: 0,
        maxStoreLatency: 1);
    expect(run.failures, isEmpty);
    // Three words fit, so each is read from the store at most once.
    expect(run.storeReads, lessThanOrEqualTo(3));
  });

  test('accepts back-to-back hits with responses one cycle later', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic(name: 'reset');
    final dut =
        _Harness<Logic>(clk, reset, Logic(width: _dataWidth), sets: 4, ways: 1);
    await dut.build();
    void put(String name, int value) => dut.inputSource(name).inject(value);
    int seen(String name) => dut.output(name).previousValue!.toInt();
    for (final name in _Harness.inputNames) {
      put(name, 0);
    }
    reset.inject(1);
    Simulator.setMaxSimTime(4000);
    unawaited(Simulator.run());
    await clk.nextNegedge;
    await clk.nextNegedge;
    reset.inject(0);
    put('rspReady', 1);
    // Write four words, one per cycle; each is accepted at once.
    put('reqValid', 1);
    put('reqWrite', 1);
    for (var word = 0; word < 4; word++) {
      put('reqAddr', word);
      put('reqData', 0x40 + word);
      put('reqCtx', word);
      await clk.nextPosedge;
      expect(seen('reqReady'), 1, reason: 'write $word');
      if (word > 0) {
        expect(seen('rspValid'), 1);
        expect(seen('rspCtx'), word - 1);
      }
      await clk.nextNegedge;
    }
    // Read them back, one per cycle, with each answer one cycle behind.
    put('reqWrite', 0);
    for (var word = 0; word < 4; word++) {
      put('reqAddr', word);
      put('reqCtx', 8 + word);
      await clk.nextPosedge;
      expect(seen('reqReady'), 1, reason: 'read $word');
      expect(seen('rspValid'), 1);
      if (word > 0) {
        expect(seen('rspCtx'), 8 + word - 1);
        expect(seen('rspData'), 0x40 + word - 1);
      }
      await clk.nextNegedge;
    }
    put('reqValid', 0);
    await clk.nextPosedge;
    expect(seen('rspCtx'), 11);
    expect(seen('rspData'), 0x43);
    expect(seen('idle'), 0);
    await Simulator.endSimulation();
  });

  test('preserves a structured word', () async {
    final dut = _Harness<_Word>(Logic(), Logic(), _Word(), sets: 2, ways: 1);
    await dut.build();
    expect(dut.cache.responses.data.data, isA<_Word>());
    expect(dut.cache.storeRequests.data.data, isA<_Word>());
    expect(dut.cache.core.responseData.data, isA<_Word>());
  });

  test('instances with different names share one definition', () async {
    final pair = _Pair();
    await pair.build();
    final systemVerilog = pair.dumpSystemVerilog();
    for (final definition in [
      'ReadyValidWriteBackCache_',
      'WriteBackCache_',
      'SetAssociativeCacheSidecars_',
    ]) {
      expect(
          RegExp('^module $definition', multiLine: true)
              .allMatches(systemVerilog),
          hasLength(1),
          reason: definition);
    }
  });

  test('model instances with different names share one definition', () async {
    final pair = MemoryConfigurationScope.run(
        const MemoryConfiguration(backing: MemoryBacking.model), _Pair.new);
    await pair.build();
    final systemVerilog = pair.dumpSystemVerilog();
    for (final definition in ['ReadyValidWriteBackCache_', 'WriteBackCache_']) {
      expect(
          RegExp('^module $definition', multiLine: true)
              .allMatches(systemVerilog),
          hasLength(1),
          reason: definition);
    }
    expect(systemVerilog, contains('_Model_'));
    expect(systemVerilog, isNot(contains('SetAssociativeCacheSidecars')));
  });

  test('rejects an invalid configuration', () {
    WriteBackCache<Logic, Logic> build(
            {int sets = 4, int ways = 1, int addrWidth = 5, int store = 8}) =>
        WriteBackCache<Logic, Logic>(
            clk: Logic(),
            reset: Logic(),
            requestOffer: Logic(),
            requestPayload: WriteBackCacheRequest(
                addrWidth: addrWidth,
                dataSchema: Logic(width: 8),
                contextSchema: Logic()),
            responseService: Logic(),
            storeRequestService: Logic(),
            storeResponseOffer: Logic(),
            storeResponsePayload: Logic(width: store),
            setCount: sets,
            waysPerSet: ways);
    expect(build, returnsNormally);
    expect(() => build(sets: 3), throwsArgumentError);
    expect(() => build(ways: 0), throwsArgumentError);
    // The whole address would be consumed by the set index.
    expect(() => build(sets: 32), throwsArgumentError);
    expect(() => build(store: 9), throwsArgumentError);
  });
}
