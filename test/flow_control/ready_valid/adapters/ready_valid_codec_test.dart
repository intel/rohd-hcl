// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_codec_test.dart
// Tests for Ready Valid Codec.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  test('codec frame and status preserve typed widths through cloning', () {
    final frame = CodecFrame(Logic(width: 8), name: 'inputFrame');
    final frameClone = frame.clone();
    final status = CodecDecodeStatus(iterationWidth: 4);
    final statusClone = status.clone();
    final channel = ReadyValidCodecInterface(Logic(width: 8));
    final channelClone = channel.clone();

    expect(frameClone.data.width, equals(8));
    expect(frameClone.start.width, equals(1));
    expect(frameClone.last.width, equals(1));
    expect(statusClone.iterationCount.width, equals(4));
    expect(channelClone.data.data.width, equals(8));
    expect(channelClone.contract, equals(ReadyValidContract.irrevocable));
  });
}
