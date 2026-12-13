// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// storage_ldpc_page_test.dart
// Tests for storage-oriented LDPC page layout and hardware.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_polynomial.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/error_control/crc/crc_configuration.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_encoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/qc_ldpc_triangular_encoder.dart';
import 'package:rohd_hcl/src/error_control/ldpc/storage_ldpc_page.dart';
// Required when the supported ROHD release lacks module convenience APIs.
// ignore: unused_import
import 'package:rohd_hcl/src/rohd_compatibility.dart';
import 'package:test/test.dart';

void main() {
  setUp(() async {
    await Simulator.reset();
  });

  tearDown(() async {
    await Simulator.reset();
  });

  test('segments, pads, encodes, interleaves, and reassembles a page', () {
    final fixture = _PageFixture();
    final page = BigInt.from(0x2b5);
    final segments = fixture.layout.segmentPage(page);

    expect(segments, [BigInt.from(5), BigInt.from(11), BigInt.from(2)]);
    expect(fixture.layout.blockCount, 3);
    expect(fixture.layout.paddingBits, 2);

    final messages = fixture.layout.buildMessages(
      page,
      outerCheckGenerator: fixture.softwareCrc,
    );
    final packedMessages = _pack(
      messages,
      fixture.code.messageBits,
    );
    expect(fixture.layout.reassemblePage(packedMessages), page);
    expect(
      fixture.layout.outerCheckFailures(
        packedMessages,
        outerCheckGenerator: fixture.softwareCrc,
      ),
      BigInt.zero,
    );

    final physical = fixture.layout.encodePage(
      page,
      outerCheckGenerator: fixture.softwareCrc,
    );
    final logical = fixture.layout.deinterleaveEncodedPage(physical);
    for (var block = 0; block < fixture.layout.blockCount; block++) {
      final mask = (BigInt.one << fixture.code.length) - BigInt.one;
      expect(
        (logical >> (block * fixture.code.length)) & mask,
        fixture.code.encode(messages[block]),
        reason: 'block=$block',
      );
    }
  });

  test('reports only blocks whose outer CRC does not match', () {
    final fixture = _PageFixture();
    final messages = fixture.layout.buildMessages(
      BigInt.from(0x2b5),
      outerCheckGenerator: fixture.softwareCrc,
    );
    var packed = _pack(messages, fixture.code.messageBits);
    packed ^= BigInt.one << (fixture.code.messageBits + 1);

    expect(
      fixture.layout.outerCheckFailures(
        packed,
        outerCheckGenerator: fixture.softwareCrc,
      ),
      BigInt.from(2),
    );
  });

  test('hardware CRC, structured encoding, and assembler match software',
      () async {
    final fixture = _PageFixture();
    final pageData = Logic(width: fixture.layout.pageDataBits);
    final decodedMessages = Logic(width: fixture.layout.decodedMessagesBits);
    final encoder = StorageLdpcPageEncoder(
      pageData,
      layout: fixture.layout,
      encoderImplementation: triangularQcLdpcEncoderFunctor,
      outerCheckFunctor: fixture.hardwareCrc,
    );
    final assembler = StorageLdpcPageDecoderAssembler(
      decodedMessages,
      layout: fixture.layout,
      outerCheckFunctor: fixture.hardwareCrc,
    );
    await encoder.build();
    await assembler.build();

    final page = BigInt.from(0x2b5);
    final messages = fixture.layout.buildMessages(
      page,
      outerCheckGenerator: fixture.softwareCrc,
    );
    final packedMessages = _pack(messages, fixture.code.messageBits);
    pageData.inject(page);
    decodedMessages.inject(packedMessages);
    await Simulator.tick();

    expect(
      encoder.encodedPage.value.toBigInt(),
      fixture.layout.encodePage(
        page,
        outerCheckGenerator: fixture.softwareCrc,
      ),
    );
    expect(assembler.pageData.value.toBigInt(), page);
    expect(assembler.outerCheckFailures.value.toBigInt(), BigInt.zero);

    decodedMessages.inject(packedMessages ^ BigInt.one);
    await Simulator.tick();
    expect(assembler.outerCheckFailures.value.toBigInt(), BigInt.one);
  });

  test('dense and structured page encoders produce identical codewords',
      () async {
    final fixture = _PageFixture(identityPermutation: true);
    final denseData = Logic(width: fixture.layout.pageDataBits);
    final structuredData = Logic(width: fixture.layout.pageDataBits);
    final dense = StorageLdpcPageEncoder(
      denseData,
      layout: fixture.layout,
      encoderImplementation: denseLdpcEncoderFunctor,
      outerCheckFunctor: fixture.hardwareCrc,
      name: 'dense_page_encoder',
    );
    final structured = StorageLdpcPageEncoder(
      structuredData,
      layout: fixture.layout,
      encoderImplementation: triangularQcLdpcEncoderFunctor,
      outerCheckFunctor: fixture.hardwareCrc,
      name: 'structured_page_encoder',
    );
    await dense.build();
    await structured.build();

    for (final page in [BigInt.zero, BigInt.one, BigInt.from(0x3ff)]) {
      denseData.inject(page);
      structuredData.inject(page);
      await Simulator.tick();
      expect(structured.encodedPage.value, dense.encodedPage.value);
    }
  });

  test('generates synthesizable page encoder and assembler structures',
      () async {
    final fixture = _PageFixture();
    final encoder = StorageLdpcPageEncoder(
      Logic(width: fixture.layout.pageDataBits),
      layout: fixture.layout,
      encoderImplementation: triangularQcLdpcEncoderFunctor,
      outerCheckFunctor: fixture.hardwareCrc,
    );
    await encoder.build();

    final systemVerilog = encoder.dumpSystemVerilog();
    expect(systemVerilog, contains('module StorageLdpcPageEncoder_'));
    expect(systemVerilog, contains('module QcLdpcTriangularEncoder_'));
    expect(systemVerilog, contains('module StaticPermutation_'));
  });
}

class _PageFixture {
  late final QcLdpcCode code;
  late final CrcConfiguration crc;
  late final StorageLdpcPageLayout layout;
  late final StorageOuterCheckSoftwareGenerator softwareCrc;
  late final StorageOuterCheckFunctor hardwareCrc;

  _PageFixture({bool identityPermutation = false}) {
    code = QcLdpcCode(
      baseMatrix: const [
        [0, 0, 0, -1],
        [0, 1, -1, 0],
      ],
      liftingSize: 3,
      parityBlockColumns: const [2, 3],
    );
    crc = CrcConfiguration(
      polynomial: BinaryPolynomial.fromExponents(const [2, 1, 0]),
    );
    const pageBits = 10;
    const outerBits = 2;
    const blocks = 3;
    final encodedBits = blocks * code.length;
    layout = StorageLdpcPageLayout(
      code: code,
      pageDataBits: pageBits,
      outerCheckBitsPerBlock: outerBits,
      encodedBitPermutation: identityPermutation
          ? PermutationDescriptor.identity(encodedBits)
          : PermutationDescriptor.blockInterleave(blocks, code.length),
    );
    softwareCrc = storageCrcOuterCheckGenerator(
      crc,
      dataWidth: layout.dataBitsPerBlock,
    );
    hardwareCrc = storageCrcOuterCheckFunctor(
      configuration: crc,
      dataWidth: layout.dataBitsPerBlock,
    );
  }
}

BigInt _pack(List<BigInt> values, int width) {
  var packed = BigInt.zero;
  for (var index = 0; index < values.length; index++) {
    packed |= values[index] << (index * width);
  }
  return packed;
}
