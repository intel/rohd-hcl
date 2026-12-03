// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_routing.dart
// Combinational ready/valid routing primitives built on existing arbiters.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:collection';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

String _routingPayloadIdentity(Iterable<Logic> payloads) =>
    payloads.map((data) {
      final shape = payloadShapeIdentity(data);
      return 'N${data.name.length}_${data.name}_S${shape.length}_$shape';
    }).join('_');

void _validateFanoutPayloads(Logic input, Iterable<Logic> outputs) {
  if (outputs.any((output) =>
      !rohdPayloadsCompatible([input, output], ignoreConstantNames: true))) {
    throw ArgumentError('Input and output payloads must be compatible.');
  }
}

/// A ready/valid mux with orthogonal arbitration and ownership retention.
///
/// [policy] proposes a [candidate]. [selection] may retain that owner according
/// to [retentionPolicy], while [grant] additionally requires the selected
/// upstream to be valid. Runtime `policyInputs`, such as age or occupancy
/// scores, cross this module boundary explicitly.
/// {@category Flow Control}
class ReadyValidPolicyMux<LogicType extends Logic> extends Module {
  /// Number of arbitrated upstreams.
  final int inputCount;

  /// Arbitration selection algorithm.
  final ArbitrationPolicy policy;

  /// Ownership-retention behavior.
  final ArbitrationRetentionPolicy retentionPolicy;

  /// Event used to advance arbitration policy state.
  final ArbitrationAdvanceMode advanceMode;

  late final List<ReadyValidInterface<LogicType>> _upstreams;
  late final ReadyValidInterface<LogicType> _downstream;

  /// One-hot candidate proposed by [policy].
  Logic get candidate => output('candidate');

  /// One-hot selected owner, which may be retained across request gaps.
  Logic get selection => output('selection');

  /// Active one-hot grant, masked by each upstream's valid signal.
  Logic get grant => output('grant');

  /// One active grant bit per upstream.
  List<Logic> get grants => grant.elements;

  /// One-hot accepted active grant.
  Logic get acceptedGrant => output('acceptedGrant');

  /// One-hot owner completion used to advance [policy].
  Logic get completedGrant => output('completedGrant');

  /// High while [selection] is retained.
  Logic get locked => output('locked');

  /// Creates a policy-controlled ready/valid mux.
  ReadyValidPolicyMux({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<LogicType>> upstreams,
    required ReadyValidInterface<LogicType> downstream,
    required this.policy,
    this.advanceMode = ArbitrationAdvanceMode.onAccepted,
    this.retentionPolicy = ArbitrationRetentionPolicy.none,
    List<Logic> policyInputs = const [],
    Logic? complete,
    Logic? captureOwner,
    Logic? releaseOwner,
    String name = 'ready_valid_policy_mux',
    String? definitionName,
  })  : inputCount = upstreams.length,
        super(
          definitionName: definitionName ??
              'ReadyValidPolicyMux_policy_mux_core_N${upstreams.length}_'
                  '${upstreams.isEmpty ? 'empty' : upstreams.first.data.name}_'
                  'P${policy.identity}_A${advanceMode.name}_'
                  'R${retentionPolicy.name}_'
                  'I${policyInputs.map((input) => input.width).join('_')}',
          name: name,
        ) {
    if (upstreams.isEmpty) {
      throw ArgumentError.value(upstreams, 'upstreams', 'Must not be empty.');
    }
    if (retentionPolicy == ArbitrationRetentionPolicy.lockUntilRelease &&
        (captureOwner == null || releaseOwner == null)) {
      throw ArgumentError(
        'lockUntilRelease retention requires capture and release controls.',
      );
    }
    if (retentionPolicy != ArbitrationRetentionPolicy.lockUntilRelease &&
        (captureOwner != null || releaseOwner != null)) {
      throw ArgumentError(
        'Capture and release controls are valid only with '
        'lockUntilRelease retention.',
      );
    }
    if (advanceMode == ArbitrationAdvanceMode.onCompletion &&
        complete == null) {
      throw ArgumentError(
        'onCompletion advancement requires a complete event.',
      );
    }
    if (advanceMode != ArbitrationAdvanceMode.onCompletion &&
        complete != null) {
      throw ArgumentError(
        'A complete event is valid only with onCompletion advancement.',
      );
    }
    for (var index = 0; index < upstreams.length; index++) {
      upstreams[index].requireProviderComposableWith(
        ReadyValidContract.validThenReady,
        consumerName: '$name upstream $index',
      );
    }
    downstream.requireConsumerComposableWith(
      ReadyValidContract.readyAndValid,
      providerName: name,
    );

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    _upstreams = UnmodifiableListView([
      for (var index = 0; index < inputCount; index++)
        addPairInterface(
          upstreams[index],
          PairRole.consumer,
          uniquify: (original) => 'upstream_${index}_$original',
        ),
    ]);
    _downstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    final localPolicyInputs = [
      for (var index = 0; index < policyInputs.length; index++)
        addInput(
          'policyInput_$index',
          policyInputs[index],
          width: policyInputs[index].width,
        ),
    ];
    final localComplete =
        complete == null ? null : addInput('complete', complete);
    final localCapture =
        captureOwner == null ? null : addInput('captureOwner', captureOwner);
    final localRelease =
        releaseOwner == null ? null : addInput('releaseOwner', releaseOwner);

    final service = Logic(name: '${name}_service');
    final payloads = [
      for (var index = 0; index < inputCount; index++)
        _upstreams[index].data.clone() as LogicType,
    ];
    final requests = [
      for (var index = 0; index < inputCount; index++)
        Logic(name: '${name}_request_$index'),
    ];
    for (var index = 0; index < inputCount; index++) {
      payloads[index] <= _upstreams[index].data;
      requests[index] <= _upstreams[index].valid;
    }
    final coreFunctor = PolicyMuxCoreFunctor<LogicType>(
      inputCount: inputCount,
      policy: policy,
      advanceMode: advanceMode,
      retentionPolicy: retentionPolicy,
      policyInputWidths: localPolicyInputs.map((input) => input.width).toList(),
    );
    final binding = coreFunctor.construct(
      PolicyMuxCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        payloads: payloads,
        requests: requests,
        service: service,
        policyInputs: localPolicyInputs,
        complete: localComplete,
        captureOwner: localCapture,
        releaseOwner: localRelease,
      ),
      name: '${name}_core',
    );
    service <= _downstream.ready;
    addOutput('candidate', width: inputCount) <= binding.candidate;
    addOutput('selection', width: inputCount) <= binding.selection;
    addOutput('grant', width: inputCount) <= binding.grant;
    addOutput('acceptedGrant', width: inputCount) <= binding.acceptedGrant;
    addOutput('completedGrant', width: inputCount) <= binding.completedGrant;
    addOutput('locked') <= binding.locked;

    _downstream.valid <= binding.valid;
    _downstream.data <= binding.selectedData;
    for (var index = 0; index < inputCount; index++) {
      _upstreams[index].ready <= binding.grant[index] & service;
    }
  }
}

/// A combinational lowest-index-wins ready/valid mux.
///
/// The mux forwards one valid upstream interface to [downstream]. Only the
/// selected upstream interface receives downstream ready. Selection can change
/// while downstream is stalled if a selected provider withdraws valid, so the
/// downstream interface remains contract-generic. Add a storage stage after
/// this mux when an irrevocable downstream offer is required.
///
/// [LogicType] may be a scalar [Logic] or a typed [LogicStructure].
/// {@category Flow Control}
class ReadyValidPriorityMux<LogicType extends Logic> extends Module {
  /// Number of upstream interfaces.
  final int inputCount;

  /// Upstream interfaces accepted by this mux.
  late final List<ReadyValidInterface<LogicType>> upstreams;

  /// Downstream interface driven by this mux.
  late final ReadyValidInterface<LogicType> downstream;

  /// One-hot selection produced by the priority arbiter.
  Logic get grant => output('grant');

  /// Creates a lowest-index-wins ready/valid mux.
  ReadyValidPriorityMux({
    required List<ReadyValidInterface<LogicType>> upstreams,
    required ReadyValidInterface<LogicType> downstream,
    String name = 'ready_valid_priority_mux',
  })  : inputCount = upstreams.length,
        super(
          definitionName: 'ReadyValidPriorityMux_N${upstreams.length}_'
              '${upstreams.isEmpty ? 'empty' : upstreams.first.data.name}',
          name: name,
        ) {
    if (upstreams.isEmpty) {
      throw ArgumentError.value(upstreams, 'upstreams', 'Must not be empty.');
    }
    for (var index = 0; index < upstreams.length; index++) {
      upstreams[index].requireProviderComposableWith(
        ReadyValidContract.validThenReady,
        consumerName: '$name upstream $index',
      );
    }
    downstream.requireConsumerComposableWith(
      ReadyValidContract.readyAndValid,
      providerName: name,
    );

    this.upstreams = UnmodifiableListView([
      for (var index = 0; index < inputCount; index++)
        addPairInterface(
          upstreams[index],
          PairRole.consumer,
          uniquify: (original) => 'upstream_${index}_$original',
        ),
    ]);
    this.downstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    addOutput('grant', width: inputCount);

    final arbiter = PriorityArbiter(
      this.upstreams.map((upstream) => upstream.valid).toList(),
      name: '${name}_arbiter',
    );
    grant <= arbiter.grants.rconcat();
    this.downstream.valid <= grant.or();

    Logic selectedData = this.upstreams.last.data;
    for (var index = inputCount - 2; index >= 0; index--) {
      selectedData = mux(
        arbiter.grants[index],
        this.upstreams[index].data,
        selectedData,
      ).named('${name}_selected_data_$index');
    }
    this.downstream.data <= selectedData;

    for (var index = 0; index < inputCount; index++) {
      this.upstreams[index].ready <=
          arbiter.grants[index] & this.downstream.ready;
    }
  }
}

/// A fair ready/valid mux that rotates only after an accepted transfer.
///
/// The selected upstream interface alone receives downstream ready. Its
/// round-robin preference advances only when that transfer is accepted, so
/// downstream backpressure does not consume arbitration turns. The downstream
/// interface remains contract-generic; add storage when an irrevocable offer
/// is required.
///
/// [LogicType] may be a scalar [Logic] or a typed [LogicStructure].
/// {@category Flow Control}
class ReadyValidRoundRobinMux<LogicType extends Logic>
    extends ReadyValidPolicyMux<LogicType> {
  /// Creates a transfer-gated round-robin ready/valid mux.
  ReadyValidRoundRobinMux({
    required super.clk,
    required super.reset,
    required super.upstreams,
    required super.downstream,
    super.name = 'ready_valid_round_robin_mux',
  }) : super(
          policy: roundRobinArbitrationPolicy,
          definitionName: 'ReadyValidRoundRobinMux_policy_mux_core_'
              'N${upstreams.length}_'
              '${upstreams.isEmpty ? 'empty' : upstreams.first.data.name}',
        );
}

/// A fair framed mux that retains ownership of an accepted multi-beat frame.
///
/// The mux arbitrates only at frame boundaries. Once it accepts a non-final
/// beat from an input, that input remains selected until its terminal beat
/// is accepted. Round-robin preference advances after the complete frame, not
/// after individual beats. This prevents interleaving frames without assigning
/// any protocol-specific meaning to the framed payload.
/// {@category Flow Control}
class ReadyValidFrameLockingRoundRobinMux<LogicType extends Logic>
    extends Module {
  static String _firstDataName(Iterable<Logic> data) =>
      data.isEmpty ? 'empty' : data.first.name;

  static String _definitionName<LogicType extends Logic>(
    List<ReadyValidInterface<Frame<LogicType>>> upstreams,
  ) {
    final dataName = _firstDataName(
      upstreams.map((upstream) => upstream.data.data),
    );
    return 'ReadyValidFrameLockingRoundRobinMux_N${upstreams.length}_'
        '$dataName';
  }

  /// Number of upstream interfaces.
  final int inputCount;

  late final List<ReadyValidInterface<Frame<LogicType>>> _upstreams;
  late final ReadyValidInterface<Frame<LogicType>> _downstream;

  /// One-hot selected owner, held while a multi-beat frame is in progress.
  Logic get selection => output('selection');

  /// Active one-hot grant, masked by the selected upstream's valid signal.
  Logic get grant => output('grant');

  /// One active grant bit per upstream.
  List<Logic> get grants => grant.elements;

  /// High while a nonterminal frame owner is retained.
  Logic get locked => output('locked');

  /// Creates a frame-locking round-robin mux.
  ReadyValidFrameLockingRoundRobinMux({
    required Logic clk,
    required Logic reset,
    required List<ReadyValidInterface<Frame<LogicType>>> upstreams,
    required ReadyValidInterface<Frame<LogicType>> downstream,
    String name = 'ready_valid_frame_locking_round_robin_mux',
  })  : inputCount = upstreams.length,
        super(definitionName: _definitionName(upstreams), name: name) {
    if (upstreams.isEmpty) {
      throw ArgumentError.value(upstreams, 'upstreams', 'Must not be empty.');
    }
    for (var index = 0; index < upstreams.length; index++) {
      upstreams[index].requireProviderComposableWith(
        ReadyValidContract.validThenReady,
        consumerName: '$name upstream $index',
      );
    }
    downstream.requireConsumerComposableWith(
      ReadyValidContract.readyAndValid,
      providerName: name,
    );

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    _upstreams = UnmodifiableListView([
      for (var index = 0; index < inputCount; index++)
        addPairInterface(
          upstreams[index],
          PairRole.consumer,
          uniquify: (original) => 'upstream_${index}_$original',
        ),
    ]);
    _downstream = addPairInterface(
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );
    addOutput('selection', width: inputCount);
    addOutput('grant', width: inputCount);
    addOutput('locked');

    final policyMux = ReadyValidPolicyMux<Frame<LogicType>>(
      clk: localClk,
      reset: localReset,
      upstreams: _upstreams,
      downstream: _downstream,
      policy: roundRobinArbitrationPolicy,
      advanceMode: ArbitrationAdvanceMode.onCompletion,
      retentionPolicy: ArbitrationRetentionPolicy.lockUntilRelease,
      complete: _downstream.accepted & _downstream.data.last,
      captureOwner: _downstream.accepted & ~_downstream.data.last,
      releaseOwner: _downstream.accepted & _downstream.data.last,
      name: '${name}_policy_mux',
    );
    selection <= policyMux.selection;
    grant <= policyMux.grant;
    locked <= policyMux.locked;
  }
}

/// A combinational ready/valid demux controlled by `select`.
///
/// Only the selected downstream interface receives valid and payload. The
/// upstream interface receives ready from that selected interface. An out of
/// range selection backpressures upstream and presents no downstream offer.
///
/// The payload may be a scalar logic signal or a typed logic structure.
/// {@category Flow Control}
class ReadyValidDemux<LogicType extends Logic> extends Module {
  /// Number of downstream interfaces.
  final int outputCount;

  /// Upstream interface routed by this demux.
  late final ReadyValidInterface<LogicType> upstream;

  /// Downstream interfaces selected by `select`.
  late final List<ReadyValidInterface<LogicType>> downstreams;

  /// Combinational downstream selection.
  @protected
  late final Logic select;

  /// Creates a ready/valid demux.
  ReadyValidDemux({
    required ReadyValidInterface<LogicType> upstream,
    required List<ReadyValidInterface<LogicType>> downstreams,
    required Logic select,
    String name = 'ready_valid_demux',
  })  : outputCount = downstreams.length,
        super(
          definitionName: 'ReadyValidDemux_N${downstreams.length}_'
              'S${select.width}_'
              '${_routingPayloadIdentity([
                upstream.data,
                for (final downstream in downstreams) downstream.data,
              ])}',
          name: name,
        ) {
    if (downstreams.isEmpty) {
      throw ArgumentError.value(
        downstreams,
        'downstreams',
        'Must not be empty.',
      );
    }
    _validateFanoutPayloads(
        upstream.data, downstreams.map((downstream) => downstream.data));
    upstream.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: name,
    );
    for (var index = 0; index < downstreams.length; index++) {
      downstreams[index].requireConsumerComposableWith(
        upstream.contract,
        providerName: '$name upstream',
      );
    }

    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.select = addInput('select', select, width: select.width);
    this.downstreams = UnmodifiableListView([
      for (var index = 0; index < outputCount; index++)
        addPairInterface(
          downstreams[index],
          PairRole.provider,
          uniquify: (original) => 'downstream_${index}_$original',
        ),
    ]);

    Logic selectedReady = Const(0);
    for (var index = 0; index < outputCount; index++) {
      final selected = this.select.eq(index).named('${name}_selected_$index');
      this.downstreams[index].valid <= this.upstream.valid & selected;
      this.downstreams[index].data <= this.upstream.data;
      selectedReady =
          (selectedReady | (selected & this.downstreams[index].ready)).named(
        '${name}_selected_ready_through_$index',
      );
    }
    this.upstream.ready <= selectedReady;
  }
}

/// A combinational all-or-nothing broadcast ready/valid fork.
///
/// Every downstream interface receives the same payload on the same transfer.
/// The fork waits for every downstream ready signal before asserting valid, so
/// no consumer can accept an item before the others.
///
/// [LogicType] may be a scalar [Logic] or a typed [LogicStructure].
/// {@category Flow Control}
class ReadyValidBroadcastFork<LogicType extends Logic> extends Module {
  /// Number of broadcast destinations.
  final int outputCount;

  /// Upstream interface replicated by this fork.
  late final ReadyValidInterface<LogicType> upstream;

  /// Downstream interfaces receiving each broadcast transfer.
  late final List<ReadyValidInterface<LogicType>> downstreams;

  /// Creates an atomic broadcast fork.
  ReadyValidBroadcastFork({
    required ReadyValidInterface<LogicType> upstream,
    required List<ReadyValidInterface<LogicType>> downstreams,
    String name = 'ready_valid_broadcast_fork',
  })  : outputCount = downstreams.length,
        super(
          definitionName: 'ReadyValidBroadcastFork_N${downstreams.length}_'
              '${_routingPayloadIdentity([
                upstream.data,
                for (final downstream in downstreams) downstream.data,
              ])}',
          name: name,
        ) {
    if (downstreams.isEmpty) {
      throw ArgumentError.value(
        downstreams,
        'downstreams',
        'Must not be empty.',
      );
    }
    _validateFanoutPayloads(
        upstream.data, downstreams.map((downstream) => downstream.data));
    upstream.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: name,
    );
    for (var index = 0; index < downstreams.length; index++) {
      downstreams[index].requireConsumerComposableWith(
        ReadyValidContract.readyThenValid,
        providerName: name,
      );
    }

    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.downstreams = UnmodifiableListView([
      for (var index = 0; index < outputCount; index++)
        addPairInterface(
          downstreams[index],
          PairRole.provider,
          uniquify: (original) => 'downstream_${index}_$original',
        ),
    ]);

    Logic allReady = Const(1);
    for (var index = 0; index < outputCount; index++) {
      allReady = (allReady & this.downstreams[index].ready).named(
        '${name}_all_ready_through_$index',
      );
    }
    this.upstream.ready <= allReady;
    for (final downstream in this.downstreams) {
      downstream.valid <= this.upstream.valid & allReady;
      downstream.data <= this.upstream.data;
    }
  }
}

/// A buffered ready/valid fork that delivers an item to selected outputs.
///
/// [selection] has one bit per downstream interface. It is the routing-policy
/// boundary: a future arbiter or router may drive it before the upstream item
/// is accepted. The fork captures the mask with the item, then holds an
/// irrevocable offer at each selected output until that output accepts it. An
/// all-zero selection consumes the upstream item without a downstream offer.
///
/// [LogicType] may be a scalar [Logic] or a typed [LogicStructure].
/// {@category Flow Control}
class ReadyValidSelectiveFork<LogicType extends Logic> extends Module {
  /// Number of independently selected downstream interfaces.
  final int outputCount;

  /// Upstream interface accepted by this fork.
  late final ReadyValidInterface<LogicType> upstream;

  /// Downstream interfaces receiving selected copies.
  late final List<IrrevocableReadyValidInterface<LogicType>> downstreams;

  /// One bit per [downstreams] entry selecting the current upstream item.
  @protected
  late final Logic selection;

  /// High while the fork retains an item for one or more outputs.
  Logic get occupied => output('occupied');

  /// Creates a selective fork with per-output completion tracking.
  ReadyValidSelectiveFork({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<LogicType> upstream,
    required List<ReadyValidInterface<LogicType>> downstreams,
    required Logic selection,
    String name = 'ready_valid_selective_fork',
  })  : outputCount = downstreams.length,
        super(
          definitionName: 'ReadyValidSelectiveFork_selective_fork_core_'
              'N${downstreams.length}_'
              '${_routingPayloadIdentity([
                upstream.data,
                for (final downstream in downstreams) downstream.data,
              ])}',
          name: name,
        ) {
    if (downstreams.isEmpty) {
      throw ArgumentError.value(
        downstreams,
        'downstreams',
        'Must not be empty.',
      );
    }
    if (selection.width != downstreams.length) {
      throw ArgumentError.value(
        selection,
        'selection',
        'Must have one bit for each downstream interface.',
      );
    }
    _validateFanoutPayloads(
        upstream.data, downstreams.map((downstream) => downstream.data));
    upstream.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: name,
    );
    for (var index = 0; index < downstreams.length; index++) {
      downstreams[index].requireConsumerComposableWith(
        ReadyValidContract.irrevocable,
        providerName: name,
      );
    }

    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (original) => 'upstream_$original',
    );
    this.selection = addInput('selection', selection, width: selection.width);
    this.downstreams = UnmodifiableListView([
      for (var index = 0; index < outputCount; index++)
        addPairInterfaceFrom(
          IrrevocableReadyValidInterface<LogicType>(
            downstreams[index].data.cloneTyped(),
          ),
          downstreams[index],
          PairRole.provider,
          uniquify: (original) => 'downstream_${index}_$original',
        ),
    ]);
    addOutput('occupied');

    final load = Logic(name: '${name}_load');
    final advance = Logic(name: '${name}_advance', width: outputCount);
    final payload = this.upstream.data.cloneTyped();
    final coreFunctor = SelectiveForkCoreFunctor<LogicType>(
      outputCount: outputCount,
    );
    final binding = coreFunctor.construct(
      SelectiveForkCoreRequest<LogicType>(
        clk: localClk,
        reset: localReset,
        payload: payload,
        selection: this.selection,
        load: load,
        advance: advance,
      ),
      name: '${name}_core',
    );

    payload <= this.upstream.data;
    load <= this.upstream.valid & binding.canLoad;
    advance <=
        binding.outputValidMask &
            this
                .downstreams
                .map((downstream) => downstream.ready)
                .toList()
                .rconcat();
    occupied <= binding.occupied;
    this.upstream.ready <= binding.canLoad;
    for (var index = 0; index < outputCount; index++) {
      this.downstreams[index].valid <= binding.outputValidMask[index];
      this.downstreams[index].data <= binding.retainedPayload;
    }
  }
}

/// Typed payload emitted by [ReadyValidJoin] after both inputs arrive.
///
/// [first] and [second] retain their concrete [Logic] or [LogicStructure]
/// types across the join boundary.
/// {@category Flow Control}
class JoinedPayload<FirstLogicType extends Logic, SecondLogicType extends Logic>
    extends LogicStructure {
  /// Payload from the first joined input.
  late final FirstLogicType first;

  /// Payload from the second joined input.
  late final SecondLogicType second;

  /// Creates a typed pair payload for a joined transfer.
  JoinedPayload(
    FirstLogicType first,
    SecondLogicType second, {
    String name = 'join_payload',
  }) : super([first, second], name: name) {
    this.first = elements[0] as FirstLogicType;
    this.second = elements[1] as SecondLogicType;
  }

  @override
  JoinedPayload<FirstLogicType, SecondLogicType> clone({String? name}) =>
      JoinedPayload<FirstLogicType, SecondLogicType>(
        first.cloneTyped(),
        second.cloneTyped(),
        name: name ?? this.name,
      );
}

/// A buffered two-input ready/valid rendezvous.
///
/// The join stores one item from each input independently. It presents their
/// typed [JoinedPayload] only once both items are present, and holds
/// that irrevocable output until accepted. Reset discards either partial input.
/// Inputs do not accept a replacement on the same edge as a joined output.
/// Optional `firstAdmission` and `secondAdmission` inputs let an external
/// arbiter decide which empty input slots may accept an item. They default to
/// enabled, preserving ordinary two-input rendezvous behavior.
/// {@category Flow Control}
class ReadyValidJoin<FirstLogicType extends Logic,
    SecondLogicType extends Logic> extends Module {
  /// First input interface.
  late final ReadyValidInterface<FirstLogicType> first;

  /// Second input interface.
  late final ReadyValidInterface<SecondLogicType> second;

  /// Joined output interface.
  late final IrrevocableReadyValidInterface<
      JoinedPayload<FirstLogicType, SecondLogicType>> downstream;

  /// High when an item from the first input is retained.
  Logic get firstOccupied => output('firstOccupied');

  /// High when an item from the second input is retained.
  Logic get secondOccupied => output('secondOccupied');

  /// Creates a buffered two-input join.
  ReadyValidJoin({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<FirstLogicType> first,
    required ReadyValidInterface<SecondLogicType> second,
    required ReadyValidInterface<JoinedPayload<FirstLogicType, SecondLogicType>>
        downstream,
    Logic? firstAdmission,
    Logic? secondAdmission,
    String name = 'ready_valid_join',
  }) : super(
          definitionName: 'ReadyValidJoin_'
              'A${firstAdmission == null ? 0 : 1}'
              '${secondAdmission == null ? 0 : 1}_'
              '${_routingPayloadIdentity([
                first.data,
                second.data,
                downstream.data,
              ])}',
          name: name,
        ) {
    if (!rohdPayloadsCompatible([first.data, downstream.data.first],
            ignoreConstantNames: true) ||
        !rohdPayloadsCompatible([second.data, downstream.data.second],
            ignoreConstantNames: true)) {
      throw ArgumentError(
          'Joined input and output payloads must be compatible.');
    }
    first.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: '$name first input',
    );
    second.requireProviderComposableWith(
      ReadyValidContract.readyAndValid,
      consumerName: '$name second input',
    );
    downstream.requireConsumerComposableWith(
      ReadyValidContract.irrevocable,
      providerName: name,
    );
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final localFirstAdmission = firstAdmission == null
        ? Const(1)
        : addInput('firstAdmission', firstAdmission);
    final localSecondAdmission = secondAdmission == null
        ? Const(1)
        : addInput('secondAdmission', secondAdmission);
    addOutput('firstOccupied');
    addOutput('secondOccupied');
    this.first = addPairInterface(
      first,
      PairRole.consumer,
      uniquify: (original) => 'first_$original',
    );
    this.second = addPairInterface(
      second,
      PairRole.consumer,
      uniquify: (original) => 'second_$original',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface<
          JoinedPayload<FirstLogicType, SecondLogicType>>(
        downstream.data.cloneTyped(),
      ),
      downstream,
      PairRole.provider,
      uniquify: (original) => 'downstream_$original',
    );

    final storedFirst = this.first.data.cloneTyped();
    final storedSecond = this.second.data.cloneTyped();
    final firstAccepted = this.first.accepted;
    final secondAccepted = this.second.accepted;
    final outputAccepted = this.downstream.accepted;
    final nextFirstOccupied =
        ((firstOccupied & ~outputAccepted) | firstAccepted).named(
      '${name}_next_first_occupied',
    );
    final nextSecondOccupied =
        ((secondOccupied & ~outputAccepted) | secondAccepted).named(
      '${name}_next_second_occupied',
    );

    this.first.ready <= ~firstOccupied & localFirstAdmission;
    this.second.ready <= ~secondOccupied & localSecondAdmission;
    this.downstream.valid <= firstOccupied & secondOccupied;
    this.downstream.data.first <= storedFirst;
    this.downstream.data.second <= storedSecond;

    Sequential(
      localClk,
      reset: localReset,
      resetValues: {firstOccupied: 0, secondOccupied: 0},
      [
        If(firstAccepted, then: [storedFirst < this.first.data]),
        If(secondAccepted, then: [storedSecond < this.second.data]),
        firstOccupied < nextFirstOccupied,
        secondOccupied < nextSecondOccupied,
      ],
    );
  }
}

/// A combinational ready/valid crossbar with externally supplied grants.
///
/// [grant] is an input-major matrix with `inputCount * outputCount` bits. Bit
/// `input * outputCount + output` connects that input to that output. The
/// grant producer is the arbitration-policy boundary and must assert at most
/// one bit for each input and each output in any cycle. This lets priority,
/// round-robin, age-based, or protocol-specific future arbiters reuse one
/// typed crossbar data path.
///
/// The crossbar is contract-generic and has combinational paths in both
/// directions. Add storage around it when either boundary requires an
/// irrevocable offer or a broken ready timing path.
/// {@category Flow Control}
class ReadyValidCrossbar<LogicType extends Logic> extends Module {
  /// Number of input interfaces.
  final int inputCount;

  /// Number of output interfaces.
  final int outputCount;

  /// Input interfaces offered to the crossbar.
  late final List<ReadyValidInterface<LogicType>> upstreams;

  /// Output interfaces driven by the crossbar.
  late final List<ReadyValidInterface<LogicType>> downstreams;

  /// External input-major arbitration matrix.
  @protected
  late final Logic grant;

  /// Creates a policy-pluggable ready/valid crossbar.
  ReadyValidCrossbar({
    required List<ReadyValidInterface<LogicType>> upstreams,
    required List<ReadyValidInterface<LogicType>> downstreams,
    required Logic grant,
    String name = 'ready_valid_crossbar',
  })  : inputCount = upstreams.length,
        outputCount = downstreams.length,
        super(
          definitionName: 'ReadyValidCrossbar_N${upstreams.length}'
              'x${downstreams.length}_'
              '${upstreams.isEmpty ? 'empty' : upstreams.first.data.name}',
          name: name,
        ) {
    if (upstreams.isEmpty || downstreams.isEmpty) {
      throw ArgumentError('Upstream and downstream lists must not be empty.');
    }
    if (grant.width != upstreams.length * downstreams.length) {
      throw ArgumentError.value(
        grant,
        'grant',
        'Must have one bit per input/output crosspoint.',
      );
    }
    for (var index = 0; index < upstreams.length; index++) {
      upstreams[index].requireProviderComposableWith(
        ReadyValidContract.readyAndValid,
        consumerName: '$name upstream $index',
      );
    }
    final providerContract =
        upstreams.any((upstream) => upstream.contract.validMayDependOnReady)
            ? ReadyValidContract.readyThenValid
            : ReadyValidContract.readyAndValid;
    for (var index = 0; index < downstreams.length; index++) {
      downstreams[index].requireConsumerComposableWith(
        providerContract,
        providerName: name,
      );
    }

    this.upstreams = UnmodifiableListView([
      for (var index = 0; index < inputCount; index++)
        addPairInterface(
          upstreams[index],
          PairRole.consumer,
          uniquify: (original) => 'upstream_${index}_$original',
        ),
    ]);
    this.downstreams = UnmodifiableListView([
      for (var index = 0; index < outputCount; index++)
        addPairInterface(
          downstreams[index],
          PairRole.provider,
          uniquify: (original) => 'downstream_${index}_$original',
        ),
    ]);
    this.grant = addInput('grant', grant, width: grant.width);

    for (var output = 0; output < outputCount; output++) {
      Logic outputValid = Const(0);
      Logic selectedData = this.upstreams.last.data;
      for (var input = inputCount - 1; input >= 0; input--) {
        final crosspoint = this.grant[input * outputCount + output];
        outputValid = (outputValid | (crosspoint & this.upstreams[input].valid))
            .named('${name}_output_${output}_valid_through_$input');
        if (input < inputCount - 1) {
          selectedData = mux(
            crosspoint,
            this.upstreams[input].data,
            selectedData,
          ).named('${name}_output_${output}_data_through_$input');
        }
      }
      this.downstreams[output].valid <= outputValid;
      this.downstreams[output].data <= selectedData;
    }

    for (var input = 0; input < inputCount; input++) {
      Logic inputReady = Const(0);
      for (var output = 0; output < outputCount; output++) {
        inputReady = (inputReady |
                (this.grant[input * outputCount + output] &
                    this.downstreams[output].ready))
            .named('${name}_input_${input}_ready_through_$output');
      }
      this.upstreams[input].ready <= inputReady;
    }
  }
}
