// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_benchmark_extra_cases.dart
// Associative-memory, cache, and CSR benchmark workloads.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

import 'memory_benchmark_case.dart';

/// Constructs an associative, concurrent-cache, or CSR benchmark workload.
MemoryBenchmarkCase makeExtraBenchmarkCase(
    String family,
    int size,
    // Keep the shared runner's positional factory signature.
    // ignore: avoid_positional_boolean_parameters
    bool software) {
  if (size < 1) {
    throw ArgumentError.value(size, 'size', 'Must be positive.');
  }
  return switch (family) {
    'associative' => _AssociativeBenchmarkCase(size, software: software),
    'cache' => _CacheBenchmarkCase(size, software: software),
    'csr' => _CsrBenchmarkCase(size, software: software),
    _ => throw ArgumentError.value(family, 'family', 'Unknown memory family.'),
  };
}

int _addressWidth(int size) => size <= 1 ? 1 : (size - 1).bitLength;

int _data(int index) => (index * 0x1020301 + 0x12345678) & 0xffffffff;

class _AssociativeBenchmarkCase extends MemoryBenchmarkCase {
  _AssociativeBenchmarkCase(int size, {required bool software}) {
    final indexWidth = _addressWidth(size);
    final updates = [
      for (var p = 0; p < 2; p++)
        TypedAssociativeUpdatePortInterface(Logic(width: 32),
            indexWidth: indexWidth),
    ];
    final lookups = [
      for (var p = 0; p < 2; p++)
        TypedAssociativeLookupPortInterface(Logic(width: 32),
            indexWidth: indexWidth, matchEntryCount: size),
    ];
    for (var p = 0; p < 2; p++) {
      updates[p].en <= pin('writeEnable$p');
      updates[p].index <= pin('writeIndex$p', width: indexWidth);
      updates[p].key <= pin('writeKey$p', width: 32);
      updates[p].entryValid <= pin('writeValid$p');
      lookups[p].en <= pin('lookupEnable$p');
      lookups[p].key <= pin('lookupKey$p', width: 32);
    }
    final factory = software
        ? behavioralParallelAssociativeMemoryFunctor
        : parallelAssociativeMemoryFunctor;
    final memory = factory(
      clk: pin('clk'),
      reset: pin('reset'),
      updatePorts: updates,
      lookupPorts: lookups,
      requiresValidityMask: true,
      entryCount: size,
      lookupLatency: 0,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: AssociativeMatchSelection.lowestIndex,
      resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
      name: 'memory',
    ).memory!;
    if (software) {
      modelCandidate = memory;
    }
    for (var p = 0; p < 2; p++) {
      addOutput('hit$p') <= lookups[p].hit;
      addOutput('index$p', width: indexWidth) <= lookups[p].index;
      addOutput('matches$p', width: size) <= lookups[p].matchVector!;
      outputValidity['index$p'] = 'hit$p';
    }
    for (final (native, canonical) in [
      ('valid_count', 'count'),
      ('full', 'full'),
      ('empty', 'empty'),
      ('valid_mask', 'validMask'),
    ]) {
      final signal = memory.output(native);
      addOutput(canonical, width: signal.width) <= signal;
    }
    mapPorts({
      'clk': 'clk',
      'reset': 'reset',
      for (var p = 0; p < 2; p++) ...{
        'update_en_$p': 'writeEnable$p',
        'update_index_$p': 'writeIndex$p',
        'update_key_$p': 'writeKey$p',
        'update_entryValid_$p': 'writeValid$p',
        'lookup_en_$p': 'lookupEnable$p',
        'lookup_key_$p': 'lookupKey$p',
      },
    }, {
      for (var p = 0; p < 2; p++) ...{
        'lookup_hit_$p': 'hit$p',
        'lookup_index_$p': 'index$p',
        'lookup_matchVector_$p': 'matches$p',
      },
      'valid_count': 'count',
      'full': 'full',
      'empty': 'empty',
      'valid_mask': 'validMask',
    });
  }

  @override
  Map<String, int> stimulus(int cycle, int size) {
    final active = cycle >= 2;
    final step = active ? cycle - 2 : 0;
    final filling = step < size;
    return {
      'reset': active ? 0 : 1,
      for (var p = 0; p < 2; p++) ...{
        'writeEnable$p':
            active && (filling ? p == 0 : (step + p) % 4 == 0) ? 1 : 0,
        'writeIndex$p': filling ? step : (step + p * 7) % size,
        'writeKey$p': _data(filling ? step : (step + p * 7) % size),
        'writeValid$p': filling || (step + p) % 11 != 0 ? 1 : 0,
        'lookupEnable$p': active && (step + p) % 7 != 0 ? 1 : 0,
        'lookupKey$p':
            (step + p) % 5 == 0 ? 0xffffffff : _data((step + p * 3) % size),
      },
    };
  }
}

class _CacheBenchmarkCase extends MemoryBenchmarkCase {
  late final CacheTransactionRequest<Logic, Logic, Logic> _request;

  @override
  bool get hasRtl => false;

  _CacheBenchmarkCase(int size, {required bool software}) {
    final addressWidth = _addressWidth(size * 4);
    final ports = [
      for (var p = 0; p < 2; p++)
        CacheTransactionPort<Logic, Logic, Logic, Logic>(
          addressWidth: addressWidth,
          tokenWidth: 4,
          operationWidth: 3,
          dataSchema: Logic(width: 32),
          writeMaskWidth: 4,
          lineMetadataSchema: Logic(width: 2),
          contextSchema: Logic(width: 2),
          resultSchema: Logic(width: 2),
        ),
    ];
    _request = ports.first.requests.data;
    for (var p = 0; p < ports.length; p++) {
      final port = ports[p];
      port.requests.data <= pin('request$p', width: port.requests.data.width);
      port.requests.valid <= pin('requestValid$p');
      port.responses.ready <= pin('responseReady$p');
      port.evictions.ready <= pin('evictionReady$p');
    }
    final cache = BehavioralCache<Logic, Logic, Logic, Logic>(
      clk: pin('clk'),
      reset: pin('reset'),
      ports: ports,
      setCount: 1 << (size - 1).bitLength,
      waysPerSet: 1,
      maxOutstanding: 8,
      operationsPerCycle: 2,
      backingStore: BehavioralCacheBackingStore(
          addressWidth: addressWidth, dataWidth: 32, metadataWidth: 2),
    );
    if (software) {
      modelCandidate = cache;
    }
    final inputNames = <String, String>{'clk': 'clk', 'reset': 'reset'};
    final outputNames = <String, String>{};
    for (var p = 0; p < ports.length; p++) {
      inputNames.addAll({
        'port_${p}_request_cache_request': 'request$p',
        'port_${p}_request_valid': 'requestValid$p',
        'port_${p}_response_ready': 'responseReady$p',
        'port_${p}_eviction_ready': 'evictionReady$p',
      });
      for (final (native, canonical) in [
        ('tokenConflict', 'tokenConflict$p'),
        ('request_ready', 'requestReady$p'),
        ('response_cache_response', 'response$p'),
        ('response_valid', 'responseValid$p'),
        ('eviction_cache_eviction', 'eviction$p'),
        ('eviction_valid', 'evictionValid$p'),
      ]) {
        final nativeName = 'port_${p}_$native';
        final signal = cache.output(nativeName);
        addOutput(canonical, width: signal.width) <= signal;
        outputNames[nativeName] = canonical;
      }
      outputValidity['response$p'] = 'responseValid$p';
      outputValidity['eviction$p'] = 'evictionValid$p';
      requiredReady['requestValid$p'] = 'requestReady$p';
    }
    mapPorts(inputNames, outputNames);
  }

  int _pack(Map<String, int> values) {
    var offset = 0;
    var packed = 0;
    for (final field in _request.elements) {
      packed |= values[field.name]! << offset;
      offset += field.width;
    }
    return packed;
  }

  @override
  Map<String, int> stimulus(int cycle, int size) {
    final active = cycle >= 2;
    final step = active ? cycle - 2 : 0;
    final filling = step < size;
    final mixed = step >= size + 16;
    final mixedStep = mixed ? step - size - 16 : 0;
    final slot = mixedStep ~/ 16;
    final phase = mixedStep % 16;
    final sets = 1 << (size - 1).bitLength;
    // Each slot starts empty, admits at most two operations, then drains.
    // The gap also retires the final initialization fill before the first slot.
    return {
      'reset': active ? 0 : 1,
      for (var p = 0; p < 2; p++) ...{
        'requestValid$p':
            active && (filling ? p == 0 : mixed && phase == 0) ? 1 : 0,
        'responseReady$p': !mixed || phase >= 8 ? 1 : 0,
        'evictionReady$p': !mixed || phase >= 8 ? 1 : 0,
        'request$p': _pack({
          'operation': filling ? 1 : (slot + p) % 4,
          'address': filling ? step : slot % size + (slot % 3 == p ? sets : 0),
          'token': (filling ? step : slot) % 16,
          'data': _data((filling ? step : slot) + p),
          'writeMask': filling || slot.isEven ? 15 : 5,
          'lineMetadata': ((filling ? step : slot) + p) % 4,
          'requestContext': ((filling ? step : slot) + p) % 4,
        }),
      },
    };
  }
}

class _CsrBenchmarkCase extends MemoryBenchmarkCase {
  _CsrBenchmarkCase(int size, {required bool software}) {
    final config = CsrTopConfig(
      name: 'benchmarkCsrs',
      blockSize: 1 << _addressWidth(size + 1),
      blocks: [
        CsrBlockConfig(name: 'registers', baseAddr: 0, registers: [
          for (var index = 0; index < size; index++)
            CsrInstanceConfig(
              arch: CsrConfig(
                name: 'r$index',
                access: CsrAccess.readWrite,
                fields: const [],
                isBackdoorReadable: false,
                isBackdoorWritable: false,
              ),
              addr: index,
              width: 32,
              resetValue: 0,
            ),
        ]),
      ],
    );
    final read = DataPortInterface(32, config.minAddrBits());
    final write = DataPortInterface(32, config.minAddrBits());
    read.en <= pin('readEnable');
    read.addr <= pin('readAddress', width: read.addrWidth);
    write.en <= pin('writeEnable');
    write.addr <= pin('writeAddress', width: write.addrWidth);
    write.data <= pin('writeData', width: 32);
    final top = CsrTop(
      config: config,
      clk: pin('clk'),
      reset: pin('reset'),
      frontRead: read,
      frontWrite: write,
      implementationConfiguration: software
          ? CsrImplementationConfiguration.software
          : const CsrImplementationConfiguration(),
    );
    if (software) {
      modelCandidate = top.softwareModel;
    }
    addOutput('readData', width: 32) <= read.data;
    mapPorts({
      'clk': 'clk',
      'reset': 'reset',
      'frontRead_en': 'readEnable',
      'frontRead_addr': 'readAddress',
      'frontWrite_en': 'writeEnable',
      'frontWrite_addr': 'writeAddress',
      'frontWrite_data': 'writeData',
    }, {
      'frontRead_data': 'readData',
    });
  }

  @override
  Map<String, int> stimulus(int cycle, int size) {
    final active = cycle >= 2;
    final step = active ? cycle - 2 : 0;
    final filling = step < size;
    return {
      'reset': active ? 0 : 1,
      'readEnable': active && step % 7 != 0 ? 1 : 0,
      'readAddress': step % 11 == 0 ? size : (step * 3) % size,
      'writeEnable': active && (filling || step % 3 == 0) ? 1 : 0,
      'writeAddress': filling ? step : (step * 7) % size,
      'writeData': _data(step),
    };
  }
}
