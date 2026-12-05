// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_ecc_adapter.dart
// Implementation of Ready Valid Ecc Adapter.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Applies an externally supplied XOR fault mask to a payload.
///
/// A zero `errorMask` is a transparent path. The mask is intentionally an
/// input rather than a test-only force so the same primitive can model
/// injected faults in a synthesized verification harness.
/// {@category Error Control}
class XorErrorInjector<T extends Logic> extends Module {
  /// Fault-injected data.
  late final T result;

  /// Creates an XOR fault injector for [data].
  XorErrorInjector(
    T data,
    Logic errorMask, {
    super.name = 'xor_error_injector',
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  }) : super(
          definitionName: definitionName ??
              schemaQualifiedDefinitionName('XorErrorInjector_', [data]),
        ) {
    if (data.width != errorMask.width) {
      throw PortWidthMismatchException(errorMask, data.width);
    }
    final dataIn = addTypedInput('data', data);
    final maskIn = addInput('error_mask', errorMask, width: data.width);
    result = addTypedPayloadOutput(this, 'result', dataIn);
    connectPackedPayload(result, dataIn.packed ^ maskIn);
  }
}

/// Protects a combinational ready/valid channel with Hamming ECC.
///
/// The adapter preserves the channel's transaction timing: `valid` is
/// forwarded downstream and `ready` is propagated upstream without storage.
/// The encoded payload is corrected before it reaches the downstream channel.
/// `errorMask` models corruption on the protected transport and must have the
/// Hamming transmission width for `hammingType`.
///
/// Because this component is combinational, it rejects ready/valid contracts
/// that could create a dependency cycle. The fault mask must remain stable
/// with a stalled valid input. Insert [ReadyValidRegister] or another storage
/// stage when a protocol boundary requires a retained offer.
/// {@category Error Control}
class ReadyValidHammingEccAdapter<LogicType extends Logic> extends Module {
  /// Input channel carrying unencoded data.
  late final ReadyValidInterface<LogicType> upstream;

  /// Output channel carrying corrected data.
  late final ReadyValidInterface<LogicType> downstream;

  /// Hamming decoder status for the current transaction.
  late final BlockDecodeStatus<LogicType> decodeStatus;

  /// Creates a combinational Hamming-protected ready/valid adapter.
  ReadyValidHammingEccAdapter({
    required ReadyValidInterface<LogicType> upstream,
    required ReadyValidInterface<LogicType> downstream,
    required Logic errorMask,
    HammingType hammingType = HammingType.secded,
    String name = 'ready_valid_hamming_ecc_adapter',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidHammingEccAdapter_W${upstream.data.width}_'
            '${hammingType.name}_',
            [upstream.data, downstream.data],
          ),
          name: name,
        ) {
    if (!hammingType.hasCorrection) {
      throw RohdHclException(
          'ReadyValidHammingEccAdapter requires a correction-capable type.');
    }
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        allowRenamedClones: true)) {
      throw ArgumentError(
          'Upstream and downstream payloads must be compatible.');
    }

    upstream.requireProviderComposableWith(
      downstream.contract,
      consumerName: name,
    );

    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');

    final transmitter = HammingEccTransmitter(
      this.upstream.data.packed,
      hammingType: hammingType,
      name: '${name}_tx',
    );
    final localErrorMask =
        addInput('errorMask', errorMask, width: transmitter.transmission.width);
    final injector = XorErrorInjector(
      transmitter.transmission,
      localErrorMask,
      name: '${name}_injector',
    );
    final receiver = HammingEccReceiver(
      injector.result,
      dataSchema: this.downstream.data,
      hammingType: hammingType,
      name: '${name}_rx',
    );
    decodeStatus =
        addTypedPayloadOutput(this, 'decodeStatus', receiver.decodeStatus);
    connectPackedPayload(decodeStatus, receiver.decodeStatus.packed);

    this.upstream.ready <= this.downstream.ready;
    this.downstream.valid <= this.upstream.valid;
    connectPackedPayload(this.downstream.data, receiver.correctedData!.packed);
  }
}

/// Protects independently packed lanes with Hamming ECC.
///
/// Each lane is encoded and decoded independently. The error mask is packed
/// in transmission-lane order, and the status masks use one bit per lane.
/// {@category Error Control}
class ReadyValidPackedLaneHammingAdapter<Payload extends Logic> extends Module {
  /// Input packed lane payload.
  late final ReadyValidInterface<Payload> upstream;

  /// Corrected packed lane payload.
  late final ReadyValidInterface<Payload> downstream;

  /// One bit per lane for detected corruption.
  late final Logic errorDetectedMask;

  /// One bit per lane for corrected corruption.
  late final Logic correctedMask;

  /// One bit per lane for uncorrectable corruption.
  late final Logic uncorrectableMask;

  /// Aggregate lane reliability policy signals.
  late final LaneReliabilitySummary reliabilitySummary;

  /// Whether any packed lane reported an error.
  late final Logic anyError;

  /// Whether any packed lane is uncorrectable.
  late final Logic anyUncorrectable;

  /// Creates a combinational independent-lane Hamming adapter.
  ReadyValidPackedLaneHammingAdapter({
    required int laneCount,
    required int laneWidth,
    required HammingType hammingType,
    required ReadyValidInterface<Payload> upstream,
    required ReadyValidInterface<Payload> downstream,
    required Logic errorMask,
    String name = 'ready_valid_packed_lane_hamming_adapter',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidPackedLaneHammingAdapter_L${laneCount}_W'
            '${laneWidth}_${hammingType.name}_',
            [upstream.data, downstream.data],
          ),
          name: name,
        ) {
    if (laneCount < 1 || laneWidth < 1 || !hammingType.hasCorrection) {
      throw ArgumentError('Positive lane dimensions and a correction-capable '
          'Hamming type are required.');
    }
    final payloadWidth = laneCount * laneWidth;
    if (upstream.data.width != payloadWidth) {
      throw PortWidthMismatchException(upstream.data, payloadWidth);
    }
    if (downstream.data.width != payloadWidth) {
      throw PortWidthMismatchException(downstream.data, payloadWidth);
    }
    if (!rohdPayloadsCompatible([upstream.data, downstream.data],
        allowRenamedClones: true)) {
      throw ArgumentError('Upstream and downstream lane schemas must match.');
    }
    upstream.requireProviderComposableWith(
      downstream.contract,
      consumerName: name,
    );

    this.upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');

    final correctedLanes = <Logic>[];
    final detected = <Logic>[];
    final corrected = <Logic>[];
    final uncorrectable = <Logic>[];
    final packedLanes = this.upstream.data.packed;
    final transmitters = [
      for (var lane = 0; lane < laneCount; lane++)
        HammingEccTransmitter(
          packedLanes.getRange(lane * laneWidth, (lane + 1) * laneWidth),
          hammingType: hammingType,
          name: '${name}_tx_$lane',
        ),
    ];
    final transmissionWidth = transmitters.first.transmission.width;
    final localErrorMask =
        addInput('errorMask', errorMask, width: laneCount * transmissionWidth);
    for (final (lane, transmitter) in transmitters.indexed) {
      final receiver = HammingEccReceiver(
        transmitter.transmission ^
            localErrorMask.getRange(
              lane * transmissionWidth,
              (lane + 1) * transmissionWidth,
            ),
        hammingType: hammingType,
        name: '${name}_rx_$lane',
      );
      correctedLanes.add(receiver.correctedData!);
      detected.add(receiver.decodeStatus.errorDetected);
      corrected.add(receiver.decodeStatus.corrected);
      uncorrectable.add(receiver.decodeStatus.uncorrectable);
    }
    this.upstream.ready <= this.downstream.ready;
    this.downstream.valid <= this.upstream.valid;
    connectPackedPayload(this.downstream.data, correctedLanes.rconcat());
    errorDetectedMask = addOutput('errorDetectedMask', width: laneCount)
      ..gets(detected.rconcat());
    correctedMask = addOutput('correctedMask', width: laneCount)
      ..gets(corrected.rconcat());
    uncorrectableMask = addOutput('uncorrectableMask', width: laneCount)
      ..gets(uncorrectable.rconcat());
    reliabilitySummary = LaneReliabilitySummary(
      errorDetectedMask: detected.rconcat(),
      correctedMask: corrected.rconcat(),
      uncorrectableMask: uncorrectable.rconcat(),
      name: '${name}_summary',
    );
    addOutput('anyError');
    anyError = output('anyError');
    anyError <= reliabilitySummary.anyError;
    addOutput('anyUncorrectable');
    anyUncorrectable = output('anyUncorrectable');
    anyUncorrectable <= reliabilitySummary.anyUncorrectable;
  }

  /// Derives the lane geometry from a one-dimensional [TypedLogicArray].
  ///
  /// The mask is in encoded-lane order and must stay stable with a stalled
  /// valid input.
  factory ReadyValidPackedLaneHammingAdapter.typed({
    required ReadyValidInterface<Payload> upstream,
    required ReadyValidInterface<Payload> downstream,
    required Logic errorMask,
    HammingType hammingType = HammingType.secded,
    String name = 'ready_valid_lane_hamming_adapter',
  }) {
    final lanes = upstream.data;
    if (lanes is! TypedLogicArray<Logic, LogicValue> ||
        lanes.dimensions.length != 1) {
      throw ArgumentError('The lane payload must be a one-dimensional array.');
    }
    return ReadyValidPackedLaneHammingAdapter(
      laneCount: lanes.dimensions.single,
      laneWidth: lanes.elementWidth,
      hammingType: hammingType,
      upstream: upstream,
      downstream: downstream,
      errorMask: errorMask,
      name: name,
    );
  }
}
