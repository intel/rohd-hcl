// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protected_memory_rmw_controller.dart
// Implementation of Protected Memory Rmw Controller.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// One-entry ready/valid controller for protected read-modify-write updates.
///
/// The controller accepts one request, waits for the backing memory read
/// response, merges the selected logical lanes, and commits one protected
/// write. New requests are backpressured for the complete sequence.
class ProtectedMemoryRmwController extends Module {
  /// Ready/valid write request boundary.
  late final ReadyValidInterface<ProtectedMemoryWriteRequest> request;

  /// Creates a protected read-modify-write controller.
  ProtectedMemoryRmwController({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<ProtectedMemoryWriteRequest> request,
    required SynchronousReadDataPortInterface memoryRead,
    required DataPortInterface memoryWrite,
    required ProtectedMemoryLayout layout,
    required int readLatency,
    String name = 'protected_memory_rmw_controller',
  }) : super(
          name: name,
          definitionName: schemaQualifiedDefinitionName(
            'ProtectedMemoryRmwController_'
            'W${layout.logicalWidth}_P${layout.protectedWidth}_'
            'L${layout.laneCount}_R${readLatency}_'
            'C${readableSchemaName(layout.laneCodec.identity)}_',
            [request.data, memoryRead.data, memoryWrite.data],
          ),
        ) {
    if (readLatency != 1) {
      throw ArgumentError(
          'ProtectedMemoryRmwController currently requires one-cycle reads.');
    }
    if (layout.partialWritePolicy !=
        ProtectedPartialWritePolicy.readModifyWrite) {
      throw ArgumentError(
          'The RMW controller requires the readModifyWrite policy.');
    }
    if (request.data.dataWidth != layout.logicalWidth ||
        request.data.laneCount != layout.laneCount) {
      throw ArgumentError('Request shape does not match the protected layout.');
    }
    if (memoryRead.dataWidth != layout.protectedWidth ||
        memoryWrite.dataWidth != layout.protectedWidth ||
        memoryRead.addrWidth != memoryWrite.addrWidth ||
        request.data.addrWidth != memoryRead.addrWidth) {
      throw ArgumentError(
          'Memory-side ports do not match the protected layout.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.request = addPairInterface(request, PairRole.consumer,
        uniquify: (original) => 'request_$original');
    memoryRead = addInterface(memoryRead,
        outputTags: {DataPortGroup.control},
        inputTags: {DataPortGroup.data},
        uniquify: (original) => 'read_$original');
    memoryWrite = addInterface(memoryWrite,
        outputTags: {DataPortGroup.control, DataPortGroup.data},
        uniquify: (original) => 'write_$original');

    const idle = 0;
    const issueRead = 1;
    const waitForRead = 2;
    const write = 3;
    final state = Logic(width: 2);
    final saved = cloneTypedPayload(this.request.data, name: 'savedRequest');
    final writeData = Logic(width: layout.protectedWidth);
    final oldLogical = layout.decodeWord(memoryRead.data);
    final merged = ProtectedMemoryWriteMerger(
      oldData: oldLogical,
      newData: saved.data.packed,
      laneMask: saved.laneMask,
      laneWidth: layout.laneCodec.logicalWidth,
      name: '${name}_merge',
    );

    this.request.ready <= state.eq(idle) & ~localReset;
    memoryRead.en <= state.eq(issueRead) & ~localReset;
    memoryRead.addr <= saved.addr;
    memoryWrite.en <= state.eq(write) & ~localReset;
    memoryWrite.addr <= saved.addr;
    connectPackedPayload(memoryWrite.data, writeData);

    Sequential(localClk, reset: localReset, resetValues: {
      state: idle,
      saved: 0,
      writeData: 0,
    }, [
      If(this.request.accepted, then: [
        saved < this.request.data,
        state < issueRead,
      ]),
      If(state.eq(issueRead), then: [
        state < waitForRead,
      ]),
      If(state.eq(waitForRead) & memoryRead.valid, then: [
        writeData < layout.encodeWord(merged.result),
        state < write,
      ]),
      If(state.eq(write), then: [
        state < idle,
      ]),
    ]);
  }
}
