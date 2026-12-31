// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// write_back_cache_model_miter_test.dart
// Cross-validates the WriteBackCache model backends against its RTL.
//
// 2026 December 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

import '../associative/associative_model_miter_utils.dart';
import '../backend_miter_utils.dart';

const _addrWidth = 4;
const _dataWidth = 8;
const _contextWidth = 3;
const _model = MemoryConfiguration(backing: MemoryBacking.model);

class _Word extends LogicStructure {
  _Word({String name = 'word'})
      : super([Logic(name: 'low', width: 3), Logic(name: 'high', width: 5)],
            name: name);

  @override
  _Word clone({String? name}) => _Word(name: name ?? this.name);
}

typedef _Config = ({
  int sets,
  int ways,
  bool hitUnderMiss,
  CacheWriteBackSchedule writeBack,
  bool structured,
  bool shell,
});

String _label(_Config config) => '${config.sets} sets of ${config.ways}, '
    '${config.hitUnderMiss ? 'hits under misses' : 'blocking'}, '
    '${config.writeBack.name}'
    '${config.structured ? ', structured word' : ''}'
    '${config.shell ? ', ready/valid shell' : ''}';

const _configs = <_Config>[
  (
    sets: 4,
    ways: 1,
    hitUnderMiss: true,
    writeBack: CacheWriteBackSchedule.whenStoreFree,
    structured: false,
    shell: false,
  ),
  (
    sets: 2,
    ways: 2,
    hitUnderMiss: false,
    writeBack: CacheWriteBackSchedule.whenQuiet,
    structured: false,
    shell: false,
  ),
  (
    sets: 1,
    ways: 3,
    hitUnderMiss: true,
    writeBack: CacheWriteBackSchedule.whenQuiet,
    structured: true,
    shell: false,
  ),
  (
    sets: 1,
    ways: 1,
    hitUnderMiss: false,
    writeBack: CacheWriteBackSchedule.whenStoreFree,
    structured: false,
    shell: false,
  ),
  (
    sets: 4,
    ways: 2,
    hitUnderMiss: true,
    writeBack: CacheWriteBackSchedule.whenStoreFree,
    structured: false,
    shell: true,
  ),
];

/// A cache in front of a store of sixteen words. The store takes one
/// operation at a time when the stimulus lets it, and answers when the
/// stimulus lets it, so requests, responses, and the store all stall.
class _CacheDevice extends MiterDevice {
  /// The cache core under comparison.
  late final WriteBackCache<Logic, Logic> core;

  _CacheDevice(_Config config, {required bool model})
      : super('write_back_cache_miter') {
    Logic word(String name) =>
        config.structured ? _Word(name: name) : Logic(name: name, width: 8);
    final request = WriteBackCacheRequest<Logic, Logic>(
        addrWidth: _addrWidth,
        dataSchema: word('word'),
        contextSchema: Logic(width: _contextWidth));
    request.write <= stimulate('write', 1);
    request.address <= stimulate('address', _addrWidth);
    request.data <= stimulate('data', _dataWidth);
    request.context <= stimulate('requestContext', _contextWidth);
    final offer = stimulate('offer', 1);
    final responseTaken = stimulate('responseTaken', 1);
    final storeBusy = Logic(name: 'store_busy');
    final storeReady = stimulate('storeReady', 1) & ~storeBusy;
    final storeOffer = stimulate('storeRespond', 1) & storeBusy;
    final storeWord = word('store_word');
    final memoryConfiguration = model ? _model : null;

    final Logic storeValid;
    final WriteBackCacheStoreRequest<Logic> storeRequest;
    final Logic storeAccepts;
    if (config.shell) {
      final requests = ValidThenReadyInterface(request.clone());
      final responses = IrrevocableReadyValidInterface(
          WriteBackCacheResponse<Logic, Logic>(
              dataSchema: request.data, contextSchema: request.context));
      final storeRequests = IrrevocableReadyValidInterface(
          WriteBackCacheStoreRequest<Logic>(
              addrWidth: _addrWidth, dataSchema: request.data));
      final storeResponses = ReadyAndValidInterface(word('store_response'));
      requests.valid <= offer;
      requests.data <= request;
      responses.ready <= responseTaken;
      storeRequests.ready <= storeReady;
      storeResponses.valid <= storeOffer;
      storeResponses.data <= storeWord;
      final cache = ReadyValidWriteBackCache<Logic, Logic>(
        clk: clk,
        reset: reset,
        requests: requests,
        responses: responses,
        storeRequests: storeRequests,
        storeResponses: storeResponses,
        setCount: config.sets,
        waysPerSet: config.ways,
        hitUnderMiss: config.hitUnderMiss,
        writeBack: config.writeBack,
        memoryConfiguration: memoryConfiguration,
      );
      core = cache.core;
      storeValid = storeRequests.valid;
      storeRequest = storeRequests.data;
      storeAccepts = storeResponses.ready;
      observe('requestAccepted', requests.ready);
      observe('responseAvailable', responses.valid);
      observe('responseData', responses.data.packed);
      observe('idle', cache.idle);
      observe('unexpectedStoreResponse', cache.unexpectedStoreResponse);
    } else {
      core = WriteBackCache<Logic, Logic>(
        clk: clk,
        reset: reset,
        requestOffer: offer,
        requestPayload: request,
        responseService: responseTaken,
        storeRequestService: storeReady,
        storeResponseOffer: storeOffer,
        storeResponsePayload: storeWord,
        setCount: config.sets,
        waysPerSet: config.ways,
        hitUnderMiss: config.hitUnderMiss,
        writeBack: config.writeBack,
        memoryConfiguration: memoryConfiguration,
      );
      storeValid = core.storeRequestAvailable;
      storeRequest = core.storeRequestData;
      storeAccepts = core.storeResponseCanAccept;
      for (final name in [
        'requestAccepted',
        'responseAvailable',
        'responseData',
        'idle',
        'unexpectedStoreResponse',
      ]) {
        observe(name, core.output(name));
      }
    }
    observe('storeRequestAvailable', storeValid);
    observe('storeRequestData', storeRequest.packed);
    observe('storeResponseCanAccept', storeAccepts);

    final take = (storeValid & storeReady).named('store_take');
    storeBusy <=
        flop(clk, take | (storeBusy & ~(storeOffer & storeAccepts)),
            reset: reset);
    final words = [
      for (var index = 0; index < 1 << _addrWidth; index++)
        flop(clk, storeRequest.data.packed,
            en: take & storeRequest.write & storeRequest.address.eq(index),
            reset: reset)
    ];
    var read = words.last;
    for (var index = words.length - 2; index >= 0; index--) {
      read = mux(storeRequest.address.eq(index), words[index], read);
    }
    storeWord <= flop(clk, read, en: take, reset: reset);
  }
}

/// Drives every port of a model cache directly, so unknown values and
/// store responses that no operation asked for reach it.
class _DirectDevice extends MiterDevice {
  /// The model cache.
  late final WriteBackCache<Logic, Logic> cache;

  _DirectDevice(
      {required int sets,
      required int ways,
      required bool hitUnderMiss,
      required CacheWriteBackSchedule writeBack})
      : super('write_back_cache_direct') {
    final request = WriteBackCacheRequest<Logic, Logic>(
        addrWidth: _addrWidth,
        dataSchema: Logic(width: _dataWidth),
        contextSchema: Logic(width: _contextWidth));
    request <= stimulate('requestPayload', request.width);
    cache = WriteBackCache<Logic, Logic>(
      clk: clk,
      reset: reset,
      requestOffer: stimulate('requestOffer', 1),
      requestPayload: request,
      responseService: stimulate('responseService', 1),
      storeRequestService: stimulate('storeRequestService', 1),
      storeResponseOffer: stimulate('storeResponseOffer', 1),
      storeResponsePayload: stimulate('storeResponsePayload', _dataWidth),
      setCount: sets,
      waysPerSet: ways,
      hitUnderMiss: hitUnderMiss,
      writeBack: writeBack,
      memoryConfiguration: _model,
    );
    for (final output in cache.outputs.entries) {
      observe(output.key, output.value);
    }
  }
}

/// Compares every output once reset has been sampled.
Map<String, Object> _afterReset(int step, Map<String, LogicValue> outputs) =>
    step < 4
        ? const {}
        : {
            for (final output in outputs.entries)
              output.key:
                  output.value.isValid ? output.value.toInt() : output.value,
          };

void main() {
  tearDown(Simulator.reset);

  for (final config in _configs) {
    test('${_label(config)} matches RTL in Dart, Icarus, and SystemC',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final rtl = _CacheDevice(config, model: false);
      await checkBackendMiter(
        rtl: rtl,
        model: () => _CacheDevice(config, model: true),
        select: (module) => module is WriteBackCache,
        verify: (device) {
          final core = (device as _CacheDevice).core;
          expect(core.isModel, isTrue);
          expect(core.model, isNotNull);
          expect(core.subModules, isEmpty);
          expectModelPortsMatch(core.componentModel!.description, core);
        },
        cycles: 400,
        expectations: _afterReset,
      );
      expect(rtl.core.isModel, isFalse);
      expect(rtl.core.model, isNull);
      expect(rtl.core.componentModel, isNull);
      expect(rtl.core.componentModelVerilog, isNull);
      expect(rtl.core.definitionVerilog('Rtl'), isNull);
    });
  }

  for (final (sets, ways, hitUnderMiss, writeBack) in [
    (4, 1, true, CacheWriteBackSchedule.whenStoreFree),
    (2, 2, false, CacheWriteBackSchedule.whenQuiet),
  ]) {
    test(
        'unknown values are handled alike in Dart, Icarus, and SystemC: '
        '$sets sets of $ways',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final device = _DirectDevice(
          sets: sets,
          ways: ways,
          hitUnderMiss: hitUnderMiss,
          writeBack: writeBack);
      await device.build();
      final vectors = await recordMiterVectors(
          device, fourStateMiterSteps(device, cycles: 600, unknownPercent: 3));
      bool any(bool Function(Map<String, dynamic> outputs) test) =>
          vectors.any((vector) => test(vector.expectedOutputValues));
      expect(any((outputs) => outputs['responseAvailable'] == LogicValue.one),
          isTrue);
      expect(
          any((outputs) => outputs['storeRequestAvailable'] == LogicValue.one),
          isTrue);
      expect(any((outputs) => outputs['idle'] == LogicValue.x), isTrue,
          reason: 'An unknown control makes the state unknown.');
      expect(
          any((outputs) =>
              outputs['idle'] != LogicValue.x &&
              outputs['requestAccepted'] == LogicValue.x),
          isTrue,
          reason: 'An unknown control makes only the outputs that depend on '
              'it unknown until the edge.');
      SimCompare.checkIverilogVector(device, vectors);
      final model = device.cache.componentModel!;
      await checkFourStateModelSystemC(
          model.description, model.generateSystemC(className: 'Dut'), vectors);
    });
  }

  test('payloads are ignored while nothing is offered', () async {
    final device = _DirectDevice(
        sets: 2,
        ways: 1,
        hitUnderMiss: true,
        writeBack: CacheWriteBackSchedule.whenStoreFree);
    await device.build();
    final unknownRequest = LogicValue.filled(
        1 + _addrWidth + _dataWidth + _contextWidth, LogicValue.x);
    final quiet = <String, Object>{
      'reset': 0,
      'requestOffer': 0,
      'requestPayload': unknownRequest,
      'responseService': LogicValue.x,
      'storeRequestService': LogicValue.x,
      'storeResponseOffer': 0,
      'storeResponsePayload': LogicValue.filled(_dataWidth, LogicValue.x),
    };
    final vectors = await recordMiterVectors(device, [
      for (final inputs in [
        {...quiet, 'reset': 1},
        quiet,
        quiet,
      ]) ...[
        {'clk': 0, ...inputs},
        {'clk': 1},
      ],
    ]);
    expect(vectors.last.expectedOutputValues['idle'], LogicValue.one);
    expect(
        vectors.last.expectedOutputValues['requestAccepted'], LogicValue.zero);
    SimCompare.checkIverilogVector(device, vectors);
  });

  test('a model scope selects the model unless control is kept structural', () {
    WriteBackCache<Logic, Logic> build(
            {bool? behavioralControl, int addrWidth = _addrWidth}) =>
        WriteBackCache<Logic, Logic>(
          clk: Logic(),
          reset: Logic(),
          requestOffer: Logic(),
          requestPayload: WriteBackCacheRequest<Logic, Logic>(
              addrWidth: addrWidth,
              dataSchema: Logic(width: _dataWidth),
              contextSchema: Logic(width: _contextWidth)),
          responseService: Logic(),
          storeRequestService: Logic(),
          storeResponseOffer: Logic(),
          storeResponsePayload: Logic(width: _dataWidth),
          setCount: 4,
          behavioralControl: behavioralControl,
        );
    final hardware = build();
    final modeled = MemoryConfigurationScope.run(_model, build);
    final structural = MemoryConfigurationScope.run(
        _model, () => build(behavioralControl: false));
    expect(hardware.isModel, isFalse);
    expect(modeled.isModel, isTrue);
    expect(modeled.definitionName, contains('_Model_'));
    expect(hardware.definitionName, isNot(contains('Model')));
    expect(structural.isModel, isFalse);
    expect(structural.model, isNull);
    expect(structural.componentModel, isNull);
    expect(build(addrWidth: 65).isModel, isFalse);
    expect(
        () => MemoryConfigurationScope.run(_model, () => build(addrWidth: 65)),
        throwsArgumentError);
  });

  test('the software model runs as a plain object with its sidecar model', () {
    final model = WriteBackCacheModel(
        setCount: 2, addrWidth: _addrWidth, dataWidth: 8, contextWidth: 3);
    final store = <int, int>{5: 0x33};
    var storeBusy = false;
    int? storeRead;
    final responses = <(int, int)>[];

    // One cycle: the request is offered until taken, responses are always
    // taken, and the store answers one cycle after taking an operation.
    bool cycle({bool reset = false, (bool, int, int, int)? request}) {
      model
        ..reset = LogicValue.ofBool(reset)
        ..requestOffer = LogicValue.ofBool(request != null)
        ..responseService = LogicValue.one
        ..storeRequestService = LogicValue.ofBool(!storeBusy)
        ..storeResponseOffer = LogicValue.ofBool(storeBusy)
        ..storeResponseData = LogicValue.ofInt(storeRead ?? 0, 8);
      if (request != null) {
        final (write, address, data, context) = request;
        model
          ..requestWrite = LogicValue.ofBool(write)
          ..requestAddress = LogicValue.ofInt(address, _addrWidth)
          ..requestData = LogicValue.ofInt(data, 8)
          ..requestContext = LogicValue.ofInt(context, 3);
      }
      model.evaluate();
      final accepted = model.requestAccepted ?? false;
      if (model.responseAvailable ?? false) {
        responses
            .add((model.responseContext.toInt(), model.responseData.toInt()));
      }
      final answered = storeBusy && (model.storeResponseCanAccept ?? false);
      if (!storeBusy && (model.storeRequestAvailable ?? false)) {
        final address = model.storeRequestAddress!;
        if (model.storeRequestWrite!) {
          store[address] = model.storeRequestData.toInt();
        } else {
          storeRead = store[address] ?? 0;
        }
        storeBusy = true;
      } else if (answered) {
        storeBusy = false;
      }
      model.clockEdge();
      return accepted;
    }

    void issue((bool, int, int, int) request) {
      var cycles = 0;
      while (!cycle(request: request)) {
        expect(++cycles, lessThan(20));
      }
    }

    expect(model.known, isFalse);
    expect(model.idle, isNull);
    cycle(reset: true);
    expect(model.idle, isTrue);

    issue((false, 5, 0, 1));
    issue((true, 5, 0x44, 2));
    issue((false, 5, 0, 3));
    issue((true, 6, 0x66, 4));
    expect(model.idle, isFalse);
    for (var cycles = 0; !model.idle!; cycles++) {
      expect(cycles, lessThan(40));
      cycle();
    }

    expect(responses, [(1, 0x33), (2, 0), (3, 0x44), (4, 0)]);
    expect(store, {5: 0x44, 6: 0x66});
    final line = model.lines.lookup(set: 1, tag: 5 >> 1);
    expect(line.hit, isTrue);
    expect(line.data, LogicValue.ofInt(0x44, 8));
    expect(model.isDirty(set: 1, way: 0), isFalse);

    model
      ..requestOffer = LogicValue.x
      ..evaluate();
    expect(model.requestAccepted, isNull);
    expect(model.idle, isTrue);
    model.clockEdge();
    expect(model.known, isFalse);
  });
}
