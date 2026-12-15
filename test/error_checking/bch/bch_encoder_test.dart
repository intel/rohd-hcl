// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// bch_encoder_test.dart
// Tests for Bch Encoder.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('neutral encoder preserves independent message and codeword schemas',
      () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final message = LogicStructure([
      Logic(name: 'low', width: 3),
      Logic(name: 'high', width: code.messageBits - 3),
    ]);
    final encoder = BchEncoder(
      message: message,
      codewordSchema: TypedLogicArray(
        [code.length],
        ({name}) => Logic(name: name),
        valueCodec: LogicValueCodec.logicValue,
      ),
      code: code,
    );
    await encoder.build();
    final packed = BchEncoder(
      message: Logic(width: code.messageBits),
      codewordSchema: Logic(width: code.length),
      code: code,
    );
    expect(encoder.definitionName, packed.definitionName);
    expect(encoder.definitionName, contains(code.configurationSignature));
    message.elements[0].inject(3);
    message.elements[1].inject(10);
    await Simulator.tick();
    expect(encoder.codeword.value.toBigInt(), code.encode(BigInt.from(0x53)));
    expect(encoder.codeword.arrayElements[0].value,
        LogicValue.of(code.encode(BigInt.from(0x53)) & BigInt.one, width: 1));
  });

  test('encodes each shortened message position', () async {
    final code = BchCode(
      field: BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(0x25))),
      designedDistance: 5,
      shortening: 5,
    );
    final message = Logic(width: code.messageBits);
    final encoder = BchEncoder(
      message: message,
      codewordSchema: Logic(width: code.length),
      code: code,
    );
    await encoder.build();
    for (final word in [
      0,
      for (var bit = 0; bit < code.messageBits; bit++) 1 << bit,
      0xa53c,
      0xffff,
    ]) {
      message.put(word);
      expect(encoder.codeword.value.toBigInt(), code.encode(BigInt.from(word)));
    }
  });

  test('constructs a framed BCH encoder with message and codeword widths', () {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final upstream = ReadyValidCodecInterface(Logic(width: code.messageBits));
    final downstream = ReadyValidCodecInterface(Logic(width: code.length));

    ReadyValidBchEncoder(
      code: code,
      upstream: upstream,
      downstream: downstream,
    );

    expect(upstream.data.data.width, equals(code.messageBits));
    expect(downstream.data.data.width, equals(code.length));
  });

  test('produces the descriptor oracle codeword', () async {
    final code = BchCode(
      field: BinaryExtensionField(
        modulus: BinaryPolynomial.fromBinary('10011'),
      ),
      designedDistance: 5,
    );
    final upstream = ReadyValidCodecInterface(Logic(width: code.messageBits));
    final downstream = ReadyValidCodecInterface(Logic(width: code.length));
    final encoder = ReadyValidBchEncoder(
      code: code,
      upstream: upstream,
      downstream: downstream,
    );
    await encoder.build();
    upstream.data.data.inject(0x53);
    upstream.data.start.inject(1);
    upstream.data.last.inject(1);
    upstream.valid.inject(1);
    downstream.ready.inject(1);
    await Simulator.tick();

    expect(downstream.data.data.value.toBigInt(),
        equals(code.encode(BigInt.from(0x53))));
    expect(downstream.data.start.value.toInt(), equals(1));
    expect(downstream.data.last.value.toInt(), equals(1));
  });
}
