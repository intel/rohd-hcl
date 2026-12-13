// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_buffered_metadata_adapter_test.dart
// Tests irrevocable typed sideband transformation under backpressure.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _AxiStreamInput extends LogicStructure {
  Logic get data => elements[0];
  Logic get keep => elements[1];
  Logic get last => elements[2];
  Logic get user => elements[3];

  _AxiStreamInput()
      : super([
          Logic(name: 'data', width: 16),
          Logic(name: 'keep', width: 2),
          Logic(name: 'last'),
          Logic(name: 'user', width: 2)
        ], name: 'axi_stream_input');

  _AxiStreamInput._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _AxiStreamInput clone({String? name}) =>
      _AxiStreamInput._clone(this, name: name);
}

class _AxiStreamOutput extends LogicStructure {
  Logic get data => elements[0];
  Logic get keep => elements[1];
  Logic get last => elements[2];
  Logic get user => elements[3];

  _AxiStreamOutput()
      : super([
          Logic(name: 'data', width: 16),
          Logic(name: 'keep', width: 2),
          Logic(name: 'last'),
          Logic(name: 'user', width: 3)
        ], name: 'axi_stream_output');

  _AxiStreamOutput._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _AxiStreamOutput clone({String? name}) =>
      _AxiStreamOutput._clone(this, name: name);
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('holds an AXI-stream-like transformed beat stable while stalled',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = ReadyAndValidInterface<_AxiStreamInput>(_AxiStreamInput());
    final downstream =
        ReadyAndValidInterface<_AxiStreamOutput>(_AxiStreamOutput());
    final adapter =
        ReadyValidBufferedMetadataAdapter<_AxiStreamInput, _AxiStreamOutput>(
            clk: clk,
            reset: reset,
            upstream: upstream,
            downstream: downstream,
            transformName: 'axi_stream_user',
            transform: (input) {
              final output = _AxiStreamOutput();
              output.data <= input.data;
              output.keep <= input.keep;
              output.last <= input.last;
              output.user <= [input.user, input.last].concat();
              return output;
            });
    await adapter.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    upstream.data.data.inject(0xbeef);
    upstream.data.keep.inject(3);
    upstream.data.last.inject(1);
    upstream.data.user.inject(2);
    upstream.valid.inject(1);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(downstream.valid.value, LogicValue.one);
    expect(downstream.data.data.value, LogicValue.ofInt(0xbeef, 16));
    expect(downstream.data.keep.value, LogicValue.ofInt(3, 2));
    expect(downstream.data.last.value, LogicValue.one);
    expect(downstream.data.user.value, LogicValue.ofInt(5, 3));

    upstream.data.data.inject(0x1234);
    upstream.data.keep.inject(1);
    upstream.data.last.inject(0);
    upstream.data.user.inject(0);
    await clk.nextPosedge;
    expect(downstream.data.data.value, LogicValue.ofInt(0xbeef, 16));
    expect(downstream.data.keep.value, LogicValue.ofInt(3, 2));
    expect(downstream.data.last.value, LogicValue.one);
    expect(downstream.data.user.value, LogicValue.ofInt(5, 3));
    await Simulator.endSimulation();
  });
}
