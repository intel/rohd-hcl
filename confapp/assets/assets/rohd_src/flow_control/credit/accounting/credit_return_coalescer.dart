// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_return_coalescer.dart
// Counted, policy-scheduled credit return batching.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Generates when a pending credit batch may be released.
///
/// Stateful policies may update only from [released] or [creditReturned].
typedef CreditReturnReleaseGenerator = Logic Function(
    {required Logic pending,
    required Logic creditReturned,
    required Logic released,
    required Logic clk,
    required Logic reset,
    required String name});

/// Creates a policy that permits one batch every [releasePeriod] cycles.
CreditReturnReleaseGenerator periodicCreditReturnReleaseGenerator(
        {required int releasePeriod}) =>
    (
        {required pending,
        required creditReturned,
        required released,
        required clk,
        required reset,
        required name}) {
      final timerWidth = max(1, releasePeriod.log2Ceil);
      final timer = Logic(name: '${name}_release_timer', width: timerWidth);
      final due = timer.eq(releasePeriod - 1).named('${name}_release_due');
      Sequential(clk, reset: reset, resetValues: {
        timer: 0
      }, [
        If(due,
            then: [timer < 0],
            orElse: [timer < timer + Const(1, width: timerWidth)])
      ]);
      return due;
    };

/// Coalesces individual returned-credit events into accepted counted releases.
///
/// A return is never silently discarded: [overflow] flags an event that cannot
/// fit in `maximumPending`. The release policy controls when a batch may be
/// offered, while `releaseReady` controls when that batch is consumed. The
/// release count is bounded by `maximumBatch`.
/// {@category Flow Control}
class CreditReturnCoalescer extends Module {
  /// Maximum number of unreleased return events retained.
  final int maximumPending;

  /// Maximum credit count in one release transaction.
  final int maximumBatch;

  /// Pool attributed to every emitted return event.
  final int pool;

  late final ReadyValidInterface<CreditReturnEvent> _release;

  /// Current unreleased credit count.
  Logic get pending => output('pending');

  /// High for a returned event that cannot be retained.
  Logic get overflow => output('overflow');

  /// High when a counted release is offered.
  Logic get releaseValid => output('releaseValid');

  /// Count carried by the offered release.
  Logic get releaseCount => output('releaseCount');

  /// Pool carried by the offered release.
  Logic get releasePool => output('releasePool');

  /// Creates a policy-controlled counted return coalescer.
  CreditReturnCoalescer(
      {required Logic clk,
      required Logic reset,
      required Logic creditReturned,
      required this.maximumPending,
      required this.maximumBatch,
      Logic? releaseReady,
      ReadyValidInterface<CreditReturnEvent>? returnOutput,
      this.pool = 0,
      CreditReturnReleaseGenerator? releaseGenerator,
      String name = 'credit_return_coalescer'})
      : super(
            definitionName:
                'CreditReturnCoalescer_P${maximumPending}_B$maximumBatch'
                '_O${returnOutput == null ? 0 : returnOutput.data.poolCount}'
                '_I$pool',
            name: name) {
    if (maximumPending < 1) {
      throw ArgumentError.value(
          maximumPending, 'maximumPending', 'Must be at least one.');
    }
    if (maximumBatch < 1 || maximumBatch > maximumPending) {
      throw ArgumentError.value(
          maximumBatch,
          'maximumBatch'
          'Must be between one and maximumPending.');
    }
    if ((releaseReady == null) == (returnOutput == null)) {
      throw ArgumentError(
          'Provide exactly one of releaseReady or returnOutput.');
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localCreditReturned = addInput('creditReturned', creditReturned);
    final countWidth = widthFor(maximumPending + 1);
    if (returnOutput != null &&
        (returnOutput.data.countWidth != countWidth ||
            pool < 0 ||
            pool >= returnOutput.data.poolCount)) {
      throw ArgumentError.value(returnOutput, 'returnOutput',
          'Must have countWidth $countWidth and contain pool $pool.');
    }
    if (returnOutput == null) {
      _release = ReadyValidInterface<CreditReturnEvent>(
          CreditReturnEvent(countWidth: countWidth));
      _release.ready <= addInput('releaseReady', releaseReady!);
    } else {
      _release = addPairInterfaceFrom(
        IrrevocableReadyValidInterface<CreditReturnEvent>(
            returnOutput.data.clone()),
        returnOutput,
        PairRole.provider,
        uniquify: (original) => 'returnOutput_$original',
      );
    }
    final pendingRegister = Logic(name: '${name}_pending', width: countWidth);
    final released = Logic(name: '${name}_released');
    final effectiveReleaseGenerator = releaseGenerator ??
        periodicCreditReturnReleaseGenerator(releasePeriod: 1);
    final releaseAllowed = effectiveReleaseGenerator(
            pending: pendingRegister,
            creditReturned: localCreditReturned,
            released: released,
            clk: localClk,
            reset: localReset,
            name: name)
        .named('${name}_release_allowed');
    if (releaseAllowed.width != 1) {
      throw ArgumentError.value(
          releaseGenerator,
          'releaseGenerator'
          'Must produce a one-bit release decision.');
    }
    final nonEmpty = pendingRegister.neq(0).named('${name}_non_empty');
    final batchCount = mux(
            pendingRegister.lte(Const(maximumBatch, width: countWidth)),
            pendingRegister,
            Const(maximumBatch, width: countWidth))
        .named('${name}_batch_count');
    final offeringRegister = Logic(name: '${name}_offering');
    final offeredCountRegister =
        Logic(name: '${name}_offered_count', width: countWidth);
    final typedOutput = returnOutput != null;
    final startOffer =
        (typedOutput ? ~offeringRegister & releaseAllowed & nonEmpty : Const(0))
            .named('${name}_start_offer');
    final offeredValid = (typedOutput
            ? offeringRegister | startOffer
            : releaseAllowed & nonEmpty)
        .named('${name}_offered_valid');
    final offeredCount = typedOutput
        ? mux(offeringRegister, offeredCountRegister, batchCount)
        : batchCount;
    final namedOfferedCount = offeredCount.named('${name}_offered_count_value');
    final releaseValidOutput = addOutput('releaseValid');
    final releaseCountOutput = addOutput('releaseCount', width: countWidth);
    final releasePoolOutput =
        addOutput('releasePool', width: _release.data.pool.width);
    final pendingOutput = addOutput('pending', width: countWidth);
    final overflowOutput = addOutput('overflow');
    releaseValidOutput <= offeredValid;
    releaseCountOutput <= namedOfferedCount;
    releasePoolOutput <= Const(pool, width: _release.data.pool.width);
    _release.valid <= offeredValid;
    _release.data.count <= namedOfferedCount;
    _release.data.pool <= Const(pool, width: _release.data.pool.width);
    pendingOutput <= pendingRegister;
    released <= offeredValid & _release.ready;
    final roomFromRelease = (pendingRegister - namedOfferedCount)
        .named('${name}_room_from_release');
    final pendingHasRoomOrRelease =
        (~pendingRegister.eq(maximumPending) | released)
            .named('${name}_pending_has_room_or_release');
    final returnAccepted = (localCreditReturned & pendingHasRoomOrRelease)
        .named('${name}_return_accepted');
    overflowOutput <= localCreditReturned & ~returnAccepted;

    Sequential(localClk, reset: localReset, resetValues: {
      pendingRegister: 0,
      offeringRegister: 0,
      offeredCountRegister: 0,
    }, [
      If(released & returnAccepted, then: [
        pendingRegister < roomFromRelease + Const(1, width: countWidth)
      ]),
      If(released & ~returnAccepted, then: [pendingRegister < roomFromRelease]),
      If(~released & returnAccepted, then: [
        pendingRegister < pendingRegister + Const(1, width: countWidth)
      ]),
      If(released, then: [
        offeringRegister < 0,
      ], orElse: [
        If(startOffer, then: [
          offeringRegister < 1,
          offeredCountRegister < batchCount,
        ])
      ])
    ]);
  }
}
