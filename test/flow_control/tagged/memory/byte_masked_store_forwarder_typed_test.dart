// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

TypedLogicArray<ByteMaskedStore, LogicValue> _candidates(
        {required bool unpacked}) =>
    TypedLogicArray<ByteMaskedStore, LogicValue>(
      [2],
      ({name}) => ByteMaskedStore(addressWidth: 8, dataWidth: 16, name: name),
      name: 'stores',
      numUnpackedDimensions: unpacked ? 1 : 0,
    );

class _ForwarderHarness extends Module {
  _ForwarderHarness() {
    final query = addInput('query', Logic(width: 8), width: 8);
    final base = addInput('base', Logic(width: 16), width: 16);
    final first = addInput('first', Logic(width: 16), width: 16);
    final second = addInput('second', Logic(width: 16), width: 16);
    for (final unpacked in [false, true]) {
      final stores = _candidates(unpacked: unpacked);
      for (final store in stores.arrayElements) {
        store.address <= Const(0x20, width: 8);
        store.valid <= Const(1);
      }
      stores.arrayElements[0].data <= first;
      stores.arrayElements[0].byteEnable <= Const(1, width: 2);
      stores.arrayElements[1].data <= second;
      stores.arrayElements[1].byteEnable <= Const(2, width: 2);
      final forwarder = ByteMaskedStoreForwarder(
        queryAddress: query,
        queryByteEnable: Const(3, width: 2),
        baseData: base,
        candidates: stores,
      );
      final suffix = unpacked ? 'unpacked' : 'packed';
      addOutput('merged_$suffix', width: 16) <= forwarder.mergedData;
      addOutput('coverage_$suffix') <= forwarder.fullCoverage;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('candidate array layouts share a geometry-based definition label', () {
    ByteMaskedStoreForwarder<ByteMaskedStore> create(
            {required bool unpacked}) =>
        ByteMaskedStoreForwarder(
          queryAddress: Logic(width: 8),
          queryByteEnable: Logic(width: 2),
          baseData: Logic(width: 16),
          candidates: _candidates(unpacked: unpacked),
        );
    for (final unpacked in [false, true]) {
      expect(create(unpacked: unpacked).definitionName,
          'ByteMaskedStoreForwarder_E2_A8_D16');
    }
  });

  List<Vector> vectors() => [
        Vector({
          'query': 0x20,
          'base': 0xabcd,
          'first': 0x1256,
          'second': 0x78ef,
        }, {
          'merged_packed': 0x7856,
          'merged_unpacked': 0x7856,
          'coverage_packed': 1,
          'coverage_unpacked': 1,
        }),
        Vector({
          'first': LogicValue.ofString('0000000010xz0101'),
          'second': LogicValue.ofString('01z011x000000000'),
        }, {
          'merged_packed': LogicValue.ofString('01z011x010xz0101'),
          'merged_unpacked': LogicValue.ofString('01z011x010xz0101'),
        }),
        Vector({
          'query': 0x22
        }, {
          'merged_packed': 0xabcd,
          'merged_unpacked': 0xabcd,
          'coverage_packed': 0,
          'coverage_unpacked': 0,
        }),
      ];

  test('packed and unpacked forwarders preserve data in simulation', () async {
    final dut = _ForwarderHarness();
    await dut.build();
    await SimCompare.checkFunctionalVector(dut, vectors());
  });

  test('packed and unpacked forwarders coexist in RTL', () async {
    final dut = _ForwarderHarness();
    await dut.build();
    checkIverilogVector(dut, vectors());
  });
}
