// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_model_miter_test.dart
// Transaction-level comparison of the behavioral and serialized RTL caches.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../backend_miter_utils.dart';

const _addressWidth = 8;
const _dataWidth = 8;
const _maskWidth = 2;
const _metadataWidth = 2;
const _contextWidth = 4;
const _tokenWidth = 2;
const _setCount = 4;
const _ways = 2;
const _ports = 2;

typedef _Port = CacheTransactionPort<Logic, Logic, Logic, Logic>;

_Port _port() => CacheTransactionPort(
      addrWidth: _addressWidth,
      tokenWidth: _tokenWidth,
      operationWidth: 3,
      dataSchema: Logic(width: _dataWidth),
      writeMaskWidth: _maskWidth,
      lineMetadataSchema: Logic(width: _metadataWidth),
      contextSchema: Logic(width: _contextWidth),
      resultSchema: Logic(width: 2),
    );

typedef _Request = ({
  int operation,
  int address,
  int data,
  int mask,
  int metadata,
  int context,
});

/// Per-port random workload. Port `p` owns sets `2p` and `2p + 1`, so each
/// set sees one ordered request stream regardless of how many requests an
/// implementation accepts concurrently. A final invalidation of every touched
/// address exposes resident contents through the eviction stream. With a
/// [backing] store, the workload also reads every touched address through
/// afterwards, exposing the final backing contents in the response stream.
List<List<_Request>> _workload(int seed, int length, {required bool backing}) {
  final operations = [
    for (final op in CacheTransactionOperation.values) op.code,
    if (backing)
      for (final op in CacheBackingOperation.values) op.code,
  ];
  final random = Random(seed);
  return [
    for (var port = 0; port < _ports; port++)
      () {
        final addresses = <int>{};
        final requests = <_Request>[];
        for (var i = 0; i < length; i++) {
          final set = 2 * port + random.nextInt(2);
          final address = (random.nextInt(4) << 2) | set;
          addresses.add(address);
          requests.add((
            operation: operations[random.nextInt(operations.length)],
            address: address,
            data: random.nextInt(1 << _dataWidth),
            mask: random.nextInt(1 << _maskWidth),
            metadata: random.nextInt(1 << _metadataWidth),
            context: random.nextInt(1 << _contextWidth),
          ));
        }
        for (final address in addresses) {
          requests.add((
            operation: CacheTransactionOperation.invalidate.code,
            address: address,
            data: 0,
            mask: 0,
            metadata: 0,
            context: 0,
          ));
        }
        if (backing) {
          for (final address in addresses) {
            requests.add((
              operation: CacheBackingOperation.readThrough.code,
              address: address,
              data: 0,
              mask: 0,
              metadata: 0,
              context: 0,
            ));
          }
        }
        return requests;
      }()
  ];
}

String _value(Logic signal) {
  final value = signal.previousValue ?? signal.value;
  return value.isValid ? value.toInt().toString() : value.toString();
}

/// Drives [requests] into [ports] with seeded random backpressure and records
/// each port's accepted responses and evictions in order.
class _Driver {
  final List<_Port> ports;
  final List<List<_Request>> requests;
  final Random random;
  final List<int> _next = List.filled(_ports, 0);
  final List<int> _tokens = List.filled(_ports, 0);
  final responses = [for (var i = 0; i < _ports; i++) <String>[]];
  final evictions = [for (var i = 0; i < _ports; i++) <String>[]];

  _Driver(this.ports, this.requests, int seed) : random = Random(seed);

  int get expectedResponses =>
      requests.fold(0, (total, port) => total + port.length);

  bool get done =>
      responses.fold(0, (total, port) => total + port.length) ==
      expectedResponses;

  void _present(int port) {
    final channel = ports[port].requests;
    if (_next[port] >= requests[port].length) {
      channel.valid.put(0);
      return;
    }
    final request = requests[port][_next[port]];
    channel.valid.put(1);
    channel.data.operation.put(request.operation);
    channel.data.address.put(request.address);
    channel.data.token.put(_tokens[port]);
    channel.data.data.put(request.data);
    channel.data.writeMask.put(request.mask);
    channel.data.lineMetadata.put(request.metadata);
    channel.data.context.put(request.context);
  }

  void start(Logic clk) {
    for (var port = 0; port < _ports; port++) {
      _present(port);
      ports[port].responses.ready.put(1);
      ports[port].evictions.ready.put(1);
    }
    clk.posedge.listen((_) {
      for (final (index, port) in ports.indexed) {
        bool fired(Logic valid, Logic ready) =>
            (valid.previousValue ?? valid.value) == LogicValue.one &&
            (ready.previousValue ?? ready.value) == LogicValue.one;
        if (fired(port.requests.valid, port.requests.ready)) {
          _next[index]++;
          _tokens[index] = (_tokens[index] + 1) % (1 << _tokenWidth);
        }
        final response = port.responses.data;
        if (fired(port.responses.valid, port.responses.ready)) {
          final operation = requests[index][responses[index].length].operation;
          responses[index].add('op=$operation '
              'token=${_value(response.token)} '
              'status=${_value(response.status)} '
              'data=${_value(response.data)} '
              'metadata=${_value(response.lineMetadata)} '
              'context=${_value(response.context)}');
        }
        final eviction = port.evictions.data;
        if (fired(port.evictions.valid, port.evictions.ready)) {
          evictions[index].add('token=${_value(eviction.token)} '
              'cause=${_value(eviction.cause)} '
              'address=${_value(eviction.address)} '
              'data=${_value(eviction.data)} '
              'metadata=${_value(eviction.lineMetadata)} '
              'context=${_value(eviction.context)}');
        }
      }
    });
    clk.negedge.listen((_) {
      for (var port = 0; port < _ports; port++) {
        _present(port);
        ports[port].responses.ready.put(random.nextInt(4) != 0 ? 1 : 0);
        ports[port].evictions.ready.put(random.nextInt(4) != 0 ? 1 : 0);
      }
    });
  }
}

typedef _Line = CacheBackingLine<Logic, Logic>;

/// Backing storage for [ports]: a register file preloaded with [contents]
/// whose reads are delayed by the ports' read latency.
void _backingStore(Logic clk, Logic reset,
    CacheBackingPorts<Logic, Logic> ports, List<int> contents) {
  _Line line() => _Line(
      dataSchema: Logic(width: _dataWidth),
      lineMetadataSchema: Logic(width: _metadataWidth));
  final read = DataPortInterface<_Line>.typed(line(), _addressWidth);
  read.en <= ports.read.en;
  read.addr <= ports.read.addr;
  RegisterFile<_Line>(clk, reset, [ports.write], [read],
      entryCount: contents.length, resetValue: contents);
  Logic data = read.data;
  for (var stage = 0; stage < ports.readLatency; stage++) {
    data = flop(clk, data);
  }
  ports.read.data <= data;
}

/// A one-port serialized cache over a preloaded backing store, with random
/// stimulus, for checking generated SystemVerilog.
class _BackedCache extends MiterDevice {
  _BackedCache(int backingLatency) : super('BackedSerializedCache') {
    final port = _port();
    port.requests.valid <= stimulate('iv', 1);
    port.requests.data.operation <= stimulate('op', 3);
    port.requests.data.address <= stimulate('addr', 4).zeroExtend(8);
    port.requests.data.token <= stimulate('token', _tokenWidth);
    port.requests.data.data <= stimulate('data', _dataWidth);
    port.requests.data.writeMask <= stimulate('mask', _maskWidth);
    port.requests.data.lineMetadata <= stimulate('meta', _metadataWidth);
    port.requests.data.context <= stimulate('ctx', _contextWidth);
    port.responses.ready <= stimulate('rr', 1);
    port.evictions.ready <= stimulate('er', 1);
    final backing = CacheBackingPorts<Logic, Logic>(
        addrWidth: _addressWidth,
        dataSchema: Logic(width: _dataWidth),
        lineMetadataSchema: Logic(width: _metadataWidth),
        readLatency: backingLatency);
    _backingStore(clk, reset, backing,
        [for (var address = 0; address < 16; address++) address * 37 % 1024]);
    SerializedCache<Logic, Logic, Logic, Logic>(
      clk: clk,
      reset: reset,
      ports: [port],
      setCount: _setCount,
      waysPerSet: _ways,
      dataMemory: inferredSramArray<Logic>(),
      backing: backing,
    );
    observe('ir', port.requests.ready);
    observe('rv', port.responses.valid);
    observe('rt', port.responses.data.token);
    observe('rs', port.responses.data.status);
    observe('rd', port.responses.data.data);
    observe('rm', port.responses.data.lineMetadata);
    observe('ev', port.evictions.valid);
    observe('ec', port.evictions.data.cause);
    observe('ea', port.evictions.data.address);
    observe('ed', port.evictions.data.data);
  }
}

/// A backing store holding a known block at every address the stimulus uses,
/// which the generated models start with too.
CacheModelBackingStore _preloadedBackingStore() {
  final store = CacheModelBackingStore(
      addrWidth: _addressWidth,
      dataWidth: _dataWidth,
      metadataWidth: _metadataWidth);
  for (var address = 0; address < 16; address++) {
    store.write(BigInt.from(address),
        data: LogicValue.ofInt(address * 29 % 256, _dataWidth),
        metadata: LogicValue.ofInt(address % 4, _metadataWidth));
  }
  return store;
}

/// A two-port behavioral cache with random stimulus, for comparing Dart
/// simulation with a generated two-state SystemC hierarchy.
class _BehavioralCacheDevice extends MiterDevice {
  _BehavioralCacheDevice() : super('BehavioralCacheHierarchy') {
    final ports = [for (var i = 0; i < _ports; i++) _port()];
    for (final (i, port) in ports.indexed) {
      port.requests.valid <= stimulate('iv$i', 1);
      port.requests.data.operation <= stimulate('op$i', 3);
      port.requests.data.address <= stimulate('addr$i', 4).zeroExtend(8);
      port.requests.data.token <= stimulate('token$i', _tokenWidth);
      port.requests.data.data <= stimulate('data$i', _dataWidth);
      port.requests.data.writeMask <= stimulate('mask$i', _maskWidth);
      port.requests.data.lineMetadata <= stimulate('meta$i', _metadataWidth);
      port.requests.data.context <= stimulate('ctx$i', _contextWidth);
      port.responses.ready <= stimulate('rr$i', 1);
      port.evictions.ready <= stimulate('er$i', 1);
    }
    CacheModel<Logic, Logic, Logic, Logic>(
      clk: clk,
      reset: reset,
      ports: ports,
      setCount: _setCount,
      waysPerSet: _ways,
      maxOutstanding: 3,
      operationLatency: 2,
      backingStore: _preloadedBackingStore(),
    );
    for (final (i, port) in ports.indexed) {
      observe('ir$i', port.requests.ready);
      observe('rv$i', port.responses.valid);
      observe('rt$i', port.responses.data.token);
      observe('rs$i', port.responses.data.status);
      observe('rd$i', port.responses.data.data);
      observe('rm$i', port.responses.data.lineMetadata);
      observe('ev$i', port.evictions.valid);
      observe('ea$i', port.evictions.data.address);
      observe('ed$i', port.evictions.data.data);
      observe('tc$i', port.tokenConflict);
    }
  }
}

/// One serialized cache over a preloaded backing store, as RTL or as the
/// serialized behavioral model, with random two-port stimulus.
class _SerializedDevice extends MiterDevice {
  _SerializedDevice(
      {required bool model,
      required int dataLatency,
      required int backingLatency})
      : super('SerializedCacheMiter') {
    final ports = [for (var i = 0; i < _ports; i++) _port()];
    for (final (i, port) in ports.indexed) {
      port.requests.valid <= stimulate('iv$i', 1);
      port.requests.data.operation <= stimulate('op$i', 3);
      port.requests.data.address <= stimulate('addr$i', 4).zeroExtend(8);
      port.requests.data.token <= stimulate('token$i', _tokenWidth);
      port.requests.data.data <= stimulate('data$i', _dataWidth);
      port.requests.data.writeMask <= stimulate('mask$i', _maskWidth);
      port.requests.data.lineMetadata <= stimulate('meta$i', _metadataWidth);
      port.requests.data.context <= stimulate('ctx$i', _contextWidth);
      port.responses.ready <= stimulate('rr$i', 1);
      port.evictions.ready <= stimulate('er$i', 1);
    }
    if (model) {
      CacheModel<Logic, Logic, Logic, Logic>.serialized(
        clk: clk,
        reset: reset,
        ports: ports,
        setCount: _setCount,
        waysPerSet: _ways,
        backingStore: _preloadedBackingStore(),
        dataReadLatency: dataLatency,
        backingReadLatency: backingLatency,
      );
    } else {
      final backing = CacheBackingPorts<Logic, Logic>(
          addrWidth: _addressWidth,
          dataSchema: Logic(width: _dataWidth),
          lineMetadataSchema: Logic(width: _metadataWidth),
          readLatency: backingLatency);
      final store = _preloadedBackingStore();
      _backingStore(clk, reset, backing, [
        for (var address = 0; address < 16; address++)
          () {
            final block = store.read(BigInt.from(address));
            return block.data.toInt() | (block.metadata.toInt() << _dataWidth);
          }()
      ]);
      SerializedCache<Logic, Logic, Logic, Logic>(
        clk: clk,
        reset: reset,
        ports: ports,
        setCount: _setCount,
        waysPerSet: _ways,
        dataMemory: dataLatency == 0
            ? registerFileArray<Logic>()
            : _latencyArray(dataLatency),
        backing: backing,
      );
    }
    for (final (i, port) in ports.indexed) {
      observe('ir$i', port.requests.ready);
      observe('tc$i', port.tokenConflict);
      observe('rv$i', port.responses.valid);
      observe('rt$i', port.responses.data.token);
      observe('rs$i', port.responses.data.status);
      observe('rd$i', port.responses.data.data);
      observe('rm$i', port.responses.data.lineMetadata);
      observe('rc$i', port.responses.data.context);
      observe('ev$i', port.evictions.valid);
      observe('et$i', port.evictions.data.token);
      observe('ec$i', port.evictions.data.cause);
      observe('ea$i', port.evictions.data.address);
      observe('ed$i', port.evictions.data.data);
      observe('em$i', port.evictions.data.lineMetadata);
    }
  }
}

/// A flop-backed data array with a fixed synchronous read latency.
class _SynchronousArray extends Memory<Logic> {
  @override
  final int readLatency;

  _SynchronousArray(super.clk, super.reset, super.writePorts, super.readPorts,
      {required int entryCount, required this.readLatency, required super.name})
      : super(
            definitionName: 'MiterSynchronousArray_E${entryCount}_'
                'L${readLatency}_D${writePorts.first.dataWidth}') {
    final read = DataPortInterface(dataWidth, addrWidth);
    read.en <= rdPorts.single.en;
    read.addr <= rdPorts.single.addr;
    RegisterFile(clk, reset, wrPorts, [read], entryCount: entryCount);
    var result = read.data;
    for (var stage = 0; stage < readLatency; stage++) {
      result = flop(clk, result);
    }
    rdPorts.single.data <= result;
  }
}

MemoryArrayFunctor<Logic> _latencyArray(int latency) => MemoryArrayFunctor(
      identity: 'flopL$latency',
      capabilities: MemoryArrayCapabilities(
        readLatency: latency,
        readCollision: MemoryArrayReadCollision.oldData,
        writeCollision: MemoryArrayWriteCollision.disallow,
        supportsMaskedWrites: false,
        implementation: MemoryArrayImplementation.synthesizable,
        maxReadPorts: 1,
        maxWritePorts: 1,
        maxConcurrentAccesses: 1,
      ),
      build: ({
        required clk,
        required reset,
        required writePorts,
        required readPorts,
        required entryCount,
        required name,
      }) =>
          _SynchronousArray(clk, reset, writePorts, readPorts,
              entryCount: entryCount, readLatency: latency, name: name),
    );

/// Compares control every cycle after reset and payloads while valid.
Map<String, Object> _serializedExpectations(
    int step, Map<String, LogicValue> outputs) {
  if (step < 4) {
    return const {};
  }
  final expected = <String, Object>{};
  for (var i = 0; i < _ports; i++) {
    for (final name in ['ir$i', 'tc$i', 'rv$i', 'ev$i']) {
      expected[name] = outputs[name]!.toInt();
    }
    for (final (valid, payload) in [
      ('rv$i', ['rt$i', 'rs$i', 'rd$i', 'rm$i', 'rc$i']),
      ('ev$i', ['et$i', 'ec$i', 'ea$i', 'ed$i', 'em$i']),
    ]) {
      if (outputs[valid] == LogicValue.one) {
        for (final name in payload) {
          expected[name] = outputs[name]!.toInt();
        }
      }
    }
  }
  return expected;
}

Future<void> _compare(
    {required int seed,
    required int maxOutstanding,
    required int operationLatency,
    required MemoryArrayFunctor<Logic> dataMemory,
    int? backingLatency}) async {
  final backing = backingLatency != null;
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic(name: 'reset');
  final behavioralPorts = [for (var i = 0; i < _ports; i++) _port()];
  final rtlPorts = [for (var i = 0; i < _ports; i++) _port()];
  final random = Random(seed);
  final contents = [
    // The workload touches only the first 16 block addresses.
    for (var address = 0; address < 16; address++)
      random.nextInt(1 << (_dataWidth + _metadataWidth))
  ];
  final backingStore = CacheModelBackingStore(
      addrWidth: _addressWidth,
      dataWidth: _dataWidth,
      metadataWidth: _metadataWidth);
  for (final (address, line) in contents.indexed) {
    backingStore.write(BigInt.from(address),
        data: LogicValue.ofInt(line, _dataWidth),
        metadata: LogicValue.ofInt(line >> _dataWidth, _metadataWidth));
  }
  final backingPorts = backing
      ? CacheBackingPorts<Logic, Logic>(
          addrWidth: _addressWidth,
          dataSchema: Logic(width: _dataWidth),
          lineMetadataSchema: Logic(width: _metadataWidth),
          readLatency: backingLatency)
      : null;
  if (backingPorts != null) {
    _backingStore(clk, reset, backingPorts, contents);
  }
  final behavioral = CacheModel<Logic, Logic, Logic, Logic>(
    clk: clk,
    reset: reset,
    ports: behavioralPorts,
    setCount: _setCount,
    waysPerSet: _ways,
    maxOutstanding: maxOutstanding,
    operationLatency: operationLatency,
    backingStore: backingStore,
  );
  final rtl = SerializedCache<Logic, Logic, Logic, Logic>(
    clk: clk,
    reset: reset,
    ports: rtlPorts,
    setCount: _setCount,
    waysPerSet: _ways,
    dataMemory: dataMemory,
    backing: backingPorts,
  );
  await behavioral.build();
  await rtl.build();

  final workload = _workload(seed, 40, backing: backing);
  final behavioralDriver = _Driver(behavioralPorts, workload, seed + 1);
  final rtlDriver = _Driver(rtlPorts, workload, seed + 2);
  reset.inject(1);
  Simulator.setMaxSimTime(200000);
  unawaited(Simulator.run());
  await clk.nextNegedge;
  await clk.nextNegedge;
  reset.inject(0);
  behavioralDriver.start(clk);
  rtlDriver.start(clk);
  while (!behavioralDriver.done || !rtlDriver.done) {
    await clk.nextNegedge;
    if (Simulator.time >= 190000) {
      break;
    }
  }
  await Simulator.endSimulation();
  await Simulator.simulationEnded;

  for (var port = 0; port < _ports; port++) {
    expect(behavioralDriver.responses[port],
        hasLength(behavioralDriver.requests[port].length),
        reason: 'behavioral port $port did not complete');
    expect(rtlDriver.responses[port], behavioralDriver.responses[port],
        reason: 'port $port responses');
    expect(rtlDriver.evictions[port], behavioralDriver.evictions[port],
        reason: 'port $port evictions');
  }
  final responses = behavioralDriver.responses.expand((port) => port).toList();
  if (backing) {
    for (final op in CacheBackingOperation.values) {
      for (final status in [
        CacheTransactionStatus.hit,
        CacheTransactionStatus.miss
      ]) {
        expect(
            responses.where((r) =>
                r.startsWith('op=${op.code} ') &&
                r.contains('status=${status.code} ')),
            isNotEmpty,
            reason: 'workload must produce ${op.name} ${status.name}es');
      }
    }
  }
  final evictions = behavioralDriver.evictions.expand((port) => port);
  for (final status in [
    CacheTransactionStatus.hit,
    CacheTransactionStatus.miss,
    CacheTransactionStatus.completed
  ]) {
    expect(responses.where((r) => r.contains('status=${status.code} ')),
        isNotEmpty,
        reason: 'workload must produce ${status.name} responses');
  }
  for (final cause in CacheTransactionEvictionCause.values) {
    expect(
        evictions.where((e) => e.contains('cause=${cause.code} ')), isNotEmpty,
        reason: 'workload must produce ${cause.name} evictions');
  }
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  for (final (seed, maxOutstanding, operationLatency) in [
    (1, 1, 1),
    (2, 2, 1),
    (3, 2, 3),
    (4, 3, 2),
  ]) {
    test(
        'behavioral cache matches the serialized RTL cache, seed $seed, '
        '$maxOutstanding outstanding, latency $operationLatency', () async {
      await _compare(
          seed: seed,
          maxOutstanding: maxOutstanding,
          operationLatency: operationLatency,
          dataMemory: inferredSramArray<Logic>());
    });
  }

  for (final (seed, maxOutstanding, operationLatency, backingLatency) in [
    (5, 1, 1, 0),
    (6, 2, 1, 1),
    (7, 3, 2, 2),
  ]) {
    test(
        'behavioral cache matches the serialized RTL cache with a backing '
        'store, seed $seed, $maxOutstanding outstanding, latency '
        '$operationLatency, backing latency $backingLatency', () async {
      await _compare(
          seed: seed,
          maxOutstanding: maxOutstanding,
          operationLatency: operationLatency,
          dataMemory: inferredSramArray<Logic>(),
          backingLatency: backingLatency);
    });
  }

  for (final backingLatency in [0, 2]) {
    test(
        'backed serialized cache Verilog matches ROHD simulation, backing '
        'latency $backingLatency', () async {
      final device = _BackedCache(backingLatency);
      await device.build();
      final vectors = await goldenMiterVectors(
          device, randomMiterSteps(device, cycles: 300, seed: backingLatency));
      SimCompare.checkIverilogVector(device, vectors);
    });
  }

  test('behavioral cache is a two-state SystemC hierarchy leaf matching Dart',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final device = _BehavioralCacheDevice();
    await device.build();
    final vectors = await goldenMiterVectors(
        device, randomMiterSteps(device, cycles: 200, seed: 11),
        select: (step, outputs) => step < 4
            ? const {}
            : {
                for (final output in outputs.entries)
                  // An idle payload is unknown in Dart and zero in SystemC.
                  output.key: output.value.isValid
                      ? output.value.toInt()
                      : output.value,
              });
    expect(vectors.any((vector) => vector.expectedOutputValues['rv0'] == 1),
        isTrue);
    await checkMiterSystemC(device, vectors,
        select: (module) => module is CacheModel);
  });

  for (final (dataLatency, backingLatency) in [
    (0, 1),
    (1, 0),
    (1, 1),
    (2, 2),
    (3, 1)
  ]) {
    test(
        'serialized behavioral cache matches SerializedCache cycle for cycle '
        'in Dart, Icarus and SystemC, data latency $dataLatency, backing '
        'latency $backingLatency',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      await checkBackendMiter(
        rtl: _SerializedDevice(
            model: false,
            dataLatency: dataLatency,
            backingLatency: backingLatency),
        model: () => _SerializedDevice(
            model: true,
            dataLatency: dataLatency,
            backingLatency: backingLatency),
        select: (module) => module is CacheModel,
        expectations: _serializedExpectations,
        verify: (device) => expect(
            device.subModules.whereType<CacheModel>().single.timing,
            CacheModelTiming.serialized),
        cycles: 400,
      );
    });
  }
}
