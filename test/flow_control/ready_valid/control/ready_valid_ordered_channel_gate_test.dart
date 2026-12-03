// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_ordered_channel_gate_test.dart
// AXI4-write-shaped coverage for ordered follow-on channel gating.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _Axi4WriteData extends LogicStructure {
  Logic get data => elements[0];
  Logic get strobe => elements[1];
  Logic get last => elements[2];

  _Axi4WriteData()
      : super([
          Logic(name: 'wdata', width: 32),
          Logic(name: 'wstrb', width: 4),
          Logic(name: 'wlast')
        ], name: 'axi4_write_data');

  _Axi4WriteData._clone(LogicStructure original, {String? name})
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  _Axi4WriteData clone({String? name}) =>
      _Axi4WriteData._clone(this, name: name);
}

Logic _axiWriteDataComplete(_Axi4WriteData writeData) => writeData.last;

void main() {
  tearDown(Simulator.reset);

  test('preserves AXI4 write-address source order through WLAST', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final awValid = Logic();
    final awChannel = Logic();
    final writeSources = List.generate(
        2, (_) => ReadyAndValidInterface<_Axi4WriteData>(_Axi4WriteData()));
    final w = ReadyAndValidInterface<_Axi4WriteData>(_Axi4WriteData());
    final gate = ReadyValidOrderedChannelGate<_Axi4WriteData>(
        clk: clk,
        reset: reset,
        commandValid: awValid,
        commandChannel: awChannel,
        upstreams: writeSources,
        downstream: w,
        tokenDepth: 2,
        followOnCompletion: _axiWriteDataComplete);
    await gate.build();
    unawaited(Simulator.run());

    reset.inject(1);
    awValid.inject(0);
    w.ready.inject(0);
    for (var channel = 0; channel < writeSources.length; channel++) {
      writeSources[channel].valid.inject(0);
      writeSources[channel].data.data.inject(0x100 + channel);
      writeSources[channel].data.strobe.inject(0xf);
      writeSources[channel].data.last.inject(1);
    }
    await clk.nextPosedge;
    reset.inject(0);

    // Two accepted AWs establish source 1 then source 0 as W-channel owners.
    awChannel.inject(1);
    awValid.inject(1);
    await clk.nextNegedge;
    expect(gate.commandReady.value, LogicValue.one);
    expect(gate.invalidCommandChannel.value, LogicValue.zero);
    await clk.nextPosedge;
    expect(gate.empty.value, LogicValue.zero);
    expect(gate.headChannel.value, LogicValue.one);
    awChannel.inject(0);
    await clk.nextNegedge;
    expect(gate.commandReady.value, LogicValue.one);
    expect(gate.full.value, LogicValue.zero);
    await clk.nextPosedge;
    expect(gate.full.value, LogicValue.one);

    // The third AW is backpressured while both ordering tokens are pending.
    awChannel.inject(1);
    await clk.nextNegedge;
    await clk.nextPosedge;
    expect(gate.commandReady.previousValue, LogicValue.zero);
    expect(gate.full.value, LogicValue.one);

    writeSources[0].valid.inject(1);
    writeSources[1].valid.inject(1);
    writeSources[1].data.last.inject(0);
    w.ready.inject(1);
    await clk.nextNegedge;
    await clk.nextPosedge;
    expect(w.valid.previousValue, LogicValue.one);
    expect(w.data.data.previousValue, LogicValue.ofInt(0x101, 32));
    expect(writeSources[0].ready.previousValue, LogicValue.zero);
    expect(writeSources[1].ready.previousValue, LogicValue.one);
    expect(gate.full.previousValue, LogicValue.one);

    // WLAST releases source 1, but source 0 remains the next owner.
    writeSources[1].data.data.inject(0x201);
    writeSources[1].data.last.inject(1);
    await clk.nextNegedge;
    await clk.nextPosedge;
    expect(w.data.data.previousValue, LogicValue.ofInt(0x201, 32));
    expect(gate.headChannel.previousValue, LogicValue.one);
    w.ready.inject(0);
    await clk.nextNegedge;
    await clk.nextPosedge;
    expect(gate.full.value, LogicValue.one);
    expect(gate.headChannel.value, LogicValue.zero);

    // The freed token slot admits the queued third AW only after source 1 ends.
    awValid.inject(0);
    writeSources[0].data.last.inject(1);
    w.ready.inject(1);
    await clk.nextNegedge;
    await clk.nextPosedge;
    expect(w.data.data.previousValue, LogicValue.ofInt(0x100, 32));
    w.ready.inject(0);
    await clk.nextPosedge;
    expect(gate.headChannel.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('reuses a full channel-token queue on WLAST', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final commandValid = Logic();
    final commandChannel = Logic();
    final sources = List.generate(
        2, (_) => ReadyAndValidInterface<_Axi4WriteData>(_Axi4WriteData()));
    final downstream = ReadyAndValidInterface<_Axi4WriteData>(_Axi4WriteData());
    final gate = ReadyValidOrderedChannelGate<_Axi4WriteData>(
      clk: clk,
      reset: reset,
      commandValid: commandValid,
      commandChannel: commandChannel,
      upstreams: sources,
      downstream: downstream,
      tokenDepth: 1,
      followOnCompletion: _axiWriteDataComplete,
    );
    await gate.build();
    unawaited(Simulator.run());

    reset.inject(1);
    commandValid.inject(0);
    downstream.ready.inject(1);
    for (final source in sources) {
      source
        ..valid.inject(0)
        ..data.data.inject(0)
        ..data.strobe.inject(0)
        ..data.last.inject(0);
    }
    await clk.nextPosedge;
    reset.inject(0);

    commandChannel.inject(0);
    commandValid.inject(1);
    await clk.nextPosedge;
    commandChannel.inject(1);
    sources[0]
      ..valid.inject(1)
      ..data.last.inject(1);
    await clk.nextNegedge;
    expect(gate.commandReady.value, LogicValue.one);
    await clk.nextPosedge;
    commandValid.inject(0);
    sources[0].valid.inject(0);
    expect(gate.headChannel.value, LogicValue.one);
    await Simulator.endSimulation();
  });
}
