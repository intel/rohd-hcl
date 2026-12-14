// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_selection_simcompare_test.dart
// Tests for memory selection simcompare.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

void main() {
  tearDown(Simulator.reset);

  for (final count in [1, 2, 3, 4]) {
    // The same independent reference vectors exercise nested ROHD and RTL.
    test('nested memory selections match reference at capacity $count',
        () async {
      final harness = _MemorySelectionHarness(count);
      await harness.build();
      final random = Random(0x70 + count);
      final all = (1 << count) - 1;
      final vectors = <Vector>[];
      for (var trace = 0; trace < 80; trace++) {
        final directed = trace < 4;
        final inputs = <String, int>{
          'queryValid': directed ? 1 : random.nextInt(2),
          'queryAddress': directed ? 0x10 : 0x10 + random.nextInt(3),
          'queryByteEnable': directed ? 0xf : random.nextInt(16),
          'querySequence': directed ? 0 : trace & 31,
          'valid':
              trace == 0 ? 0 : (directed ? all : random.nextInt(1 << count)),
          'resolved': directed ? all : random.nextInt(1 << count),
          'executed': directed ? all : random.nextInt(1 << count),
          'olderStores': directed ? all : random.nextInt(1 << count),
          for (var index = 0; index < count; index++) ...{
            'address$index': directed ? 0x10 : 0x10 + random.nextInt(3),
            'byteEnable$index': trace == 3 && index == count - 1
                ? 3
                : (directed ? 0xf : random.nextInt(16)),
            'sequence$index': trace == 1
                ? 1
                : (trace == 2 || trace == 3
                    ? (30 + index) & 31
                    : (trace + random.nextInt(count + 1)) & 31),
          },
        };
        vectors.add(Vector(inputs, _referenceSelections(inputs, count)));
      }
      await SimCompare.checkFunctionalVector(harness, vectors);
      checkIverilogVector(harness, vectors);
      final rtl = harness.dumpSystemVerilog();
      expect(rtl, contains('module AssociativeMatchSelector_'));
      expect(rtl, contains('module MemoryAddressMatcher_'));
      expect(rtl, contains('module StoreForwardSelector_'));
      expect(rtl, contains('module MemoryViolationDetector_'));
    });
  }

  test('selection wrappers retain wrapping-window validation', () {
    for (final maximum in [0, 16]) {
      expect(
        () => StoreForwardSelector(
          olderStores: Logic(),
          addressMatches: Logic(),
          byteOverlaps: Logic(),
          fullCoverage: Logic(),
          storeSequences: [Logic(width: 5)],
          maximumLiveEntries: maximum,
        ),
        throwsArgumentError,
      );
      expect(
        () => MemoryViolationDetector(
          storeValid: Logic(),
          storeAddress: Logic(width: 8),
          storeByteEnable: Logic(width: 4),
          storeSequence: Logic(width: 5),
          loadValid: Logic(),
          loadExecuted: Logic(),
          loadAddressValid: Logic(),
          loadAddresses: [Logic(width: 8)],
          loadByteEnables: [Logic(width: 4)],
          loadSequences: [Logic(width: 5)],
          maximumLiveEntries: maximum,
        ),
        throwsArgumentError,
      );
    }
  });
}

bool _older(int candidate, int selected) {
  final distance = (selected - candidate) & 31;
  return distance != 0 && distance < 16;
}

Map<String, int> _referenceSelections(Map<String, int> inputs, int count) {
  int? youngest;
  int? oldest;
  var violations = 0;
  for (var index = 0; index < count; index++) {
    final bit = 1 << index;
    final matches = (inputs['valid']! & inputs['resolved']! & bit) != 0 &&
        inputs['address$index'] == inputs['queryAddress'] &&
        (inputs['byteEnable$index']! & inputs['queryByteEnable']!) != 0;
    if (!matches) {
      continue;
    }
    if ((inputs['olderStores']! & bit) != 0 &&
        (youngest == null ||
            _older(inputs['sequence$youngest']!, inputs['sequence$index']!))) {
      youngest = index;
    }
    if (inputs['queryValid'] == 1 &&
        (inputs['executed']! & bit) != 0 &&
        _older(inputs['querySequence']!, inputs['sequence$index']!)) {
      violations |= bit;
      if (oldest == null ||
          _older(inputs['sequence$index']!, inputs['sequence$oldest']!)) {
        oldest = index;
      }
    }
  }
  final covers = youngest != null &&
      (inputs['byteEnable$youngest']! & inputs['queryByteEnable']!) ==
          inputs['queryByteEnable'];
  return {
    'forwardValid': covers ? 1 : 0,
    'forwardIndex': youngest ?? 0,
    'forwardOneHot': youngest == null ? 0 : 1 << youngest,
    'replayRequired': youngest != null && !covers ? 1 : 0,
    'memoryRequired': youngest == null ? 1 : 0,
    'violation': oldest == null ? 0 : 1,
    'violatingLoadIndex': oldest ?? 0,
    'violatingLoadOneHot': oldest == null ? 0 : 1 << oldest,
    'violatingLoads': violations,
  };
}

class _MemorySelectionHarness extends Module {
  _MemorySelectionHarness(int count)
      : super(
          name: 'memory_selection_harness',
          definitionName: 'MemorySelectionHarness_C$count',
        ) {
    final queryValid = addInput('queryValid', Logic());
    final queryAddress = addInput('queryAddress', Logic(width: 8), width: 8);
    final queryByteEnable =
        addInput('queryByteEnable', Logic(width: 4), width: 4);
    final querySequence = addInput('querySequence', Logic(width: 5), width: 5);
    final valid = addInput('valid', Logic(width: count), width: count);
    final resolved = addInput('resolved', Logic(width: count), width: count);
    final executed = addInput('executed', Logic(width: count), width: count);
    final olderStores =
        addInput('olderStores', Logic(width: count), width: count);
    final addresses = [
      for (var index = 0; index < count; index++)
        addInput('address$index', Logic(width: 8), width: 8),
    ];
    final byteEnables = [
      for (var index = 0; index < count; index++)
        addInput('byteEnable$index', Logic(width: 4), width: 4),
    ];
    final sequences = [
      for (var index = 0; index < count; index++)
        addInput('sequence$index', Logic(width: 5), width: 5),
    ];
    final matcher = MemoryAddressMatcher(
      queryAddress: queryAddress,
      queryByteEnable: queryByteEnable,
      candidateValid: valid & resolved,
      candidateAddresses: addresses,
      candidateByteEnables: byteEnables,
    );
    final forwarder = StoreForwardSelector(
      olderStores: olderStores,
      addressMatches: matcher.addressMatches,
      byteOverlaps: matcher.byteOverlaps,
      fullCoverage: matcher.fullCoverage,
      storeSequences: sequences,
      maximumLiveEntries: count + 1,
    );
    final detector = MemoryViolationDetector(
      storeValid: queryValid,
      storeAddress: queryAddress,
      storeByteEnable: queryByteEnable,
      storeSequence: querySequence,
      loadValid: valid,
      loadExecuted: executed,
      loadAddressValid: resolved,
      loadAddresses: addresses,
      loadByteEnables: byteEnables,
      loadSequences: sequences,
      maximumLiveEntries: count + 1,
    );
    for (final (name, signal) in [
      ('forwardValid', forwarder.forwardValid),
      ('forwardIndex', forwarder.selectedIndex),
      ('forwardOneHot', forwarder.selectedOneHot),
      ('replayRequired', forwarder.replayRequired),
      ('memoryRequired', forwarder.memoryRequired),
      ('violation', detector.violation),
      ('violatingLoadIndex', detector.violatingLoadIndex),
      ('violatingLoadOneHot', detector.violatingLoadOneHot),
      ('violatingLoads', detector.violatingLoads),
    ]) {
      addOutput(name, width: signal.width) <= signal;
    }
  }
}
