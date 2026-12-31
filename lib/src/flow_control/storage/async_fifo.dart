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
import 'package:rohd_vf/rohd_vf.dart' as vf;

export 'fifo_execution_state.dart' show FifoExecutionImage;

/// How the payload is stored: with a read latency in a synchronous memory,
/// or read combinationally from flops or `implementation`.
typedef _AsyncFifoStorage = ({
  int? readLatency,
  RegisterFileFunctor? implementation
});

/// Whether [configuration] asks for its SRAM as the generated storage.
bool _namesSram(MemoryConfiguration configuration) =>
    configuration.backing == MemoryBacking.sram ||
    configuration.backing == MemoryBacking.automatic &&
        configuration.sramFunctor != null;

/// Payload bits above which a FIFO that keeps its flops, because the SRAM
/// in scope cannot hold its payload, warns.
const _largeFlopPayloadBits = 20000;

void _warn(String message) {
  if (vf.Test.instance case final test?) {
    test.logger.warning(message);
  } else {
    // Keep the warning visible without a configured logger.
    // ignore: avoid_print
    print('WARNING: $message');
  }
}

/// Whether the SRAM of the configuration in scope can hold the payload,
/// read one cycle after a request on a separate read clock.
///
/// Warns when it cannot and the flops that then hold the payload are many.
bool _scopedSramServes(int depth, int dataWidth, String name) {
  final scoped = MemoryConfigurationScope.current;
  if (!_namesSram(scoped) || depth < 2) {
    return false;
  }
  try {
    // The functor's own refusal names the reason.
    scoped.functor.resolve(SynchronousMemoryRequest(
        dataWidth: dataWidth,
        addrWidth: depth.log2Ceil,
        entryCount: depth,
        writePortCount: 1,
        readPortCount: 1,
        maskedWritePorts: const [false],
        readLatency: 1,
        readUnderWrite: SynchronousRamReadUnderWrite.undefined,
        separateReadClock: true));
    return true;
  } on Object catch (error) {
    // The SRAM refuses the request: it has one clock, or not this geometry.
    if (error is! ArgumentError) {
      rethrow;
    }
    final bits = depth * dataWidth;
    if (bits > _largeFlopPayloadBits) {
      _warn('AsyncFifo $name keeps its $depth x $dataWidth payload in $bits '
          'flops, because the SRAM in scope cannot hold it on two clocks: '
          '${error.message} Map the SRAM to this geometry, for example with '
          'an AutomaticMemoryMapper, or give the FIFO '
          'MemoryConfiguration(backing: MemoryBacking.flop) to choose flops.');
    }
    return false;
  }
}

/// Selects synchronous storage when a latency is requested, when
/// [configuration] explicitly names an SRAM, or when no storage is chosen
/// and the SRAM of the configuration in scope can hold the payload.
_AsyncFifoStorage _resolveStorage(MemoryConfiguration? configuration,
    int? readLatency, RegisterFileFunctor? implementation,
    {required int depth, required int dataWidth, required String name}) {
  final namesSram = configuration != null
      ? _namesSram(configuration)
      : implementation == null &&
          readLatency == null &&
          _scopedSramServes(depth, dataWidth, name);
  if (readLatency == null && !namesSram) {
    return (
      readLatency: null,
      implementation: resolveRegisterFileImplementation(
          memoryConfiguration: configuration, implementation: implementation),
    );
  }
  if (implementation != null) {
    throw ArgumentError('A register-file functor reads combinationally and '
        'cannot provide synchronous payload storage.');
  }
  if (readLatency != null && readLatency < 1) {
    throw ArgumentError.value(
        readLatency, 'storageReadLatency', 'Must be positive.');
  }
  return (readLatency: readLatency ?? 1, implementation: null);
}

String _asyncFifoDefinitionName(int depth, int syncStages, Logic payload,
    _AsyncFifoStorage storage, MemoryConfiguration? memoryConfiguration) {
  final suffix = storage.readLatency != null
      ? '_L${storage.readLatency}_'
          '${resolveMemoryConfiguration(memoryConfiguration) //
              .implementationIdentity}'
      : storage.implementation == null
          ? ''
          : '_S${storage.implementation!.identity}';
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

  /// Read latency of synchronous payload storage in read-clock cycles, or
  /// null when the payload is read combinationally.
  final int? storageReadLatency;

  /// The memory configuration given to this FIFO, or null to use the
  /// configuration in scope.
  final MemoryConfiguration? _memoryConfiguration;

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
  ///
  /// By default the payload is held in flops that are read combinationally.
  /// It is instead held in a synchronous memory, written on [writeClk] and
  /// read on [readClk], when [memoryConfiguration] names an SRAM or when
  /// [storageReadLatency] is given. The memory is built by
  /// [memoryConfiguration], or without one by the configuration in scope,
  /// which must support a separate read clock. [storageReadLatency] is its
  /// read latency in read-clock cycles and defaults to one.
  ///
  /// A FIFO given none of these arguments also uses the SRAM of the
  /// configuration in scope, when that SRAM can hold the payload with a
  /// separate read clock and a read latency of one, and keeps its flops
  /// when it cannot. [storageReadLatency] reports the choice. Keeping more
  /// than 20,000 payload bits in flops for that reason is reported as a
  /// warning, to the active ROHD-VF test or otherwise printed.
  ///
  /// With synchronous storage the interface is unchanged: [readData] is the
  /// head while [empty] is low. Words are read ahead into
  /// `storageReadLatency + 1` output entries, so a word reaches [readData]
  /// that many read-clock cycles later than with flops, and a slot is freed
  /// for the writer only when its word is taken with [readEnable].
  AsyncFifo({
    required Logic writeClk,
    required Logic readClk,
    required Logic writeReset,
    required Logic readReset,
    required Logic writeEnable,
    required T writeData,
    required Logic readEnable,
    required int depth,
    int syncStages = 2,
    RegisterFileFunctor? storageImplementation,
    MemoryConfiguration? memoryConfiguration,
    int? storageReadLatency,
    String name = 'async_fifo',
  }) : this._(
          writeClk: writeClk,
          readClk: readClk,
          writeReset: writeReset,
          readReset: readReset,
          writeEnable: writeEnable,
          writeData: writeData,
          readEnable: readEnable,
          depth: depth,
          syncStages: syncStages,
          memoryConfiguration: memoryConfiguration,
          storage: _resolveStorage(
              memoryConfiguration, storageReadLatency, storageImplementation,
              depth: depth, dataWidth: writeData.width, name: name),
          name: name,
        );

  AsyncFifo._({
    required Logic writeClk,
    required Logic readClk,
    required Logic writeReset,
    required Logic readReset,
    required Logic writeEnable,
    required T writeData,
    required Logic readEnable,
    required this.depth,
    required this.syncStages,
    required MemoryConfiguration? memoryConfiguration,
    required _AsyncFifoStorage storage,
    required super.name,
  })  : storageReadLatency = storage.readLatency,
        storageImplementation = storage.implementation,
        _memoryConfiguration = memoryConfiguration,
        dataWidth = writeData.width,
        _addrWidth = depth.log2Ceil,
        super(
            definitionName: _asyncFifoDefinitionName(
                depth, syncStages, writeData, storage, memoryConfiguration)) {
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

    // Empty flag: read domain compares its pointer to synced write pointer.
    // Synchronous storage instead offers the words it has read ahead.
    if (storageReadLatency == null) {
      empty <= rdAddrGray.eq(wrAddrGraySync);
    }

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
    final fetchRegisters = <Logic>[];
    if (storageReadLatency case final latency?) {
      // Words are read ahead of the consumer. A read is issued for the next
      // written word only when an output entry is reserved for its response,
      // and the entry is retired when the consumer takes the word.
      final fetchPtrBinary =
          Logic(name: 'fetchPtrBinary', width: _addrWidth + 1);
      final fetchAddrGray = Logic(name: 'fetchAddrGray', width: _addrWidth + 1);
      final tracker = FixedLatencyTracker(
        clk: _readClk,
        reset: _readReset,
        request: ~fetchAddrGray.eq(wrAddrGraySync),
        retire: readTransfer,
        latency: latency,
        initiationInterval: 1,
        capacity: latency + 1,
        name: 'fetchTracker',
      );
      final fetch = tracker.accepted.named('fetch');
      final fetchPtrNext = (fetchPtrBinary + fetch.zeroExtend(_addrWidth + 1))
          .named('fetchPtrNext');
      Sequential(
        _readClk,
        reset: _readReset,
        [
          fetchAddrGray < BinaryToGrayConverter(fetchPtrNext).gray,
          fetchPtrBinary < fetchPtrNext,
        ],
      );
      fetchRegisters
        ..add(fetchAddrGray.srcConnection!)
        ..add(fetchPtrBinary.srcConnection!);

      // The read pointer that the write domain sees advances only when a
      // word is taken, so a word is not overwritten while it is being read
      // or waiting at the output.
      final fetchPort =
          SynchronousReadDataPortInterface<T>.typed(_writeData, _addrWidth)
            ..en.gets(fetch)
            ..addr.gets(fetchPtrBinary.slice(_addrWidth - 1, 0));
      configuredSynchronousMemory(
        _writeClk,
        _writeReset,
        [wrPort],
        [fetchPort],
        entryCount: depth,
        readLatency: latency,
        memoryConfiguration: _memoryConfiguration,
        readClk: _readClk,
        readReset: _readReset,
        name: 'asyncFifoMem',
      );

      final fetched = ReadyValidInterface<T>(cloneTypedPayload(_writeData))
        ..valid.gets(fetchPort.valid)
        ..data.gets(fetchPort.data);
      final head = ReadyValidInterface<T>(cloneTypedPayload(_writeData))
        ..ready.gets(_readEnable);
      ReadyValidQueue<T>(
        clk: _readClk,
        reset: _readReset,
        upstream: fetched,
        downstream: head,
        depth: latency + 1,
        // A ring offers a word in the cycle after its response.
        storage: ReadyValidQueueStorage.ring,
        name: 'fetchedWords',
      );
      empty <= ~head.valid;
      readData <= head.data;
    } else if (implementation == null) {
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

    if (storageReadLatency == null) {
      // Read port connections (combinational, 0-latency)
      rdPort.en <= Const(1); // Always enable for async read
      rdPort.addr <= rdAddr;
      readData <= rdPort.data;
    }

    _executionState = FifoExecutionState(
      configuration: [
        'asynchronous',
        depth,
        syncStages,
        payloadShapeIdentity(_writeData),
        if (storageReadLatency != null) 'synchronous $storageReadLatency',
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
        ...fetchRegisters,
      ],
      clocks: [_writeClk, _readClk],
    );
  }
}
