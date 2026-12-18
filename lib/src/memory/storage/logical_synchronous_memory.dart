// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// logical_synchronous_memory.dart
// A synchronous memory whose generated implementation is chosen at output.
//
// 2026 December 17
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// What a [LogicalSynchronousMemory] emits in generated SystemVerilog.
enum MemoryOutputView {
  /// Synthesizable RTL: the memory's SRAM implementation when it has one,
  /// and otherwise an inferable array.
  synthesizable,

  /// A synthesizable inferable array for every memory, ignoring SRAM
  /// implementations.
  inferred,

  /// The simulation model. This output is not synthesizable.
  model,
}

/// A synchronous memory that simulates as a sparse model and chooses its
/// generated implementation when output is produced.
///
/// Dart simulation is that of [SynchronousRamModel], so the configured depth
/// does not affect elaboration or simulation. Generated SystemVerilog
/// follows the [MemoryOutputView] of the [MemoryService] for the design, or
/// [MemoryOutputView.synthesizable] without one:
///
/// - A memory without an SRAM implementation emits an inferable array with
///   the same read latency, collision behavior and storage reset.
/// - A memory with an SRAM implementation is elaborated only by
///   [MemoryService.generateSystemVerilog]. Other SystemVerilog generation
///   of such a memory throws, so that a mapped memory is never silently
///   emitted as an array.
///
/// The model enforces the rules of the resolved contract that do not
/// depend on the implementation, in every view but an SRAM implementation's
/// own: it reports an enabled access to an unused address, an access that
/// breaks the promise of [request], and simultaneous writes to one word
/// when the implementation requires them to differ. See
/// [SynchronousRamModel] for the response to each. How a particular SRAM
/// implementation responds to such an access can differ; simulate its
/// `simulationModel` to see that.
/// {@category Memory}
class LogicalSynchronousMemory<LogicType extends Logic>
    extends SynchronousRamModel<LogicType>
    with SystemVerilog
    implements MemoryModelOwner {
  /// The request this memory serves, used to resolve an SRAM implementation.
  final SynchronousMemoryRequest request;

  /// The SRAM implementation for synthesizable output, or null to use the
  /// [MemoryService] default or an inferable array.
  final SynchronousMemoryFunctor? sramFunctor;

  Module? _mapped;

  /// Creates a memory with the given contract.
  ///
  /// [request] defaults to one describing the ports and this contract.
  /// [distinctWriteAddresses] defaults to what [sramFunctor] requires.
  /// With [readClk] and [readReset], reads are sampled on that clock: see
  /// [SynchronousRamModel].
  LogicalSynchronousMemory(
    super.clk,
    super.reset,
    super.writePorts,
    super.readPorts, {
    required super.entryCount,
    super.readLatency,
    super.readUnderWrite,
    super.storageReset = SynchronousMemoryResetBehavior.clearToZero,
    SynchronousMemoryRequest? request,
    this.sramFunctor,
    bool? distinctWriteAddresses,
    super.onViolation,
    super.readClk,
    super.readReset,
    super.name = 'logical_synchronous_memory',
  })  : request = request ??
            SynchronousMemoryRequest.fromPorts(
                writePorts: writePorts,
                readPorts: readPorts,
                entryCount: entryCount,
                readLatency: readLatency,
                readUnderWrite: readUnderWrite,
                requiredResetBehavior: storageReset,
                separateReadClock: readClk != null),
        super(
            definitionPrefix: 'LogicalSynchronousMemory',
            access:
                request?.access ?? const SynchronousMemoryAccess.unrestricted(),
            distinctWriteAddresses: distinctWriteAddresses ??
                sramFunctor?.capabilities.distinctWriteAddresses ??
                false,
            reportUnusedAddresses: true);

  MemoryService? get _service {
    final service = MemoryService.current;
    return service != null && service._owned.contains(this) ? service : null;
  }

  /// The view that generated SystemVerilog uses for this memory.
  MemoryOutputView get outputView =>
      _service?.view ?? MemoryOutputView.synthesizable;

  /// The SRAM implementation that generated SystemVerilog uses, or null for
  /// an inferable array or the model.
  SynchronousMemoryFunctor? get outputSramFunctor =>
      outputView == MemoryOutputView.synthesizable
          ? sramFunctor ?? _service?.sramFunctor
          : null;

  @override
  bool get generatesMemoryModel => outputView == MemoryOutputView.model;

  @override
  DefinitionGenerationType get generatedDefinitionType =>
      outputView == MemoryOutputView.model
          ? DefinitionGenerationType.standard
          : _mapped != null
              ? DefinitionGenerationType.none
              : DefinitionGenerationType.custom;

  @override
  String? definitionVerilog(String definitionType) {
    if (outputView == MemoryOutputView.model) {
      return null;
    }
    if (_mapped != null) {
      return '';
    }
    final sram = outputSramFunctor;
    if (sram != null) {
      throw StateError('Memory $name is mapped to ${sram.identity}. Generate '
          'its SystemVerilog with MemoryService.generateSystemVerilog, or '
          'select MemoryOutputView.inferred or MemoryOutputView.model.');
    }
    return _inferableDefinition(definitionType);
  }

  @override
  String? instantiationVerilog(String instanceType, String instanceName,
          Map<String, String> ports) =>
      _mapped == null
          ? null
          : SystemVerilogSynthesizer.instantiationVerilogFor(
              module: this,
              instanceType: _mapped!.definitionName,
              instanceName: instanceName,
              ports: ports,
              forceStandardInstantiation: true);

  /// Mask segment width of each write port, or null when unmasked.
  List<int?> get _segments => [
        for (final port in wrPorts)
          if (port is MaskedDataPortInterface<LogicType>)
            port.segmentWidth
          else
            null,
      ];

  /// Identifies the geometry and contract an implementation is built for.
  String get _shape => 'D${entryCount}_W${dataWidth}_WP$numWrites'
      '_RP${numReads}_L${readLatency}_U${readUnderWrite.name}'
      '${_segments.map((segment) => '_M${segment ?? 'n'}').join()}'
      '${hasSeparateReadClock ? '_RC' : ''}';

  /// Resolves [sram] and checks that it provides the simulated contract.
  SynchronousMemoryBinding _bind(SynchronousMemoryFunctor sram) {
    final binding = sram.resolve(request);
    final contract = binding.contract;
    if (contract.readLatency != readLatency ||
        contract.writeLatency != 0 ||
        contract.readUnderWrite != readUnderWrite ||
        contract.resetBehavior != storageReset ||
        numWrites > 1 &&
            sram.capabilities.distinctWriteAddresses &&
            !distinctWriteAddresses) {
      throw ArgumentError('Memory implementation ${sram.identity} does not '
          'provide the contract that memory $name simulates (read latency '
          '$readLatency, ${readUnderWrite.name} collisions, '
          '${storageReset.name} storage reset, simultaneous writes to one '
          'word ${distinctWriteAddresses ? 'refused' : 'allowed'}). '
          'Configure the implementation '
          'when constructing the design so that simulation follows its '
          'contract.');
    }
    return binding;
  }

  /// Elaborates the implementation of [binding] on ports like this memory's.
  Module _implement(SynchronousMemoryBinding binding, String definitionName) =>
      _MappedSynchronousMemory([
        for (final port in wrPorts)
          if (port is MaskedDataPortInterface<LogicType>)
            MaskedDataPortInterface<Logic>.typed(port.data, port.addrWidth,
                segmentWidth: port.segmentWidth)
          else
            DataPortInterface<Logic>.typed(port.data, port.addrWidth),
      ], [
        for (final port in rdPorts)
          SynchronousReadDataPortInterface<Logic>.typed(
              port.data, port.addrWidth),
      ], binding,
          definitionName: definitionName,
          separateReadClock: hasSeparateReadClock);

  String _inferableDefinition(String definitionType) {
    if ([...wrPorts, ...rdPorts].any((port) {
      final data = port.data;
      return data is LogicArray && data.numUnpackedDimensions > 0;
    })) {
      throw UnsupportedError('Memory $name has a payload with unpacked '
          'dimensions, which an inferable array does not support.');
    }
    final width = dataWidth;
    final last = readLatency - 1;
    final clears = storageReset == SynchronousMemoryResetBehavior.clearToZero;
    final zero = "{$width{1'b0}}";
    final unknown = "{$width{1'bx}}";
    // What the model reads when no word is read: unwritten or cleared bits.
    final idle = clears ? zero : unknown;
    final partial = BigInt.from(entryCount) < BigInt.one << addrWidth;
    String inRange(String address) =>
        partial ? "($address < $addrWidth'd$entryCount)" : "1'b1";
    String rows(String statement) =>
        '      for (integer row = 0; row < $entryCount; row = row + 1)\n'
        '        $statement';
    // Runs [statement] on the whole word, or on each enabled mask segment,
    // of write [port]. It receives the bit range and its width.
    String segments(
        int port, String Function(String range, int width) statement) {
      final segment = _segments[port];
      return segment == null
          ? statement('', width)
          : 'for (integer lane = 0; lane < ${width ~/ segment}; '
              'lane = lane + 1)\n'
              '          if (wr_mask_$port[lane]) '
              '${statement('[lane*$segment +: $segment]', segment)}';
    }

    final hasWrites = numWrites > 0;
    // As with flop storage, each write merges with the word stored before
    // the edge, so the last of several writes to one word replaces it.
    final replacesWord = numWrites > 1 && !distinctWriteAddresses;
    final holds =
        hasWrites && readUnderWrite == SynchronousRamReadUnderWrite.noChange;
    final bypasses =
        hasWrites && readUnderWrite == SynchronousRamReadUnderWrite.writeFirst;
    // Only simulation shows the unknown bits of an undefined collision.
    final corrupts =
        hasWrites && readUnderWrite == SynchronousRamReadUnderWrite.undefined;

    final declarations = [
      for (final port in inputs.entries)
        'input logic [${port.value.width - 1}:0] ${port.key}',
      for (final port in outputs.entries)
        'output logic [${port.value.width - 1}:0] ${port.key}',
    ];
    final rtl = StringBuffer()
      ..writeln('module $definitionType (${declarations.join(',\n  ')});')
      ..writeln('  logic [${width - 1}:0] words [0:${entryCount - 1}];');

    // Simulation checks the access rules, drops the writes they refuse and
    // returns unknown data for the reads of a cycle that breaks a promise.
    // With a separate read clock, the writes and the reads each have a
    // checker on their own clock.
    final checker = accessChecker;
    final readChecker = readAccessChecker;
    final readReset = hasSeparateReadClock ? 'rd_reset' : 'reset';
    String written(int write) =>
        checker == null ? 'wr_en_$write' : '(wr_en_$write && !blocked_$write)';
    if (checker != null || readChecker != null) {
      List<String> writeChecks() => [
            for (var port = 0; port < numWrites; port++) ...[
              '.wr_en_$port(wr_en_$port)',
              '.wr_addr_$port(wr_addr_$port)',
              '.wr_blocked_$port(blocked_$port)',
            ],
          ];
      List<String> readChecks() => [
            for (var port = 0; port < numReads; port++) ...[
              '.rd_en_$port(rd_en_$port)',
              '.rd_addr_$port(rd_addr_$port)',
            ],
          ];
      if (readChecker != null) {
        rtl.writeln('  wire corrupt;');
      }
      if (checker != null) {
        for (var port = 0; port < numWrites; port++) {
          rtl.writeln('  wire blocked_$port;');
        }
      }
      rtl.writeln('`ifndef SYNTHESIS');
      if (!hasSeparateReadClock) {
        rtl.writeln('  ${checker!.definitionName} access_checker (${[
          '.clk(clk)',
          '.reset(reset)',
          ...writeChecks(),
          ...readChecks(),
          if (readChecker != null) '.rd_corrupt(corrupt)',
        ].join(', ')});');
      } else {
        if (checker != null) {
          rtl.writeln('  ${checker.definitionName} access_checker (${[
            '.clk(clk)',
            '.reset(reset)',
            ...writeChecks(),
          ].join(', ')});');
        }
        if (readChecker != null) {
          rtl.writeln('  ${readChecker.definitionName} read_access_checker (${[
            '.clk(rd_clk)',
            '.reset(rd_reset)',
            ...readChecks(),
            '.rd_corrupt(corrupt)',
          ].join(', ')});');
        }
      }
      rtl.writeln('`else');
      if (readChecker != null) {
        rtl.writeln("  assign corrupt = 1'b0;");
      }
      if (checker != null) {
        for (var port = 0; port < numWrites; port++) {
          rtl.writeln("  assign blocked_$port = 1'b0;");
        }
      }
      rtl.writeln('`endif');
    }
    // Whether a read must return unknown data for a reason known only when
    // it is sampled.
    final unreliable = partial || readChecker != null;
    String reliable(String address) => [
          if (partial) inRange(address),
          if (readChecker != null) '!corrupt',
        ].join(' && ');

    for (var port = 0; port < numReads; port++) {
      final addr = 'rd_addr_$port';
      String collides(int write) =>
          '(${written(write)} && wr_addr_$write == $addr)';
      rtl
        ..writeln('  logic [${width - 1}:0] data_$port [0:$last];')
        ..writeln('  logic [$last:0] valid_$port;')
        ..writeln('  assign rd_valid_$port = valid_$port[$last];');
      if (bypasses || corrupts) {
        // The bits written in this cycle to the word being read.
        if (corrupts) {
          rtl.writeln('`ifndef SYNTHESIS');
        }
        rtl.writeln('  logic [${width - 1}:0] written_$port;');
        if (bypasses) {
          rtl.writeln('  logic [${width - 1}:0] bypass_$port;');
        }
        rtl
          ..writeln('  always @* begin')
          ..writeln('    written_$port = $zero;');
        if (bypasses) {
          rtl.writeln('    bypass_$port = $zero;');
        }
        for (var write = 0; write < numWrites; write++) {
          rtl.writeln('    if (${collides(write)}) begin');
          if (bypasses && replacesWord) {
            rtl
              ..writeln('        written_$port = $zero;')
              ..writeln('        bypass_$port = $zero;');
          }
          rtl
            ..writeln('        ${segments(write, (range, bits) => 'begin '
                "written_$port$range = {$bits{1'b1}};"
                '${bypasses ? ' bypass_$port$range = wr_data_$write$range;' //
                    : ''}'
                ' end')}')
            ..writeln('    end');
        }
        rtl.writeln('  end');
        if (corrupts) {
          rtl.writeln('`endif');
        }
      }
      if (holds) {
        // The held value excludes the unknown data of an unused address.
        rtl
          ..writeln('  logic [$last:0] collided_$port;')
          ..writeln('  logic [$last:0] unused_$port;')
          ..writeln('  logic [${width - 1}:0] previous_$port;')
          ..writeln(
              '  wire [${width - 1}:0] held_$port = collided_$port[$last] '
              '? previous_$port : data_$port[$last];')
          ..writeln('  assign rd_data_$port = '
              '${unreliable ? 'unused_$port[$last] ? $unknown : ' : ''}'
              'held_$port;');
      } else {
        rtl.writeln('  assign rd_data_$port = data_$port[$last];');
      }
    }

    rtl
      ..writeln('  always @(posedge clk) begin')
      ..writeln('`ifndef SYNTHESIS')
      ..writeln("    if (reset !== 1'b0 && reset !== 1'b1)")
      ..writeln(rows("words[row] <= 'x;"))
      ..writeln('`endif');
    if (clears) {
      rtl
        ..writeln('    if (reset)')
        ..writeln(rows("words[row] <= '0;"));
    }
    for (var port = 0; port < numWrites; port++) {
      final addr = 'wr_addr_$port';
      rtl
        ..writeln('`ifndef SYNTHESIS')
        ..writeln("    if (!reset && ${written(port)} !== 1'b0 && "
            "(^$addr) === 1'bx)")
        ..writeln(rows("words[row] <= 'x;"))
        ..writeln('    else')
        ..writeln('`endif')
        ..writeln('    if (!reset && ${inRange(addr)}) begin')
        ..writeln('      if (${written(port)}) begin');
      final masked = _segments[port];
      if (masked != null && replacesWord) {
        // The written segments, and the stored value of the others.
        String merged(int lane) {
          final range = '[${lane * masked} +: $masked]';
          return 'wr_mask_$port[$lane] ? wr_data_$port$range : '
              'words[$addr]$range';
        }

        rtl.writeln('        words[$addr] <= {${[
          for (var lane = width ~/ masked - 1; lane >= 0; lane--) merged(lane),
        ].join(',\n            ')}};');
      } else {
        rtl.writeln('        ${segments(port, (range, _) => //
            'words[$addr]$range <= wr_data_$port$range;')}');
      }
      if (masked case final segment? when !replacesWord) {
        // An unknown mask bit merges the old and written segments.
        rtl
          ..writeln('`ifndef SYNTHESIS')
          ..writeln('        for (integer lane = 0; lane < ${width ~/ segment}'
              '; lane = lane + 1)')
          ..writeln("          if (wr_mask_$port[lane] === 1'bx)")
          ..writeln('            words[$addr][lane*$segment +: $segment] <= '
              'wr_mask_$port[lane] ? wr_data_$port[lane*$segment +: $segment]'
              ' : words[$addr][lane*$segment +: $segment];')
          ..writeln('`endif');
      }
      rtl
        ..writeln('      end')
        ..writeln('`ifndef SYNTHESIS')
        ..writeln("      else if (${written(port)} !== 1'b0) "
            "words[$addr] <= 'x;")
        ..writeln('`endif')
        ..writeln('    end');
    }

    if (hasSeparateReadClock && numReads > 0) {
      // Reads are sampled in their own domain. The array is only read
      // here, so the two blocks do not race.
      rtl
        ..writeln('  end')
        ..writeln('  always @(posedge rd_clk) begin');
    }
    for (var port = 0; port < numReads; port++) {
      final addr = 'rd_addr_$port';
      // The first pipeline stage for the given value of the addressed word.
      String sample(String word) => '      data_$port[0] <= '
          '${holds ? 'rd_en_$port && ${inRange(addr)} ? $word : $idle' //
              : !unreliable //
                  ? 'rd_en_$port ? $word : $idle' //
                  : 'rd_en_$port ? (${reliable(addr)} ? $word : $unknown) '
                      ': $idle'}'
          ';';
      String merged(String replacement) => '((words[$addr] & ~written_$port) | '
          '($replacement & written_$port))';

      rtl
        ..writeln('    if ($readReset) begin')
        ..writeln("      valid_$port <= '0;");
      for (var stage = 0; stage <= last; stage++) {
        rtl.writeln("      data_$port[$stage] <= '0;");
      }
      if (holds) {
        rtl
          ..writeln("      collided_$port <= '0;")
          ..writeln("      unused_$port <= '0;")
          ..writeln("      previous_$port <= '0;");
      }
      rtl
        ..writeln('    end')
        ..writeln('`ifndef SYNTHESIS')
        ..writeln("    else if ($readReset !== 1'b0) begin")
        ..writeln("      valid_$port <= 'x;");
      for (var stage = 0; stage <= last; stage++) {
        rtl.writeln("      data_$port[$stage] <= 'x;");
      }
      rtl
        ..writeln('    end')
        ..writeln('`endif')
        ..writeln('    else begin')
        ..writeln('      valid_$port[0] <= rd_en_$port;');
      if (corrupts) {
        rtl
          ..writeln('`ifndef SYNTHESIS')
          ..writeln(sample(merged(unknown)))
          ..writeln('`else')
          ..writeln(sample('words[$addr]'))
          ..writeln('`endif');
      } else {
        rtl.writeln(sample(bypasses ? merged('bypass_$port') : 'words[$addr]'));
      }
      for (var stage = 1; stage <= last; stage++) {
        rtl
          ..writeln('      valid_$port[$stage] <= valid_$port[${stage - 1}];')
          ..writeln('      data_$port[$stage] <= data_$port[${stage - 1}];');
      }
      if (holds) {
        rtl
          ..writeln('      collided_$port[0] <= rd_en_$port && (${[
            for (var write = 0; write < numWrites; write++)
              '(${written(write)} && wr_addr_$write == $addr)',
          ].join(' || ')});')
          ..writeln('      unused_$port[0] <= '
              '${unreliable ? 'rd_en_$port && !(${reliable(addr)})' : "1'b0"}'
              ';');
        for (var stage = 1; stage <= last; stage++) {
          rtl
            ..writeln('      collided_$port[$stage] <= '
                'collided_$port[${stage - 1}];')
            ..writeln('      unused_$port[$stage] <= '
                'unused_$port[${stage - 1}];');
        }
        rtl.writeln('      previous_$port <= held_$port;');
      }
      rtl.writeln('    end');
    }
    return (rtl..writeln('  end\nendmodule')).toString();
  }
}

/// The implementation of a mapped memory, on ports named like its memory's.
class _MappedSynchronousMemory extends SynchronousMemory<Logic> {
  @override
  final int readLatency;

  _MappedSynchronousMemory(
      List<DataPortInterface<Logic>> writePorts,
      List<SynchronousReadDataPortInterface<Logic>> readPorts,
      SynchronousMemoryBinding binding,
      {required String definitionName,
      required bool separateReadClock})
      : readLatency = binding.contract.readLatency,
        super(Logic(), Logic(), writePorts, readPorts,
            readUnderWrite: binding.contract.readUnderWrite,
            readClk: separateReadClock ? Logic() : null,
            readReset: separateReadClock ? Logic() : null,
            name: 'mapped_memory',
            definitionName: definitionName,
            reserveDefinitionName: true) {
    binding.instantiate(
        clk: clk,
        reset: reset,
        writePorts: wrPorts,
        readPorts: rdPorts.cast<SynchronousReadDataPortInterface<Logic>>(),
        readClk: separateReadClock ? readClk : null,
        readReset: separateReadClock ? readReset : null,
        name: 'memory');
  }
}

/// Defers the choice of a synchronous-memory implementation to output.
///
/// The returned functor accepts and refuses requests as [sramFunctor] does,
/// or as [synchronousRegisterFileFunctor] does without one, and resolves the
/// same contract. It builds a [LogicalSynchronousMemory], which simulates as
/// a sparse model and elaborates [sramFunctor] only when synthesizable
/// output is generated. A request that the model does not cover (a write
/// latency, several banks, or a protected partial write) elaborates the
/// implementation directly.
///
/// The memory reports accesses that break its rules to [onViolation] in
/// Dart simulation, in place of the default of
/// [MemoryAccessViolationReporter].
SynchronousMemoryFunctor logicalSynchronousMemoryFunctor(
    {SynchronousMemoryFunctor? sramFunctor,
    void Function(String message)? onViolation}) {
  final implementation = sramFunctor ?? synchronousRegisterFileFunctor;
  return SynchronousMemoryFunctor(
      identity: implementation.identity,
      capabilities: implementation.capabilities,
      simulationModel: () => implementation.simulationModel,
      resolve: (request) => implementation.resolve(request).contract,
      build: (
          {required clk,
          required reset,
          required writePorts,
          required readPorts,
          required entryCount,
          required readLatency,
          required writeLatency,
          required readUnderWrite,
          required name}) {
        final request = SynchronousMemoryBuildScope.request!;
        if (writeLatency != 0 ||
            request.bankCount != 1 ||
            request.protectedPartialWritePolicy !=
                ProtectedPartialWritePolicy.none) {
          SynchronousMemoryBuildScope.publishContents(implementation
              .resolve(request)
              .instantiate(
                  clk: clk,
                  reset: reset,
                  writePorts: writePorts,
                  readPorts: readPorts,
                  name: name));
          return;
        }
        SynchronousMemoryBuildScope.publishContents(
            LogicalSynchronousMemory<Logic>(clk, reset, writePorts, readPorts,
                    entryCount: entryCount,
                    readLatency: readLatency,
                    readUnderWrite: readUnderWrite,
                    storageReset: implementation.capabilities.resetBehavior,
                    request: request,
                    sramFunctor: sramFunctor,
                    onViolation: onViolation,
                    readClk: SynchronousMemoryBuildScope.readClock,
                    readReset: SynchronousMemoryBuildScope.readReset,
                    name: name)
                .contents);
      });
}

/// Design-wide control of memory output and contents.
///
/// A service finds every [LogicalSynchronousMemory] in a built design. While
/// it is the registered [current] service, its [view] and default
/// [sramFunctor] apply to all SystemVerilog generated for that design,
/// including `dumpSystemVerilog`. Constructing the design does not change:
/// only the output does.
///
/// ```dart
/// await design.build();
/// // Simulate: every memory is a sparse model.
/// final memories = MemoryService(design);
/// final rtl = await memories.generateSystemVerilog();
/// ```
/// {@category Memory}
class MemoryService implements ModuleService {
  /// The most recently registered service, or null.
  static MemoryService? get current =>
      ModuleServices.instance.lookup<MemoryService>();

  @override
  final Module module;

  /// What every memory in [module] emits.
  final MemoryOutputView view;

  /// The SRAM implementation for memories constructed without one.
  final SynchronousMemoryFunctor? sramFunctor;

  /// The memories in [module] by hierarchical instance name.
  late final Map<String, LogicalSynchronousMemory> memories;

  late final Set<LogicalSynchronousMemory> _owned = Set.identity()
    ..addAll(memories.values);

  /// Finds the memories in a built [module].
  ///
  /// Set [register] to false to keep the service from applying to output
  /// generated outside it.
  MemoryService(this.module,
      {this.view = MemoryOutputView.synthesizable,
      this.sramFunctor,
      bool register = true}) {
    if (!module.hasBuilt) {
      throw ModuleNotBuiltException(module);
    }
    final found = <String, LogicalSynchronousMemory>{};
    final pending = [(module, '')];
    while (pending.isNotEmpty) {
      final (parent, path) = pending.removeLast();
      for (final child in parent.subModules) {
        final name = '$path${child.uniqueInstanceName}';
        if (child is LogicalSynchronousMemory) {
          found[name] = child;
        } else {
          pending.add((child, '$name.'));
        }
      }
    }
    memories = Map.unmodifiable(found);
    if (register) {
      ModuleServices.instance.register<MemoryService>(this);
    }
  }

  /// Generates SystemVerilog for [module] with this service's [view].
  ///
  /// Each distinct SRAM implementation is elaborated here, emitted once and
  /// then released, so a design that is only simulated never elaborates it.
  Future<String> generateSystemVerilog(
      {SystemVerilogSynthesizerConfiguration configuration =
          const SystemVerilogSynthesizerConfiguration()}) async {
    final implementations = <LogicalSynchronousMemory, Module>{};
    final built = <SynchronousMemoryFunctor, Map<String, Module>>{};
    final names = <String, int>{};
    if (view == MemoryOutputView.synthesizable) {
      for (final memory in memories.values) {
        final sram = memory.sramFunctor ?? sramFunctor;
        if (sram == null) {
          continue;
        }
        final binding = memory._bind(sram);
        final shape = '${memory._shape}_${memory.request.access}';
        final sameFunctor = built.putIfAbsent(sram, Map.new);
        var implementation = sameFunctor[shape];
        if (implementation == null) {
          final base = '${sram.identity}_${memory._shape}';
          final count =
              names.update(base, (count) => count + 1, ifAbsent: () => 0);
          implementation = sameFunctor[shape] =
              memory._implement(binding, count == 0 ? base : '${base}_$count');
          await implementation.build();
        }
        implementations[memory] = implementation;
      }
    }

    // Generation is synchronous, so no other output sees the attachment.
    return _whileCurrent<String>(() {
      try {
        for (final MapEntry(key: memory, value: implementation)
            in implementations.entries) {
          memory._mapped = implementation;
        }
        return SynthBuilder.multi([module, ...implementations.values.toSet()],
                SystemVerilogSynthesizer(configuration: configuration))
            .getSynthFileContents()
            .map((file) => file.contents)
            .join(SystemVerilogService.moduleSeparator);
      } finally {
        for (final memory in implementations.keys) {
          memory._mapped = null;
        }
      }
    });
  }

  /// Runs synchronous [generate] with this as the [current] service.
  T _whileCurrent<T>(T Function() generate) {
    final previous = current;
    ModuleServices.instance.register<MemoryService>(this);
    try {
      return generate();
    } finally {
      if (previous == null) {
        ModuleServices.instance.unregister<MemoryService>();
      } else {
        ModuleServices.instance.register<MemoryService>(previous);
      }
    }
  }

  /// Generates two-state SystemC for [module] with each memory as a model.
  ///
  /// [select] chooses further modules to replace with their models.
  /// Synthesizable SystemC memories are not available, so [view] must be
  /// [MemoryOutputView.model].
  ModelSystemCHierarchy generateSystemC(
      {ModelSystemCSelector? select,
      SystemCUnknownOutputPolicy unknownOutputs =
          SystemCUnknownOutputPolicy.error}) {
    if (view != MemoryOutputView.model) {
      throw UnsupportedError('Synthesizable SystemC memories are not '
          'available. Use MemoryOutputView.model for SystemC.');
    }
    // A two-clock memory has no single model: its storage is the leaf, and
    // the read-clock flops around it are generated as structure.
    return _whileCurrent(() => generateModelSystemCHierarchy(module,
        select: (module) =>
            (module is LogicalSynchronousMemory
                ? !module.hasSeparateReadClock
                : module is MemoryModel &&
                    module.parent is LogicalSynchronousMemory) ||
            (select?.call(module) ?? false),
        unknownOutputs: unknownOutputs));
  }

  /// The logical contents of every memory, by hierarchical instance name.
  Map<String, SynchronousRamContentsImage> snapshot() => {
        for (final MapEntry(key: name, value: memory) in memories.entries)
          name: memory.contents.snapshot(),
      };

  /// Restores the memories named in [images]; other memories are unchanged.
  void restore(Map<String, SynchronousRamContentsImage> images) {
    final unknown = images.keys.where((name) => !memories.containsKey(name));
    if (unknown.isNotEmpty) {
      throw ArgumentError('No memory named ${unknown.join(', ')}.');
    }
    for (final MapEntry(key: name, value: image) in images.entries) {
      memories[name]!.contents.restore(image);
    }
  }

  @override
  Map<String, Object?> toJson() => {
        'view': view.name,
        'memories': [
          for (final MapEntry(key: name, value: memory) in memories.entries)
            {
              'name': name,
              'entryCount': memory.entryCount,
              'dataWidth': memory.dataWidth,
              'writePorts': memory.numWrites,
              'readPorts': memory.numReads,
              'readLatency': memory.readLatency,
              'readUnderWrite': memory.readUnderWrite.name,
              'storageReset': memory.storageReset.name,
              if (memory.hasSeparateReadClock) 'separateReadClock': true,
              'implementation': switch (view) {
                MemoryOutputView.model => 'model',
                MemoryOutputView.inferred => 'inferred',
                MemoryOutputView.synthesizable =>
                  (memory.sramFunctor ?? sramFunctor)?.identity ?? 'inferred',
              },
            },
        ],
      };
}
