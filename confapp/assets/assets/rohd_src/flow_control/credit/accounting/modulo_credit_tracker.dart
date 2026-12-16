// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// modulo_credit_tracker.dart
// Modulo cumulative advertised-limit credit accounting.
//
// 2026 August 1
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

/// Tracks a consumed total against a cumulative modulo advertised limit.
///
/// This is the accounting shape used by protocols such as PCI Express: a
/// receiver advertises the cumulative total the sender may consume, rather
/// than returning a local number of credits. Finite limits and consumed totals
/// wrap modulo `2^counterWidth`.
///
/// A finite update is accepted only when its forward distance from both the
/// consumed total and the previous limit is less than half the counter range.
/// This half-range invariant makes wraparound order unambiguous. The first
/// finite update is checked only against the consumed total. Infinite updates
/// bypass finite-distance checks.
///
/// `consumeCount` is a requested event count for the current cycle. Zero means
/// no event. Illegal consumption is rejected completely and reports
/// [underflow]. A valid update may authorize same-cycle consumption when
/// [allowSameCycleUpdate] is true.
/// {@category Flow Control}
class ModuloCreditTracker extends Module {
  /// Width of cumulative consumed and advertised-limit counters.
  final int counterWidth;

  /// Consumed total restored by reset and synchronous clear.
  final int initialConsumed;

  /// Advertised limit restored by reset and synchronous clear.
  final int initialAdvertisedLimit;

  /// Whether reset begins with a usable advertised limit.
  final bool initiallyInitialized;

  /// Whether reset begins in infinite-credit mode.
  final bool initialInfinite;

  /// Whether an accepted update may authorize consumption on the same edge.
  final bool allowSameCycleUpdate;

  /// Current cumulative consumed total.
  Logic get consumed => output('consumed');

  /// Current stored cumulative advertised limit.
  Logic get advertisedLimit => output('advertisedLimit');

  /// Finite modular distance from consumed total to effective limit.
  Logic get availableCredits => output('availableCredits');

  /// High when the current consume count may be committed completely.
  Logic get canConsume => output('canConsume');

  /// Count committed on the next edge, otherwise zero.
  Logic get acceptedConsumeCount => output('acceptedConsumeCount');

  /// High after initial limit provisioning.
  Logic get initialized => output('initialized');

  /// High while finite credit checks are bypassed.
  Logic get infinite => output('infinite');

  /// High when a non-zero consume request cannot be committed.
  Logic get underflow => output('underflow');

  /// High when a finite update violates the half-range invariant.
  Logic get updateOutOfWindow => output('updateOutOfWindow');

  /// High when an initialized finite limit update moves backward.
  Logic get staleUpdate => output('staleUpdate');

  /// Creates a cumulative modulo credit tracker.
  ModuloCreditTracker(
      {required Logic clk,
      required Logic reset,
      required Logic consumeCount,
      required Logic updateValid,
      required Logic advertisedLimit,
      required Logic infiniteCredits,
      required this.counterWidth,
      Logic? clear,
      this.initialConsumed = 0,
      this.initialAdvertisedLimit = 0,
      this.initiallyInitialized = false,
      this.initialInfinite = false,
      this.allowSameCycleUpdate = true,
      super.name = 'modulo_credit_tracker'})
      : super(
            definitionName: 'ModuloCreditTracker_W$counterWidth'
                '_C$initialConsumed'
                '_L$initialAdvertisedLimit'
                '_I${initiallyInitialized ? 1 : 0}'
                '_F${initialInfinite ? 1 : 0}'
                '_S${allowSameCycleUpdate ? 1 : 0}') {
    if (counterWidth < 2) {
      throw ArgumentError.value(
          counterWidth, 'counterWidth', 'Must be at least two.');
    }
    final modulus = 1 << counterWidth;
    if (initialConsumed < 0 || initialConsumed >= modulus) {
      throw ArgumentError.value(initialConsumed, 'initialConsumed',
          'Must fit the modulo counter width.');
    }
    if (initialAdvertisedLimit < 0 || initialAdvertisedLimit >= modulus) {
      throw ArgumentError.value(initialAdvertisedLimit,
          'initialAdvertisedLimit', 'Must fit the modulo counter width.');
    }
    if (advertisedLimit.width != counterWidth) {
      throw ArgumentError.value(advertisedLimit.width, 'advertisedLimit.width',
          'Must equal counterWidth.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localClear = clear == null ? Const(0) : addInput('clear', clear);
    final localConsume =
        addInput('consumeCount', consumeCount, width: consumeCount.width);
    final localUpdateValid = addInput('updateValid', updateValid);
    final localAdvertisedLimit =
        addInput('advertisedLimitUpdate', advertisedLimit, width: counterWidth);
    final localInfiniteCredits = addInput('infiniteCredits', infiniteCredits);

    final consumedRegister =
        Logic(name: '${name}_consumed', width: counterWidth);
    final limitRegister = Logic(name: '${name}_limit', width: counterWidth);
    final initializedRegister = Logic(name: '${name}_initialized');
    final infiniteRegister = Logic(name: '${name}_infinite');
    final reinitializing =
        (localReset | localClear).named('${name}_reinitializing');
    final activeUpdate =
        (localUpdateValid & ~reinitializing).named('${name}_active_update');
    final updateDistance = (localAdvertisedLimit - consumedRegister)
        .named('${name}_update_distance');
    final limitAdvance =
        (localAdvertisedLimit - limitRegister).named('${name}_limit_advance');
    final finiteUpdate =
        (activeUpdate & ~localInfiniteCredits).named('${name}_finite_update');
    final updateDistanceAmbiguous =
        (finiteUpdate & updateDistance[counterWidth - 1])
            .named('${name}_update_distance_ambiguous');
    final updateMovesBackward = (finiteUpdate &
            initializedRegister &
            ~infiniteRegister &
            limitAdvance[counterWidth - 1])
        .named('${name}_update_moves_backward');
    final validUpdate =
        (activeUpdate & ~updateDistanceAmbiguous & ~updateMovesBackward)
            .named('${name}_valid_update');
    final useUpdateNow = (allowSameCycleUpdate ? validUpdate : Const(0))
        .named('${name}_use_update_now');
    final effectiveInitialized = (initializedRegister | useUpdateNow)
        .named('${name}_effective_initialized');
    final effectiveInfinite =
        mux(useUpdateNow, localInfiniteCredits, infiniteRegister)
            .named('${name}_effective_infinite');
    final effectiveLimit =
        mux(useUpdateNow, localAdvertisedLimit, limitRegister)
            .named('${name}_effective_limit');
    final available =
        (effectiveLimit - consumedRegister).named('${name}_available');
    final calculationWidth = max(counterWidth, localConsume.width) + 1;
    final consumeFits = (~available
            .zeroExtend(calculationWidth)
            .lt(localConsume.zeroExtend(calculationWidth)))
        .named('${name}_consume_fits');
    final creditsAvailableForConsume = (effectiveInfinite | consumeFits)
        .named('${name}_credits_available_for_consume');
    final consumptionAllowed =
        (~reinitializing & effectiveInitialized & creditsAvailableForConsume)
            .named('${name}_consumption_allowed');
    final acceptedConsume = mux(consumptionAllowed, localConsume,
            Const(0, width: localConsume.width))
        .named('${name}_accepted_consume');
    final nextConsumed = (consumedRegister.zeroExtend(calculationWidth) +
            acceptedConsume.zeroExtend(calculationWidth))
        .named('${name}_next_consumed');

    addOutput('consumed', width: counterWidth) <= consumedRegister;
    addOutput('advertisedLimit', width: counterWidth) <= limitRegister;
    addOutput('availableCredits', width: counterWidth) <=
        mux(effectiveInfinite, Const(modulus - 1, width: counterWidth),
            available);
    addOutput('canConsume') <= consumptionAllowed;
    addOutput('acceptedConsumeCount', width: localConsume.width) <=
        acceptedConsume;
    addOutput('initialized') <= initializedRegister;
    addOutput('infinite') <= infiniteRegister;
    addOutput('underflow') <=
        ~reinitializing & localConsume.neq(0) & ~consumptionAllowed;
    addOutput('updateOutOfWindow') <= updateDistanceAmbiguous;
    addOutput('staleUpdate') <= updateMovesBackward;

    Sequential(localClk, reset: localReset, resetValues: {
      consumedRegister: initialConsumed,
      limitRegister: initialAdvertisedLimit,
      initializedRegister: initiallyInitialized ? 1 : 0,
      infiniteRegister: initialInfinite ? 1 : 0,
    }, [
      If(localClear, then: [
        consumedRegister < initialConsumed,
        limitRegister < initialAdvertisedLimit,
        initializedRegister < (initiallyInitialized ? 1 : 0),
        infiniteRegister < (initialInfinite ? 1 : 0),
      ], orElse: [
        consumedRegister < nextConsumed.getRange(0, counterWidth),
        If(validUpdate, then: [
          limitRegister < localAdvertisedLimit,
          initializedRegister < 1,
          infiniteRegister < localInfiniteCredits,
        ])
      ])
    ]);
  }
}
