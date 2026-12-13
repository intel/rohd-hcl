// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_reassembler_test.dart
// Tests typed semantic transaction reassembly.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _AddressFragment extends LogicStructure {
  Logic get byte => elements.single;

  _AddressFragment()
      : super([Logic(name: 'byte', width: 8)], name: 'address_fragment');

  _AddressFragment._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _AddressFragment clone({String? name}) =>
      _AddressFragment._clone(this, name: name);
}

class _AddressTransaction extends LogicStructure {
  Logic get address => elements.single;

  _AddressTransaction()
      : super([Logic(name: 'address', width: 16)], name: 'address_transaction');

  _AddressTransaction._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _AddressTransaction clone({String? name}) =>
      _AddressTransaction._clone(this, name: name);
}

_AddressTransaction _reassembleAddress(
    List<_AddressFragment> fragments, Logic fragmentCount) {
  final transaction = _AddressTransaction();
  transaction.address <=
      fragments[0].byte.zeroExtend(16) |
          (fragments[1].byte.zeroExtend(16) << 8);
  return transaction;
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('reassembles a split transaction and holds it under backpressure',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Frame<Logic>>(
        Frame(Logic(name: 'fragment', width: 8)),
        contract: ReadyValidContract.validThenReady);
    final downstream = ReadyValidInterface<Logic>(
        Logic(name: 'transaction', width: 16),
        contract: ReadyValidContract.readyAndValid);
    final reassembler = ReadyValidReassembler<Logic, Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        maximumFragments: 2,
        generatorName: 'test0',
        reassemblyGenerator: (fragments, count) =>
            fragments[0].zeroExtend(16) | (fragments[1].zeroExtend(16) << 8));
    await reassembler.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    // The policy reconstructs a split address-like value. The same boundary
    // can restore GECoE gather/scatter state or a fragmented request's fields.
    upstream.data.data.inject(0x34);
    upstream.data.last.inject(0);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.data.data.inject(0x12);
    upstream.data.last.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x1234, 16));
    expect(reassembler.fragmentCount.value, LogicValue.ofInt(2, 2));

    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x1234, 16));

    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(downstream.valid.value, LogicValue.zero);
    await Simulator.endSimulation();
  });

  test('drops an overlong frame and accepts the next complete frame', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Frame<Logic>>(
        Frame(Logic(name: 'fragment', width: 8)),
        contract: ReadyValidContract.validThenReady);
    final downstream = ReadyValidInterface<Logic>(
        Logic(name: 'transaction', width: 16),
        contract: ReadyValidContract.readyAndValid);
    final reassembler = ReadyValidReassembler<Logic, Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        maximumFragments: 2,
        generatorName: 'test1',
        reassemblyGenerator: (fragments, count) =>
            fragments[0].zeroExtend(16) | (fragments[1].zeroExtend(16) << 8));
    await reassembler.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    // Two non-final fragments fill the frame and trigger a framing error.
    upstream.data.data.inject(0x34);
    upstream.data.last.inject(0);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.data.data.inject(0x12);
    await clk.nextPosedge;
    expect(reassembler.framingError.value, LogicValue.one);
    expect(downstream.valid.value, LogicValue.zero);

    // The next single-fragment frame starts from a clean collector state.
    upstream.data.data.inject(0xab);
    upstream.data.last.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0x12ab, 16));
    expect(reassembler.fragmentCount.value, LogicValue.ofInt(1, 2));
    await Simulator.endSimulation();
  });

  test('reassembles typed fragments through an injected record policy',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Frame<_AddressFragment>>(
        Frame(_AddressFragment()),
        contract: ReadyValidContract.validThenReady);
    final downstream = ReadyValidInterface<_AddressTransaction>(
        _AddressTransaction(),
        contract: ReadyValidContract.readyAndValid);
    final reassembler =
        ReadyValidReassembler<_AddressFragment, _AddressTransaction>(
            clk: clk,
            reset: reset,
            upstream: upstream,
            downstream: downstream,
            maximumFragments: 2,
            generatorName: 'test2',
            reassemblyGenerator: _reassembleAddress);
    await reassembler.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.data.data.byte.inject(0x78);
    upstream.data.last.inject(0);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.data.data.byte.inject(0x56);
    upstream.data.last.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.address.value, LogicValue.ofInt(0x5678, 16));
    await Simulator.endSimulation();
  });

  test('reset flushes an incomplete frame', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyValidInterface<Frame<Logic>>(
        Frame(Logic(name: 'fragment', width: 8)),
        contract: ReadyValidContract.validThenReady);
    final downstream = ReadyValidInterface<Logic>(
        Logic(name: 'transaction', width: 8),
        contract: ReadyValidContract.readyAndValid);
    final reassembler = ReadyValidReassembler<Logic, Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        maximumFragments: 2,
        generatorName: 'test3',
        reassemblyGenerator: (fragments, count) => fragments[0]);
    await reassembler.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.data.data.inject(0x34);
    upstream.data.last.inject(0);
    upstream.valid.inject(1);
    await clk.nextPosedge;

    reset.inject(1);
    await clk.nextPosedge;
    reset.inject(0);
    upstream.data.data.inject(0xab);
    upstream.data.last.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.value, LogicValue.ofInt(0xab, 8));
    expect(reassembler.fragmentCount.value, LogicValue.ofInt(1, 2));
    await Simulator.endSimulation();
  });
}
