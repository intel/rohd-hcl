// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ldpc_min_sum_decoder_icarus_test.dart
// Generated-SystemVerilog compilation test for LDPC min-sum decoding.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart'
    show checkPackedIcarusVectors;
import 'package:test/test.dart';

void main() {
  setUp(() async {
    await Simulator.reset();
  });

  tearDown(() async {
    await Simulator.reset();
  });

  for (final retained in [false, true]) {
    test('nested codec cores replay ${retained ? "retained" : "scheduled"} RTL',
        () async {
      if (!SimCompare.canRunIcarus()) {
        return;
      }
      final harness = _CodecCoreHarness(retained: retained);
      await harness.build();
      final message = BigInt.from(0x2d);
      final codeword = harness.ldpcCode.encode(message);
      BigInt samples(BigInt word) {
        var packed = BigInt.zero;
        for (var index = 0; index < harness.ldpcCode.length; index++) {
          final llr = ((word >> index) & BigInt.one) == BigInt.zero ? 6 : -6;
          packed |= BigInt.from(llr.toUnsigned(5)) << (index * 5);
        }
        return packed;
      }

      final vectors = <Vector>[];
      void cycle(Map<String, dynamic> inputs, Map<String, dynamic> outputs) {
        vectors
          ..add(Vector({'clk': 0, ...inputs}, {}))
          ..add(Vector({'clk': 1}, outputs));
      }

      cycle({
        'reset': 1,
        'accept': 0,
        'consume': 0,
        'message': 0x53,
        'llrs': samples(codeword),
      }, {
        'bchValid': 0,
        'ldpcValid': 0
      });
      cycle({
        'reset': 0,
        'accept': 1,
        'llrs': samples(retained ? codeword ^ (BigInt.one << 5) : codeword),
      }, {
        'bchValid': 0,
        'ldpcValid': retained ? 0 : 1,
        if (!retained) 'ldpcResult': message,
      });
      final latency = harness.bchCode.fullLength - harness.bchCode.parityBits;
      final cycles = retained ? 128 : latency;
      for (var index = 1; index <= cycles; index++) {
        cycle({
          'accept': retained && index == 1 ? 1 : 0,
          'message': 0,
          'llrs': samples(BigInt.zero),
        }, {
          'bchValid': index >= latency ? 1 : 0,
          if (index >= latency) ...{
            'bchResult': harness.bchCode.encode(BigInt.from(0x53)),
            'bchStart': 1,
            'bchLast': 1,
          },
          if (!retained) 'ldpcValid': 0,
          if (retained && index == cycles) ...{
            'ldpcValid': 1,
            'ldpcResult': message,
            'ldpcCodeword': codeword,
            'ldpcCorrected': 1,
          },
        });
      }
      cycle({'consume': 1}, {'bchValid': 0, 'ldpcValid': 0});
      cycle({'accept': 1, 'llrs': samples(codeword ^ (BigInt.one << 5))},
          {'bchValid': 0, 'ldpcValid': 0});
      cycle({'reset': 1, 'accept': 0}, {'bchValid': 0, 'ldpcValid': 0});
      for (var index = 0; index < 16; index++) {
        cycle({'reset': 0}, {'bchValid': 0, 'ldpcValid': 0});
      }
      await checkPackedIcarusVectors(harness, vectors);
    });
  }

  test('typed iterative min-sum decoder compiles in Icarus', () async {
    if (!SimCompare.canRunIcarus(buildOnly: true)) {
      return;
    }
    final code = QcLdpcCode(
      baseMatrix: const [
        [0, 0, 0, -1],
        [0, 1, -1, 0],
      ],
      liftingSize: 3,
      parityBlockColumns: const [2, 3],
    );
    final functor = readyValidFloodingMinSumLdpcDecoderFunctor(
      maxIterations: 8,
      normalizationNumerator: 3,
      normalizationShift: 2,
      offset: 1,
    );
    final decoder = functor.buildTyped(
      clk: Logic(),
      reset: Logic(),
      code: code,
      llrWidth: 5,
      upstream: ReadyValidCodecInterface(
        TypedLogicArray(
          [code.length],
          ({name}) => Logic(name: name, width: 5),
          valueCodec: LogicValueCodec.logicValue,
          name: 'receivedLlrs',
        ),
      ),
      downstream: ReadyValidCodecInterface(
        LogicStructure([
          Logic(name: 'low', width: 3),
          Logic(name: 'high', width: 3),
        ], name: 'decodedMessage'),
      ),
      name: 'decoder',
    ) as Module;
    await decoder.build();
    final directory = Directory.systemTemp.createTempSync(
      'rohd_hcl_ldpc_decoder_',
    );
    final sourcePath = '${directory.path}/ldpc_decoder.sv';
    try {
      File(sourcePath).writeAsStringSync(decoder.dumpSystemVerilog());
      final result = Process.runSync('iverilog', [
        '-g2012',
        '-tnull',
        sourcePath,
      ]);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    } finally {
      directory.deleteSync(recursive: true);
    }
  });
}

class _CodecCoreHarness extends Module {
  final bchCode = BchCode(
    field: BinaryExtensionField(
      modulus: BinaryPolynomial.fromBinary('10011'),
    ),
    designedDistance: 5,
  );
  final ldpcCode = QcLdpcCode(
    baseMatrix: const [
      [0, 0, 0, -1],
      [0, 1, -1, 0],
    ],
    liftingSize: 3,
    parityBlockColumns: const [2, 3],
  );

  _CodecCoreHarness({required bool retained})
      : super(
            definitionName:
                'CodecCoreHarness_${retained ? "Held" : "Scheduled"}') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final accept = addInput('accept', Logic());
    final consume = addInput('consume', Logic());
    final message = addInput('message', Logic(width: bchCode.messageBits),
        width: bchCode.messageBits);
    final llrs = addInput('llrs', Logic(width: ldpcCode.length * 5),
        width: ldpcCode.length * 5);
    final bchFrame = CodecFrame(message)
      ..start.gets(Const(1))
      ..last.gets(Const(1));
    final samples = TypedLogicArray(
      [ldpcCode.length],
      ({name}) => Logic(name: name, width: 5),
      valueCodec: LogicValueCodec.logicValue,
    );
    for (final (index, sample) in samples.arrayElements.indexed) {
      sample <= llrs.getRange(index * 5, (index + 1) * 5);
    }
    final ldpcFrame = CodecFrame(samples)
      ..start.gets(Const(1))
      ..last.gets(Const(1));
    final control = retained
        ? StaticOrRuntimeParameter.runtime(consume, name: 'consumeResult')
        : null;
    final bch = BchIterativeEncoder(
      clk: clk,
      reset: reset,
      code: bchCode,
      accept: accept,
      inputFrame: bchFrame,
      resultSchema: CodecFrame(Logic(width: bchCode.length)),
      consumeResult: control,
    );
    final ldpc = floodingMinSumLdpcDecoderFunctor(maxIterations: 8).buildTyped(
      clk: clk,
      reset: reset,
      code: ldpcCode,
      llrWidth: 5,
      accept: accept,
      inputFrame: ldpcFrame,
      resultSchema: CodecFrame(LogicStructure([
        Logic(name: 'low', width: 3),
        Logic(name: 'high', width: 3),
      ])),
      consumeResult: control,
      name: 'ldpc',
    );
    addOutput('bchValid') <= bch.resultValid;
    addOutput('bchResult', width: bchCode.length) <= bch.result.data;
    addOutput('bchStart') <= bch.result.start;
    addOutput('bchLast') <= bch.result.last;
    addOutput('ldpcValid') <= ldpc.resultValid;
    addOutput('ldpcResult', width: ldpcCode.messageBits) <=
        ldpc.result.data.packed;
    addOutput('ldpcCodeword', width: ldpcCode.length) <= ldpc.decodedCodeword;
    addOutput('ldpcCorrected') <= ldpc.status.corrected;
  }
}
