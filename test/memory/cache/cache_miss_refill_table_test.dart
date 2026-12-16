// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_miss_refill_table_test.dart
// Qualifies coalesced, out-of-order refills across RTL and model backends.
//
// 2026 December 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart'
    show checkPackedIcarusVectors;
import 'package:test/test.dart';

import '../backend_miter_utils.dart';

class _Device extends MiterDevice {
  _Device({required bool model}) : super('RefillDevice') {
    final backing = CacheRefillPorts(
        addrWidth: 5,
        tagWidth: 2,
        dataSchema: Logic(width: 8),
        lineMetadataSchema: Logic(width: 2));
    backing.requests.ready <= stimulate('requestReady', 1);
    final refill = backing.responses;
    refill.valid <= stimulate('rv', 1);
    refill.data.tag <= stimulate('rt', 2);
    refill.data.data.data <= stimulate('rd', 8);
    refill.data.data.lineMetadata <= stimulate('rm', 2);
    final table = CacheMissRefillTable(
        clk: clk,
        reset: reset,
        backing: backing,
        blockAddress: stimulate('addr', 5),
        acquire: stimulate('acq', 1),
        selectedTag: stimulate('sel', 2),
        release: stimulate('rel', 1),
        acceptRefill: stimulate('allow', 1),
        capacity: 3,
        maximumMerges: 2,
        memoryConfiguration: MemoryConfiguration(
            backing: model ? MemoryBacking.model : MemoryBacking.flop));
    observe('accepted', table.acquired);
    observe('tag', table.acquiredTag);
    observe('merged', table.merged);
    observe('qv', backing.requests.valid);
    observe('qt', backing.requests.data.tag);
    observe('qa', backing.requests.data.data);
    observe('rr', refill.ready);
    observe('bad', table.unexpectedRefill);
    observe('done', table.completedTags);
    observe('sv', table.selectedValid);
    observe('sd', table.selectedLine.data);
    observe('sm', table.selectedLine.lineMetadata);
    observe('freed', table.reclaimed);
    observe('taken', table.released);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('two misses, merged references and overtaking stalled refills',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final rtl = _Device(model: false);
    final vectors = <Vector>[];
    void edge(Map<String, int> inputs, Map<String, int> before) {
      vectors
        ..add(Vector({'clk': 0, ...inputs}, before))
        ..add(Vector({'clk': 1}, {}));
    }

    edge({'reset': 1, for (final s in rtl.stimulus.keys) s: 0}, {});
    edge({'reset': 0, 'acq': 1, 'addr': 7}, {'accepted': 1, 'tag': 0});
    edge({}, {'accepted': 1, 'merged': 1, 'qv': 1, 'qa': 7, 'qt': 0});
    edge({}, {'accepted': 0, 'qv': 1, 'qa': 7, 'qt': 0});
    edge({'addr': 11}, {'accepted': 0, 'qv': 1, 'qa': 7, 'qt': 0});
    edge({'requestReady': 1}, {'accepted': 1, 'tag': 1, 'qa': 7});
    edge({'acq': 0}, {'qv': 1, 'qa': 11, 'qt': 1});
    edge({'rv': 1, 'rt': 1, 'rd': 85, 'rm': 2},
        {'qv': 0, 'rr': 0, 'bad': 0, 'done': 0});
    edge({'allow': 1}, {'rr': 1, 'done': 0});
    edge({'rt': 0, 'rd': 170, 'rm': 1, 'sel': 1},
        {'rr': 1, 'sv': 1, 'sd': 85, 'sm': 2, 'done': 2});
    edge({'rel': 1, 'acq': 1, 'addr': 12},
        {'rr': 0, 'bad': 1, 'accepted': 0, 'taken': 1, 'freed': 1});
    edge({'rv': 0, 'acq': 0, 'sel': 0},
        {'done': 1, 'sv': 1, 'sd': 170, 'sm': 1, 'taken': 1, 'freed': 0});
    edge({}, {'sv': 1, 'sd': 170, 'sm': 1, 'taken': 1, 'freed': 1});
    edge({'rel': 0, 'rt': 3, 'rv': 1}, {'rr': 0, 'bad': 1, 'done': 0});
    edge({'rv': 0, 'acq': 1, 'addr': 3}, {'accepted': 1});
    edge({'reset': 1}, {'accepted': 0, 'qv': 0, 'rr': 0});
    edge({'reset': 0, 'acq': 0}, {'qv': 0, 'sv': 0, 'done': 0});

    await rtl.build();
    await SimCompare.checkFunctionalVector(rtl, vectors);
    await checkPackedIcarusVectors(rtl, vectors);
    await Simulator.reset();
    final modeled = _Device(model: true);
    await modeled.build();
    await SimCompare.checkFunctionalVector(modeled, vectors);
    await checkPackedIcarusVectors(modeled, vectors);
    final selected = <Module>{};
    await checkMiterSystemC(modeled, vectors, select: (module) {
      if (module is! MemoryModel) {
        return false;
      }
      selected.add(module);
      return true;
    });
    expect(selected, hasLength(1), reason: 'Model the retained line store.');
  });
}
