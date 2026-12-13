// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_typed_frame_packer_test.dart
// Tests typed packet framing with TileLink-shaped request beats.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _TileLinkLikeA extends LogicStructure {
  Logic get opcode => elements[0];
  Logic get address => elements[1];
  Logic get mask => elements[2];
  Logic get data => elements[3];

  _TileLinkLikeA({String? name})
      : super([
          Logic(name: 'opcode', width: 3),
          Logic(name: 'address', width: 8),
          Logic(name: 'mask', width: 2),
          Logic(name: 'data', width: 16)
        ], name: name ?? 'tilelink_like_a');

  _TileLinkLikeA._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _TileLinkLikeA clone({String? name}) =>
      _TileLinkLikeA._clone(this, name: name);
}

TypedLogicArray<_TileLinkLikeA, LogicValue> _requestLanes(int count) =>
    TypedLogicArray<_TileLinkLikeA, LogicValue>(
        [count], ({name}) => _TileLinkLikeA(name: name),
        name: 'request_lanes');

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('packs TileLink-like request records without scalar bit slicing',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream =
        ReadyValidInterface<Frame<_TileLinkLikeA>>(Frame(_TileLinkLikeA()));
    final downstream = ReadyValidInterface<
            CountedFrame<TypedLogicArray<_TileLinkLikeA, LogicValue>>>(
        CountedFrame(_requestLanes(2), countWidth: 2));
    final packer = ReadyValidTypedFramePacker<_TileLinkLikeA>(
        clk: clk, reset: reset, upstream: upstream, downstream: downstream);
    await packer.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.data.data.opcode.inject(4);
    upstream.data.data.address.inject(0x40);
    upstream.data.data.mask.inject(3);
    upstream.data.data.data.inject(0x1111);
    upstream.data.last.inject(0);
    upstream.valid.inject(1);
    await clk.nextPosedge;

    upstream.data.data.opcode.inject(5);
    upstream.data.data.address.inject(0x44);
    upstream.data.data.mask.inject(1);
    upstream.data.data.data.inject(0x2222);
    upstream.data.last.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);

    final firstLane = downstream.data.data.arrayElements[0];
    final secondLane = downstream.data.data.arrayElements[1];
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.validElements.value, LogicValue.ofInt(2, 2));
    expect(downstream.data.last.value, LogicValue.one);
    expect(firstLane.opcode.value, LogicValue.ofInt(4, 3));
    expect(firstLane.address.value, LogicValue.ofInt(0x40, 8));
    expect(firstLane.mask.value, LogicValue.ofInt(3, 2));
    expect(firstLane.data.value, LogicValue.ofInt(0x1111, 16));
    expect(secondLane.opcode.value, LogicValue.ofInt(5, 3));
    expect(secondLane.address.value, LogicValue.ofInt(0x44, 8));
    expect(secondLane.mask.value, LogicValue.ofInt(1, 2));
    expect(secondLane.data.value, LogicValue.ofInt(0x2222, 16));
    await Simulator.endSimulation();
  });
}
