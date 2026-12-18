// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_memory_implementation_miter_test.dart
// Compares every implementation of one synchronous memory on every backend.
//
// 2026 December 17
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart';
import 'package:test/test.dart';

import '../backend_miter_utils.dart';

const _readFirst = SynchronousRamReadUnderWrite.readFirst;

/// The geometry and ports of a memory under comparison. Every memory has
/// masked writes and a read latency of two cycles.
class _Shape {
  final int entryCount;
  final int addrWidth;
  final int dataWidth;
  final int segmentWidth;

  /// The number of write ports, and of read ports.
  final int ports;

  const _Shape(
      {required this.entryCount,
      required this.addrWidth,
      required this.dataWidth,
      required this.segmentWidth,
      required this.ports});
}

/// 16 words of 16 bits with byte masks, on two write and two read ports.
const _multiPort = _Shape(
    entryCount: 16, addrWidth: 4, dataWidth: 16, segmentWidth: 8, ports: 2);

/// Six words of 20 bits with nibble masks, on one write and one read port.
///
/// Neither dimension is a multiple of a 4 x 8 macro: the memory needs two
/// depth tiles of three width slices, with a short last tile and slice.
const _uneven = _Shape(
    entryCount: 6, addrWidth: 3, dataWidth: 20, segmentWidth: 4, ports: 1);

/// One way of building the memory, and the backends that can run it.
class _Implementation {
  final String name;
  final MemoryConfiguration configuration;

  /// Whether the elaborated memory has Dart simulation behavior.
  final bool simulates;

  /// SystemVerilog to replay: `dumpSystemVerilog` for null, and otherwise a
  /// [MemoryService] with the view.
  final List<MemoryOutputView?> verilog;

  /// Behavioral leaves of a SystemC hierarchy that is otherwise structural,
  /// or null to skip SystemC.
  final ModelSystemCSelector? leaves;

  /// Whether SystemC comes from a [MemoryService] with the model view.
  final bool modelSystemC;

  /// Checks that the elaborated hierarchy is the one this row names.
  final void Function(Module built)? verify;

  const _Implementation(this.name, this.configuration,
      {this.simulates = true,
      this.verilog = const [null],
      this.leaves,
      this.modelSystemC = false,
      this.verify});
}

/// A flop-backed 1R1W memory limited like a macro of up to 4 x 8.
///
/// With [fixed], it has nibble masks and is exactly 4 x 8, as a macro of one
/// size is; otherwise it has no masks.
SynchronousMemoryFunctor _flopMacro({required bool fixed}) =>
    SynchronousMemoryFunctor(
        identity: fixed ? 'flop_macro4x8' : 'flop_macro',
        capabilities: SynchronousMemoryCapabilities(
            supportsMaskedWrites: fixed,
            maskSegmentWidth: fixed ? 4 : null,
            supportedReadUnderWrite: {_readFirst},
            resetBehavior: SynchronousMemoryResetBehavior.clearToZero,
            implementationKind:
                SynchronousMemoryImplementationKind.synthesizable,
            minimumWritePorts: 1,
            maximumWritePorts: 1,
            minimumReadPorts: 1,
            maximumReadPorts: 1,
            minimumEntryCount: fixed ? 4 : 1,
            maximumEntryCount: 4,
            minimumDataWidth: fixed ? 8 : 1,
            maximumDataWidth: 8,
            maximumReadLatency: 1),
        build: (
                {required clk,
                required reset,
                required writePorts,
                required readPorts,
                required entryCount,
                required readLatency,
                required writeLatency,
                required readUnderWrite,
                required name}) =>
            SynchronousRegisterFile(clk, reset, writePorts, readPorts,
                entryCount: entryCount, readLatency: readLatency, name: name));

/// An external 4 x 8 1R1W macro without a reset or a valid output, and
/// with nibble masks when [masked].
SynchronousMemoryFunctor _sramMacro({required bool masked}) =>
    externalSynchronousRamFunctor(
      definitionName: masked ? 'macro4x8m' : 'macro4x8',
      minimumEntryCount: 4,
      maximumEntryCount: 4,
      minimumDataWidth: 8,
      maximumDataWidth: 8,
      maximumReadLatency: 1,
      maskSegmentWidth: masked ? 4 : null,
      supportedReadUnderWrite: {_readFirst},
      portPins: Sram1R1WPins(
        readClock: 'CK',
        writeClock: 'CK',
        readAddress: 'RA',
        writeAddress: 'WA',
        readData: 'Q',
        writeData: 'D',
        readEnable: const SramControlPin('REN', activeLow: true),
        writeEnable: const SramControlPin('WEN', activeLow: true),
        writeMask: masked ? const SramControlPin('BEN') : null,
      ),
    );

/// An external 16 x 16 macro with two read/write ports and byte masks.
final _dualPortMacro = externalTrueDualPortRamFunctor(
  definitionName: 'macro2rw16x16',
  minimumEntryCount: 16,
  maximumEntryCount: 16,
  minimumDataWidth: 16,
  maximumDataWidth: 16,
  minimumReadLatency: 2,
  maximumReadLatency: 2,
  maskSegmentWidth: 8,
  supportedReadUnderWrite: {_readFirst},
  clockPin: null,
  resetPin: null,
  portPins: [
    for (final port in ['A', 'B'])
      SramReadWritePins(
          clock: 'CLK$port',
          address: 'ADDR$port',
          writeData: 'DIN$port',
          readData: 'DOUT$port',
          enable: SramControlPin('CEN${port}N', activeLow: true),
          writeEnable: SramControlPin('WEN${port}N', activeLow: true),
          writeMask: SramControlPin('MASK${port}N', activeLow: true)),
  ],
);

String _dualPortPins(String port) =>
    'input logic CLK$port, CEN${port}N, WEN${port}N, '
    'input logic [3:0] ADDR$port, input logic [1:0] MASK${port}N, '
    'input logic [15:0] DIN$port, output logic [15:0] DOUT$port';

String _dualPortLogic(String port) => '''
  logic [15:0] q$port;
  always @(posedge CLK$port) begin
    if (!CEN${port}N) begin
      if (!WEN${port}N) begin
        for (int lane = 0; lane < 2; lane++)
          if (!MASK${port}N[lane])
            words[ADDR$port][lane*8 +: 8] <= DIN$port[lane*8 +: 8];
      end else q$port <= words[ADDR$port];
    end
    DOUT$port <= q$port;
  end''';

/// Stand-ins for the macros that a target flow would supply.
final _macroVerilog = '''
module macro4x8(input logic CK, REN, WEN, input logic [1:0] RA, WA,
  input logic [7:0] D, output logic [7:0] Q);
  logic [7:0] words [0:3];
  always @(posedge CK) begin
    if (!REN) Q <= words[RA];
    if (!WEN) words[WA] <= D;
  end
endmodule

module macro4x8m(input logic CK, REN, WEN, input logic [1:0] RA, WA, BEN,
  input logic [7:0] D, output logic [7:0] Q);
  logic [7:0] words [0:3];
  always @(posedge CK) begin
    if (!REN) Q <= words[RA];
    if (!WEN && BEN[0]) words[WA][3:0] <= D[3:0];
    if (!WEN && BEN[1]) words[WA][7:4] <= D[7:4];
  end
endmodule

module macro2rw16x16(${_dualPortPins('A')},
  ${_dualPortPins('B')});
  logic [15:0] words [0:15];
${_dualPortLogic('A')}
${_dualPortLogic('B')}
endmodule
''';

/// The memory, built as its configuration selects.
///
/// With two ports of a kind, port `i` addresses only words whose low
/// address bit is `i`, so that two writes never address one word and
/// same-cycle writes, and reads, address different banks. Addresses stay
/// below the entry count. With `atMostTwo`, a third enabled access is
/// withheld.
class _Memory extends MiterDevice {
  final _Shape shape;
  late final SynchronousMemoryRequest request;

  _Memory(super.name, MemoryConfiguration configuration, this.shape,
      SynchronousMemoryAccess access,
      {required bool atMostTwo}) {
    Logic one = Const(0);
    Logic two = Const(0);
    Logic enable(String name) {
      final requested = stimulate(name, 1);
      if (!atMostTwo) {
        return requested;
      }
      final granted = requested & ~two;
      two = two | (one & granted);
      one = one | granted;
      return granted;
    }

    Logic address(String name, int port) {
      final raw = shape.ports == 1
          ? stimulate(name, shape.addrWidth)
          : [stimulate(name, shape.addrWidth - 1), Const(port)].concat();
      final limit = Const(shape.entryCount, width: shape.addrWidth + 1);
      final wide = raw.zeroExtend(shape.addrWidth + 1);
      // The entry count is even, so folding keeps the low address bit.
      return mux(wide.gte(limit), wide - limit, wide)
          .getRange(0, shape.addrWidth);
    }

    final writes = [
      for (var port = 0; port < shape.ports; port++)
        MaskedDataPortInterface(shape.dataWidth, shape.addrWidth,
            segmentWidth: shape.segmentWidth)
          ..en.gets(enable('we$port'))
          ..addr.gets(address('wa$port', port))
          ..data.gets(stimulate('wd$port', shape.dataWidth))
          ..mask.gets(
              stimulate('wm$port', shape.dataWidth ~/ shape.segmentWidth)),
    ];
    final reads = [
      for (var port = 0; port < shape.ports; port++)
        SynchronousReadDataPortInterface(shape.dataWidth, shape.addrWidth)
          ..en.gets(enable('re$port'))
          ..addr.gets(address('ra$port', port)),
    ];
    request = SynchronousMemoryRequest.fromPorts(
        writePorts: writes,
        readPorts: reads,
        entryCount: shape.entryCount,
        readLatency: 2,
        readUnderWrite: _readFirst,
        access: access);
    configuration.resolve(request).instantiate(
        clk: clk,
        reset: reset,
        writePorts: writes,
        readPorts: reads,
        name: 'mem');
    for (final (port, read) in reads.indexed) {
      observe('rd$port', read.data);
      observe('rv$port', read.valid);
    }
  }

  /// Resets, writes every word, and then drives random accesses.
  ///
  /// Every implementation agrees once a word is written: before that, flop
  /// storage reads zero and an SRAM reads unknown data.
  List<Map<String, int>> get steps => [
        for (final inputs in <Map<String, int>>[
          {'reset': 1},
          {'reset': 1},
          for (var row = 0; row < shape.entryCount ~/ shape.ports; row++)
            {
              for (var port = 0; port < shape.ports; port++) ...{
                'we$port': 1,
                'wa$port': row,
                'wd$port': 0x1111 * (port + 1) + row,
                'wm$port': (1 << shape.dataWidth ~/ shape.segmentWidth) - 1,
              },
            },
        ]) ...[
          {
            'clk': 0,
            'reset': 0,
            for (final name in stimulus.keys) name: 0,
            ...inputs,
          },
          {'clk': 1},
        ],
        ...randomMiterSteps(this, cycles: 200, resetCycles: 0),
      ];
}

/// Checks `valid` always and data while it is valid, after the first edge.
Map<String, Object> _whenValid(int step, Map<String, LogicValue> outputs) => {
      for (final MapEntry(key: name, :value) in outputs.entries)
        if (step != 0 &&
            (name.startsWith('rv') ||
                outputs[name.replaceFirst('rd', 'rv')] == LogicValue.one))
          name: value.isValid ? value.toInt() : value,
    };

Iterable<Module> _hierarchy(Module module) sync* {
  yield module;
  for (final child in module.subModules) {
    yield* _hierarchy(child);
  }
}

int _count<T extends Module>(Module top) =>
    _hierarchy(top).whereType<T>().length;

bool _reporters(Module module) => module is MemoryAccessViolationReporter;
bool _models(Module module) => module is MemoryModel || _reporters(module);
bool _logical(Module module) =>
    module is LogicalSynchronousMemory || _reporters(module);

/// One logical model, with no flops or macros.
void _isWholeMemoryModel(Module built) {
  expect(_count<LogicalSynchronousMemory>(built), 1);
  expect(_count<SynchronousRegisterFile>(built), 0);
  expect(_count<ExternalSystemVerilogModule>(built), 0);
}

/// The implementation's structure over storage models, with no flop
/// storage or macros.
void _isImplementationModel(Module built) {
  expect(_count<MemoryModel>(built), greaterThan(0));
  expect(_count<LogicalSynchronousMemory>(built), 0);
  expect(_count<SynchronousRegisterFile>(built), 0);
  expect(_count<ExternalSystemVerilogModule>(built), 0);
}

/// External macros, with no models.
void Function(Module built) _isMacros(int? count) => (built) {
      expect(
          _count<ExternalSystemVerilogModule>(built), count ?? greaterThan(0));
      expect(_count<MemoryModel>(built), 0);
    };

/// The rows that differ only in the SRAM implementation they are given.
List<_Implementation> _sramRows(SynchronousMemoryFunctor sram,
        {required String macros, int? macroCount}) =>
    [
      _Implementation('whole-memory model, $macros at output',
          MemoryConfiguration(sramFunctor: sram),
          verilog: const [
            MemoryOutputView.synthesizable,
            MemoryOutputView.inferred,
            MemoryOutputView.model,
          ],
          modelSystemC: true,
          verify: _isWholeMemoryModel),
      _Implementation('model of the $macros',
          MemoryConfiguration(backing: MemoryBacking.model, sramFunctor: sram),
          leaves: _models, verify: _isImplementationModel),
      _Implementation(macros,
          MemoryConfiguration(backing: MemoryBacking.sram, sramFunctor: sram),
          simulates: false, verify: _isMacros(macroCount)),
    ];

/// The rows of a client that makes no promise about its accesses.
///
/// The first is the default, and the reference for the rest.
List<_Implementation> _unrestrictedRows(SynchronousMemoryFunctor flopMapping,
        {int? macroCount}) =>
    [
      const _Implementation(
          'whole-memory model', MemoryConfiguration.defaultConfiguration,
          verilog: [null, MemoryOutputView.model],
          modelSystemC: true,
          verify: _isWholeMemoryModel),
      _Implementation(
          'flops', const MemoryConfiguration(backing: MemoryBacking.flop),
          leaves: _reporters, verify: (built) {
        expect(_count<SynchronousRegisterFile>(built), 1);
        expect(_count<MemoryModel>(built), 0);
      }),
      _Implementation('sparse model',
          const MemoryConfiguration(backing: MemoryBacking.model),
          leaves: _models, verify: (built) {
        expect(_count<MemoryModel>(built), 1);
        expect(_count<SynchronousRegisterFile>(built), 0);
      }),
      _Implementation(
          'flop macros',
          MemoryConfiguration(
              backing: MemoryBacking.sram, sramFunctor: flopMapping),
          leaves: _reporters, verify: (built) {
        expect(_count<SynchronousRegisterFile>(built),
            macroCount ?? greaterThan(1));
        expect(_count<MemoryModel>(built), 0);
      }),
      ..._sramRows(flopMapping, macros: 'flop macros').take(2),
      _Implementation(
          'inferred RAM',
          MemoryConfiguration(
              backing: MemoryBacking.sram,
              sramFunctor: inferredSynchronousRamFunctor()),
          leaves: _logical,
          verify: _isWholeMemoryModel),
    ];

void main() {
  tearDown(() async {
    await Simulator.reset();
    ModuleServices.instance.unregister<MemoryService>();
  });

  AutomaticMemoryMapper mapper(SynchronousMemoryFunctor macro, String name) =>
      AutomaticMemoryMapper([MemoryMacroOption(macro)], identity: name);
  final flops = mapper(_flopMacro(fixed: false), 'flops');
  final srams = mapper(_sramMacro(masked: false), 'srams');
  final flopTiles = mapper(_flopMacro(fixed: true), 'flop_tiles');
  final sramTiles = mapper(_sramMacro(masked: true), 'sram_tiles');

  // The first row of each contract is the reference for the others.
  final contracts = <({
    String name,
    _Shape shape,
    SynchronousMemoryAccess access,
    bool atMostTwo,
    AutomaticMemoryMapper? mapper,
    List<String> mappings,
    List<_Implementation> rows,
  })>[
    (
      name: 'two write and two read ports with any accesses',
      shape: _multiPort,
      access: const SynchronousMemoryAccess.unrestricted(),
      atMostTwo: false,
      mapper: srams,
      mappings: [
        'maskAdapted',
        'depthTiled',
        'replicated',
        'multiWritten',
        'outputRegistered',
      ],
      rows: [
        ..._unrestrictedRows(flops.functor),
        ..._sramRows(srams.functor, macros: 'SRAM macros'),
      ],
    ),
    (
      name: 'a depth and a width that the macros do not divide',
      shape: _uneven,
      access: const SynchronousMemoryAccess.unrestricted(),
      atMostTwo: false,
      mapper: sramTiles,
      mappings: ['widthTiled', 'depthTiled', 'outputRegistered'],
      rows: [
        ..._unrestrictedRows(flopTiles.functor, macroCount: 6),
        ..._sramRows(sramTiles.functor, macros: 'SRAM macros', macroCount: 6),
      ],
    ),
    (
      name: 'two write and two read ports with accesses to distinct banks',
      shape: _multiPort,
      access: const SynchronousMemoryAccess.distinctBanks(2),
      atMostTwo: false,
      mapper: srams,
      mappings: ['maskAdapted', 'depthTiled', 'banked', 'outputRegistered'],
      rows: _sramRows(srams.functor, macros: 'banked SRAM macros'),
    ),
    (
      name: 'two write and two read ports with at most two accesses',
      shape: _multiPort,
      access: const SynchronousMemoryAccess.atMost(accesses: 2),
      atMostTwo: true,
      mapper: null,
      mappings: [],
      rows: _sramRows(_dualPortMacro,
          macros: 'dual-port SRAM macro', macroCount: 1),
    ),
  ];

  for (final contract in contracts) {
    group('${contract.name}:', () {
      _Memory build(String name, _Implementation row) =>
          _Memory(name, row.configuration, contract.shape, contract.access,
              atMostTwo: contract.atMostTwo);
      final ports = [
        for (var port = 0; port < contract.shape.ports; port++) port,
      ];

      List<Vector>? recorded;
      Future<List<Vector>> reference() async {
        if (recorded == null) {
          final device = build('reference', contract.rows.first);
          await device.build();
          final steps = device.steps;
          // Some cycle asks for every port, and the responses carry data.
          expect(
              steps.where((step) => ports.every(
                  (port) => step['we$port'] == 1 && step['re$port'] == 1)),
              isNotEmpty);
          final vectors =
              await goldenMiterVectors(device, steps, select: _whenValid);
          expect(
              vectors.where((vector) =>
                  ports.every(
                      (port) => vector.expectedOutputValues['rv$port'] == 1) &&
                  vector.expectedOutputValues['rd0'] != 0),
              isNotEmpty);
          expect(vectors.expand((vector) => vector.expectedOutputValues.values),
              everyElement(isA<int>()));
          recorded = vectors;
        }
        return recorded!;
      }

      if (contract.mapper case final mapper?) {
        test('the mapping uses ${contract.mappings.join(', ')}', () {
          final plan =
              mapper.plan(build('planned', contract.rows.first).request);
          expect(plan.mappings.map((mapping) => mapping.split('(').first),
              contract.mappings);
        });
      }

      for (final (index, row) in contract.rows.indexed) {
        test(row.name, timeout: const Timeout(Duration(minutes: 3)), () async {
          final vectors = await reference();
          final device = build('memory_$index', row);
          await device.build();
          row.verify?.call(device);

          if (row.simulates) {
            await SimCompare.checkFunctionalVector(device, vectors);
            await Simulator.reset();
          }
          for (final view in row.verilog) {
            final service = view == null
                ? null
                : MemoryService(device, view: view, register: false);
            await checkPackedIcarusVectors(device, vectors,
                externalDefinitions: _macroVerilog,
                generate: service == null
                    ? null
                    : (configuration) => service.generateSystemVerilog(
                        configuration: configuration));
          }
          if (row.leaves != null) {
            await checkMiterSystemC(device, vectors, select: row.leaves);
          }
          if (row.modelSystemC) {
            await checkMiterSystemC(device, vectors,
                hierarchy: MemoryService(device,
                        view: MemoryOutputView.model, register: false)
                    .generateSystemC(
                        select: _reporters,
                        unknownOutputs:
                            SystemCUnknownOutputPolicy.zeroUntilReset));
          }
        });
      }
    });
  }
}
