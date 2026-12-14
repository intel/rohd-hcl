// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bank_address_mapper_test.dart
// Tests flat-address to bank and row mapping.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/icarus_test_utils.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  for (final (addressWidth, bankCount, depth) in [
    (3, 1, null),
    (3, 2, 6),
    (4, 4, null),
    (4, 3, 11),
    (2, 8, null),
  ]) {
    test(
        'every $addressWidth-bit address maps to the same coordinates as the '
        'topology for $bankCount banks', () async {
      final mapper = BankAddressMapper(Logic(width: addressWidth),
          bankCount: bankCount, entryCount: depth);
      await mapper.build();
      final topology = SynchronousMemoryBankTopology(
          bankCount: bankCount, mapping: SynchronousMemoryBankMapping.modulo);
      final vectors = [
        for (var address = 0; address < 1 << addressWidth; address++)
          Vector({
            'address': address
          }, {
            'bank': topology.bankForAddress(address),
            'row': topology.rowForAddress(address),
            'inRange': depth == null || address < depth ? 1 : 0,
          }),
      ];
      await SimCompare.checkFunctionalVector(mapper, vectors);
      checkIverilogVector(mapper, vectors);
    });
  }

  test('rejects non-positive bank counts and depths', () {
    expect(() => BankAddressMapper(Logic(width: 3), bankCount: 0),
        throwsArgumentError);
    expect(
        () => BankAddressMapper(Logic(width: 3), bankCount: 2, entryCount: 0),
        throwsArgumentError);
  });
}
