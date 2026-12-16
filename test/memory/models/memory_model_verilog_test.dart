// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_model_verilog_test.dart
// Tests finite addressed-memory behavioral Verilog equivalence.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

import 'memory_model_warnings.dart';

enum _Kind { first, second }

class _EnumWord extends LogicStructure {
  _EnumWord({String? name})
      : super([
          LogicEnum<_Kind>.withMapping({_Kind.first: 0, _Kind.second: 2},
              width: 2, name: 'kind'),
          Logic(name: 'value', width: 2)
        ], name: name ?? 'word');

  @override
  _EnumWord clone({String? name}) => _EnumWord(name: name ?? this.name);
}

Future<void> _replay(MemoryModel model, List<Map<String, LogicValue>> cycles,
    {Map<String, Logic> drivers = const {}}) async {
  final verilog = generateModelSystemVerilog(model, 'Ram')!;
  await model.build();
  final values = {
    for (final entry in model.inputs.entries)
      entry.key: LogicValue.ofInt(0, entry.value.width)
  };
  final source = StringBuffer('module test;\n')
    ..writeln([
      for (final port in model.inputs.entries)
        'reg [${port.value.width - 1}:0] ${port.key};',
      for (final port in model.outputs.entries)
        'wire [${port.value.width - 1}:0] ${port.key};'
    ].join('\n'))
    ..writeln('Ram dut(${[
      ...model.inputs.keys,
      ...model.outputs.keys
    ].map((name) => '.$name($name)').join(',')});\ninitial begin\n#1;');
  for (final (cycle, controls) in cycles.indexed) {
    values.addAll(controls);
    for (var phase = 0; phase < 3; phase++) {
      final inputs = {
        ...values,
        'clk': phase == 1 ? controls['clk'] ?? LogicValue.one : LogicValue.zero
      };
      var done = false;
      Simulator.registerAction(Simulator.time + 1, () {
        for (final entry in inputs.entries) {
          (drivers[entry.key] ?? model.input(entry.key)).put(entry.value);
        }
        done = true;
      });
      while (!done) {
        await Simulator.tick();
      }
      for (final input in inputs.entries) {
        source.writeln('${input.key}='
            "${input.value.width}'b${MemoryValueCodec.binary(input.value)};");
      }
      source.writeln('#1;');
      for (final output in model.outputs.entries) {
        source.writeln('if(${output.key} !== '
            "${output.value.width}'b"
            '${MemoryValueCodec.binary(output.value.value)}) '
            '\$fatal(1,"cycle $cycle phase $phase ${output.key}: %b",'
            '${output.key});');
      }
    }
  }
  source.writeln(r'$finish; end endmodule');
  await Directory('tmp_test').create(recursive: true);
  final directory = await Directory('tmp_test').createTemp('hcl_mem_verilog_');
  try {
    await File('${directory.path}/test.sv').writeAsString('$verilog\n$source');
    if (!SimCompare.canRunIcarus()) {
      return;
    }
    final compile = await Process.run(
        'iverilog', ['-g2012', '-s', 'test', '-o', 'test.bin', 'test.sv'],
        workingDirectory: directory.path);
    expect(compile.exitCode, 0, reason: '${compile.stdout}\n${compile.stderr}');
    final run = await Process.run('vvp', ['test.bin'],
        workingDirectory: directory.path);
    expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
  } finally {
    await directory.delete(recursive: true);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('deep sparse Verilog batches preserve simultaneous uncertain masks',
      () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      List.generate(
          2, (_) => MaskedDataPortInterface<Logic>(8, 80, segmentWidth: 4)),
      [DataPortInterface<Logic>(8, 80)],
      entryCount: 1 << 30,
      resetValue: LogicValue.ofInt(0x5a, 8),
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    );
    await _replay(model, [
      {'reset': LogicValue.one, 'rd_en_0': LogicValue.one},
      {
        'reset': LogicValue.zero,
        'wr_en_0': LogicValue.one,
        'wr_en_1': LogicValue.one,
        'wr_addr_0': LogicValue.filled(80, LogicValue.x),
        'wr_addr_1': LogicValue.ofString('${'0' * 79}x'),
        'wr_mask_0': LogicValue.ofInt(1, 2),
        'wr_mask_1': LogicValue.ofInt(2, 2),
      },
      {'wr_en_0': LogicValue.zero, 'wr_en_1': LogicValue.zero},
      {'rd_addr_0': LogicValue.ofInt(2, 80)},
      {'rd_addr_0': LogicValue.filled(80, LogicValue.x)},
      {
        'wr_en_0': LogicValue.one,
        'wr_addr_0': LogicValue.ofInt(2, 80),
        'wr_data_0': LogicValue.ofInt(0xc3, 8),
        'wr_mask_0': LogicValue.ofInt(3, 2),
        'rd_addr_0': LogicValue.ofInt(2, 80),
      },
      {'wr_en_0': LogicValue.zero},
      {'reset': LogicValue.one},
    ]);
  });

  test('large register-file lazy reset invalidates masked overrides', () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      List.generate(2, (_) => MaskedDataPortInterface<Logic>(16, 16)),
      [DataPortInterface<Logic>(16, 16)],
      entryCount: 1 << 16,
      resetValueSignal: Logic(width: 16),
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    );
    final source = generateModelSystemVerilog(model, 'Ram')!;
    expect(source.length, lessThan(18000));
    await _replay(model, [
      {
        'reset': LogicValue.one,
        'resetValue': LogicValue.ofInt(0x5678, 16),
        'rd_en_0': LogicValue.one,
        'rd_addr_0': LogicValue.ofInt(0xffff, 16)
      },
      {
        'reset': LogicValue.zero,
        'wr_en_0': LogicValue.one,
        'wr_en_1': LogicValue.one,
        'wr_addr_0': LogicValue.ofInt(0xffff, 16),
        'wr_addr_1': LogicValue.ofInt(0xffff, 16),
        'wr_data_0': LogicValue.ofInt(0xabcd, 16),
        'wr_data_1': LogicValue.ofInt(0x1234, 16),
        'wr_mask_0': LogicValue.ofInt(3, 2),
        'wr_mask_1': LogicValue.ofInt(1, 2),
      },
      {
        'wr_en_0': LogicValue.zero,
        'wr_en_1': LogicValue.zero,
        'resetValue': LogicValue.ofInt(0x9abc, 16),
      },
      {'reset': LogicValue.one},
      {
        'reset': LogicValue.zero,
        'wr_en_0': LogicValue.one,
        'wr_mask_0': LogicValue.ofInt(2, 2),
      },
      {'wr_en_0': LogicValue.zero},
      {'rd_addr_0': LogicValue.ofInt(0, 16)},
      {'rd_addr_0': LogicValue.ofString('xxxxxxxxxxxxxxxx')},
      {'reset': LogicValue.x},
      {'reset': LogicValue.one},
      {'reset': LogicValue.zero, 'rd_addr_0': LogicValue.ofInt(0xffff, 16)},
    ]);
  });

  for (final bitwiseMask in [false, true]) {
    test('segmented Verilog masks and exact reads bitwise=$bitwiseMask',
        () async {
      final model = MemoryModel<Logic>.registerFile(
        Logic(),
        Logic(),
        [
          MaskedDataPortInterface<Logic>(16, 2, segmentWidth: 4),
          MaskedDataPortInterface<Logic>(16, 2),
        ],
        [DataPortInterface<Logic>(16, 2)],
        entryCount: 3,
        caseRead: true,
        bitwiseWriteMask: bitwiseMask,
        fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
        readUnderWrite: RegisterFileReadUnderWrite.writeFirst,
      );
      await _replay(model, [
        {'reset': LogicValue.one, 'rd_en_0': LogicValue.one},
        {
          'reset': LogicValue.zero,
          'wr_en_0': LogicValue.one,
          'wr_data_0': LogicValue.ofString('zzzz101000000101'),
          'wr_mask_0': LogicValue.ofString('1101'),
        },
        {
          'wr_en_1': LogicValue.one,
          'wr_data_1': LogicValue.ofInt(0x1234, 16),
          'wr_mask_0': LogicValue.ofString('x010'),
          'wr_mask_1': LogicValue.ofString('01'),
        },
        {
          'wr_en_0': LogicValue.zero,
          'wr_en_1': LogicValue.zero,
          'rd_addr_0': LogicValue.ofString('0x'),
        },
        {'rd_addr_0': LogicValue.ofString('11')},
        {'rd_addr_0': LogicValue.ofString('00')},
        {'reset': LogicValue.one},
      ]);
    });
  }

  test('four-state nibble masks use exact reads and bitwise writes', () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      [MaskedDataPortInterface<Logic>(8, 2, segmentWidth: 4)],
      [DataPortInterface<Logic>(8, 2)],
      entryCount: 3,
      caseRead: true,
      bitwiseWriteMask: true,
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
      readUnderWrite: RegisterFileReadUnderWrite.writeFirst,
    );
    await _replay(model, [
      {'reset': LogicValue.one, 'rd_en_0': LogicValue.one},
      {
        'reset': LogicValue.zero,
        'wr_en_0': LogicValue.one,
        'wr_data_0': LogicValue.ofString('10xz1001'),
        'wr_mask_0': LogicValue.ofString('x1'),
      },
      {
        'wr_addr_0': LogicValue.ofString('0x'),
        'wr_data_0': LogicValue.ofString('0000xzzz'),
        'wr_mask_0': LogicValue.ofString('10'),
      },
      {
        'wr_en_0': LogicValue.zero,
        'rd_addr_0': LogicValue.ofString('0z'),
      },
      {'rd_addr_0': LogicValue.ofInt(1, 2)},
      {'reset': LogicValue.x},
      {'reset': LogicValue.one},
      {'reset': LogicValue.zero, 'rd_addr_0': LogicValue.ofInt(0, 2)},
    ]);
  });

  test('sparse unknown reads merge initial overrides and reset baselines',
      () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      [],
      [DataPortInterface<Logic>(8, 3)],
      entryCount: 3,
      initialValues: [
        LogicValue.ofInt(0x55, 8),
        LogicValue.ofInt(0x80, 8),
        LogicValue.ofInt(0x55, 8),
      ],
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    );
    await _replay(model, [
      {
        'reset': LogicValue.zero,
        'rd_en_0': LogicValue.one,
        'rd_addr_0': LogicValue.ofString('00x'),
      },
      {'rd_addr_0': LogicValue.ofString('1xx')},
      {'rd_addr_0': LogicValue.ofInt(1, 3)},
      {'reset': LogicValue.one},
      {'reset': LogicValue.zero, 'rd_addr_0': LogicValue.ofString('00x')},
      {'reset': LogicValue.x},
      {'reset': LogicValue.one},
    ]);
  });

  test('synchronous Verilog supports mixed mask segment widths', () async {
    final model = MemoryModel<Logic>(
      Logic(),
      Logic(),
      [
        MaskedDataPortInterface<Logic>(16, 2, segmentWidth: 4),
        MaskedDataPortInterface<Logic>(16, 2),
      ],
      [SynchronousReadDataPortInterface(16, 2)],
      asyncReset: false,
      synchronousEntryCount: 3,
      synchronousReadValidity: true,
    );
    await _replay(model, [
      {'reset': LogicValue.one, 'rd_en_0': LogicValue.one},
      {
        'reset': LogicValue.zero,
        'wr_en_0': LogicValue.one,
        'wr_data_0': LogicValue.ofInt(0xabcd, 16),
        'wr_mask_0': LogicValue.ofInt(9, 4),
      },
      {
        'wr_en_1': LogicValue.one,
        'wr_data_1': LogicValue.ofInt(0x1234, 16),
        'wr_mask_0': LogicValue.ofInt(2, 4),
        'wr_mask_1': LogicValue.ofInt(2, 2),
      },
      {
        'wr_en_0': LogicValue.zero,
        'wr_en_1': LogicValue.zero,
      },
      {'reset': LogicValue.one},
    ]);
  });

  test('only finite models advertise behavioral Verilog', () {
    final model = MemoryModel<Logic>(
        Logic(), Logic(), [DataPortInterface<Logic>(8, 2)], []);
    expect(generateModelSystemVerilog(model, 'Ram'), isNull);
    final finite = MemoryModel<Logic>.registerFile(
        Logic(), Logic(), [DataPortInterface<Logic>(8, 2)], [],
        entryCount: 3);
    expect(() => generateModelSystemVerilog(finite, 'invalid name'),
        throwsArgumentError);
  });

  for (final (policy, fourStatePolicy) in [
    for (final collisionPolicy in RegisterFileReadUnderWrite.values)
      for (final fourStatePolicy in RegisterFileFourStatePolicy.values)
        (collisionPolicy, fourStatePolicy),
  ]) {
    test('register-file Verilog replay ${policy.name} ${fourStatePolicy.name}',
        () async {
      final model = MemoryModel<Logic>.registerFile(
        Logic(),
        Logic(),
        List.generate(2, (_) => MaskedDataPortInterface<Logic>(16, 2)),
        [DataPortInterface<Logic>(16, 2)],
        entryCount: 3,
        resetValues: [
          LogicValue.ofInt(0x1234, 16),
          LogicValue.ofString('10xz001100110011'),
          LogicValue.ofInt(0xabcd, 16)
        ],
        resetValueSignals: [null, Logic(width: 16), null],
        readUnderWrite: policy,
        fourStatePolicy: fourStatePolicy,
      );
      final random = Random(1977);
      final enables = ['0', '1', 'x', 'z'];
      final addresses = ['00', '01', '10', '11', '0x', 'z0'];
      final masks = ['00', '01', '10', '11', 'x1', '1z'];
      String pick(List<String> choices) =>
          choices[random.nextInt(choices.length)];
      await _replay(model, [
        for (var cycle = 0; cycle < 70; cycle++)
          {
            'reset': LogicValue.ofString(cycle == 0 || cycle == 39
                ? '1'
                : cycle == 23
                    ? 'x'
                    : '0'),
            'resetValue_1': LogicValue.ofString('10xz001100110011'),
            for (var port = 0; port < 2; port++) ...{
              'wr_en_$port': LogicValue.ofString(pick(enables)),
              'wr_addr_$port': LogicValue.ofString(pick(addresses)),
              'wr_mask_$port': LogicValue.ofString(pick(masks)),
              'wr_data_$port': LogicValue.ofString(
                  cycle.isEven ? '1010zzzz0000xxxx' : '0001001000110100')
            },
            'rd_en_0': LogicValue.ofString(pick(enables)),
            'rd_addr_0': LogicValue.ofString(pick(addresses)),
            if (cycle == 50) 'clk': LogicValue.x,
          }
      ]);
    });
  }

  for (final policy in [
    MemoryStorageInvalidWritePolicy.clearAll,
    MemoryStorageInvalidWritePolicy.ignore,
  ]) {
    test('Verilog matches retained reset and ${policy.name} invalid writes',
        () async {
      final model = MemoryModel<Logic>.registerFile(
        Logic(),
        Logic(),
        [DataPortInterface<Logic>(8, 1)],
        [DataPortInterface<Logic>(8, 1)],
        entryCount: 2,
        resetValues: [
          LogicValue.ofInt(0x10, 8),
          LogicValue.ofInt(0x20, 8),
        ],
        resetPolicy: MemoryModelResetPolicy.retain,
        invalidWritePolicy: policy,
        readUnderWrite: RegisterFileReadUnderWrite.writeFirst,
      );
      final idle = {
        'wr_en_0': LogicValue.zero,
        'wr_addr_0': LogicValue.ofInt(0, 1),
        'wr_data_0': LogicValue.ofInt(0, 8),
        'rd_en_0': LogicValue.zero,
        'rd_addr_0': LogicValue.ofInt(0, 1),
      };
      await _replay(model, [
        {'reset': LogicValue.one, ...idle},
        {
          'reset': LogicValue.zero,
          ...idle,
          'wr_en_0': LogicValue.one,
          'wr_data_0': LogicValue.ofInt(0xa5, 8),
        },
        {'reset': LogicValue.one, ...idle},
        {
          'reset': LogicValue.zero,
          ...idle,
          'rd_en_0': LogicValue.one,
        },
        {
          'reset': LogicValue.zero,
          ...idle,
          'wr_en_0': LogicValue.one,
          'wr_addr_0': LogicValue.ofString('x0'),
        },
        {
          'reset': LogicValue.zero,
          ...idle,
          'rd_en_0': LogicValue.one,
        },
      ]);
    });
  }

  test('register-file Verilog normalizes unpacked enum leaves', () async {
    final schema = TypedLogicArray<_EnumWord, LogicValue>([2], _EnumWord.new,
        numUnpackedDimensions: 1);
    final source = Logic(width: 8);
    final write = DataPortInterface.typed(schema, 1);
    write.data <= source;
    final model = MemoryModel.registerFile(
        Logic(), Logic(), [write], [DataPortInterface.typed(schema, 1)],
        entryCount: 1);
    await _replay(model, [
      {'reset': LogicValue.one},
      for (final pattern in ['10110001', '11010010', '01zz10zz', '10x01101'])
        {
          'reset': LogicValue.zero,
          'wr_en_0': LogicValue.one,
          'wr_data_0': LogicValue.ofString(pattern),
          'rd_en_0': LogicValue.one
        }
    ], drivers: {
      'wr_data_0': source
    });
  });

  test('scalar register-file Verilog clamps unreachable entries', () async {
    final model = MemoryModel<Logic>.registerFile(Logic(), Logic(),
        [DataPortInterface<Logic>(1, 1)], [DataPortInterface<Logic>(1, 1)],
        entryCount: 3);
    await _replay(model, [
      {'reset': LogicValue.one},
      {
        'reset': LogicValue.zero,
        'wr_en_0': LogicValue.one,
        'wr_addr_0': LogicValue.one,
        'wr_data_0': LogicValue.z,
        'rd_en_0': LogicValue.one,
        'rd_addr_0': LogicValue.one,
      },
      {'wr_en_0': LogicValue.zero},
    ]);
  });

  test('register-file Verilog retains wide data and address bounds', () async {
    final model = MemoryModel<Logic>.registerFile(Logic(), Logic(),
        [DataPortInterface<Logic>(80, 80)], [DataPortInterface<Logic>(80, 80)],
        entryCount: 3);
    final value = LogicValue.ofString('10xz' * 20);
    await _replay(model, [
      {'reset': LogicValue.one},
      {
        'reset': LogicValue.zero,
        'wr_en_0': LogicValue.one,
        'wr_addr_0': LogicValue.ofInt(2, 80),
        'wr_data_0': value,
        'rd_en_0': LogicValue.one,
        'rd_addr_0': LogicValue.ofInt(2, 80),
      },
      {
        'wr_addr_0': LogicValue.ofBigInt((BigInt.one << 70) + BigInt.two, 80),
        'wr_data_0': LogicValue.ofInt(0, 80),
      },
      {
        'wr_en_0': LogicValue.zero,
        'rd_addr_0': LogicValue.ofBigInt((BigInt.one << 70) + BigInt.two, 80),
      },
    ]);
  });

  for (final readFirst in [false, true]) {
    for (final latency in [1, 3]) {
      test('synchronous Verilog replay readFirst=$readFirst latency=$latency',
          () async {
        final model = MemoryModel<Logic>(
            Logic(),
            Logic(),
            List.generate(2, (_) => MaskedDataPortInterface<Logic>(16, 2)),
            [SynchronousReadDataPortInterface(16, 2)],
            asyncReset: false,
            synchronousEntryCount: 3,
            synchronousReadValidity: true,
            readLatency: latency,
            readBeforeWrites: readFirst);
        await _replay(model, [
          for (var cycle = 0; cycle < 20; cycle++)
            {
              'reset': cycle == 0 || cycle == 12
                  ? LogicValue.one
                  : cycle == 9
                      ? LogicValue.x
                      : LogicValue.zero,
              for (var port = 0; port < 2; port++) ...{
                'wr_en_$port': cycle == 7
                    ? LogicValue.x
                    : LogicValue.ofInt(cycle % 3 == port ? 1 : 0, 1),
                'wr_addr_$port': cycle == 8
                    ? LogicValue.ofString('0x')
                    : LogicValue.ofInt(cycle % 4, 2),
                'wr_data_$port': LogicValue.ofString('10xz001111110000'),
                'wr_mask_$port': LogicValue.ofString(port == 0 ? '01' : '1x'),
              },
              'rd_en_0': cycle == 6 ? LogicValue.x : LogicValue.one,
              'rd_addr_0': LogicValue.ofInt(cycle % 4, 2),
              if (cycle == 11) 'clk': LogicValue.x,
            }
        ]);
      });
    }
  }

  testWithMemoryWarnings(
      'synchronous Verilog preserves rows ruled out by known address bits',
      () async {
    final model = MemoryModel<Logic>(
        Logic(),
        Logic(),
        [DataPortInterface<Logic>(8, 2)],
        [SynchronousReadDataPortInterface(8, 2)],
        asyncReset: false,
        synchronousEntryCount: 3,
        synchronousReadValidity: true);
    await _replay(model, [
      {'reset': LogicValue.one},
      {
        'reset': LogicValue.zero,
        'wr_en_0': LogicValue.one,
        'wr_addr_0': LogicValue.ofString('z0'),
      },
      for (final address in [0, 1, 2])
        {
          'wr_en_0': LogicValue.zero,
          'rd_en_0': LogicValue.one,
          'rd_addr_0': LogicValue.ofInt(address, 2),
        },
    ]);
  }, warnings: [invalidWriteWarning]);
}
