// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// qc_ldpc_decoder_state_test.dart
// Tests for banked QC-LDPC decoder state storage.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/ldpc/ldpc_code.dart';
import 'package:rohd_hcl/src/error_control/ldpc/qc_ldpc_decoder_state.dart';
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

  test('maps initialized beliefs and messages into every scheduled slot',
      () async {
    final fixture = _StateFixture();
    await fixture.buildAndReset();
    await fixture.initialize();

    for (var step = 0; step < fixture.schedule.stepCount; step++) {
      await fixture.read(step);
      fixture.expectStep(
        step,
        beliefForVariable: fixture.initialBelief,
        messageForEdge: fixture.initialMessage,
      );
    }
    await Simulator.endSimulation();
  });

  test('updates one schedule step without changing other state', () async {
    final fixture = _StateFixture();
    await fixture.buildAndReset();
    await fixture.initialize();
    final beliefUpdates = [
      for (var slot = 0; slot < fixture.slotCount; slot++) 12 - slot,
    ];
    final messageUpdates = [
      for (var slot = 0; slot < fixture.slotCount; slot++) slot - 4,
    ];

    await fixture.update(0, beliefUpdates, messageUpdates);
    await fixture.read(0);
    fixture.expectStep(
      0,
      beliefForVariable: (variable) {
        final slot = fixture.slotForVariable(0, variable);
        return slot == null
            ? fixture.initialBelief(variable)
            : beliefUpdates[slot];
      },
      messageForEdge: (edge) {
        final slot = fixture.slotForEdge(0, edge);
        return slot == null
            ? fixture.initialMessage(edge)
            : messageUpdates[slot];
      },
    );

    await fixture.read(1);
    fixture.expectStep(
      1,
      beliefForVariable: (variable) {
        final slot = fixture.slotForVariable(0, variable);
        return slot == null
            ? fixture.initialBelief(variable)
            : beliefUpdates[slot];
      },
      messageForEdge: fixture.initialMessage,
    );
    await Simulator.endSimulation();
  });

  test('forwards concurrent writes to a synchronous read response', () async {
    final fixture = _StateFixture();
    await fixture.buildAndReset();
    await fixture.initialize();
    final beliefUpdates = [
      for (var slot = 0; slot < fixture.slotCount; slot++) slot - 2,
    ];
    final messageUpdates = [
      for (var slot = 0; slot < fixture.slotCount; slot++) 7 - slot,
    ];

    fixture.driveUpdate(0, beliefUpdates, messageUpdates);
    fixture.readEnable.inject(1);
    fixture.readStep.inject(0);
    await fixture.clk.nextPosedge;
    fixture.updateEnable.inject(0);
    fixture.readEnable.inject(0);
    await fixture.clk.nextNegedge;

    expect(fixture.state.readValid.value, LogicValue.one);
    fixture.expectStep(
      0,
      beliefForVariable: (variable) =>
          beliefUpdates[fixture.slotForVariable(0, variable)!],
      messageForEdge: (edge) => messageUpdates[fixture.slotForEdge(0, edge)!],
    );
    await Simulator.endSimulation();
  });

  test('reports initialization and scheduled-update collisions', () async {
    final fixture = _StateFixture();
    await fixture.buildAndReset();
    final firstEdge = fixture.schedule.steps.first.laneEdges.first.first;

    fixture.updateEnable.inject(1);
    fixture.updateStep.inject(0);
    fixture.beliefInitializeEnable.inject(1);
    fixture.beliefInitializeVariable.inject(firstEdge.variableIndex);
    await Simulator.tick();

    expect(fixture.state.writeConflict.value, LogicValue.one);
    await Simulator.endSimulation();
  });

  test('state functor exposes the physical banking contract', () async {
    final fixture = _StateFixture(useFunctor: true);

    expect(
      fixture.state.stateContract.variableBankCount,
      fixture.schedule.variableBankCount,
    );
    expect(
      fixture.state.stateContract.messageBankDepth,
      fixture.schedule.messageBankDepth,
    );
    expect(fixture.state.stateContract.readLatency, 1);
    expect(fixture.state.stateContract.writeForwarding, isTrue);
    expect(fixture.state.stateContract.memoryIdentity, 'registers');
    await (fixture.state as Module).build();
  });

  test('generates one synchronous memory per physical state bank', () async {
    final fixture = _StateFixture();
    await (fixture.state as Module).build();

    final systemVerilog = (fixture.state as Module).dumpSystemVerilog();
    expect(systemVerilog, contains('module QcLdpcBankedDecoderState_'));
    expect(systemVerilog, contains('variable_bank_0'));
    expect(systemVerilog, contains('message_bank_0'));
  });
}

class _StateFixture {
  final int llrWidth = 5;
  final Logic clk = SimpleClockGenerator(10).clk;
  final Logic reset = Logic();
  final Logic readEnable = Logic();
  late final Logic readStep;
  final Logic updateEnable = Logic();
  late final Logic updateStep;
  late final Logic updateBeliefs;
  late final Logic updateMessages;
  final Logic beliefInitializeEnable = Logic();
  late final Logic beliefInitializeVariable;
  final Logic beliefInitializeData = Logic(width: 5);
  final Logic messageInitializeEnable = Logic();
  late final Logic messageInitializeEdge;
  final Logic messageInitializeData = Logic(width: 5);
  late final QcLdpcCode code;
  late final QcLdpcLayerSchedule schedule;
  late final int slotsPerLane;
  late final int slotCount;
  late final QcLdpcDecoderState state;

  _StateFixture({bool useFunctor = false}) {
    code = QcLdpcCode(
      baseMatrix: const [
        [0, 0, 0, -1],
        [0, 1, -1, 0],
      ],
      liftingSize: 3,
      parityBlockColumns: const [2, 3],
    );
    schedule = QcLdpcLayerSchedule(code: code, parallelism: 3);
    slotsPerLane = code.checkDegrees.reduce(max);
    slotCount = schedule.parallelism * slotsPerLane;
    final stepWidth = max(1, schedule.stepCount.log2Ceil);
    readStep = Logic(width: stepWidth);
    updateStep = Logic(width: stepWidth);
    updateBeliefs = Logic(width: slotCount * llrWidth);
    updateMessages = Logic(width: slotCount * llrWidth);
    beliefInitializeVariable = Logic(width: max(1, code.length.log2Ceil));
    messageInitializeEdge = Logic(width: max(1, code.edgeCount.log2Ceil));
    state = (useFunctor
        ? registerQcLdpcDecoderStateFunctor(
            clk: clk,
            reset: reset,
            schedule: schedule,
            llrWidth: llrWidth,
            readEnable: readEnable,
            readStep: readStep,
            updateEnable: updateEnable,
            updateStep: updateStep,
            updateBeliefs: updateBeliefs,
            updateMessages: updateMessages,
            beliefInitializeEnable: beliefInitializeEnable,
            beliefInitializeVariable: beliefInitializeVariable,
            beliefInitializeData: beliefInitializeData,
            messageInitializeEnable: messageInitializeEnable,
            messageInitializeEdge: messageInitializeEdge,
            messageInitializeData: messageInitializeData,
          )
        : QcLdpcBankedDecoderState(
            clk: clk,
            reset: reset,
            schedule: schedule,
            llrWidth: llrWidth,
            readEnable: readEnable,
            readStep: readStep,
            updateEnable: updateEnable,
            updateStep: updateStep,
            updateBeliefs: updateBeliefs,
            updateMessages: updateMessages,
            beliefInitializeEnable: beliefInitializeEnable,
            beliefInitializeVariable: beliefInitializeVariable,
            beliefInitializeData: beliefInitializeData,
            messageInitializeEnable: messageInitializeEnable,
            messageInitializeEdge: messageInitializeEdge,
            messageInitializeData: messageInitializeData,
          ));
  }

  int initialBelief(int variable) => variable - 6;

  int initialMessage(int edge) => edge % 9 - 4;

  Future<void> buildAndReset() async {
    await (state as Module).build();
    unawaited(Simulator.run());
    reset.inject(1);
    readEnable.inject(0);
    readStep.inject(0);
    updateEnable.inject(0);
    updateStep.inject(0);
    updateBeliefs.inject(0);
    updateMessages.inject(0);
    beliefInitializeEnable.inject(0);
    beliefInitializeVariable.inject(0);
    beliefInitializeData.inject(0);
    messageInitializeEnable.inject(0);
    messageInitializeEdge.inject(0);
    messageInitializeData.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
  }

  Future<void> initialize() async {
    for (var variable = 0; variable < code.length; variable++) {
      beliefInitializeEnable.inject(1);
      beliefInitializeVariable.inject(variable);
      beliefInitializeData.inject(
        BigInt.from(initialBelief(variable)).toUnsigned(llrWidth),
      );
      await clk.nextPosedge;
    }
    beliefInitializeEnable.inject(0);
    for (var edge = 0; edge < code.edgeCount; edge++) {
      messageInitializeEnable.inject(1);
      messageInitializeEdge.inject(edge);
      messageInitializeData.inject(
        BigInt.from(initialMessage(edge)).toUnsigned(llrWidth),
      );
      await clk.nextPosedge;
    }
    messageInitializeEnable.inject(0);
  }

  Future<void> read(int step) async {
    readEnable.inject(1);
    readStep.inject(step);
    await clk.nextPosedge;
    readEnable.inject(0);
    await clk.nextNegedge;
    expect(state.readValid.value, LogicValue.one);
  }

  Future<void> update(
    int step,
    List<int> beliefs,
    List<int> messages,
  ) async {
    driveUpdate(step, beliefs, messages);
    await clk.nextPosedge;
    updateEnable.inject(0);
  }

  void driveUpdate(int step, List<int> beliefs, List<int> messages) {
    updateEnable.inject(1);
    updateStep.inject(step);
    updateBeliefs.inject(_packSigned(beliefs, llrWidth));
    updateMessages.inject(_packSigned(messages, llrWidth));
  }

  void expectStep(
    int step, {
    required int Function(int variable) beliefForVariable,
    required int Function(int edge) messageForEdge,
  }) {
    final scheduledStep = schedule.steps[step];
    for (var lane = 0; lane < schedule.parallelism; lane++) {
      final edges = scheduledStep.laneEdges[lane];
      for (var slot = 0; slot < slotsPerLane; slot++) {
        final flatSlot = lane * slotsPerLane + slot;
        final active = slot < edges.length;
        expect(
          state.readActiveMask.value[flatSlot],
          active ? LogicValue.one : LogicValue.zero,
          reason: 'step=$step lane=$lane slot=$slot active',
        );
        if (!active) {
          expect(state.readBeliefs[flatSlot].value.toInt(), 0);
          expect(state.readMessages[flatSlot].value.toInt(), 0);
          continue;
        }
        final edge = edges[slot];
        expect(
          state.readVariables[flatSlot].value.toInt(),
          edge.variableIndex,
          reason: 'step=$step lane=$lane slot=$slot variable identity',
        );
        expect(
          state.readEdges[flatSlot].value.toInt(),
          edge.edgeIndex,
          reason: 'step=$step lane=$lane slot=$slot edge identity',
        );
        expect(
          _signedValue(state.readBeliefs[flatSlot], llrWidth),
          beliefForVariable(edge.variableIndex),
          reason: 'step=$step lane=$lane slot=$slot belief',
        );
        expect(
          _signedValue(state.readMessages[flatSlot], llrWidth),
          messageForEdge(edge.edgeIndex),
          reason: 'step=$step lane=$lane slot=$slot message',
        );
      }
    }
  }

  int? slotForVariable(int step, int variable) {
    final scheduledStep = schedule.steps[step];
    for (var lane = 0; lane < schedule.parallelism; lane++) {
      for (var slot = 0; slot < scheduledStep.laneEdges[lane].length; slot++) {
        if (scheduledStep.laneEdges[lane][slot].variableIndex == variable) {
          return lane * slotsPerLane + slot;
        }
      }
    }
    return null;
  }

  int? slotForEdge(int step, int edge) {
    final scheduledStep = schedule.steps[step];
    for (var lane = 0; lane < schedule.parallelism; lane++) {
      for (var slot = 0; slot < scheduledStep.laneEdges[lane].length; slot++) {
        if (scheduledStep.laneEdges[lane][slot].edgeIndex == edge) {
          return lane * slotsPerLane + slot;
        }
      }
    }
    return null;
  }
}

BigInt _packSigned(List<int> values, int width) {
  var packed = BigInt.zero;
  for (var index = 0; index < values.length; index++) {
    packed |= BigInt.from(values[index]).toUnsigned(width) << (index * width);
  }
  return packed;
}

int _signedValue(Logic signal, int width) =>
    signal.value.toBigInt().toSigned(width).toInt();
