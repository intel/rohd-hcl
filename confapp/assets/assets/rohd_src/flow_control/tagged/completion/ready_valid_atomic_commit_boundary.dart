// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_atomic_commit_boundary.dart
// Registered all-or-nothing retirement side-effect boundary.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Selects whether an atomic commit effect is required for a candidate.
typedef AtomicCommitEffectEnable<CommitType extends Logic> = Logic Function(
    CommitType candidate);

/// Drives the typed payload of an atomic commit effect.
typedef AtomicCommitEffectWriter<CommitType extends Logic,
        EffectType extends Logic>
    = void Function(
        EffectType effect, CommitType candidate, List<Logic> sidebands);

/// Selects a candidate key used to suppress a replayed committed transaction.
typedef AtomicCommitReplayKey<CommitType extends Logic> = Logic Function(
    CommitType candidate);

/// Policy-neutral interface for one typed ready/valid commit effect.
///
/// The boundary owns the shared pending transaction and commit arbitration.
/// Implementations retain the concrete payload type of their downstream
/// channel, allowing one commit to drive heterogeneous side effects.
abstract interface class AtomicCommitEffect<CommitType extends Logic> {
  /// Downstream readiness for this effect.
  Logic get ready;

  /// Whether this effect is required by [candidate].
  Logic required(CommitType candidate);

  /// Connects the effect channel and drives its retained payload.
  void connect(
    Module module,
    CommitType candidate, {
    required String portPrefix,
  });

  /// Drives the effect valid signal for an atomic commit.
  void setValid(Logic valid);

  /// Stable identity used in the generated module definition name.
  String get definitionIdentity;
}

/// Adapts a typed ready/valid channel to an atomic commit effect.
///
/// [requiredWhen] may disable the effect for candidates that do not produce
/// that side effect. Disabled effects do not constrain the atomic commit's
/// readiness and remain invalid.
class ReadyValidAtomicCommitEffect<CommitType extends Logic,
    EffectType extends Logic> implements AtomicCommitEffect<CommitType> {
  /// Downstream channel driven by this effect.
  final ReadyValidInterface<EffectType> downstream;

  /// Predicate identifying candidates that require this effect.
  // The callback is intentionally invariant with the effect's candidate type.
  // ignore: unsafe_variance
  final AtomicCommitEffectEnable<CommitType> requiredWhen;

  /// Writer for the retained effect payload.
  ///
  /// The third argument contains boundary-local copies of [sidebands].
  // The callback is intentionally invariant with the effect's candidate type.
  // ignore: unsafe_variance
  final AtomicCommitEffectWriter<CommitType, EffectType> writeData;

  /// Signals sampled by the effect writer through the boundary input ports.
  final List<Logic> sidebands;

  /// Identity included in the parent definition name.
  @override
  final String definitionIdentity;

  /// Boundary-local downstream channel.
  late final ReadyValidInterface<EffectType> channel;

  /// Creates a typed atomic commit effect adapter.
  ReadyValidAtomicCommitEffect({
    required this.downstream,
    required this.requiredWhen,
    required this.writeData,
    required this.definitionIdentity,
    List<Logic> sidebands = const [],
  }) : sidebands = List.unmodifiable(sidebands) {
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(definitionIdentity)) {
      throw ArgumentError.value(
        definitionIdentity,
        'definitionIdentity',
        'Must be a valid SystemVerilog identifier fragment.',
      );
    }
  }

  @override
  Logic get ready => channel.ready;

  @override
  Logic required(CommitType candidate) => requiredWhen(candidate);

  @override
  void connect(
    Module module,
    CommitType candidate, {
    required String portPrefix,
  }) {
    downstream.requireConsumerComposableWith(ReadyValidContract.readyThenValid,
        providerName: module.name);
    channel = module.addPairInterfaceFrom(
        ReadyThenValidInterface<EffectType>(downstream.data.cloneTyped()),
        downstream,
        PairRole.provider,
        uniquify: (original) => '${portPrefix}_$original');
    final localSidebands = [
      for (var index = 0; index < sidebands.length; index++)
        module.addInput(
          '${portPrefix}_sideband_$index',
          sidebands[index],
          width: sidebands[index].width,
        ),
    ];
    writeData(channel.data, candidate, localSidebands);
  }

  @override
  void setValid(Logic valid) {
    channel.valid <= valid;
  }
}

String _atomicCommitDefinitionName<CommitType extends Logic>(
    ReadyValidInterface<CommitType> candidate,
    List<AtomicCommitEffect<CommitType>> effects,
    bool hasReplayKey,
    String policyIdentity) {
  final effectGeometry =
      effects.map((effect) => effect.definitionIdentity).join('_');
  return 'ReadyValidAtomicCommitBoundary_'
      'W${candidate.data.width}_E${effects.length}_'
      '${hasReplayKey ? 'Replay' : 'NoReplay'}_'
      '${effectGeometry.isEmpty ? 'NoEffects' : effectGeometry}_'
      '$policyIdentity';
}

/// Registers a candidate and commits all required side effects atomically.
///
/// A candidate is captured into one entry of pending storage. The candidate
/// remains held until [commitOutput] and every effect required by that
/// candidate can be accepted in the same cycle. Effect valid signals are
/// gated by that single commit decision, so no downstream effect observes a
/// partial transaction.
///
/// Output consumers, including effects, must drive ready independently of
/// valid. Outputs have a ready-then-valid contract, not an irrevocable one.
/// Insert storage after an output when its next consumer needs valid first.
///
/// `flush` discards a pending candidate, blocks admission, and suppresses all
/// effects. When `replayKey` is supplied, a candidate with the same key as
/// the most recently committed candidate is accepted at the input boundary
/// but not captured again until the key changes or a flush occurs.
/// {@category Flow Control}
class ReadyValidAtomicCommitBoundary<CommitType extends Logic> extends Module {
  /// Candidate transaction consumed by the boundary.
  late final ReadyValidInterface<CommitType> candidate;

  /// Retained candidate forwarded when the atomic commit occurs.
  late final ReadyValidInterface<CommitType> commitOutput;

  /// Configured heterogeneous side-effect channels.
  final List<AtomicCommitEffect<CommitType>> effects;

  /// High while a candidate is retained.
  Logic get occupied => output('occupied');

  /// Pulses while a new candidate is captured into pending storage.
  Logic get captured => output('captured');

  /// High when the retained transaction is being committed this cycle.
  Logic get commit => output('commit');

  /// Creates a registered atomic commit boundary.
  ///
  /// When using [replayKey], provide a distinct [policyIdentity] to identify
  /// the key selection in the generated definition.
  ReadyValidAtomicCommitBoundary({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<CommitType> candidate,
    required ReadyValidInterface<CommitType> commitOutput,
    List<AtomicCommitEffect<CommitType>> effects = const [],
    Logic? flush,
    AtomicCommitReplayKey<CommitType>? replayKey,
    String policyIdentity = 'default',
    super.name = 'ready_valid_atomic_commit_boundary',
  })  : effects = List.unmodifiable(effects),
        super(
          definitionName: _atomicCommitDefinitionName(
            candidate,
            effects,
            replayKey != null,
            policyIdentity,
          ),
        ) {
    if (candidate.data.width < 1 ||
        !rohdPayloadsCompatible([candidate.data, commitOutput.data],
            ignoreConstantNames: true)) {
      throw ArgumentError(
        'Atomic commit candidate and output payload widths must match.',
      );
    }
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_]*$').hasMatch(policyIdentity)) {
      throw ArgumentError.value(
        policyIdentity,
        'policyIdentity',
        'Must be a valid SystemVerilog identifier fragment.',
      );
    }
    if (replayKey != null && policyIdentity == 'default') {
      throw ArgumentError.value(policyIdentity, 'policyIdentity',
          'A replay key requires a distinct policy identity.');
    }
    candidate.requireProviderComposableWith(ReadyValidContract.readyAndValid,
        consumerName: name);
    commitOutput.requireConsumerComposableWith(
        ReadyValidContract.readyThenValid,
        providerName: name);

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFlush = addInput('flush', flush ?? Const(0));
    this.candidate = addPairInterface(candidate, PairRole.consumer,
        uniquify: (original) => 'candidate_$original');
    this.commitOutput = addPairInterfaceFrom(
        ReadyThenValidInterface<CommitType>(commitOutput.data.cloneTyped()),
        commitOutput,
        PairRole.provider,
        uniquify: (original) => 'commitOutput_$original');

    final pending = Logic(name: 'pending');
    final pendingCandidate =
        this.candidate.data.cloneTyped(name: 'pendingCandidate');
    final replayGuard = Logic(name: 'replayGuard');
    final offeredReplayKey = replayKey?.call(this.candidate.data);
    final pendingReplayKey = replayKey?.call(pendingCandidate);
    final replayKeyRegister = Logic(
      name: 'replayKey',
      width: offeredReplayKey?.width ?? 1,
    );

    addOutput('occupied') <= pending;
    addOutput('captured');
    addOutput('commit');

    for (var index = 0; index < effects.length; index++) {
      effects[index].connect(
        this,
        pendingCandidate,
        portPrefix: 'effect_${index}_${effects[index].definitionIdentity}',
      );
    }

    Logic effectsReady = Const(1);
    final requiredEffects = <Logic>[];
    for (final effect in effects) {
      final required = effect.required(pendingCandidate);
      requiredEffects.add(required);
      effectsReady = effectsReady & (~required | effect.ready);
    }

    final repeatsCommittedCandidate = replayKey == null
        ? Const(0)
        : replayGuard &
            this.candidate.valid &
            offeredReplayKey!.eq(replayKeyRegister);
    this.candidate.ready <= ~pending & ~localFlush;
    final capture = this.candidate.accepted & ~repeatsCommittedCandidate;
    final commit =
        pending & ~localFlush & this.commitOutput.ready & effectsReady;
    this.commitOutput.valid <= commit;
    this.commitOutput.data <= pendingCandidate;
    for (var index = 0; index < effects.length; index++) {
      effects[index].setValid(commit & requiredEffects[index]);
    }
    output('captured') <= capture;
    output('commit') <= commit;

    Sequential(
      localClk,
      reset: localReset,
      resetValues: {
        pending: 0,
        pendingCandidate: 0,
        replayGuard: 0,
        replayKeyRegister: 0,
      },
      [
        If(
          localFlush,
          then: [
            pending < 0,
            replayGuard < 0,
          ],
          orElse: [
            if (replayKey != null)
              If(
                replayGuard &
                    (~this.candidate.valid |
                        offeredReplayKey!.neq(replayKeyRegister)),
                then: [replayGuard < 0],
              ),
            If(
              commit,
              then: [
                pending < 0,
                if (replayKey != null) ...[
                  replayGuard < 1,
                  replayKeyRegister < pendingReplayKey,
                ],
              ],
              orElse: [
                If(
                  capture,
                  then: [
                    pending < 1,
                    pendingCandidate < this.candidate.data,
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
