// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// mesh_router_test.dart
// Qualifies typed XY routing, mesh scheduling, and ready/valid composition.
//
// 2026 December 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart' show Vector;
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

typedef _Body = Frame<Logic>;
typedef _Flit = MeshFlit<_Body>;

_Flit _flit() => MeshFlit(
      Frame(Logic(name: 'word', width: 8)),
      destination: MeshCoordinate(columns: 3, rows: 2),
    );

ReadyAndValidInterface<_Flit> _stream() => ReadyAndValidInterface(_flit());

bool _high(Logic signal) => signal.value == LogicValue.one;

void _drive(_Flit signal, int word, int x, int y) {
  signal.destination.x.inject(x);
  signal.destination.y.inject(y);
  signal.data.data.inject(word);
  signal.data.last.inject(word & 1);
}

void _expectFlit(_Flit signal, int word, {required int x, required int y}) {
  expect(signal.data.data.value.toInt(), word);
  expect(signal.data.last.value.toInt(), word & 1);
  expect(signal.destination.x.value.toInt(), x);
  expect(signal.destination.y.value.toInt(), y);
}

Future<void> _settle() {
  final done = Completer<void>();
  Simulator.registerAction(Simulator.time + 1, done.complete);
  return done.future;
}

class _AdjacentRouters extends Module {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final source = _stream();
  final otherSource = _stream();
  final localSink = _stream();
  final southSink = _stream();
  final link = IrrevocableReadyValidInterface(_flit());

  _AdjacentRouters() : super(name: 'adjacent_mesh_routers') {
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final firstInput = addPairInterface(source, PairRole.consumer,
        uniquify: (port) => 'source_$port');
    final secondInput = addPairInterface(otherSource, PairRole.consumer,
        uniquify: (port) => 'other_source_$port');
    final primary = addPairInterface(localSink, PairRole.provider,
        uniquify: (port) => 'local_sink_$port');
    final secondary = addPairInterface(southSink, PairRole.provider,
        uniquify: (port) => 'south_sink_$port');

    ReadyValidInterface<_Flit> idleInput() {
      final port = _stream();
      port.valid <= Const(0);
      port.data <= Const(0, width: port.data.width);
      return port;
    }

    ReadyValidInterface<_Flit> unusedOutput() =>
        _stream()..ready.gets(Const(0));

    final first = MeshPosition(columns: 3, rows: 2, x: 0, y: 0);
    final second = MeshPosition(columns: 3, rows: 2, x: 1, y: 0);
    final a = ReadyValidMeshRouter<_Body>(
      clk: clock,
      reset: rst,
      position: first,
      upstreams: {
        for (final port in first.ports)
          port: port == MeshPort.local ? firstInput : idleInput(),
      },
      downstreams: {
        for (final port in first.ports)
          port: port == MeshPort.east ? link : unusedOutput(),
      },
      name: 'first',
    );
    final b = ReadyValidMeshRouter<_Body>(
      clk: clock,
      reset: rst,
      position: second,
      upstreams: {
        for (final port in second.ports)
          port: switch (port) {
            MeshPort.local => secondInput,
            MeshPort.west => link,
            _ => idleInput(),
          },
      },
      downstreams: {
        for (final port in second.ports)
          port: switch (port) {
            MeshPort.local => primary,
            MeshPort.south => secondary,
            _ => unusedOutput(),
          },
      },
      name: 'second',
    );
    addOutput('invalid') <=
        [
          for (final router in [a, b])
            for (final status in router.ingressStatus.values)
              status.invalidDestination,
        ].rconcat().or();
    addOutput('sourceReady') <= firstInput.ready;
    addOutput('linkAccepted') <= link.accepted;
    addOutput('localValid') <= primary.valid;
    addOutput('localAccepted') <= primary.accepted;
    addOutput('southValid') <= secondary.valid;
    addOutput('southAccepted') <= secondary.accepted;
    addOutput('localFlit', width: primary.data.width) <= primary.data;
    addOutput('southFlit', width: secondary.data.width) <= secondary.data;
  }
}

void main() {
  tearDown(Simulator.reset);

  test('XY calculation selects all ports and rejects spare coordinates',
      () async {
    final current = MeshCoordinate(columns: 3, rows: 3);
    final destination = current.clone();
    final router = DimensionOrderedRouteComputer(
        current: current, destination: destination);
    await router.build();

    for (final (x, y, targetX, targetY, port) in [
      (0, 0, 2, 2, MeshPort.east),
      (2, 2, 0, 0, MeshPort.west),
      (1, 2, 1, 0, MeshPort.north),
      (1, 0, 1, 2, MeshPort.south),
      (2, 2, 2, 2, MeshPort.local),
    ]) {
      current.x.put(x);
      current.y.put(y);
      destination.x.put(targetX);
      destination.y.put(targetY);
      expect(router.invalidCoordinate.value, LogicValue.zero);
      expect(router.port.valueEnum, port);
    }
    for (final (x, y, targetX, targetY) in [
      (3, 0, 2, 0),
      (0, 3, 0, 2),
      (2, 0, 3, 0),
      (0, 2, 0, 3),
    ]) {
      current.x.put(x);
      current.y.put(y);
      destination.x.put(targetX);
      destination.y.put(targetY);
      expect(router.invalidCoordinate.value, LogicValue.one);
    }

    final single = MeshCoordinate(columns: 1, rows: 1);
    final end = single.clone();
    final local = DimensionOrderedRouteComputer(
        current: single, destination: end, name: 'single_node');
    await local.build();
    single.x.put(0);
    single.y.put(0);
    end.x.put(0);
    end.y.put(0);
    expect(local.invalidCoordinate.value, LogicValue.zero);
    expect(local.port.valueEnum, MeshPort.local);
    end.y.put(1);
    expect(local.invalidCoordinate.value, LogicValue.one);
  });

  test('mesh rejects same-width different geometry and missing ports', () {
    expect(
      () => DimensionOrderedRouteComputer(
        current: MeshCoordinate(columns: 3, rows: 2),
        destination: MeshCoordinate(columns: 4, rows: 2),
      ),
      throwsArgumentError,
    );
    final corner = MeshPosition(columns: 3, rows: 2, x: 2, y: 1);
    expect(corner.ports, [MeshPort.local, MeshPort.north, MeshPort.west]);
    expect(
      () => ReadyValidMeshRouter<_Body>(
        clk: Logic(),
        reset: Logic(),
        position: corner,
        upstreams: {for (final port in corner.ports) port: _stream()},
        downstreams: {
          MeshPort.local: _stream(),
          MeshPort.north: _stream(),
          MeshPort.east: _stream(),
        },
      ),
      throwsArgumentError,
    );
  });

  test('scheduled mesh retains contended offers and releases ingress slots',
      () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final position = MeshPosition(columns: 3, rows: 2, x: 0, y: 0);
    final ingress = {
      for (final port in position.ports) port: (admit: Logic(), flit: _flit()),
    };
    final take = {for (final port in position.ports) port: Logic()};
    final core = MeshRouter<_Body>(
      clk: clk,
      reset: reset,
      position: position,
      ingress: ingress,
      take: take,
    );
    await core.build();

    final registerDefinitions =
        RegExp(r'^module ReadyValidRegister_W(\d+)', multiLine: true)
            .allMatches(core.dumpSystemVerilog())
            .map((match) => int.parse(match[1]!));
    final flitWidth = ingress.values.first.flit.width;
    expect(
        registerDefinitions,
        unorderedEquals(
            [flitWidth, flitWidth + LogicEnum(MeshPort.values).width]),
        reason: 'All directions share one register for flits and one for '
            'flits carrying their selected route.');

    const local = MeshPort.local;
    const east = MeshPort.east;
    const south = MeshPort.south;
    final status = core.ingressStatus;
    final output = core.offers;
    void offer(MeshPort port, int word, int x, int y) {
      _drive(ingress[port]!.flit, word, x, y);
      ingress[port]!.admit.inject(1);
    }

    void expectRelease(MeshPort port, {required bool expected}) =>
        expect(status[port]!.slotReleased.value.toBool(), expected);

    Future<void> cycle(void Function() drive, void Function() check) async {
      await clk.nextNegedge;
      drive();
      await _settle();
      check();
      await clk.nextPosedge;
    }

    unawaited(Simulator.run());
    try {
      reset.inject(1);
      for (final action in ingress.values) {
        action.admit.inject(0);
        _drive(action.flit, 0, 0, 0);
      }
      for (final signal in take.values) {
        signal.inject(0);
      }
      await clk.nextPosedge;

      await cycle(() {
        reset.inject(0);
        offer(local, 0x11, 1, 0);
        offer(east, 0x22, 1, 0);
        offer(south, 0x33, 0, 0);
      }, () {
        for (final port in position.ports) {
          expect(status[port]!.canAdmit.value, LogicValue.one);
          expect(output[port]!.valid.value, LogicValue.zero);
          expectRelease(port, expected: false);
        }
      });

      await cycle(() {
        offer(local, 0x44, 1, 0);
        ingress[east]!.admit.inject(0);
        ingress[south]!.admit.inject(0);
      }, () {
        expect(output[east]!.valid.value, LogicValue.zero);
        expect(output[local]!.valid.value, LogicValue.zero);
        expectRelease(local, expected: true);
        expectRelease(east, expected: false);
        expectRelease(south, expected: true);
        expect(status[local]!.canAdmit.value, LogicValue.one);
      });

      await cycle(() {
        ingress[local]!.admit.inject(0);
        offer(south, 0x99, 3, 0);
        take[local]!.inject(1);
      }, () {
        expect(status[south]!.invalidDestination.value, LogicValue.one);
        expect(status[south]!.canAdmit.value, LogicValue.zero);
        expectRelease(south, expected: false);
        expectRelease(local, expected: false);
        expectRelease(east, expected: false);
        _expectFlit(output[east]!.flit, 0x11, x: 1, y: 0);
        _expectFlit(output[local]!.flit, 0x33, x: 0, y: 0);
      });

      await cycle(() {
        ingress[south]!.admit.inject(0);
        take[east]!.inject(1);
      }, () {
        expect(output[east]!.valid.value, LogicValue.one);
        _expectFlit(output[east]!.flit, 0x11, x: 1, y: 0);
        expectRelease(east, expected: true);
        expectRelease(local, expected: false);
      });
      await cycle(() {}, () {
        expect(output[east]!.valid.value, LogicValue.one);
        _expectFlit(output[east]!.flit, 0x22, x: 1, y: 0);
        expectRelease(local, expected: true);
      });
      await cycle(() => offer(east, 0x55, 0, 1), () {
        expect(output[east]!.valid.value, LogicValue.one);
        _expectFlit(output[east]!.flit, 0x44, x: 1, y: 0);
      });
      await cycle(() => offer(east, 0x66, 0, 1), () {
        expectRelease(east, expected: true);
        expect(status[east]!.canAdmit.value, LogicValue.one);
      });
      await cycle(() {
        expect(output[south]!.valid.value, LogicValue.one);
        _expectFlit(output[south]!.flit, 0x55, x: 0, y: 1);
        reset.inject(1);
      }, () {
        expect(status[east]!.canAdmit.value, LogicValue.zero);
        for (final port in position.ports) {
          expect(output[port]!.valid.value, LogicValue.zero);
          expectRelease(port, expected: false);
        }
      });
      await cycle(() {
        reset.inject(0);
        ingress[east]!.admit.inject(0);
        offer(local, 0x88, 0, 0);
      }, () {
        expect(status[local]!.canAdmit.value, LogicValue.one);
        for (final port in position.ports) {
          expect(output[port]!.valid.value, LogicValue.zero);
          expectRelease(port, expected: false);
        }
      });
      await cycle(() => ingress[local]!.admit.inject(0), () {
        expectRelease(local, expected: true);
        expectRelease(east, expected: false);
        expect(output[south]!.valid.value, LogicValue.zero);
      });
      await cycle(() {}, () {
        expect(output[local]!.valid.value, LogicValue.one);
        _expectFlit(output[local]!.flit, 0x88, x: 0, y: 0);
        expect(output[south]!.valid.value, LogicValue.zero);
      });
    } finally {
      await Simulator.endSimulation();
    }
  });

  test('adjacent RV mesh routers hold stalled flits and turn east then south',
      () async {
    final mesh = _AdjacentRouters();
    await mesh.build();
    final vectors = <Vector>[];
    void record({bool check = false}) {
      final inputs = {
        for (final port in mesh.inputs.entries) port.key: port.value.value
      };
      final outputs = {
        if (check) ...{
          'invalid': mesh.output('invalid').value,
          'sourceReady': mesh.source.ready.value,
          'linkAccepted': mesh.output('linkAccepted').value,
          'localValid': mesh.localSink.valid.value,
          'localAccepted': mesh.localSink.accepted.value,
          'southValid': mesh.southSink.valid.value,
          'southAccepted': mesh.southSink.accepted.value,
          if (_high(mesh.localSink.valid))
            'localFlit': mesh.localSink.data.value,
          if (_high(mesh.southSink.valid))
            'southFlit': mesh.southSink.data.value,
        },
      };
      vectors
        ..add(Vector({...inputs, 'clk': 0}, outputs))
        ..add(Vector({...inputs, 'clk': 1}, {}));
    }

    final local = <int>[];
    final south = <int>[];
    LogicValue? stalled;
    var sent = 0;
    var otherSent = false;
    var sawFullBackpressure = false;
    unawaited(Simulator.run());
    try {
      mesh.reset.inject(1);
      mesh.source.valid.inject(0);
      _drive(mesh.source.data, 0, 0, 0);
      mesh.otherSource.valid.inject(0);
      _drive(mesh.otherSource.data, 0, 0, 0);
      mesh.localSink.ready.inject(0);
      mesh.southSink.ready.inject(0);
      await _settle();
      record();
      await mesh.clk.nextPosedge;

      for (var cycle = 0; cycle < 55; cycle++) {
        await mesh.clk.nextNegedge;
        mesh.reset.inject(0);
        mesh.source.valid.inject(sent < 7 ? 1 : 0);
        if (sent < 7) {
          _drive(mesh.source.data, 0x10 + sent, 1, sent == 6 ? 1 : 0);
        }
        final malformed = cycle == 10;
        mesh.otherSource.valid
            .inject(malformed || (cycle >= 12 && !otherSent) ? 1 : 0);
        _drive(mesh.otherSource.data, 0x77, malformed ? 3 : 1, 1);
        mesh.localSink.ready.inject(cycle >= 26 ? 1 : 0);
        mesh.southSink.ready.inject(1);
        await _settle();

        expect(mesh.output('invalid').value.toBool(), malformed);
        if (malformed) {
          expect(mesh.otherSource.ready.value, LogicValue.zero);
        }
        if (cycle >= 12 && cycle < 26 && !_high(mesh.source.ready)) {
          expect(sent, 4,
              reason: 'One ingress and egress slot in each router.');
          sawFullBackpressure = true;
        }
        if (stalled != null) {
          expect(mesh.localSink.valid.value, LogicValue.one);
          expect(mesh.localSink.data.value, stalled);
        }
        stalled = _high(mesh.localSink.valid) && !_high(mesh.localSink.ready)
            ? mesh.localSink.data.value
            : null;
        if (_high(mesh.source.accepted)) {
          sent++;
        }
        otherSent |= _high(mesh.otherSource.accepted);
        if (_high(mesh.localSink.accepted)) {
          _expectFlit(mesh.localSink.data, 0x10 + local.length, x: 1, y: 0);
          local.add(mesh.localSink.data.data.data.value.toInt());
        }
        if (_high(mesh.southSink.accepted)) {
          _expectFlit(mesh.southSink.data, south.isEmpty ? 0x77 : 0x16,
              x: 1, y: 1);
          if (south.isEmpty) {
            expect(cycle, lessThan(26),
                reason: 'Independent egress progressed.');
          }
          south.add(mesh.southSink.data.data.data.value.toInt());
        }
        record(check: true);
        await mesh.clk.nextPosedge;
        if (local.length == 6 && south.length == 2) {
          break;
        }
      }
      expect(sawFullBackpressure, isTrue);
      expect(sent, 7);
      expect(otherSent, isTrue);
      expect(local, [0x10, 0x11, 0x12, 0x13, 0x14, 0x15]);
      expect(south, [0x77, 0x16]);
    } finally {
      await Simulator.endSimulation();
    }
    checkIverilogVector(mesh, vectors);
  });
}
