// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// storage_ldpc_page.dart
// Page segmentation, outer checks, interleaving, and reassembly for LDPC.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/binary_math/algebra/binary_linear_transform.dart';
import 'package:rohd_hcl/src/dataflow/layout/permutation_descriptor.dart';
import 'package:rohd_hcl/src/dataflow/layout/static_permutation.dart';
import 'package:rohd_hcl/src/error_control/crc/crc_configuration.dart';
import 'package:rohd_hcl/src/error_control/crc/crc_descriptor.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_encoder.dart';
import 'package:rohd_hcl/src/exceptions.dart';

/// Software outer-check generator for one page segment.
typedef StorageOuterCheckSoftwareGenerator = BigInt Function(
  BigInt data,
  int blockIndex,
);

/// Hardware outer-check generator for one page segment.
typedef StorageOuterCheckBuilder = Logic Function(
  Logic data, {
  required int blockIndex,
  required String name,
});

/// Creates a software outer-check generator from [configuration].
///
/// Each page segment is treated as one packed CRC beat. The block index is
/// intentionally not folded into the CRC; callers that need block-address
/// binding can supply a custom [StorageOuterCheckSoftwareGenerator].
StorageOuterCheckSoftwareGenerator storageCrcOuterCheckGenerator(
  CrcConfiguration configuration, {
  required int dataWidth,
}) {
  if (dataWidth < 1) {
    throw ArgumentError.value(dataWidth, 'dataWidth', 'Must be positive.');
  }
  return (data, blockIndex) => configuration.finalize(
        configuration.advance(
          configuration.initialValue,
          data,
          beatWidth: dataWidth,
        ),
      );
}

/// Creates a combinational CRC outer-check hardware functor.
StorageOuterCheckFunctor storageCrcOuterCheckFunctor({
  required CrcConfiguration configuration,
  required int dataWidth,
}) {
  if (dataWidth < 1) {
    throw ArgumentError.value(dataWidth, 'dataWidth', 'Must be positive.');
  }
  final descriptor = CrcDescriptor(
    configuration: configuration,
    inputWidth: dataWidth,
  );
  return StorageOuterCheckFunctor(
    identity: 'crc_${descriptor.configurationSignature}',
    checkWidth: configuration.width,
    build: (data, {required blockIndex, required name}) {
      if (data.width != dataWidth) {
        throw PortWidthMismatchException(data, dataWidth);
      }
      final inputContribution = BinaryLinearTransform(
        data,
        matrix: descriptor.recurrence.inputMatrix!,
        name: '${name}_input',
      ).result;
      final initialContribution =
          descriptor.recurrence.stateMatrix.multiplyVector(
        configuration.initialValue,
      );
      final remainder = inputContribution ^
          Const(
            initialContribution ^ descriptor.recurrence.offset,
            width: configuration.width,
          );
      final oriented = configuration.reflectOutput == configuration.reflectInput
          ? remainder
          : remainder.reversed;
      return (oriented ^
              Const(configuration.finalXor, width: configuration.width))
          .named(name);
    },
  );
}

/// A named, replaceable outer-check or CRC generator.
@immutable
class StorageOuterCheckFunctor {
  final StorageOuterCheckBuilder _build;

  /// Stable implementation identity.
  final String identity;

  /// Number of generated check bits.
  final int checkWidth;

  /// Creates an outer-check implementation descriptor.
  const StorageOuterCheckFunctor({
    required this.identity,
    required this.checkWidth,
    required StorageOuterCheckBuilder build,
  }) : _build = build;

  /// Builds the check bits for one data segment.
  Logic call(
    Logic data, {
    required int blockIndex,
    required String name,
  }) {
    final result = _build(data, blockIndex: blockIndex, name: name);
    if (result.width != checkWidth) {
      throw PortWidthMismatchException(result, checkWidth);
    }
    return result;
  }
}

/// Immutable page-to-codeword layout for storage-oriented LDPC.
@immutable
class StorageLdpcPageLayout {
  /// LDPC code used for every page segment.
  final LdpcCode code;

  /// Number of caller-visible data bits in one page.
  final int pageDataBits;

  /// Number of outer-check bits appended to every LDPC message.
  final int outerCheckBitsPerBlock;

  /// Physical encoded-page output-to-logical-bit permutation.
  final PermutationDescriptor encodedBitPermutation;

  /// Creates a validated page layout.
  StorageLdpcPageLayout({
    required this.code,
    required this.pageDataBits,
    this.outerCheckBitsPerBlock = 0,
    PermutationDescriptor? encodedBitPermutation,
  }) : encodedBitPermutation = encodedBitPermutation ??
            PermutationDescriptor.identity(
              _encodedPageBits(
                code,
                pageDataBits,
                outerCheckBitsPerBlock,
              ),
            ) {
    if (pageDataBits < 1) {
      throw ArgumentError.value(
          pageDataBits, 'pageDataBits', 'Must be positive.');
    }
    if (outerCheckBitsPerBlock < 0 ||
        outerCheckBitsPerBlock >= code.messageBits) {
      throw ArgumentError.value(
        outerCheckBitsPerBlock,
        'outerCheckBitsPerBlock',
        'Must be non-negative and smaller than the LDPC message width.',
      );
    }
    if (this.encodedBitPermutation.length != encodedPageBits) {
      throw RohdHclException(
        'Encoded-page permutation length '
        '${this.encodedBitPermutation.length} does not match '
        '$encodedPageBits encoded bits.',
      );
    }
  }

  /// Caller data bits carried by each LDPC message.
  int get dataBitsPerBlock => code.messageBits - outerCheckBitsPerBlock;

  /// Number of LDPC codewords required by one page.
  int get blockCount =>
      (pageDataBits + dataBitsPerBlock - 1) ~/ dataBitsPerBlock;

  /// Data capacity across all blocks, including final zero padding.
  int get paddedPageDataBits => blockCount * dataBitsPerBlock;

  /// Number of zero-pad bits in the final data segment.
  int get paddingBits => paddedPageDataBits - pageDataBits;

  /// Packed width of all logical or physical encoded codewords.
  int get encodedPageBits => blockCount * code.length;

  /// Packed width of all decoded LDPC messages.
  int get decodedMessagesBits => blockCount * code.messageBits;

  /// Stable layout signature for generated definition names.
  String get configurationSignature => 'D${pageDataBits}_'
      'O${outerCheckBitsPerBlock}_B${blockCount}_'
      'P${encodedBitPermutation.configurationSignature}';

  /// Splits a page into zero-padded data segments, least-significant first.
  List<BigInt> segmentPage(BigInt pageData) {
    _validatePacked(pageData, pageDataBits, 'pageData');
    final mask = (BigInt.one << dataBitsPerBlock) - BigInt.one;
    return List<BigInt>.unmodifiable([
      for (var block = 0; block < blockCount; block++)
        (pageData >> (block * dataBitsPerBlock)) & mask,
    ]);
  }

  /// Builds one LDPC message per page segment.
  List<BigInt> buildMessages(
    BigInt pageData, {
    StorageOuterCheckSoftwareGenerator? outerCheckGenerator,
  }) {
    _validateOuterCheckGenerator(outerCheckGenerator);
    final segments = segmentPage(pageData);
    return List<BigInt>.unmodifiable([
      for (var block = 0; block < blockCount; block++)
        segments[block] |
            (_generateOuterCheck(
                  segments[block],
                  block,
                  outerCheckGenerator,
                ) <<
                dataBitsPerBlock),
    ]);
  }

  /// Encodes, packs, and statically interleaves one page.
  BigInt encodePage(
    BigInt pageData, {
    StorageOuterCheckSoftwareGenerator? outerCheckGenerator,
  }) {
    final messages = buildMessages(
      pageData,
      outerCheckGenerator: outerCheckGenerator,
    );
    var logical = BigInt.zero;
    for (var block = 0; block < blockCount; block++) {
      logical |= code.encode(messages[block]) << (block * code.length);
    }
    return encodedBitPermutation.applyPacked(logical);
  }

  /// Restores logical packed codeword order from physical interleaved bits.
  BigInt deinterleaveEncodedPage(BigInt encodedPage) {
    _validatePacked(encodedPage, encodedPageBits, 'encodedPage');
    return encodedBitPermutation.inverse().applyPacked(encodedPage);
  }

  /// Reassembles caller page data from packed decoded LDPC messages.
  BigInt reassemblePage(BigInt decodedMessages) {
    _validatePacked(decodedMessages, decodedMessagesBits, 'decodedMessages');
    final dataMask = (BigInt.one << dataBitsPerBlock) - BigInt.one;
    var page = BigInt.zero;
    for (var block = 0; block < blockCount; block++) {
      final message = (decodedMessages >> (block * code.messageBits)) &
          ((BigInt.one << code.messageBits) - BigInt.one);
      page |= (message & dataMask) << (block * dataBitsPerBlock);
    }
    return page & ((BigInt.one << pageDataBits) - BigInt.one);
  }

  /// Returns one bit per block whose received outer check is invalid.
  BigInt outerCheckFailures(
    BigInt decodedMessages, {
    required StorageOuterCheckSoftwareGenerator outerCheckGenerator,
  }) {
    _validatePacked(decodedMessages, decodedMessagesBits, 'decodedMessages');
    _validateOuterCheckGenerator(outerCheckGenerator);
    final dataMask = (BigInt.one << dataBitsPerBlock) - BigInt.one;
    final checkMask = (BigInt.one << outerCheckBitsPerBlock) - BigInt.one;
    var failures = BigInt.zero;
    for (var block = 0; block < blockCount; block++) {
      final message = (decodedMessages >> (block * code.messageBits)) &
          ((BigInt.one << code.messageBits) - BigInt.one);
      final data = message & dataMask;
      final received = (message >> dataBitsPerBlock) & checkMask;
      final expected = outerCheckGenerator(data, block);
      _validatePacked(expected, outerCheckBitsPerBlock, 'outerCheck');
      if (received != expected) {
        failures |= BigInt.one << block;
      }
    }
    return failures;
  }

  BigInt _generateOuterCheck(
    BigInt data,
    int block,
    StorageOuterCheckSoftwareGenerator? generator,
  ) {
    if (outerCheckBitsPerBlock == 0) {
      return BigInt.zero;
    }
    final check = generator!(data, block);
    _validatePacked(check, outerCheckBitsPerBlock, 'outerCheck');
    return check;
  }

  void _validateOuterCheckGenerator(
    StorageOuterCheckSoftwareGenerator? generator,
  ) {
    if (outerCheckBitsPerBlock > 0 && generator == null) {
      throw ArgumentError(
        'An outer-check generator is required for this page layout.',
      );
    }
  }

  static int _encodedPageBits(
    LdpcCode code,
    int pageDataBits,
    int outerCheckBitsPerBlock,
  ) {
    if (pageDataBits < 1 ||
        outerCheckBitsPerBlock < 0 ||
        outerCheckBitsPerBlock >= code.messageBits) {
      return 1;
    }
    final dataBitsPerBlock = code.messageBits - outerCheckBitsPerBlock;
    return ((pageDataBits + dataBitsPerBlock - 1) ~/ dataBitsPerBlock) *
        code.length;
  }

  static void _validatePacked(BigInt value, int width, String name) {
    if (value.isNegative || value >= (BigInt.one << width)) {
      throw ArgumentError.value(value, name, 'Must fit in $width bits.');
    }
  }
}

/// Combinational page segmentation, outer-check, LDPC, and interleaving path.
/// {@category Error Control}
class StorageLdpcPageEncoder extends Module {
  /// Page layout implemented by this encoder.
  final StorageLdpcPageLayout layout;

  /// LDPC encoder implementation used independently for each block.
  final LdpcEncoderFunctor encoderImplementation;

  /// Outer-check implementation, when configured by [layout].
  final StorageOuterCheckFunctor? outerCheckFunctor;

  /// Packed logical codewords before physical interleaving.
  Logic get logicalCodewords => output('logicalCodewords');

  /// Packed encoded page after physical interleaving.
  Logic get encodedPage => output('encodedPage');

  /// Creates a combinational storage page encoder.
  StorageLdpcPageEncoder(
    Logic pageData, {
    required this.layout,
    LdpcEncoderFunctor? encoderImplementation,
    this.outerCheckFunctor,
    super.name = 'storage_ldpc_page_encoder',
  })  : encoderImplementation =
            encoderImplementation ?? denseLdpcEncoderFunctor,
        super(
          definitionName: 'StorageLdpcPageEncoder_'
              '${layout.configurationSignature}_'
              'E${_encoderIdentity(encoderImplementation)}_'
              'O${outerCheckFunctor?.identity ?? 'none'}_'
              '${layout.code.configurationSignature}',
        ) {
    if (pageData.width != layout.pageDataBits) {
      throw PortWidthMismatchException(pageData, layout.pageDataBits);
    }
    _validateOuterCheckFunctor(layout, outerCheckFunctor);
    pageData = addInput('pageData', pageData, width: layout.pageDataBits);

    final codewords = <Logic>[];
    for (var block = 0; block < layout.blockCount; block++) {
      final low = block * layout.dataBitsPerBlock;
      final available =
          (layout.pageDataBits - low).clamp(0, layout.dataBitsPerBlock);
      final data = available == layout.dataBitsPerBlock
          ? pageData.slice(low + layout.dataBitsPerBlock - 1, low)
          : pageData
              .slice(low + available - 1, low)
              .zeroExtend(layout.dataBitsPerBlock);
      final check = layout.outerCheckBitsPerBlock == 0
          ? null
          : outerCheckFunctor!(
              data,
              blockIndex: block,
              name: '${name}_outer_check_$block',
            );
      final message = check == null ? data : [data, check].rconcat();
      final encoder = this.encoderImplementation(
        message: message,
        code: layout.code,
        name: '${name}_block_$block',
      );
      codewords.add(encoder.codeword);
    }
    final logical = codewords.rconcat();
    final interleaved = StaticPermutation(
      logical,
      descriptor: layout.encodedBitPermutation,
      name: '${name}_interleaver',
    ).result;
    addOutput('logicalCodewords', width: layout.encodedPageBits) <= logical;
    addOutput('encodedPage', width: layout.encodedPageBits) <= interleaved;
  }
}

/// Reassembles packed decoded messages and checks their outer codes.
/// {@category Error Control}
class StorageLdpcPageDecoderAssembler extends Module {
  /// Page layout implemented by this assembler.
  final StorageLdpcPageLayout layout;

  /// Outer-check implementation, when configured by [layout].
  final StorageOuterCheckFunctor? outerCheckFunctor;

  /// Reassembled caller page with final padding removed.
  Logic get pageData => output('pageData');

  /// One bit per block indicating an outer-check mismatch.
  Logic get outerCheckFailures => output('outerCheckFailures');

  /// High when any decoded block fails its outer check.
  Logic get outerCheckFailed => output('outerCheckFailed');

  /// Creates a combinational decoded-page assembler.
  StorageLdpcPageDecoderAssembler(
    Logic decodedMessages, {
    required this.layout,
    this.outerCheckFunctor,
    super.name = 'storage_ldpc_page_decoder_assembler',
  }) : super(
          definitionName: 'StorageLdpcPageDecoderAssembler_'
              '${layout.configurationSignature}_'
              'O${outerCheckFunctor?.identity ?? 'none'}_'
              '${layout.code.configurationSignature}',
        ) {
    if (decodedMessages.width != layout.decodedMessagesBits) {
      throw PortWidthMismatchException(
        decodedMessages,
        layout.decodedMessagesBits,
      );
    }
    _validateOuterCheckFunctor(layout, outerCheckFunctor);
    decodedMessages = addInput(
      'decodedMessages',
      decodedMessages,
      width: layout.decodedMessagesBits,
    );

    final dataSegments = <Logic>[];
    final failures = <Logic>[];
    for (var block = 0; block < layout.blockCount; block++) {
      final low = block * layout.code.messageBits;
      final message = decodedMessages.slice(
        low + layout.code.messageBits - 1,
        low,
      );
      final data = message.slice(layout.dataBitsPerBlock - 1, 0);
      dataSegments.add(data);
      if (layout.outerCheckBitsPerBlock > 0) {
        final received = message.slice(
          layout.code.messageBits - 1,
          layout.dataBitsPerBlock,
        );
        final expected = outerCheckFunctor!(
          data,
          blockIndex: block,
          name: '${name}_outer_check_$block',
        );
        failures.add(~received.eq(expected));
      } else {
        failures.add(Const(0));
      }
    }
    final paddedPage = dataSegments.rconcat();
    final failureMask = failures.rconcat();
    addOutput('pageData', width: layout.pageDataBits) <=
        paddedPage.getRange(0, layout.pageDataBits);
    addOutput('outerCheckFailures', width: layout.blockCount) <= failureMask;
    addOutput('outerCheckFailed') <= failureMask.or();
  }
}

String _encoderIdentity(LdpcEncoderFunctor? encoder) =>
    (encoder ?? denseLdpcEncoderFunctor).identity;

void _validateOuterCheckFunctor(
  StorageLdpcPageLayout layout,
  StorageOuterCheckFunctor? functor,
) {
  if (layout.outerCheckBitsPerBlock == 0 && functor != null) {
    throw ArgumentError(
      'An outer-check functor cannot be used when outerCheckBitsPerBlock is 0.',
    );
  }
  if (layout.outerCheckBitsPerBlock > 0 && functor == null) {
    throw ArgumentError(
      'An outer-check functor is required by this page layout.',
    );
  }
  if (functor != null && functor.checkWidth != layout.outerCheckBitsPerBlock) {
    throw ArgumentError(
      'Outer-check functor width ${functor.checkWidth} does not match '
      '${layout.outerCheckBitsPerBlock}.',
    );
  }
}
