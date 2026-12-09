// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// directional_attachments.dart
// Typed protocol attachments for action-driven cores.
//
// 2026 October 15
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_counter.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';
import 'package:rohd_hcl/src/flow_control/credit/control/credit_admission_calculation.dart';
import 'package:rohd_hcl/src/flow_control/credit/transport/credit_interface.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/static_or_runtime_control.dart';

/// Resolves how a consumer takes a result that a core produces.
///
/// A core accepts one such control for each result that a consumer may leave
/// waiting. A runtime [control] is the consumer's one-bit action: the core
/// then generates its input, named [name], and the logic that retains the
/// result until that action. Omitting [control], or fixing it true, declares
/// a scheduled consumer that takes every result in the cycle it is
/// presented, so the core generates neither. A control fixed false is
/// rejected, because the result would never be taken.
StaticOrRuntimeParameter resolveTransferControl(
    StaticOrRuntimeParameter? control,
    {required String name}) {
  if (control != null && !control.isRuntime && !control.staticConfig) {
    throw ArgumentError.value(
        control, name, 'A result must be taken; it cannot be fixed false.');
  }
  return StaticOrRuntimeParameter(
      name: name,
      staticConfig: control == null || control.staticConfig,
      runtimeConfig: control?.runtimeConfig);
}

/// Whether [control] makes a core retain its result for a runtime consumer.
///
/// This is false for the scheduled forms described by
/// [resolveTransferControl], for which a core generates no retention.
bool transferIsRetained(StaticOrRuntimeParameter? control) =>
    control?.isRuntime ?? false;

/// The definition-name suffix that marks a scheduled [control].
///
/// It is empty for a retained control, so a core that retains every result
/// keeps its plain definition name, and `_[label]` otherwise.
String scheduledTransferSuffix(
        StaticOrRuntimeParameter? control, String label) =>
    transferIsRetained(control) ? '' : '_$label';

void _validatePayload(Logic boundary, Logic payload) {
  if (!rohdPayloadsCompatible([boundary, payload], allowRenamedClones: true)) {
    throw PortTypeException.forIntendedName(boundary.name,
        'Attachment payload does not match ${payloadShapeIdentity(boundary)}.');
  }
}

/// Construction-time behavior of one directional protocol attachment.
@immutable
class DirectionalAttachmentCapabilities {
  /// Explicit storage owned outside this attachment.
  final int storageDepth;

  /// Cycles of latency inherently added by the attachment itself.
  final int addedLatency;

  /// Whether payload must be retained until egress occurs.
  final bool requiresRetention;

  /// Whether final dequeue and replacement may share an edge.
  final bool supportsSameCycleReplacement;

  /// Whether credit return may participate in same-cycle eligibility.
  final bool supportsSameCycleCreditReuse;

  /// Whether static credit metadata is required.
  final bool requiresCreditContract;

  /// Whether the attachment creates a combinational backward dependency.
  final bool hasBackwardCombinationalDependency;

  /// Creates immutable attachment metadata.
  const DirectionalAttachmentCapabilities({
    required this.storageDepth,
    required this.addedLatency,
    required this.requiresRetention,
    required this.supportsSameCycleReplacement,
    required this.supportsSameCycleCreditReuse,
    required this.requiresCreditContract,
    required this.hasBackwardCombinationalDependency,
  })  : assert(storageDepth >= 0, 'Storage depth must not be negative.'),
        assert(addedLatency >= 0, 'Added latency must not be negative.');
}

/// Validates direct caller-owned synchronous action controls.
@immutable
class SynchronousActionAttachmentPolicy {
  /// Static action behavior.
  final DirectionalAttachmentCapabilities capabilities;

  /// Creates a synchronous action policy.
  const SynchronousActionAttachmentPolicy({
    this.capabilities = const DirectionalAttachmentCapabilities(
      storageDepth: 0,
      addedLatency: 0,
      requiresRetention: false,
      supportsSameCycleReplacement: true,
      supportsSameCycleCreditReuse: false,
      requiresCreditContract: false,
      hasBackwardCombinationalDependency: false,
    ),
  });

  /// Requires a one-bit action.
  void validateAction(Logic action, {required String name}) {
    if (action.width != 1) {
      throw ArgumentError.value(action, name, 'Action must be one bit.');
    }
  }

  /// The control with which a scheduled consumer takes a core's result.
  ///
  /// It is fixed true: the consumer takes every result in the cycle it is
  /// presented, so a core generates neither an input nor retention for it.
  /// [name] labels the control.
  StaticOrRuntimeParameter transferControl({required String name}) =>
      StaticOrRuntimeParameter.staticValue(value: true, name: name);
}

/// Returned ReadyValid-ingress action mapping.
@immutable
class ReadyValidIngressAttachmentBinding<LogicType extends Logic> {
  /// Input action offered to the core.
  ///
  /// This is the accepted transfer, unless the policy's
  /// [ReadyValidIngressAttachmentPolicy.coreGatesAccept] is set: it is then
  /// the upstream `valid` alone, which the core takes only while it can.
  final Logic accept;

  /// Wrapper-owned payload signal.
  final LogicType payload;

  /// Creates a typed ReadyValid ingress binding.
  const ReadyValidIngressAttachmentBinding({
    required this.accept,
    required this.payload,
  });
}

/// Maps ReadyValid ingress onto an explicit core admission action.
@immutable
class ReadyValidIngressAttachmentPolicy<LogicType extends Logic> {
  /// Static ingress behavior.
  final DirectionalAttachmentCapabilities capabilities;

  /// Whether the attached core itself ignores the accept action while it
  /// cannot accept.
  ///
  /// When false, `accept` is `upstream.valid & canAccept`. When true, `accept`
  /// is `upstream.valid` alone and the core qualifies it with its own
  /// condition. The two give the same transfers. Set this for a core whose
  /// `canAccept` depends on the offer itself, as an arbiter's does, or to keep
  /// a known `valid` known in simulation while the core's condition is
  /// unknown.
  final bool coreGatesAccept;

  /// Creates a ReadyValid ingress policy.
  ReadyValidIngressAttachmentPolicy({
    required bool supportsSameCycleReplacement,
    int storageDepth = 0,
    this.coreGatesAccept = false,
  }) : capabilities = DirectionalAttachmentCapabilities(
          storageDepth: _validatedStorageDepth(storageDepth),
          addedLatency: 0,
          requiresRetention: false,
          supportsSameCycleReplacement: supportsSameCycleReplacement,
          supportsSameCycleCreditReuse: false,
          requiresCreditContract: false,
          hasBackwardCombinationalDependency: true,
        );

  static int _validatedStorageDepth(int storageDepth) {
    if (storageDepth < 0) {
      throw ArgumentError.value(
        storageDepth,
        'storageDepth',
        'Must not be negative.',
      );
    }
    return storageDepth;
  }

  /// Connects [upstream] to wrapper-owned [accept] and [payload].
  ReadyValidIngressAttachmentBinding<LogicType> attach({
    required ReadyValidInterface<LogicType> upstream,
    required Logic canAccept,
    required Logic accept,
    required LogicType payload,
  }) {
    _validatePayload(upstream.data, payload);
    accept <= (coreGatesAccept ? upstream.valid : upstream.valid & canAccept);
    payload <= upstream.data;
    upstream.ready <= canAccept;
    return ReadyValidIngressAttachmentBinding(accept: accept, payload: payload);
  }
}

/// Returned ReadyValid-egress transfer mapping.
@immutable
class ReadyValidEgressAttachmentBinding {
  /// Output action offered to the core.
  ///
  /// This is the accepted transfer, unless the policy's
  /// [ReadyValidEgressAttachmentPolicy.coreGatesTransfer] is set: it is then
  /// the downstream `ready` alone, which the core takes only while it offers.
  final Logic transfer;

  /// Creates a ReadyValid egress binding.
  const ReadyValidEgressAttachmentBinding({required this.transfer});
}

/// Maps retained core output onto ReadyValid egress.
@immutable
class ReadyValidEgressAttachmentPolicy<LogicType extends Logic> {
  /// Static egress behavior.
  final DirectionalAttachmentCapabilities capabilities;

  /// Whether the attached core itself ignores the transfer action while it
  /// has no offer.
  ///
  /// When false, `transfer` is `offerValid & downstream.ready`. When true,
  /// `transfer` is `downstream.ready` alone and the core qualifies it with its
  /// own offer. The two give the same transfers. They differ only while the
  /// core's offer is unknown: a known `ready` then reaches the core unchanged
  /// instead of becoming unknown, so a core that computes
  /// `~occupied | transfer` still sees a known result.
  final bool coreGatesTransfer;

  /// Creates a ReadyValid egress policy.
  ReadyValidEgressAttachmentPolicy({
    bool requiresRetention = true,
    this.coreGatesTransfer = false,
  }) : capabilities = DirectionalAttachmentCapabilities(
          storageDepth: 0,
          addedLatency: 0,
          requiresRetention: requiresRetention,
          supportsSameCycleReplacement: true,
          supportsSameCycleCreditReuse: false,
          requiresCreditContract: false,
          hasBackwardCombinationalDependency: true,
        );

  /// The control with which this attachment takes a core's result.
  ///
  /// A ready/valid consumer may stall, so the control is the runtime
  /// [transfer] action that [attach] drives, and the core retains its result
  /// until then. [name] is the core's input name.
  StaticOrRuntimeParameter transferControl(Logic transfer,
          {required String name}) =>
      StaticOrRuntimeParameter.runtime(transfer, name: name);

  /// Connects an output offer to [downstream].
  ReadyValidEgressAttachmentBinding attach({
    required ReadyValidInterface<LogicType> downstream,
    required Logic offerValid,
    required LogicType payload,
    required Logic transfer,
  }) {
    _validatePayload(downstream.data, payload);
    transfer <=
        (coreGatesTransfer ? downstream.ready : offerValid & downstream.ready);
    downstream.valid <= offerValid;
    downstream.data <= payload;
    return ReadyValidEgressAttachmentBinding(transfer: transfer);
  }
}

/// Returned credited-ingress action mapping.
@immutable
class CreditIngressAttachmentBinding<LogicType extends Logic> {
  /// Accepted input action.
  final Logic accept;

  /// Wrapper-owned payload.
  final LogicType payload;

  /// Protocol-overflow indication.
  final Logic overflow;

  /// Creates a typed credited ingress binding.
  const CreditIngressAttachmentBinding({
    required this.accept,
    required this.payload,
    required this.overflow,
  });
}

/// Maps unbackpressured credited ingress onto explicit admission.
@immutable
class CreditIngressAttachmentPolicy<LogicType extends Logic> {
  /// Advertised receiver capacity.
  final int capacity;

  /// Whether unspecified legacy contracts are accepted.
  final bool allowUnspecifiedContract;

  /// Static ingress behavior.
  final DirectionalAttachmentCapabilities capabilities;

  /// Creates a credited ingress policy.
  CreditIngressAttachmentPolicy({
    required this.capacity,
    this.allowUnspecifiedContract = false,
    bool supportsSameCycleReplacement = true,
  }) : capabilities = DirectionalAttachmentCapabilities(
          storageDepth: capacity,
          addedLatency: 0,
          requiresRetention: true,
          supportsSameCycleReplacement: supportsSameCycleReplacement,
          supportsSameCycleCreditReuse: supportsSameCycleReplacement,
          requiresCreditContract: !allowUnspecifiedContract,
          hasBackwardCombinationalDependency: false,
        ) {
    if (capacity < 1) {
      throw ArgumentError.value(capacity, 'capacity', 'Must be positive.');
    }
  }

  /// Validates provisioning and connects credited ingress actions.
  CreditIngressAttachmentBinding<LogicType> attach({
    required CreditInterface<LogicType> upstream,
    required Logic canAccept,
    required Logic slotReleased,
    required Logic accept,
    required LogicType payload,
    required Logic overflow,
    required String name,
  }) {
    if (!allowUnspecifiedContract && !upstream.contract.isSpecified) {
      throw ArgumentError('$name requires a specified CreditContract.');
    }
    upstream.contract.requireConfiguration(
      initialCredits: capacity,
      maximumCredits: capacity,
      context: name,
    );
    accept <= upstream.valid & canAccept;
    payload <= upstream.data;
    overflow <= upstream.valid & ~canAccept;
    upstream.creditReturn <= slotReleased;
    return CreditIngressAttachmentBinding(
      accept: accept,
      payload: payload,
      overflow: overflow,
    );
  }
}

/// Returned credited-egress mapping and accounting status.
@immutable
class CreditEgressAttachmentBinding {
  /// Emission action.
  final Logic emit;

  /// Credit accounting child Module.
  final CreditCounter counter;

  /// Creates a credited egress binding.
  const CreditEgressAttachmentBinding({
    required this.emit,
    required this.counter,
  });
}

/// Maps retained output onto credited egress with bounded accounting.
@immutable
class CreditEgressAttachmentPolicy<LogicType extends Logic> {
  /// Resolved static egress contract.
  final ResolvedCreditContract contract;

  /// Static egress behavior.
  DirectionalAttachmentCapabilities get capabilities =>
      DirectionalAttachmentCapabilities(
        storageDepth: 0,
        addedLatency: 0,
        requiresRetention: true,
        supportsSameCycleReplacement: true,
        supportsSameCycleCreditReuse:
            contract.sameCyclePolicy == CreditSameCyclePolicy.atomicNet,
        requiresCreditContract: true,
        hasBackwardCombinationalDependency: true,
      );

  /// Creates a credited egress policy.
  const CreditEgressAttachmentPolicy({required this.contract});

  /// Connects a retained offer to [downstream] and constructs accounting.
  CreditEgressAttachmentBinding attach({
    required Logic clk,
    required Logic reset,
    required CreditInterface<LogicType> downstream,
    required Logic offerValid,
    required LogicType payload,
    required Logic emit,
    required String name,
  }) {
    final counter = CreditCounter(
      clk: clk,
      reset: reset,
      debit: emit,
      creditReturn: downstream.creditReturn,
      maximumCredits: contract.maximumCredits,
      initialCredits: contract.initialCredits,
      sameCyclePolicy: contract.sameCyclePolicy,
      name: '${name}_credit_counter',
    );
    final eligible = creditRequirementIsMet(
      currentCredits: counter.count,
      requirement: Const(1),
      returnsThisCycle: downstream.creditReturn,
      maximumCredits: contract.maximumCredits,
      sameCyclePolicy: contract.sameCyclePolicy,
      name: '${name}_eligible',
    );
    emit <= offerValid & eligible;
    downstream.valid <= emit;
    downstream.data <= payload;
    return CreditEgressAttachmentBinding(emit: emit, counter: counter);
  }
}
