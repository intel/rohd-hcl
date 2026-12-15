// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ooo_memory_transport.dart
// Protocol-neutral out-of-order memory miss and replay transport.
//
// 2026 September 19
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/routing/ready_valid_routing.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';

void _requirePositiveWidth(int value, String name) {
  if (value < 1) {
    throw ArgumentError.value(value, name, 'Must be positive.');
  }
}

/// Identifies a miss-producing memory operation and its recovery epoch.
class OutOfOrderMemoryMissRequest extends LogicStructure {
  /// Load/store operation identity retained for replay.
  Logic get operationTag => elements[0];

  /// Cache-line address used for miss merging.
  Logic get lineAddress => elements[1];

  /// Recovery epoch captured when the miss was accepted.
  Logic get recoveryEpoch => elements[2];

  /// High for a store miss and low for a load miss.
  Logic get isStore => elements[3];

  /// Creates a protocol-neutral miss request.
  OutOfOrderMemoryMissRequest({
    required int operationTagWidth,
    required int lineAddressWidth,
    required int recoveryEpochWidth,
    String? name,
  }) : super([
          Logic(name: 'operationTag', width: operationTagWidth),
          Logic(name: 'lineAddress', width: lineAddressWidth),
          Logic(name: 'recoveryEpoch', width: recoveryEpochWidth),
          Logic(name: 'isStore'),
        ], name: name ?? 'ooo_memory_miss_request') {
    _requirePositiveWidth(operationTagWidth, 'operationTagWidth');
    _requirePositiveWidth(lineAddressWidth, 'lineAddressWidth');
    _requirePositiveWidth(recoveryEpochWidth, 'recoveryEpochWidth');
  }

  OutOfOrderMemoryMissRequest._clone(
    LogicStructure original,
    String? name,
  ) : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  OutOfOrderMemoryMissRequest clone({String? name}) =>
      OutOfOrderMemoryMissRequest._clone(this, name);
}

/// Identifies one retained operation that should be replayed after a refill.
class OutOfOrderMemoryReplayRequest extends LogicStructure {
  /// Original operation identity.
  Logic get operationTag => elements[0];

  /// Miss-status entry reference released when this replay is accepted.
  Logic get missIndex => elements[1];

  /// Cache-line address associated with the replay.
  Logic get lineAddress => elements[2];

  /// Recovery epoch captured when the operation entered replay storage.
  Logic get recoveryEpoch => elements[3];

  /// Backend-defined replay reason.
  Logic get reason => elements[4];

  /// Width of [missIndex].
  final int missIndexWidth;

  /// Width of [reason].
  final int reasonWidth;

  /// Creates a protocol-neutral replay request.
  OutOfOrderMemoryReplayRequest({
    required int operationTagWidth,
    required this.missIndexWidth,
    required int lineAddressWidth,
    required int recoveryEpochWidth,
    required this.reasonWidth,
    String? name,
  }) : super([
          Logic(name: 'operationTag', width: operationTagWidth),
          Logic(name: 'missIndex', width: missIndexWidth),
          Logic(name: 'lineAddress', width: lineAddressWidth),
          Logic(name: 'recoveryEpoch', width: recoveryEpochWidth),
          Logic(name: 'reason', width: reasonWidth),
        ], name: name ?? 'ooo_memory_replay_request') {
    _requirePositiveWidth(operationTagWidth, 'operationTagWidth');
    _requirePositiveWidth(missIndexWidth, 'missIndexWidth');
    _requirePositiveWidth(lineAddressWidth, 'lineAddressWidth');
    _requirePositiveWidth(recoveryEpochWidth, 'recoveryEpochWidth');
    _requirePositiveWidth(reasonWidth, 'reasonWidth');
  }

  OutOfOrderMemoryReplayRequest._clone(
    LogicStructure original,
    this.missIndexWidth,
    this.reasonWidth,
    String? name,
  ) : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  OutOfOrderMemoryReplayRequest clone({String? name}) =>
      OutOfOrderMemoryReplayRequest._clone(
          this, missIndexWidth, reasonWidth, name);
}

/// Correlates an external refill response with the miss and recovery epoch.
class OutOfOrderMemoryRefillResponse extends LogicStructure {
  /// Miss-status transaction identity.
  Logic get transactionTag => elements[0];

  /// Cache-line address returned by the external memory.
  Logic get lineAddress => elements[1];

  /// Recovery epoch captured by the external request.
  Logic get recoveryEpoch => elements[2];

  /// Filled cache-line data.
  Logic get data => elements[3];

  /// Creates a protocol-neutral refill response.
  OutOfOrderMemoryRefillResponse({
    required int transactionTagWidth,
    required int lineAddressWidth,
    required int recoveryEpochWidth,
    required int dataWidth,
    String? name,
  }) : super([
          Logic(name: 'transactionTag', width: transactionTagWidth),
          Logic(name: 'lineAddress', width: lineAddressWidth),
          Logic(name: 'recoveryEpoch', width: recoveryEpochWidth),
          Logic(name: 'data', width: dataWidth),
        ], name: name ?? 'ooo_memory_refill_response') {
    _requirePositiveWidth(transactionTagWidth, 'transactionTagWidth');
    _requirePositiveWidth(lineAddressWidth, 'lineAddressWidth');
    _requirePositiveWidth(recoveryEpochWidth, 'recoveryEpochWidth');
    _requirePositiveWidth(dataWidth, 'dataWidth');
  }

  OutOfOrderMemoryRefillResponse._clone(
    LogicStructure original,
    String? name,
  ) : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  OutOfOrderMemoryRefillResponse clone({String? name}) =>
      OutOfOrderMemoryRefillResponse._clone(this, name);
}

/// Drops refill responses from an obsolete recovery epoch.
///
/// Stale responses are consumed rather than blocking the external transport.
/// The selected epoch is compared combinationally, while downstream
/// backpressure remains authoritative for current responses.
class OutOfOrderMemoryRecoveryEpochGuard extends Module {
  /// Refill responses entering the guard.
  late final ReadyValidInterface<OutOfOrderMemoryRefillResponse> ingress;

  /// Current-epoch responses leaving the guard.
  late final ReadyValidInterface<OutOfOrderMemoryRefillResponse> downstream;

  /// Pulses when a stale response is consumed.
  Logic get staleResponse => output('staleResponse');

  /// Creates a recovery-epoch response guard.
  OutOfOrderMemoryRecoveryEpochGuard({
    required Logic currentEpoch,
    required ReadyValidInterface<OutOfOrderMemoryRefillResponse> input,
    required ReadyValidInterface<OutOfOrderMemoryRefillResponse> output,
    super.name = 'ooo_memory_recovery_epoch_guard',
  }) : super(
          definitionName:
              'OutOfOrderMemoryRecoveryEpochGuard_E${currentEpoch.width}',
        ) {
    if (input.data.recoveryEpoch.width != currentEpoch.width ||
        output.data.recoveryEpoch.width != currentEpoch.width ||
        output.data.transactionTag.width != input.data.transactionTag.width ||
        output.data.lineAddress.width != input.data.lineAddress.width ||
        output.data.data.width != input.data.data.width) {
      throw ArgumentError('Recovery epoch guard payloads must match.');
    }
    output.validatePayloadCompatibility(input.data);

    final localEpoch =
        addInput('currentEpoch', currentEpoch, width: currentEpoch.width);
    ingress = addPairInterface(input, PairRole.consumer,
        uniquify: (original) => 'input_$original');
    downstream = addPairInterface(output, PairRole.provider,
        uniquify: (original) => 'output_$original');
    addOutput('staleResponse');

    final current = ingress.data.recoveryEpoch.eq(localEpoch);
    downstream.valid <= ingress.valid & current;
    downstream.data <= ingress.data;
    ingress.ready <= mux(current, downstream.ready, Const(1));
    staleResponse <= ingress.accepted & ~current;
  }
}

/// Processor-neutral refill boundary shared by OOO memory integrations.
///
/// The boundary consumes every stale refill so obsolete traffic cannot block
/// the current recovery epoch. Current-epoch responses retain downstream
/// ready/valid backpressure and are exposed to the processor-specific replay
/// or cache-fill owner.
class OutOfOrderMemoryTransportBoundary extends Module {
  /// Refill responses entering the boundary.
  late final ReadyValidInterface<OutOfOrderMemoryRefillResponse> refillInput;

  /// Current-epoch responses leaving the boundary.
  late final ReadyValidInterface<OutOfOrderMemoryRefillResponse>
      currentRefillOutput;

  /// High for one cycle when stale traffic is consumed.
  Logic get staleRefill => output('staleRefill');

  /// Creates a recovery-qualified refill transport boundary.
  OutOfOrderMemoryTransportBoundary({
    required Logic currentEpoch,
    required ReadyValidInterface<OutOfOrderMemoryRefillResponse> refillInput,
    required ReadyValidInterface<OutOfOrderMemoryRefillResponse>
        currentRefillOutput,
    super.name = 'ooo_memory_transport_boundary',
  }) : super(
          definitionName:
              'OutOfOrderMemoryTransportBoundary_E${currentEpoch.width}',
        ) {
    final guard = OutOfOrderMemoryRecoveryEpochGuard(
      currentEpoch: currentEpoch,
      input: refillInput,
      output: currentRefillOutput,
      name: 'recovery_epoch_guard',
    );
    this.refillInput = refillInput;
    this.currentRefillOutput = currentRefillOutput;
    addOutput('staleRefill') <= guard.staleResponse;
  }
}

/// Couples replay acceptance with release of one miss-status reference.
///
/// Both consumers must drive ready independently of valid. The combinational
/// boundary waits for both before offering either output, so replay and release
/// accept together without adding storage or latency.
class OutOfOrderMemoryReplayReferenceRelease extends Module {
  /// Replay requests entering the ownership boundary.
  late final ReadyValidInterface<OutOfOrderMemoryReplayRequest> ingress;

  /// Replay requests accepted by the downstream retry path.
  late final ReadyValidInterface<OutOfOrderMemoryReplayRequest> downstream;

  /// One miss-status reference release per accepted replay.
  late final ReadyValidInterface<TagRelease> missRelease;

  /// Creates an atomic replay/reference-release boundary.
  OutOfOrderMemoryReplayReferenceRelease({
    required ReadyValidInterface<OutOfOrderMemoryReplayRequest> input,
    required ReadyValidInterface<OutOfOrderMemoryReplayRequest> downstream,
    required ReadyValidInterface<TagRelease> missRelease,
    super.name = 'ooo_memory_replay_reference_release',
  }) : super(
          definitionName: 'OutOfOrderMemoryReplayReferenceRelease_'
              'O${input.data.operationTag.width}_I${input.data.missIndexWidth}_'
              'L${input.data.lineAddress.width}_'
              'E${input.data.recoveryEpoch.width}_R${input.data.reasonWidth}',
        ) {
    if (downstream.data.missIndex.width != input.data.missIndex.width ||
        downstream.data.missIndex.width != missRelease.data.tag.width ||
        downstream.data.operationTag.width != input.data.operationTag.width ||
        downstream.data.lineAddress.width != input.data.lineAddress.width ||
        downstream.data.recoveryEpoch.width != input.data.recoveryEpoch.width ||
        downstream.data.reason.width != input.data.reason.width) {
      throw ArgumentError('Replay and release payloads must match.');
    }
    missRelease.requireConsumerComposableWith(
      ReadyValidContract.readyThenValid,
      providerName: name,
    );
    ingress = addPairInterface(input, PairRole.consumer,
        uniquify: (original) => 'input_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    this.missRelease = addPairInterface(missRelease, PairRole.provider,
        uniquify: (original) => 'miss_release_$original');

    final releaseReplay = ReadyThenValidInterface(
        ingress.data.clone(name: '${name}_release_replay'));
    ReadyValidBroadcastFork(
      upstream: ingress,
      downstreams: [this.downstream, releaseReplay],
      name: '${name}_broadcast',
    );
    releaseReplay.ready <= this.missRelease.ready;
    this.missRelease.valid <= releaseReplay.valid;
    this.missRelease.data.tag <= releaseReplay.data.missIndex;
  }
}
