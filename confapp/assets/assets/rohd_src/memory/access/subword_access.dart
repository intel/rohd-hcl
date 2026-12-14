// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// subword_access.dart
// Little-endian subword load and store steering for memory beats.
//
// 2026 December 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Combinational steering for naturally aligned subwords of a little-endian
/// memory beat. Byte offset zero selects bits 7:0. No request is issued.
class SubwordAccess extends Module {
  /// The requested size fits the beat and the offset is naturally aligned.
  Logic get aligned => output('aligned');

  /// Byte-lane enables; zero for an invalid access.
  Logic get byteEnable => output('byteEnable');

  /// Store operand shifted into position for a byte-masked write.
  Logic get writeData => output('writeData');

  /// Extracted load operand extended to beat width; meaningful when aligned.
  Logic get loadData => output('loadData');

  /// [sizeLog2] is log2(access bytes). [word] and [storeData] must have the
  /// same power-of-two byte width; [byteOffset] indexes bytes within it.
  SubwordAccess({
    required Logic word,
    required Logic storeData,
    required Logic byteOffset,
    required Logic sizeLog2,
    required Logic signedLoad,
    super.name = 'subword_access',
  }) : super(
            definitionName: 'SubwordAccess_W${word.width}_S${sizeLog2.width}') {
    final width = word.width;
    final bytes = width ~/ 8;
    final maxSize = bytes.bitLength - 1;
    if (width < 8 ||
        (width & (width - 1)) != 0 ||
        storeData.width != width ||
        byteOffset.width != widthFor(bytes) ||
        sizeLog2.width < widthFor(maxSize + 1) ||
        signedLoad.width != 1) {
      throw ArgumentError('Incompatible subword access widths.');
    }
    word = addInput('word', word, width: width);
    storeData = addInput('storeData', storeData, width: width);
    byteOffset = addInput('byteOffset', byteOffset, width: byteOffset.width);
    sizeLog2 = addInput('sizeLog2', sizeLog2, width: sizeLog2.width);
    signedLoad = addInput('signedLoad', signedLoad);
    final shift = [byteOffset, Const(0, width: 3)].concat();
    final shifted = word >> shift;
    Logic valid = Const(0);
    Logic mask = Const(0, width: bytes);
    Logic result = Const(0, width: width);
    for (var size = 0; size <= maxSize; size++) {
      final selected = sizeLog2.eq(size);
      final length = 1 << size;
      final fits = bytes == 1
          ? byteOffset.eq(0)
          : size == 0
              ? Const(1)
              : byteOffset.getRange(0, size).eq(0);
      valid = valid | (selected & fits);
      mask = mux(selected,
          Const((BigInt.one << length) - BigInt.one, width: bytes), mask);
      final field = shifted.getRange(0, 8 * length);
      result = mux(
          selected,
          mux(signedLoad, field.signExtend(width), field.zeroExtend(width)),
          result);
    }
    addOutput('aligned') <= valid;
    addOutput('byteEnable', width: bytes) <=
        mux(valid, mask << byteOffset, Const(0, width: bytes));
    addOutput('writeData', width: width) <= storeData << shift;
    addOutput('loadData', width: width) <= result;
  }
}
