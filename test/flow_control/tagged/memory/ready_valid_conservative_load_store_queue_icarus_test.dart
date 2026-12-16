// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_conservative_load_store_queue_icarus_test.dart
// Compiles the conservative load/store queue hierarchy with Icarus.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

void main() {
  test('conservative load store queue compiles in Icarus', () async {
    const loadCount = 2;
    const storeCount = 2;
    const sequenceWidth = 4;
    const addressWidth = 12;
    const byteCount = 4;
    const dataWidth = 32;
    const destinationTagWidth = 4;
    const tagWidth = 1;
    final request = ReadyAndValidInterface(MemoryQueueRequest(
        Logic(name: 'requestMetadata', width: 8),
        dataWidth: dataWidth,
        addressWidth: addressWidth,
        byteCount: byteCount,
        destinationTagWidth: destinationTagWidth));
    final allocation = ReadyAndValidInterface(AllocatedMemoryOperation(
        MemoryQueueRequest(Logic(name: 'allocatedMetadata', width: 8),
            dataWidth: dataWidth,
            addressWidth: addressWidth,
            byteCount: byteCount,
            destinationTagWidth: destinationTagWidth),
        queueTagWidth: tagWidth,
        sequenceWidth: sequenceWidth));
    ReadyAndValidInterface<Tagged<MemoryAccess>> addressUpdate(String name) =>
        ReadyAndValidInterface(Tagged(
            MemoryAccess(
                addressWidth: addressWidth,
                byteCount: byteCount,
                name: '${name}Access'),
            tagWidth: tagWidth,
            name: name));
    final loadAddressUpdate = addressUpdate('loadAddressUpdate');
    final storeAddressUpdate = addressUpdate('storeAddressUpdate');
    final storeDataUpdate = ReadyAndValidInterface(
        Tagged(Logic(name: 'storeData', width: dataWidth), tagWidth: tagWidth));
    final loadRelease = ReadyAndValidInterface(TagRelease(tagWidth: tagWidth));
    final storeCommit = ReadyAndValidInterface(TagRelease(tagWidth: tagWidth));
    final loadCancellationMask =
        ReadyAndValidInterface(Logic(width: loadCount));
    final storeCancellationMask =
        ReadyAndValidInterface(Logic(width: storeCount));
    final loadIssue = ReadyAndValidInterface(Tagged(
        ConservativeLoadIssue(
            LoadQueueEntry(Logic(name: 'loadMetadata', width: 8),
                addressWidth: addressWidth,
                byteCount: byteCount,
                memorySequenceWidth: sequenceWidth,
                loadSequenceWidth: sequenceWidth,
                destinationTagWidth: destinationTagWidth),
            dataWidth: dataWidth),
        tagWidth: tagWidth));
    final storeDrain = ReadyAndValidInterface(Tagged(
        StoreQueueEntry(Logic(name: 'storeMetadata', width: 8),
            dataWidth: dataWidth,
            addressWidth: addressWidth,
            byteCount: byteCount,
            memorySequenceWidth: sequenceWidth,
            storeSequenceWidth: sequenceWidth),
        tagWidth: tagWidth));
    final dut = ReadyValidConservativeLoadStoreQueue(
        clk: Logic(),
        reset: Logic(),
        quiesce: Logic(),
        request: request,
        allocation: allocation,
        loadAddressUpdate: loadAddressUpdate,
        storeAddressUpdate: storeAddressUpdate,
        storeDataUpdate: storeDataUpdate,
        loadRelease: loadRelease,
        storeCommit: storeCommit,
        loadCancellationMask: loadCancellationMask,
        storeCancellationMask: storeCancellationMask,
        loadIssue: loadIssue,
        storeDrain: storeDrain,
        loadCount: loadCount,
        storeCount: storeCount,
        sequenceWidth: sequenceWidth);
    await dut.build();

    final directory = Directory.systemTemp.createTempSync('conservative_lsq_');
    final sourcePath = '${directory.path}/conservative_lsq.sv';
    try {
      File(sourcePath).writeAsStringSync(dut.dumpSystemVerilog());
      if (!SimCompare.canRunIcarus(buildOnly: true)) {
        return;
      }
      final result =
          Process.runSync('iverilog', ['-g2012', '-tnull', sourcePath]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      directory.deleteSync(recursive: true);
    }
  });
}
