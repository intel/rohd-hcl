// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// externally_allocated_load_store_state_core_test.dart
// Tests externally allocated load/store actions and their generated RTL.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

const _count = 3;
const _tagWidth = 2;

AllocatedMemoryOperation<Logic> _operation({int queueTagWidth = _tagWidth}) =>
    AllocatedMemoryOperation(
      MemoryQueueRequest(
        Logic(name: 'metadata', width: 4),
        dataWidth: 8,
        addressWidth: 8,
        byteCount: 1,
        destinationTagWidth: 2,
      ),
      queueTagWidth: queueTagWidth,
      sequenceWidth: 3,
    );

class _LoadStoreStateHarness extends Module {
  _LoadStoreStateHarness({
    required bool readyValid,
    required int storeCount,
    required int queueTagWidth,
  }) {
    Logic bit(String name) => addInput(name, Logic());
    Logic bits(String name, int width) =>
        addInput(name, Logic(width: width), width: width);

    final clk = bit('clk');
    final reset = bit('reset');
    final quiesce = bit('quiesce');
    final allocate = bit('allocate');
    final updateLoadAddress = bit('updateLoadAddress');
    final updateStoreAddress = bit('updateStoreAddress');
    final updateStoreData = bit('updateStoreData');
    final updateLoadExecution = bit('updateLoadExecution');
    final releaseLoad = bit('releaseLoad');
    final commitStore = bit('commitStore');
    final releaseStore = bit('releaseStore');
    final cancelLoads = bit('cancelLoads');
    final cancelStores = bit('cancelStores');
    final loadTag = bits('loadTag', _tagWidth);
    final storeTag = bits('storeTag', (storeCount - 1).bitLength);
    final updateAddress = bits('updateAddress', 8);
    final loadMask = bits('loadMask', _count);
    final storeMask = bits('storeMask', storeCount);

    final allocation = _operation(queueTagWidth: queueTagWidth);
    allocation.request.metadata <= Const(0xa, width: 4);
    allocation.request.isStore <= bit('allocIsStore');
    allocation.request.data <= bits('allocData', 8);
    allocation.request.access.address <= bits('allocAddress', 8);
    allocation.request.access.byteEnable <= Const(1);
    allocation.request.destinationTag <= Const(2, width: 2);
    allocation.request.addressValid <= bit('allocAddressValid');
    allocation.request.dataValid <= bit('allocDataValid');
    allocation.queueTag <= bits('allocTag', queueTagWidth);
    allocation.memorySequence <= bits('allocSequence', 3);
    allocation.queueSequence <= allocation.memorySequence;

    Tagged<MemoryAccess> addressUpdate(Logic tag) {
      final update = Tagged(MemoryAccess(addressWidth: 8, byteCount: 1),
          tagWidth: tag.width);
      update.data.address <= updateAddress;
      update.data.byteEnable <= Const(1);
      update.tag <= tag;
      return update;
    }

    Tagged<Logic> dataUpdate(Logic data, Logic tag) =>
        Tagged(Logic(width: data.width), tagWidth: tag.width)
          ..data.gets(data)
          ..tag.gets(tag);
    TagRelease release(Logic tag) =>
        TagRelease(tagWidth: tag.width)..tag.gets(tag);

    final loadAddressUpdate = addressUpdate(loadTag);
    final storeAddressUpdate = addressUpdate(storeTag);
    final storeDataUpdate = dataUpdate(bits('updateData', 8), storeTag);
    final loadExecutionUpdate = dataUpdate(bits('executionState', 2), loadTag);
    final loadRelease = release(loadTag);
    final storeCommit = release(storeTag);
    final storeRelease = release(storeTag);

    final Module state;
    final Logic canAllocate;
    final Logic canCancel;
    final LoadQueueEntry<Logic> load;
    final StoreQueueEntry<Logic> store;
    if (readyValid) {
      ReadyAndValidInterface<T> boundary<T extends Logic>(
              T data, Logic valid) =>
          ReadyAndValidInterface(data)..valid.gets(valid);
      final allocationBoundary = boundary(allocation, allocate);
      final loadCancellation = boundary(loadMask, cancelLoads);
      final shell = ReadyValidExternallyAllocatedLoadStoreState(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocation: allocationBoundary,
        loadAddressUpdate: boundary(loadAddressUpdate, updateLoadAddress),
        storeAddressUpdate: boundary(storeAddressUpdate, updateStoreAddress),
        storeDataUpdate: boundary(storeDataUpdate, updateStoreData),
        loadExecutionUpdate: boundary(loadExecutionUpdate, updateLoadExecution),
        loadRelease: boundary(loadRelease, releaseLoad),
        storeCommit: boundary(storeCommit, commitStore),
        storeRelease: boundary(storeRelease, releaseStore),
        loadCancellationMask: loadCancellation,
        storeCancellationMask: boundary(storeMask, cancelStores),
        loadCount: _count,
        storeCount: storeCount,
      );
      state = shell;
      canAllocate = allocationBoundary.ready;
      canCancel = loadCancellation.ready;
      load = shell.loadEntries[2];
      store = shell.storeEntries[1];
    } else {
      final core = ExternallyAllocatedLoadStoreState(
        clk: clk,
        reset: reset,
        quiesce: quiesce,
        allocate: allocate,
        allocation: allocation,
        updateLoadAddress: updateLoadAddress,
        loadAddressUpdate: loadAddressUpdate,
        updateStoreAddress: updateStoreAddress,
        storeAddressUpdate: storeAddressUpdate,
        updateStoreData: updateStoreData,
        storeDataUpdate: storeDataUpdate,
        updateLoadExecution: updateLoadExecution,
        loadExecutionUpdate: loadExecutionUpdate,
        releaseLoad: releaseLoad,
        loadRelease: loadRelease,
        commitStore: commitStore,
        storeCommit: storeCommit,
        releaseStore: releaseStore,
        storeRelease: storeRelease,
        cancelLoads: cancelLoads,
        loadCancellationMask: loadMask,
        cancelStores: cancelStores,
        storeCancellationMask: storeMask,
        loadCount: _count,
        storeCount: storeCount,
      );
      state = core;
      canAllocate = core.canAllocate;
      canCancel = core.canCancel;
      load = core.loadEntries[2];
      store = core.storeEntries[1];
    }

    addOutput('canAllocate') <= canAllocate;
    addOutput('canCancel') <= canCancel;
    addOutput('load2Address', width: 8) <= load.address;
    addOutput('load2Sequence', width: 3) <= load.memorySequence;
    addOutput('load2AddressValid') <= load.addressValid;
    addOutput('load2Executed') <= load.executed;
    addOutput('load2WaitingForMiss') <= load.waitingForMiss;
    addOutput('store1Data', width: 8) <= store.data;
    addOutput('store1Address', width: 8) <= store.address;
    addOutput('store1DataValid') <= store.dataValid;
    addOutput('store1Committed') <= store.committed;
    for (final status in [
      'occupiedLoads',
      'occupiedStores',
      'invalidAllocation',
      'invalidMutation',
      'cancelInactiveLoads',
      'cancelInactiveStores',
      'quiesced',
    ]) {
      final signal = state.output(status);
      addOutput(status, width: signal.width) <= signal;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  List<Vector> precedenceVectors(int invalidAllocationTag) => [
        Vector({
          'clk': 0,
          'reset': 1,
          'quiesce': 0,
          'allocate': 0,
          'allocIsStore': 0,
          'allocTag': 0,
          'allocSequence': 0,
          'allocAddress': 0,
          'allocData': 0,
          'allocAddressValid': 0,
          'allocDataValid': 0,
          'updateLoadAddress': 0,
          'updateStoreAddress': 0,
          'updateStoreData': 0,
          'updateLoadExecution': 0,
          'releaseLoad': 0,
          'commitStore': 0,
          'releaseStore': 0,
          'cancelLoads': 0,
          'cancelStores': 0,
          'loadTag': 0,
          'storeTag': 0,
          'updateAddress': 0,
          'updateData': 0,
          'executionState': 0,
          'loadMask': 0,
          'storeMask': 0,
        }, {}),
        Vector({
          'clk': 1
        }, {
          'occupiedLoads': 0,
          'occupiedStores': 0,
          'canAllocate': 1,
          'canCancel': 0,
          'quiesced': 0,
        }),
        // A late update reaches the entry allocated on the same edge.
        Vector({
          'clk': 0,
          'reset': 0,
          'allocate': 1,
          'allocTag': 2,
          'allocSequence': 5,
          'allocAddress': 0x40,
          'updateLoadAddress': 1,
          'loadTag': 2,
          'updateAddress': 0x80,
        }, {
          'invalidAllocation': 0,
          'invalidMutation': 0
        }),
        Vector({
          'clk': 1
        }, {
          'occupiedLoads': 4,
          'load2Sequence': 5,
          'load2Address': 0x80,
          'load2AddressValid': 1,
          'load2Executed': 0,
        }),
        // A cancellation offered while its condition is low is ignored, and a
        // tag beyond the last entry is rejected.
        Vector({
          'clk': 0,
          'updateLoadAddress': 0,
          'allocTag': invalidAllocationTag,
          'cancelLoads': 1,
          'loadMask': 7,
        }, {
          'canCancel': 0,
          'cancelInactiveLoads': 0,
          'invalidAllocation': 1
        }),
        Vector({'clk': 1}, {'occupiedLoads': 4}),
        Vector({'clk': 0, 'allocTag': 2, 'allocSequence': 6},
            {'invalidAllocation': 1}),
        Vector({'clk': 1}, {'occupiedLoads': 4, 'load2Sequence': 5}),
        // Release, reallocation, and a late update of one tag share an edge.
        Vector({
          'clk': 0,
          'cancelLoads': 0,
          'releaseLoad': 1,
          'allocSequence': 7,
          'allocAddress': 0x44,
          'allocAddressValid': 1,
          'updateLoadExecution': 1,
          'executionState': 3,
        }, {
          'invalidAllocation': 0,
          'invalidMutation': 0
        }),
        Vector({
          'clk': 1
        }, {
          'occupiedLoads': 4,
          'load2Sequence': 7,
          'load2Address': 0x44,
          'load2Executed': 1,
          'load2WaitingForMiss': 1,
        }),
        Vector(
            {'clk': 0, 'allocate': 0, 'updateLoadExecution': 0, 'loadTag': 3},
            {'invalidMutation': 1}),
        Vector({'clk': 0, 'loadTag': 0}, {'invalidMutation': 1}),
        Vector({'clk': 1}, {'occupiedLoads': 4}),
        Vector({
          'clk': 0,
          'releaseLoad': 0,
          'allocate': 1,
          'allocIsStore': 1,
          'allocTag': 1,
          'allocSequence': 2,
          'allocData': 0x11,
        }, {
          'invalidAllocation': 0,
          'invalidMutation': 0
        }),
        Vector({
          'clk': 1
        }, {
          'occupiedLoads': 4,
          'occupiedStores': 2,
          'store1Data': 0x11,
          'store1DataValid': 0,
          'store1Committed': 0,
        }),
        Vector({
          'clk': 0,
          'allocate': 1,
          'releaseStore': 1,
          'updateStoreData': 1,
          'commitStore': 1,
          'storeTag': 1,
          'updateData': 0x22,
        }, {
          'invalidAllocation': 0,
          'invalidMutation': 0,
        }),
        Vector({'clk': 1},
            {'store1Data': 0x22, 'store1DataValid': 1, 'store1Committed': 1}),
        // An allocation offered while its condition is low is ignored.
        Vector({
          'clk': 0,
          'releaseStore': 0,
          'updateStoreData': 0,
          'commitStore': 0,
          'quiesce': 1,
          'allocate': 1,
          'allocTag': 0,
        }, {
          'canAllocate': 0,
          'canCancel': 1,
          'quiesced': 1,
          'invalidAllocation': 0
        }),
        Vector({'clk': 1}, {'occupiedLoads': 4, 'occupiedStores': 2}),
        // Cancellation overrides a late update of the same entry.
        Vector({
          'clk': 0,
          'allocate': 0,
          'cancelLoads': 1,
          'loadMask': 5,
          'cancelStores': 1,
          'storeMask': 2,
          'updateStoreData': 1,
          'updateData': 0x33,
        }, {
          'cancelInactiveLoads': 1,
          'cancelInactiveStores': 0,
          'invalidMutation': 0
        }),
        Vector({
          'clk': 1
        }, {
          'occupiedLoads': 0,
          'occupiedStores': 0,
          'load2Sequence': 0,
          'store1Data': 0,
          'store1DataValid': 0,
          'store1Committed': 0,
          'cancelInactiveLoads': 5,
          'invalidMutation': 1,
        }),
      ];
  for (final readyValid in [false, true]) {
    final boundary = readyValid ? 'ready/valid' : 'direct actions';
    test('load/store state preserves each tag width and precedence: $boundary',
        () async {
      final dut = _LoadStoreStateHarness(
          readyValid: readyValid, storeCount: 2, queueTagWidth: 3);
      await dut.build();
      // The 3-bit out-of-range tag must not alias a valid 2-bit or 1-bit tag.
      final vectors = precedenceVectors(5);
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });

    test('release without replacement rejects late mutations: $boundary',
        () async {
      final dut = _LoadStoreStateHarness(
          readyValid: readyValid, storeCount: _count, queueTagWidth: _tagWidth);
      await dut.build();
      final vectors = [
        ...precedenceVectors(3).take(4),
        Vector({
          'clk': 0,
          'allocIsStore': 1,
          'allocTag': 1,
          'allocData': 0x22,
          'allocDataValid': 1,
          'updateLoadAddress': 0,
        }, {
          'invalidAllocation': 0
        }),
        Vector({'clk': 1}, {'occupiedLoads': 4, 'occupiedStores': 2}),
        Vector({
          'clk': 0,
          'allocate': 0,
          'releaseLoad': 1,
          'releaseStore': 1,
          'updateLoadAddress': 1,
          'updateLoadExecution': 1,
          'updateStoreAddress': 1,
          'updateStoreData': 1,
          'commitStore': 1,
          'storeTag': 1,
          'updateAddress': 0x54,
          'updateData': 0x43,
          'executionState': 3,
        }, {
          'invalidMutation': 1
        }),
        Vector({
          'clk': 1
        }, {
          'occupiedLoads': 0,
          'occupiedStores': 0,
          'load2AddressValid': 0,
          'load2Address': 0,
          'load2Executed': 0,
          'load2WaitingForMiss': 0,
          'store1Address': 0,
          'store1Data': 0,
          'store1DataValid': 0,
          'store1Committed': 0,
        }),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }

  test('core rejects an update tag that does not match its capacity', () {
    expect(
      () => ExternallyAllocatedLoadStoreState(
        clk: Logic(),
        reset: Logic(),
        quiesce: Logic(),
        allocate: Logic(),
        allocation: _operation(),
        updateLoadAddress: Logic(),
        loadAddressUpdate: Tagged(MemoryAccess(addressWidth: 8, byteCount: 1),
            tagWidth: _tagWidth + 1),
        updateStoreAddress: Logic(),
        storeAddressUpdate: Tagged(MemoryAccess(addressWidth: 8, byteCount: 1),
            tagWidth: _tagWidth),
        updateStoreData: Logic(),
        storeDataUpdate: Tagged(Logic(width: 8), tagWidth: _tagWidth),
        updateLoadExecution: Logic(),
        loadExecutionUpdate: Tagged(Logic(width: 2), tagWidth: _tagWidth),
        releaseLoad: Logic(),
        loadRelease: TagRelease(tagWidth: _tagWidth),
        commitStore: Logic(),
        storeCommit: TagRelease(tagWidth: _tagWidth),
        releaseStore: Logic(),
        storeRelease: TagRelease(tagWidth: _tagWidth),
        cancelLoads: Logic(),
        loadCancellationMask: Logic(width: _count),
        cancelStores: Logic(),
        storeCancellationMask: Logic(width: _count),
        loadCount: _count,
        storeCount: _count,
      ),
      throwsArgumentError,
    );
  });
}
