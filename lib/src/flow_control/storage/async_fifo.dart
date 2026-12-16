// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// async_fifo.dart
// Implementation of an asynchronous FIFO for clock domain crossing.
//
// 2026 January 13
// Author: Maifee Ul Asad <maifeeulasad@gmail.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/flow_control/storage/async_fifo_model_systemc.dart';
import 'package:rohd_hcl/src/flow_control/storage/async_fifo_model_verilog.dart';
import 'package:rohd_hcl/src/flow_control/storage/fifo_execution_state.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/models/memory/memory_model.dart'
    show registerFileBitwiseModelFunctor;

export 'fifo_execution_state.dart' show FifoExecutionImage;

String _asyncFifoDefinitionName(int depth, int syncStages, Logic payload,
    RegisterFileFunctor? storageImplementation) {
  final suffix = storageImplementation == null
      ? ''
      : '_S${storageImplementation.identity}';
  return widthQualifiedDefinitionName(
      'AsyncFifo_D${depth}_S${syncStages}_', [payload],
      suffix: suffix);
}

/// An asynchronous FIFO for safely passing data between two clock domains.
///
/// The [AsyncFifo] implements a dual-clock FIFO that allows data to be
/// written in one clock domain and read in another, completely independent
/// clock domain. This is essential for designs that need to transfer data
/// between different clock frequencies or phases.
///
/// **Key Features:**
/// - Independent write and read clock domains
/// - Gray-coded pointers for safe clock domain crossing
/// - Multi-stage synchronization to reduce metastability risk
/// - Full/empty flag generation
/// - Data integrity across clock domains
///
/// **Implementation Details:**
/// - Uses Gray code for pointer synchronization (only 1 bit changes at a time)
/// - Multi-stage synchronizers for crossing pointer values
/// - Write pointers synchronized to read domain for empty detection
/// - Read pointers synchronized to write domain for full detection
///
/// **Important Notes:**
/// - Use a power-of-two `depth` of at least two for Gray code wrapping.
/// - Remote pointer changes become visible after synchronization in the
///   receiving domain.
/// - Reset both domains on their own clocks before resuming transfers.
///
/// Example:
/// ```dart
/// final asyncFifo = AsyncFifo(
///   writeClk: wrClk,
///   readClk: rdClk,
///   writeReset: wrRst,
///   readReset: rdRst,
///   writeEnable: wrEn,
///   writeData: wrData,
///   readEnable: rdEn,
///   depth: 16,
/// );
/// ```
class AsyncFifo<T extends Logic> extends Module
    implements
        StateTransactionProvider<FifoExecutionImage>,
        ComponentModelVerilogProvider,
        ComponentModelProvider {
  late final FifoExecutionState _executionState;

  @override
  ComponentModel? get componentModel {
    if (!_executionState.capabilities.supportsSnapshot ||
        _writeData.runtimeType != Logic ||
        depth < 2) {
      return null;
    }
    return AsyncFifoModelSystemC(
      identity: _executionState.portableIdentity,
      depth: depth,
      dataWidth: dataWidth,
      syncStages: syncStages,
    );
  }

  @override
  ComponentModelVerilog? get componentModelVerilog {
    if (!_executionState.capabilities.supportsSnapshot ||
        _writeData.runtimeType != Logic ||
        depth < 2) {
      return null;
    }
    return AsyncFifoModelVerilog(
      identity: _executionState.portableIdentity,
      depth: depth,
      dataWidth: dataWidth,
      syncStages: syncStages,
    );
  }

  /// Execution-state transactions require the built-in model backing.
  @override
  StateTransactionEndpoint<FifoExecutionImage> get stateTransactions =>
      _executionState.transactions;

  /// Captures payload, pointers, and synchronizer stages between settled ticks.
  ///
  /// Both clock domains must be stopped and drained; external inputs and
  /// scheduled simulator events are not included.
  FifoExecutionImage snapshotExecution() => _executionState.snapshot();

  /// Restores a compatible image between settled ticks.
  ///
  /// Both domains must be quiescent. Restore is not atomic to signal listeners,
  /// and external signals and scheduled events must be coordinated by the
  /// caller.
  void restoreExecution(FifoExecutionImage image) =>
      _executionState.restore(image);

  /// Encodes the complete model-backed FIFO state as a versioned text image.
  ///
  /// A plain [Logic] payload and settled, known clocks are required.
  /// Initialized payload words, including reset baselines, are enumerated.
  String portableExecutionImage() => _executionState.portableExecutionImage();

  /// Restores a compatible text image with matching external clock phases.
  void restorePortableExecutionImage(String text) =>
      _executionState.restorePortableExecutionImage(text);

  /// High if the FIFO is full and cannot accept new writes.
  ///
  /// This signal is in the write clock domain.
  Logic get full => output('full');

  /// High if the FIFO is empty and has no data to read.
  ///
  /// This signal is in the read clock domain.
  Logic get empty => output('empty');

  /// Read data output.
  ///
  /// This is the data that will be read when read enable is asserted.
  /// The data is valid when [empty] is low.
  late final T readData;

  /// The depth of the FIFO (number of entries).
  ///
  /// Must be a power of 2 for proper Gray code pointer wrapping.
  final int depth;

  /// The width of the data being transmitted through the FIFO.
  final int dataWidth;

  /// Number of synchronization stages for CDC.
  ///
  /// Default is 2, which is suitable for most applications.
  final int syncStages;

  /// Optional write-clocked, combinational-read payload backing.
  final RegisterFileFunctor? storageImplementation;

  /// Write clock signal.
  Logic get _writeClk => input('writeClk');

  /// Read clock signal.
  Logic get _readClk => input('readClk');

  /// Write domain reset.
  Logic get _writeReset => input('writeReset');

  /// Read domain reset.
  Logic get _readReset => input('readReset');

  /// Write enable signal (write clock domain).
  Logic get _writeEnable => input('writeEnable');

  /// Read enable signal (read clock domain).
  Logic get _readEnable => input('readEnable');

  /// Write data input (write clock domain).
  late final T _writeData;

  /// Address width for the FIFO memory.
  final int _addrWidth;

  /// Constructs an [AsyncFifo] with the specified parameters.
  ///
  /// - [writeClk]: Clock for the write domain.
  /// - [readClk]: Clock for the read domain.
  /// - [writeReset]: Reset signal for the write domain.
  /// - [readReset]: Reset signal for the read domain.
  /// - [writeEnable]: Write enable signal (active high).
  /// - [writeData]: Data to write into the FIFO.
  /// - [readEnable]: Read enable signal (active high).
  /// - [depth]: Number of entries (a power of two of at least two).
  /// - [syncStages]: Number of synchronizer stages (default: 2).
  ///
  /// Payload ports and memory preserve [T]; CDC pointers remain bit vectors.
  /// Use `AsyncFifo<Logic>` for scalar constant payloads.
  /// [storageImplementation] can select simulation-only software storage;
  /// pointer synchronizers and their clock domains remain unchanged.
  /// [memoryConfiguration] is an alternative shared backing policy.
  AsyncFifo({
    required Logic writeClk,
    required Logic readClk,
    required Logic writeReset,
    required Logic readReset,
    required Logic writeEnable,
    required T writeData,
    required Logic readEnable,
    required this.depth,
    this.syncStages = 2,
    RegisterFileFunctor? storageImplementation,
    MemoryConfiguration? memoryConfiguration,
    super.name = 'async_fifo',
  })  : storageImplementation = resolveRegisterFileImplementation(
            memoryConfiguration: memoryConfiguration,
            implementation: storageImplementation),
        dataWidth = writeData.width,
        _addrWidth = depth.log2Ceil,
        super(
            definitionName: _asyncFifoDefinitionName(
                depth,
                syncStages,
                writeData,
                resolveRegisterFileImplementation(
                    memoryConfiguration: memoryConfiguration,
                    implementation: storageImplementation))) {
    if (depth <= 0) {
      throw RohdHclException('Depth must be at least 1.');
    }

    if (depth & (depth - 1) != 0) {
      throw RohdHclException('Depth must be a power of 2, but got $depth.'
          ' Use depths like 2, 4, 8, 16, 32, etc.');
    }

    // Add inputs
    addInput('writeClk', writeClk);
    addInput('readClk', readClk);
    addInput('writeReset', writeReset);
    addInput('readReset', readReset);
    addInput('writeEnable', writeEnable);
    _writeData = addTypedInput<T>('writeData', writeData);
    addInput('readEnable', readEnable);

    // Add outputs
    readData = addTypedPayloadOutput<T>(this, 'readData', _writeData);
    addOutput('full');
    addOutput('empty');

    _buildLogic();
  }

  /// Builds all the logic for the async FIFO.
  void _buildLogic() {
    // Write domain signals
    final wrAddr = Logic(name: 'wrAddr', width: _addrWidth);
    final wrAddrGray = Logic(name: 'wrAddrGray', width: _addrWidth + 1);
    final wrAddrGrayNext = Logic(name: 'wrAddrGrayNext', width: _addrWidth + 1);

    // Read domain signals
    final rdAddr = Logic(name: 'rdAddr', width: _addrWidth);
    final rdAddrGray = Logic(name: 'rdAddrGray', width: _addrWidth + 1);
    final rdAddrGrayNext = Logic(name: 'rdAddrGrayNext', width: _addrWidth + 1);

    // Synchronized pointers
    final wrAddrGraySync = Logic(name: 'wrAddrGraySync', width: _addrWidth + 1);
    final rdAddrGraySync = Logic(name: 'rdAddrGraySync', width: _addrWidth + 1);

    // Binary to Gray converters for pointers
    // Note: We use (_addrWidth + 1) bits to distinguish full from empty
    final wrPtrBinary = Logic(name: 'wrPtrBinary', width: _addrWidth + 1);
    final rdPtrBinary = Logic(name: 'rdPtrBinary', width: _addrWidth + 1);

    final wrPtrNext = Logic(name: 'wrPtrNext', width: _addrWidth + 1);
    final rdPtrNext = Logic(name: 'rdPtrNext', width: _addrWidth + 1);

    // Only advance pointers on accepted transfers so that writing while full
    // or reading while empty cannot corrupt the pointer state.
    final writeTransfer = (_writeEnable & ~full).named('writeTransfer');
    final readTransfer = (_readEnable & ~empty).named('readTransfer');
    wrPtrNext <= wrPtrBinary + writeTransfer.zeroExtend(_addrWidth + 1);
    rdPtrNext <= rdPtrBinary + readTransfer.zeroExtend(_addrWidth + 1);

    final wrGrayConverter = BinaryToGrayConverter(wrPtrNext);
    final rdGrayConverter = BinaryToGrayConverter(rdPtrNext);

    wrAddrGrayNext <= wrGrayConverter.gray;
    rdAddrGrayNext <= rdGrayConverter.gray;

    // Write pointer logic (in write clock domain)
    Sequential(
      _writeClk,
      reset: _writeReset,
      [
        wrAddrGray < wrAddrGrayNext,
        wrPtrBinary < wrPtrNext,
      ],
    );

    // Extract write address (lower bits of pointer)
    wrAddr <= wrPtrBinary.slice(_addrWidth - 1, 0);

    // Read pointer logic (in read clock domain)
    Sequential(
      _readClk,
      reset: _readReset,
      [
        rdAddrGray < rdAddrGrayNext,
        rdPtrBinary < rdPtrNext,
      ],
    );

    // Extract read address (lower bits of pointer)
    rdAddr <= rdPtrBinary.slice(_addrWidth - 1, 0);

    // Synchronize write pointer to read clock domain
    final wrGraySync = Synchronizer(
      _readClk,
      dataIn: wrAddrGray,
      reset: _readReset,
      stages: syncStages,
      name: 'wrGraySync',
    );
    wrAddrGraySync <= wrGraySync.syncData;

    // Synchronize read pointer to write clock domain
    final rdGraySync = Synchronizer(
      _writeClk,
      dataIn: rdAddrGray,
      reset: _writeReset,
      stages: syncStages,
      name: 'rdGraySync',
    );
    rdAddrGraySync <= rdGraySync.syncData;

    // Empty flag: read domain compares its pointer to synced write pointer
    empty <= rdAddrGray.eq(wrAddrGraySync);

    // Full flag: write domain compares its pointer to synced read pointer
    // Full when MSB differs (indicating wrap) but rest matches
    // For Gray code: check if top 2 bits are inverted and remaining bits match
    final fullCondition = Logic(name: 'fullCondition');

    if (_addrWidth == 1) {
      // Depth two has no lower Gray-code bits to compare.
      fullCondition <=
          wrAddrGray[1].eq(~rdAddrGraySync[1]) &
              wrAddrGray[0].eq(~rdAddrGraySync[0]);
    } else {
      fullCondition <=
          wrAddrGray[_addrWidth].eq(~rdAddrGraySync[_addrWidth]) &
              wrAddrGray[_addrWidth - 1].eq(~rdAddrGraySync[_addrWidth - 1]) &
              wrAddrGray
                  .slice(_addrWidth - 2, 0)
                  .eq(rdAddrGraySync.slice(_addrWidth - 2, 0));
    }

    full <= fullCondition;

    // Create memory storage using RegisterFile (dual-port RAM)
    final wrPort = DataPortInterface<T>.typed(_writeData, _addrWidth);
    final rdPort = DataPortInterface<T>.typed(_writeData, _addrWidth);

    MemoryModel? payloadModel;
    final implementation = storageImplementation;
    if (implementation == null) {
      RegisterFile<T>(
        _writeClk,
        _writeReset,
        [wrPort],
        [rdPort],
        entryCount: depth,
        name: 'asyncFifoMem',
      );
    } else {
      final builtInModel = identical(implementation, registerFileModelFunctor);
      final backing =
          builtInModel ? registerFileBitwiseModelFunctor : implementation;
      final memory = backing(
        clk: _writeClk,
        reset: _writeReset,
        writePorts: [wrPort],
        readPorts: [rdPort],
        entryCount: depth,
        readUnderWrite: RegisterFileReadUnderWrite.readFirst,
        name: 'asyncFifoMem',
      ).memory;
      if (builtInModel && memory is MemoryModel) {
        payloadModel = memory;
      }
    }

    // Write port connections (write domain)
    wrPort.en <= writeTransfer;
    wrPort.addr <= wrAddr;
    wrPort.data <= _writeData;

    // Read port connections (combinational, 0-latency)
    rdPort.en <= Const(1); // Always enable for async read
    rdPort.addr <= rdAddr;
    readData <= rdPort.data;

    _executionState = FifoExecutionState(
      configuration: [
        'asynchronous',
        depth,
        syncStages,
        payloadShapeIdentity(_writeData),
      ],
      payloadShape: _writeData.cloneTyped(),
      payload: payloadModel,
      registers: [
        wrAddrGray.srcConnection!,
        wrPtrBinary.srcConnection!,
        rdAddrGray.srcConnection!,
        rdPtrBinary.srcConnection!,
        for (var i = 0; i < syncStages; i++)
          wrGraySync.output('wrGraySync_stage_$i').srcConnection!,
        for (var i = 0; i < syncStages; i++)
          rdGraySync.output('rdGraySync_stage_$i').srcConnection!,
      ],
      clocks: [_writeClk, _readClk],
    );
  }
}
