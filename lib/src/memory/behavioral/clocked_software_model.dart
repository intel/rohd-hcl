// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// clocked_software_model.dart
// Contract and simulator adapter for cycle-equivalent software models.
//
// 2026 December 30
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';

/// A cycle-equivalent software model of a component with one clock.
///
/// A model is a plain Dart object: its owner assigns its inputs, and reads
/// its outputs after [evaluate]. A component's model can own the models of
/// the blocks that the component is built from and step them on its own
/// edge, and [runClockedSoftwareModel] runs a model in place of a module's
/// logic.
abstract interface class ClockedSoftwareModel {
  /// Recomputes combinational values from the state and current inputs.
  void evaluate();

  /// Applies one rising clock edge using the current inputs.
  void clockEdge();

  /// Makes the state and outputs unknown until the next reset.
  void invalidate();
}

/// Reads the value of a signal for a software model.
typedef SoftwareModelSignalReader = LogicValue Function(Logic signal);

/// Drives a module signal with a value computed by a software model.
typedef SoftwareModelSignalDriver = void Function(
    Logic signal, LogicValue value);

/// Runs [model] in place of the logic of the module that owns `clk`.
///
/// On a rising edge of `clk`, [loadEdgeInputs] gives the model the values
/// that flops on that edge sample, and the model takes its
/// [ClockedSoftwareModel.clockEdge]. An unknown clock invalidates the model.
/// When a signal of
/// [combinationalInputs] changes, [loadCombinationalInputs] gives the model
/// the current values. After either, the model is evaluated and
/// [driveOutputs] puts its outputs; a signal is put only when its value
/// differs from the last value driven. [driveOutputs] is also called once
/// immediately.
void runClockedSoftwareModel(
  ClockedSoftwareModel model, {
  required Logic clk,
  required Iterable<Logic> combinationalInputs,
  required void Function(SoftwareModelSignalReader read)
      loadCombinationalInputs,
  required void Function(SoftwareModelSignalReader read) loadEdgeInputs,
  required void Function(SoftwareModelSignalDriver drive) driveOutputs,
}) {
  final driven = <Logic, LogicValue>{};
  void drive(Logic target, LogicValue value) {
    if (driven[target] != value) {
      driven[target] = value;
      target.put(value);
    }
  }

  void refresh() {
    model.evaluate();
    driveOutputs(drive);
  }

  for (final input in combinationalInputs) {
    input.glitch.listen((_) {
      loadCombinationalInputs((signal) => signal.value);
      refresh();
    });
  }

  var pendingClock = false;
  LogicValue? clockBefore;
  clk.glitch.listen((event) {
    clockBefore ??= event.previousValue;
    if (pendingClock) {
      return;
    }
    pendingClock = true;
    // A clock that toggles in the clock-stable phase is derived from another
    // clock: its edge samples the values that are current then.
    final derivedClock = Simulator.phase == SimulatorPhase.clkStable;
    void update() {
      final before = clockBefore!;
      clockBefore = null;
      pendingClock = false;
      final after = clk.value;
      if (!before.isValid || !after.isValid) {
        model.invalidate();
      } else if (LogicValue.isPosedge(before, after, ignoreInvalid: true)) {
        loadEdgeInputs(
          derivedClock
              ? (signal) => signal.value
              : (signal) => signal.previousValue ?? signal.value,
        );
        model.clockEdge();
      } else {
        return;
      }
      loadEdgeInputs((signal) => signal.value);
      refresh();
    }

    if (derivedClock) {
      Simulator.registerClkStableAction(update);
    } else {
      unawaited(
        Simulator.clkStable.first.then<void>(
          (_) => update(),
          onError: (Object error, StackTrace stackTrace) {
            // The simulation ended before the clock settled.
            if (error is StateError) {
              pendingClock = false;
              clockBefore = null;
              return;
            }
            Error.throwWithStackTrace(error, stackTrace);
          },
        ),
      );
    }
  });
  driveOutputs(drive);
}
