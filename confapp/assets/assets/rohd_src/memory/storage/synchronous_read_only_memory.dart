// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_read_only_memory.dart
// Synchronous read-only memory with constant, model, and external backings.
//
// 2026 October 9
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// A synchronous, read-only word memory.
///
/// The backing comes from `memoryConfiguration`, or the active
/// [MemoryConfigurationScope]. [MemoryBacking.flop] (and the automatic
/// default) embeds the initial words in generated RTL as a constant ROM.
/// [MemoryBacking.model] keeps them in a register-file [MemoryModel] behind
/// the same read pipeline. Supplying `externalDefinitionName` selects
/// [MemoryBacking.sram]: an external ROM or preinitialized SRAM wrapper, which
/// typically loads its contents through an `INIT_FILE` external parameter. An
/// explicit SRAM configuration requires that name, and an explicit flop or
/// model configuration cannot be combined with it; a scoped SRAM backing
/// without a name keeps the constant ROM.
///
/// Word and address widths come from [readPorts], whose payloads must share one
/// declared schema. `initialWords` are packed word values.
class SynchronousReadOnlyMemory<LogicType extends Logic> extends Module {
  /// Width of each ROM word.
  final int dataWidth;

  /// Width of a ROM word address.
  final int addrWidth;

  /// Number of addressable ROM words.
  final int entryCount;

  /// Request-to-response latency in clock cycles.
  final int readLatency;

  /// Resolved backing: [MemoryBacking.flop], [MemoryBacking.model], or
  /// [MemoryBacking.sram].
  final MemoryBacking backing;

  /// Connected read request/response ports.
  late final List<SynchronousReadDataPortInterface<LogicType>> readPorts;

  /// Creates a synchronous ROM with one or more independent read ports.
  SynchronousReadOnlyMemory({
    required Logic clk,
    required Logic reset,
    required List<SynchronousReadDataPortInterface<LogicType>> readPorts,
    required this.entryCount,
    required List<int> initialWords,
    this.readLatency = 1,
    MemoryConfiguration? memoryConfiguration,
    String? externalDefinitionName,
    Map<String, String>? externalParameters,
    super.name = 'synchronous_read_only_memory',
  })  : dataWidth = readPorts.isEmpty ? 0 : readPorts.first.dataWidth,
        addrWidth = readPorts.isEmpty ? 0 : readPorts.first.addrWidth,
        backing = _resolveBacking(memoryConfiguration, externalDefinitionName),
        super(
          definitionName: 'SynchronousReadOnlyMemory'
              '_R${readPorts.length}'
              '_D$entryCount'
              '_W${readPorts.isEmpty ? 0 : readPorts.first.dataWidth}'
              '_A${readPorts.isEmpty ? 0 : readPorts.first.addrWidth}'
              '_L$readLatency'
              '_B${_resolveBacking(
            memoryConfiguration,
            externalDefinitionName,
          ).name}',
        ) {
    if (readPorts.isEmpty) {
      throw ArgumentError('A ROM requires at least one read port.');
    }
    if (entryCount < 1 || dataWidth < 1 || addrWidth < 1 || readLatency < 1) {
      throw ArgumentError('ROM geometry and latency must be positive.');
    }
    if ((BigInt.one << addrWidth) < BigInt.from(entryCount)) {
      throw ArgumentError('Address width cannot represent ROM entry count.');
    }
    if (readPorts.any((port) => port.addrWidth != addrWidth)) {
      throw ArgumentError('All ROM ports must have matching address widths.');
    }
    if (!rohdPayloadsCompatible(readPorts.map((port) => port.data))) {
      throw ArgumentError('All ROM ports must share one payload schema.');
    }
    if (initialWords.length > entryCount) {
      throw ArgumentError.value(
        initialWords,
        'initialWords',
        'Cannot exceed ROM entry count.',
      );
    }
    final maximumWord = (BigInt.one << dataWidth) - BigInt.one;
    if (initialWords.any(
      (word) => word < 0 || BigInt.from(word) > maximumWord,
    )) {
      throw ArgumentError.value(
        initialWords,
        'initialWords',
        'Words must be unsigned values of dataWidth bits.',
      );
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.readPorts = [
      for (var index = 0; index < readPorts.length; index++)
        addInterface<SynchronousReadDataPortInterface<LogicType>,
            DataPortGroup>(
          readPorts[index],
          inputTags: {DataPortGroup.control},
          outputTags: {DataPortGroup.data},
          uniquify: (original) => 'read_${index}_$original',
        ),
    ];
    switch (backing) {
      case MemoryBacking.flop || MemoryBacking.automatic:
        _buildPipeline(
            localClk,
            localReset,
            _constantWords([
              ...initialWords,
              ...List<int>.filled(entryCount - initialWords.length, 0)
            ]));
      case MemoryBacking.model:
        _buildPipeline(
            localClk, localReset, _modelWords(localClk, initialWords));
      case MemoryBacking.sram:
        _ExternalSynchronousReadOnlyMemory(
          clk: localClk,
          reset: localReset,
          readPorts: this.readPorts,
          entryCount: entryCount,
          dataWidth: dataWidth,
          addrWidth: addrWidth,
          readLatency: readLatency,
          definitionName: externalDefinitionName!,
          parameters: externalParameters,
          name: '${name}_external',
        );
    }
  }

  static MemoryBacking _resolveBacking(
      MemoryConfiguration? configuration, String? externalDefinitionName) {
    if (externalDefinitionName != null) {
      if (configuration != null &&
          configuration.backing != MemoryBacking.sram &&
          configuration.backing != MemoryBacking.automatic) {
        throw ArgumentError('externalDefinitionName selects an SRAM backing.');
      }
      return MemoryBacking.sram;
    }
    final backing = resolveMemoryConfiguration(configuration).backing;
    if (backing == MemoryBacking.sram) {
      if (configuration != null) {
        throw ArgumentError(
            'An SRAM ROM backing requires externalDefinitionName.');
      }
      return MemoryBacking.flop;
    }
    return backing == MemoryBacking.automatic ? MemoryBacking.flop : backing;
  }

  /// Combinationally selects each port's word from constant contents.
  List<Logic> _constantWords(List<int> words) => [
        for (var port = 0; port < readPorts.length; port++)
          _constantWord(readPorts[port].addr, words, port),
      ];

  Logic _constantWord(Logic address, List<int> words, int port) {
    final requestedData = Logic(
      name: '${name}_read_${port}_requested_data',
      width: dataWidth,
    );
    Combinational([
      Case(
        address,
        [
          for (var entry = 0; entry < entryCount; entry++)
            CaseItem(
              Const(entry, width: addrWidth),
              [requestedData < Const(words[entry], width: dataWidth)],
            ),
        ],
        defaultItem: [requestedData < Const(0, width: dataWidth)],
      ),
    ]);
    return requestedData;
  }

  /// Reads each port's word from a register-file model holding [words] from
  /// power-on and after reset.
  List<Logic> _modelWords(Logic clk, List<int> words) {
    final contents = [
      for (var entry = 0; entry < entryCount; entry++)
        LogicValue.ofInt(entry < words.length ? words[entry] : 0, dataWidth),
    ];
    final storagePorts = [
      for (var port = 0; port < readPorts.length; port++)
        DataPortInterface(dataWidth, addrWidth)
          ..en.gets(Const(1))
          ..addr.gets(readPorts[port].addr),
    ];
    // The contents never change, so reset only affects the read pipeline.
    MemoryModel<Logic>.registerFile(
      clk,
      Const(0),
      const [],
      storagePorts,
      entryCount: entryCount,
      resetValues: contents,
      initialValues: contents,
      name: '${name}_contents',
    );
    return [for (final port in storagePorts) port.data];
  }

  /// Registers each requested word and enable through the read latency.
  void _buildPipeline(Logic clk, Logic reset, List<Logic> requestedWords) {
    for (var port = 0; port < readPorts.length; port++) {
      final read = readPorts[port];
      var responseData = requestedWords[port];
      var responseValid = read.en;
      for (var cycle = 0; cycle < readLatency; cycle++) {
        responseData = flop(clk, responseData, reset: reset);
        responseValid = flop(clk, responseValid, reset: reset);
      }
      read.data <= responseData;
      read.valid <= responseValid;
    }
  }
}

/// An external synchronous ROM or preinitialized SRAM wrapper.
class _ExternalSynchronousReadOnlyMemory extends ExternalSystemVerilogModule {
  _ExternalSynchronousReadOnlyMemory({
    required Logic clk,
    required Logic reset,
    required List<SynchronousReadDataPortInterface> readPorts,
    required int entryCount,
    required int dataWidth,
    required int addrWidth,
    required int readLatency,
    required super.definitionName,
    Map<String, String>? parameters,
    super.name,
  }) : super(
          parameters: {
            'DEPTH': '$entryCount',
            'WIDTH': '$dataWidth',
            'ADDR_WIDTH': '$addrWidth',
            'READ_PORTS': '${readPorts.length}',
            'READ_LATENCY': '$readLatency',
            ...?parameters,
          },
        ) {
    addInput('clk', clk);
    addInput('reset', reset);
    for (var index = 0; index < readPorts.length; index++) {
      addInterface<SynchronousReadDataPortInterface, DataPortGroup>(
        readPorts[index],
        inputTags: {DataPortGroup.control},
        outputTags: {DataPortGroup.data},
        uniquify: (original) => 'read_${index}_$original',
      );
    }
  }
}
