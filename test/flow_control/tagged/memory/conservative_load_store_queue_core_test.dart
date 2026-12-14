// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// conservative_load_store_queue_core_test.dart
// Tests conservative load/store queue actions and their generated RTL.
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

/// Two load slots and one store slot behind either boundary.
class _QueueHarness extends Module {
  static const _loadCount = 2;
  static const _storeCount = 1;
  static const _tagWidth = 1;
  static const _addressWidth = 8;
  static const _dataWidth = 8;
  static const _metadataWidth = 4;
  static const _destinationTagWidth = 2;

  _QueueHarness({
    required bool readyValid,
    int sequenceWidth = 3,
    RegisterFileFunctor? storageImplementation,
  }) {
    Logic bit(String name) => addInput(name, Logic());
    Logic bus(String name, int width) =>
        addInput(name, Logic(width: width), width: width);
    final clk = bit('clk');
    final reset = bit('reset');
    final quiesce = bit('quiesce');
    final allocate = bit('allocate');
    final takeAllocation = bit('takeAllocation');
    final updateLoadAddress = bit('updateLoadAddress');
    final updateStoreAddress = bit('updateStoreAddress');
    final updateStoreData = bit('updateStoreData');
    final releaseLoad = bit('releaseLoad');
    final commitStore = bit('commitStore');
    final cancelLoads = bit('cancelLoads');
    final cancelStores = bit('cancelStores');
    final takeLoadIssue = bit('takeLoadIssue');
    final takeStoreDrain = bit('takeStoreDrain');
    final tag = bit('tag');
    final updateAddress = bus('updateAddress', _addressWidth);
    final loadMask = bus('loadMask', _loadCount);
    final storeMask = bus('storeMask', _storeCount);

    final request = MemoryQueueRequest(
        Logic(name: 'metadata', width: _metadataWidth),
        dataWidth: _dataWidth,
        addressWidth: _addressWidth,
        byteCount: 1,
        destinationTagWidth: _destinationTagWidth);
    request.metadata <= bus('metadataIn', _metadataWidth);
    request.isStore <= bit('isStore');
    request.data <= bus('dataIn', _dataWidth);
    request.access.address <= bus('addressIn', _addressWidth);
    request.access.byteEnable <= Const(1);
    request.destinationTag <= Const(0, width: _destinationTagWidth);
    request.addressValid <= bit('addressValid');
    request.dataValid <= bit('dataValid');
    Tagged<MemoryAccess> addressUpdate() {
      final update = Tagged(
          MemoryAccess(addressWidth: _addressWidth, byteCount: 1),
          tagWidth: _tagWidth);
      update.tag <= tag;
      update.data.address <= updateAddress;
      update.data.byteEnable <= Const(1);
      return update;
    }

    final loadAddressUpdate = addressUpdate();
    final storeAddressUpdate = addressUpdate();
    final storeDataUpdate = Tagged(Logic(name: 'storeData', width: _dataWidth),
        tagWidth: _tagWidth);
    storeDataUpdate.tag <= tag;
    storeDataUpdate.data <= bus('updateData', _dataWidth);
    final loadRelease = TagRelease(tagWidth: _tagWidth)..tag.gets(tag);
    final storeCommit = TagRelease(tagWidth: _tagWidth)..tag.gets(tag);

    final Module queue;
    final Logic canAllocate;
    final Logic allocationValid;
    final AllocatedMemoryOperation<Logic> allocation;
    final Logic canCancel;
    final Logic canReleaseLoad;
    final Logic loadIssueValid;
    final Tagged<ConservativeLoadIssue<Logic>> loadIssue;
    final Logic storeDrainValid;
    final Tagged<StoreQueueEntry<Logic>> storeDrain;
    final LoadQueueEntry<Logic> firstLoad;
    final StoreQueueEntry<Logic> firstStore;
    if (readyValid) {
      ReadyAndValidInterface<T> ingress<T extends Logic>(T data, Logic valid) =>
          ReadyAndValidInterface(data)..valid.gets(valid);
      ReadyAndValidInterface<T> egress<T extends Logic>(T data, Logic ready) =>
          ReadyAndValidInterface(data)..ready.gets(ready);
      final requestStream = ingress(request, allocate);
      final allocationStream = egress(
          AllocatedMemoryOperation(request.cloneTyped(),
              queueTagWidth: _tagWidth, sequenceWidth: sequenceWidth),
          takeAllocation);
      final loadCancellation = ingress(loadMask, cancelLoads);
      final loadReleaseStream = ingress(loadRelease, releaseLoad);
      final loadIssueStream = egress(
          Tagged(
              ConservativeLoadIssue(
                  LoadQueueEntry(Logic(name: 'metadata', width: _metadataWidth),
                      addressWidth: _addressWidth,
                      byteCount: 1,
                      memorySequenceWidth: sequenceWidth,
                      loadSequenceWidth: sequenceWidth,
                      destinationTagWidth: _destinationTagWidth),
                  dataWidth: _dataWidth),
              tagWidth: _tagWidth),
          takeLoadIssue);
      final storeDrainStream = egress(
          Tagged(
              StoreQueueEntry(Logic(name: 'metadata', width: _metadataWidth),
                  dataWidth: _dataWidth,
                  addressWidth: _addressWidth,
                  byteCount: 1,
                  memorySequenceWidth: sequenceWidth,
                  storeSequenceWidth: sequenceWidth),
              tagWidth: _tagWidth),
          takeStoreDrain);
      final shell = ReadyValidConservativeLoadStoreQueue(
          clk: clk,
          reset: reset,
          quiesce: quiesce,
          request: requestStream,
          allocation: allocationStream,
          loadAddressUpdate: ingress(loadAddressUpdate, updateLoadAddress),
          storeAddressUpdate: ingress(storeAddressUpdate, updateStoreAddress),
          storeDataUpdate: ingress(storeDataUpdate, updateStoreData),
          loadRelease: loadReleaseStream,
          storeCommit: ingress(storeCommit, commitStore),
          loadCancellationMask: loadCancellation,
          storeCancellationMask: ingress(storeMask, cancelStores),
          loadIssue: loadIssueStream,
          storeDrain: storeDrainStream,
          loadCount: _loadCount,
          storeCount: _storeCount,
          sequenceWidth: sequenceWidth,
          storageImplementation: storageImplementation);
      queue = shell;
      canAllocate = requestStream.ready;
      allocationValid = allocationStream.valid;
      allocation = allocationStream.data;
      canCancel = loadCancellation.ready;
      canReleaseLoad = loadReleaseStream.ready;
      loadIssueValid = loadIssueStream.valid;
      loadIssue = loadIssueStream.data;
      storeDrainValid = storeDrainStream.valid;
      storeDrain = storeDrainStream.data;
      firstLoad = shell.loadEntries.first;
      firstStore = shell.storeEntries.first;
    } else {
      final core = ConservativeLoadStoreQueue(
          clk: clk,
          reset: reset,
          quiesce: quiesce,
          allocate: allocate,
          request: request,
          takeAllocation: takeAllocation,
          updateLoadAddress: updateLoadAddress,
          loadAddressUpdate: loadAddressUpdate,
          updateStoreAddress: updateStoreAddress,
          storeAddressUpdate: storeAddressUpdate,
          updateStoreData: updateStoreData,
          storeDataUpdate: storeDataUpdate,
          releaseLoad: releaseLoad,
          loadRelease: loadRelease,
          commitStore: commitStore,
          storeCommit: storeCommit,
          cancelLoads: cancelLoads,
          loadCancellationMask: loadMask,
          cancelStores: cancelStores,
          storeCancellationMask: storeMask,
          takeLoadIssue: takeLoadIssue,
          takeStoreDrain: takeStoreDrain,
          loadCount: _loadCount,
          storeCount: _storeCount,
          sequenceWidth: sequenceWidth,
          storageImplementation: storageImplementation);
      queue = core;
      canAllocate = core.canAllocate;
      allocationValid = core.allocationValid;
      allocation = core.allocation;
      canCancel = core.canCancel;
      canReleaseLoad = core.canReleaseLoad;
      loadIssueValid = core.loadIssueValid;
      loadIssue = core.loadIssue;
      storeDrainValid = core.storeDrainValid;
      storeDrain = core.storeDrain;
      firstLoad = core.loadEntries.first;
      firstStore = core.storeEntries.first;
    }

    void observe(String name, Logic signal) =>
        addOutput(name, width: signal.width) <= signal;
    observe('canAllocate', canAllocate);
    observe('allocationValid', allocationValid);
    observe('allocationTag', allocation.queueTag);
    observe('allocationSequence', allocation.memorySequence);
    observe('allocationMetadata', allocation.request.metadata);
    observe('canCancel', canCancel);
    observe('canReleaseLoad', canReleaseLoad);
    observe('loadIssueValid', loadIssueValid);
    observe('loadIssueTag', loadIssue.tag);
    observe('loadIssueForwarded', loadIssue.data.forwarded);
    observe('loadIssueData', loadIssue.data.data);
    observe('loadIssueMetadata', loadIssue.data.entry.metadata);
    observe('storeDrainValid', storeDrainValid);
    observe('storeDrainAddress', storeDrain.data.address);
    observe('storeDrainData', storeDrain.data.data);
    observe('storeDrainMetadata', storeDrain.data.metadata);
    observe('firstLoadAddress', firstLoad.address);
    observe('firstLoadExecuted', firstLoad.executed);
    observe('firstStoreAddress', firstStore.address);
    observe('firstStoreData', firstStore.data);
    observe('firstStoreCommitted', firstStore.committed);
    for (final status in [
      'occupiedLoads',
      'occupiedStores',
      'loadOccupancy',
      'unresolvedOlderStoreLoads',
      'quiesced',
      'invalidLoadAddressUpdate',
      'invalidLoadRelease',
      'invalidStoreAddressUpdate',
      'invalidStoreDataUpdate',
      'invalidStoreCommit',
      'cancelInactiveLoads',
    ]) {
      observe(status, queue.output(status));
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  final vectors = [
    Vector({
      'clk': 0,
      'reset': 1,
      'quiesce': 0,
      'allocate': 0,
      'isStore': 0,
      'metadataIn': 0,
      'dataIn': 0,
      'addressIn': 0,
      'addressValid': 0,
      'dataValid': 0,
      'takeAllocation': 0,
      'updateLoadAddress': 0,
      'updateStoreAddress': 0,
      'updateStoreData': 0,
      'releaseLoad': 0,
      'commitStore': 0,
      'tag': 0,
      'updateAddress': 0,
      'updateData': 0,
      'cancelLoads': 0,
      'loadMask': 0,
      'cancelStores': 0,
      'storeMask': 0,
      'takeLoadIssue': 0,
      'takeStoreDrain': 0,
    }, {}),
    Vector({'clk': 1}, {'occupiedLoads': 0, 'occupiedStores': 0}),

    // An offered cancellation blocks allocation without being taken.
    Vector({
      'clk': 0,
      'reset': 0,
      'allocate': 1,
      'cancelLoads': 1,
      'loadMask': 3,
    }, {
      'canAllocate': 0,
      'canCancel': 0,
      'quiesced': 0
    }),
    Vector({
      'clk': 1
    }, {
      'occupiedLoads': 0,
      'allocationValid': 0,
      'loadIssueValid': 0,
      'storeDrainValid': 0,
      'cancelInactiveLoads': 0,
    }),

    // A store with an unresolved address claims the only store slot.
    Vector({
      'clk': 0,
      'cancelLoads': 0,
      'isStore': 1,
      'metadataIn': 5,
      'dataIn': 0x5a,
      'addressIn': 0x20,
      'dataValid': 1,
    }, {
      'canAllocate': 1
    }),
    Vector({
      'clk': 1
    }, {
      'allocationValid': 1,
      'allocationTag': 0,
      'allocationSequence': 0,
      'allocationMetadata': 5,
      'occupiedStores': 1,
    }),

    // A retained notification blocks the next request until it is taken on
    // the same edge.
    Vector({
      'clk': 0,
      'isStore': 0,
      'metadataIn': 3,
      'addressValid': 1,
      'dataValid': 0,
    }, {
      'canAllocate': 0
    }),
    Vector({'clk': 0, 'takeAllocation': 1}, {'canAllocate': 1}),
    Vector({
      'clk': 1
    }, {
      'allocationValid': 1,
      'allocationTag': 0,
      'allocationSequence': 1,
      'allocationMetadata': 3,
      'occupiedLoads': 1,
      'unresolvedOlderStoreLoads': 1,
      'loadIssueValid': 0,
    }),

    // The store queue is full, and takes without an offer leave the live
    // load and store untouched.
    Vector({'clk': 0, 'isStore': 1, 'takeLoadIssue': 1, 'takeStoreDrain': 1},
        {'canAllocate': 0}),
    Vector({
      'clk': 1
    }, {
      'occupiedStores': 1,
      'allocationValid': 0,
      'firstLoadExecuted': 0,
    }),

    // A commit without a live target is reported and ignored.
    Vector({
      'clk': 0,
      'allocate': 0,
      'takeAllocation': 0,
      'takeLoadIssue': 0,
      'takeStoreDrain': 0,
    }, {}),
    Vector({'clk': 0, 'commitStore': 1, 'tag': 1}, {'invalidStoreCommit': 1}),
    Vector({'clk': 1}, {'storeDrainValid': 0}),

    // Resolving the store address lets the load forward from it.
    Vector({
      'clk': 0,
      'commitStore': 0,
      'tag': 0,
      'updateStoreAddress': 1,
      'updateAddress': 0x20,
    }, {
      'invalidStoreCommit': 0
    }),
    Vector({'clk': 1}, {'unresolvedOlderStoreLoads': 0, 'loadIssueValid': 0}),
    Vector({'clk': 0, 'updateStoreAddress': 0}, {}),
    Vector({
      'clk': 1
    }, {
      'loadIssueValid': 1,
      'loadIssueTag': 0,
      'loadIssueForwarded': 1,
      'loadIssueData': 0x5a,
      'loadIssueMetadata': 3,
      'firstLoadExecuted': 0,
    }),

    // The committed store drains only after it is captured.
    Vector({'clk': 0, 'takeLoadIssue': 1, 'commitStore': 1},
        {'invalidStoreCommit': 0}),
    Vector({'clk': 1},
        {'loadIssueValid': 0, 'firstLoadExecuted': 1, 'storeDrainValid': 0}),
    Vector({'clk': 0, 'takeLoadIssue': 0, 'commitStore': 0}, {}),
    Vector({
      'clk': 1
    }, {
      'storeDrainValid': 1,
      'storeDrainAddress': 0x20,
      'storeDrainData': 0x5a,
      'storeDrainMetadata': 5,
    }),

    // Cancellation waits for the retained drain, then wins over a same-edge
    // address update of the canceled load.
    Vector({
      'clk': 0,
      'quiesce': 1,
      'allocate': 1,
      'isStore': 0,
      'cancelLoads': 1,
      'takeStoreDrain': 1,
    }, {
      'canAllocate': 0,
      'canCancel': 0,
      'quiesced': 0
    }),
    Vector({
      'clk': 1
    }, {
      'storeDrainValid': 0,
      'occupiedStores': 0,
      'occupiedLoads': 1,
      'canCancel': 1,
    }),
    Vector({
      'clk': 0,
      'allocate': 0,
      'takeStoreDrain': 0,
      'updateLoadAddress': 1,
      'updateAddress': 0x77,
    }, {
      'quiesced': 1,
      'cancelInactiveLoads': 2,
      'invalidLoadAddressUpdate': 0
    }),
    Vector({
      'clk': 1
    }, {
      'occupiedLoads': 0,
      'loadOccupancy': 0,
      'firstLoadAddress': 0,
      'firstLoadExecuted': 0,
      'invalidLoadAddressUpdate': 1,
    }),
  ];
  for (final readyValid in [false, true]) {
    final boundary = readyValid ? 'ready/valid' : 'direct actions';
    test('queue orders, forwards, drains, and cancels: $boundary', () async {
      final dut = _QueueHarness(readyValid: readyValid);
      await dut.build();
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });

    test('queue rejects a sequence space the live window fills: $boundary', () {
      expect(() => _QueueHarness(readyValid: readyValid, sequenceWidth: 2),
          throwsArgumentError);
    });
  }

  for (final (readyValid, storage) in [
    (false, null),
    (true, null),
    (true, registerFileModelFunctor),
  ]) {
    final boundary = storage != null
        ? 'model-backed ready/valid'
        : readyValid
            ? 'ready/valid'
            : 'direct actions';
    test('load release cannot race issue capture or corrupt reuse: $boundary',
        () async {
      final dut =
          _QueueHarness(readyValid: readyValid, storageImplementation: storage);
      await dut.build();
      final collisions = [
        ...vectors.take(2),
        Vector({
          'clk': 0,
          'reset': 0,
          'allocate': 1,
          'addressIn': 0x10,
          'addressValid': 1,
        }, {
          'canAllocate': 1
        }),
        Vector({'clk': 1}, {'occupiedLoads': 1, 'loadIssueValid': 0}),
        // Release wins over capture of the old head. A late update to
        // that identity must not modify the replacement.
        Vector({
          'clk': 0,
          'takeAllocation': 1,
          'releaseLoad': 1,
          'addressIn': 0x20,
          'updateLoadAddress': 1,
          'updateAddress': 0x99,
        }, {
          'canAllocate': 1,
          'invalidLoadAddressUpdate': 1,
        }),
        Vector({
          'clk': 1
        }, {
          'allocationTag': 0,
          'firstLoadAddress': 0x20,
          'loadIssueValid': 0,
        }),
        Vector({
          'clk': 0,
          'releaseLoad': 0,
          'updateLoadAddress': 0,
          'addressValid': 0,
        }, {}),
        Vector({
          'clk': 1
        }, {
          'occupiedLoads': 3,
          'allocationTag': 1,
          'loadIssueValid': 1,
          'loadIssueTag': 0,
        }),
        // The release waits while the matching issue is irrevocably held.
        Vector({'clk': 0, 'allocate': 0, 'releaseLoad': 1, 'tag': 1},
            {'canReleaseLoad': 1}),
        Vector({
          'tag': 0
        }, {
          'loadIssueValid': 1,
          'canReleaseLoad': 0,
          'invalidLoadRelease': 0,
        }),
        Vector({'clk': 1}, {'occupiedLoads': 3, 'loadIssueValid': 1}),
        Vector({
          'clk': 0,
          'takeLoadIssue': 1,
          'allocate': 1,
          'addressIn': 0x30,
          'addressValid': 1,
        }, {
          'canAllocate': 1,
          'canReleaseLoad': 1
        }),
        Vector({
          'clk': 1
        }, {
          'allocationTag': 0,
          'occupiedLoads': 3,
          'firstLoadAddress': 0x30,
          'firstLoadExecuted': 0,
          'loadIssueValid': 0,
        }),
      ];
      await SimCompare.checkFunctionalVector(dut, collisions);
      if (storage == null) {
        checkIverilogVector(dut, collisions);
      }
    });

    test('store drain and reuse reject the old store mutations: $boundary',
        () async {
      final dut =
          _QueueHarness(readyValid: readyValid, storageImplementation: storage);
      await dut.build();
      final collisions = [
        ...vectors.take(2),
        Vector({
          'clk': 0,
          'reset': 0,
          'allocate': 1,
          'isStore': 1,
          'addressIn': 0x10,
          'dataIn': 0x11,
          'addressValid': 1,
          'dataValid': 1,
        }, {
          'canAllocate': 1
        }),
        Vector({'clk': 1}, {'occupiedStores': 1}),
        Vector({'clk': 0, 'allocate': 0, 'takeAllocation': 1, 'commitStore': 1},
            {}),
        Vector({'clk': 1}, {'storeDrainValid': 0}),
        Vector({'clk': 0, 'commitStore': 0}, {}),
        Vector({'clk': 1}, {'storeDrainValid': 1, 'storeDrainData': 0x11}),
        Vector({
          'clk': 0,
          'takeStoreDrain': 1,
          'allocate': 1,
          'addressIn': 0x20,
          'dataIn': 0x21,
          'updateStoreAddress': 1,
          'updateStoreData': 1,
          'commitStore': 1,
          'updateAddress': 0x90,
          'updateData': 0x91,
        }, {
          'canAllocate': 1,
          'invalidStoreAddressUpdate': 1,
          'invalidStoreDataUpdate': 1,
          'invalidStoreCommit': 1,
        }),
        Vector({
          'clk': 1
        }, {
          'allocationTag': 0,
          'occupiedStores': 1,
          'firstStoreAddress': 0x20,
          'firstStoreData': 0x21,
          'firstStoreCommitted': 0,
          'storeDrainValid': 0,
        }),
      ];
      await SimCompare.checkFunctionalVector(dut, collisions);
      if (storage == null) {
        checkIverilogVector(dut, collisions);
      }
    });
  }
}
