// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_interface.dart
// Typed single-pool credit-controlled channel interface.
//
// 2026 August 29
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/credit/accounting/credit_same_cycle_policy.dart';
import 'package:rohd_hcl/src/flow_control/credit/transport/credit_flow_control.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Static provisioning contract for one credit-controlled channel.
///
/// A specified contract describes the balance provisioned after reset, the
/// maximum receiver capacity, and whether a same-cycle return may establish
/// debit eligibility. It adds no hardware ports and is intended for statically
/// composed, same-reset-domain HCL systems.
///
/// Independently reset CDC or external links still require an explicit runtime
/// reprovisioning protocol; this metadata does not create a reset handshake.
/// {@category Flow Control}
@immutable
class CreditContract {
  /// Credit balance provisioned after reset, or `null` when unspecified.
  final int? initialCredits;

  /// Maximum receiver capacity, or `null` when unspecified.
  final int? maximumCredits;

  final CreditSameCyclePolicy? _sameCyclePolicy;

  /// Same-cycle eligibility expectation, or `null` when unspecified.
  CreditSameCyclePolicy? get sameCyclePolicy => _sameCyclePolicy;

  /// Creates a fully specified static credit contract.
  const CreditContract({
    required int initialCredits,
    required int maximumCredits,
    CreditSameCyclePolicy sameCyclePolicy = CreditSameCyclePolicy.atomicNet,
  })  : initialCredits = initialCredits,
        maximumCredits = maximumCredits,
        _sameCyclePolicy = sameCyclePolicy,
        assert(maximumCredits >= 1, 'Maximum credits must be positive.'),
        assert(initialCredits >= 0, 'Initial credits must not be negative.'),
        assert(
          initialCredits <= maximumCredits,
          'Initial credits must not exceed maximum credits.',
        );

  /// Creates an unspecified contract for source-compatible legacy channels.
  const CreditContract.unspecified()
      : initialCredits = null,
        maximumCredits = null,
        _sameCyclePolicy = null;

  /// Whether reset provisioning and capacity are explicitly specified.
  bool get isSpecified => maximumCredits != null;

  /// Resolves metadata, compatible explicit overrides, and legacy defaults.
  ///
  /// An explicit override that disagrees with specified metadata is rejected.
  /// Missing values are taken from the supplied defaults. Resolution fails if
  /// no initial or maximum balance can be established.
  ResolvedCreditContract resolve({
    required String context,
    int? initialCredits,
    int? maximumCredits,
    CreditSameCyclePolicy? sameCyclePolicy,
    int? defaultInitialCredits,
    int? defaultMaximumCredits,
    CreditSameCyclePolicy defaultSameCyclePolicy =
        CreditSameCyclePolicy.atomicNet,
  }) {
    if (isSpecified) {
      if (initialCredits != null && initialCredits != this.initialCredits) {
        throw ArgumentError.value(
          initialCredits,
          'initialCredits',
          '$context explicitly configures $initialCredits but its credit '
              'contract specifies ${this.initialCredits}.',
        );
      }
      if (maximumCredits != null && maximumCredits != this.maximumCredits) {
        throw ArgumentError.value(
          maximumCredits,
          'maximumCredits',
          '$context explicitly configures $maximumCredits but its credit '
              'contract specifies ${this.maximumCredits}.',
        );
      }
      if (sameCyclePolicy != null && sameCyclePolicy != this.sameCyclePolicy) {
        throw ArgumentError.value(
          sameCyclePolicy,
          'sameCyclePolicy',
          '$context explicitly configures ${sameCyclePolicy.name} but its '
              'credit contract specifies ${this.sameCyclePolicy!.name}.',
        );
      }
    }

    final resolvedInitial =
        initialCredits ?? this.initialCredits ?? defaultInitialCredits;
    final resolvedMaximum =
        maximumCredits ?? this.maximumCredits ?? defaultMaximumCredits;
    if (resolvedInitial == null) {
      throw ArgumentError(
        '$context must specify initial credits through its interface '
        'contract or constructor.',
      );
    }
    if (resolvedMaximum == null) {
      throw ArgumentError(
        '$context must specify maximum credits through its interface '
        'contract or constructor.',
      );
    }
    if (resolvedMaximum < 1) {
      throw ArgumentError.value(
        resolvedMaximum,
        'maximumCredits',
        '$context maximum credits must be at least one.',
      );
    }
    if (resolvedInitial < 0 || resolvedInitial > resolvedMaximum) {
      throw ArgumentError.value(
        resolvedInitial,
        'initialCredits',
        '$context initial credits must be between zero and maximum credits.',
      );
    }
    final resolvedPolicy =
        sameCyclePolicy ?? this.sameCyclePolicy ?? defaultSameCyclePolicy;
    return ResolvedCreditContract(
      initialCredits: resolvedInitial,
      maximumCredits: resolvedMaximum,
      sameCyclePolicy: resolvedPolicy,
    );
  }

  /// Requires specified metadata to match a receiver-owned configuration.
  ///
  /// An unspecified contract is accepted. Omit [sameCyclePolicy] when the
  /// receiver supports either eligibility policy.
  void requireConfiguration({
    required int initialCredits,
    required int maximumCredits,
    required String context,
    CreditSameCyclePolicy? sameCyclePolicy,
  }) {
    if (!isSpecified) {
      return;
    }
    if (this.initialCredits != initialCredits ||
        this.maximumCredits != maximumCredits ||
        (sameCyclePolicy != null && this.sameCyclePolicy != sameCyclePolicy)) {
      throw ArgumentError(
        '$context requires I${initialCredits}_M$maximumCredits'
        '${sameCyclePolicy == null ? '' : '_P${sameCyclePolicy.name}'}, but '
        'the interface contract is '
        'I${this.initialCredits}_M${this.maximumCredits}_'
        'P${this.sameCyclePolicy!.name}.',
      );
    }
  }

  /// Requires two specified contracts to agree where both carry metadata.
  void requireCompatibleWith(
    CreditContract other, {
    required String context,
  }) {
    if (isSpecified && other.isSpecified && this != other) {
      throw ArgumentError(
        '$context connects incompatible credit contracts '
        '($configurationIdentity versus ${other.configurationIdentity}).',
      );
    }
  }

  /// Stable definition-name fragment for this contract.
  String get configurationIdentity => isSpecified
      ? 'I${initialCredits}_M${maximumCredits}_'
          'P${sameCyclePolicy == CreditSameCyclePolicy.atomicNet ? 'A' : 'D'}'
      : 'unspecified';

  @override
  bool operator ==(Object other) =>
      other is CreditContract &&
      initialCredits == other.initialCredits &&
      maximumCredits == other.maximumCredits &&
      sameCyclePolicy == other.sameCyclePolicy;

  @override
  int get hashCode =>
      Object.hash(initialCredits, maximumCredits, sameCyclePolicy);
}

/// Fully resolved reset, capacity, and same-cycle credit configuration.
/// {@category Flow Control}
@immutable
class ResolvedCreditContract {
  /// Credit balance restored by reset.
  final int initialCredits;

  /// Maximum receiver capacity.
  final int maximumCredits;

  /// Same-cycle credit eligibility policy.
  final CreditSameCyclePolicy sameCyclePolicy;

  /// Creates a resolved credit contract.
  const ResolvedCreditContract({
    required this.initialCredits,
    required this.maximumCredits,
    required this.sameCyclePolicy,
  })  : assert(maximumCredits >= 1, 'Maximum credits must be positive.'),
        assert(initialCredits >= 0, 'Initial credits must not be negative.'),
        assert(
          initialCredits <= maximumCredits,
          'Initial credits must not exceed maximum credits.',
        );

  /// Stable definition-name fragment for the resolved configuration.
  String get configurationIdentity => 'I${initialCredits}_M${maximumCredits}_'
      'P${sameCyclePolicy == CreditSameCyclePolicy.atomicNet ? 'A' : 'D'}';
}

/// A typed single-pool channel controlled by returned credits.
///
/// The provider presents [valid] and [data] only after consuming a previously
/// provisioned credit. The consumer returns one credit by asserting
/// [creditReturn]. [contract] may describe static reset provisioning for
/// same-reset-domain composition; the default unspecified contract preserves
/// legacy external provisioning. A credit is a receiver-capacity token, not a
/// count of payload lanes or bytes. This interface transfers one payload per
/// asserted [valid] and has no same-cycle `ready` signal.
///
/// Use `ReadyValidCreditGate` when a ready/valid payload has a variable credit
/// cost, such as `CompactedLanes.validCount`.
/// {@category Flow Control}
class CreditInterface<LogicType extends Logic> extends PairInterface {
  /// Payload carried by the credit-controlled channel.
  final LogicType data;

  /// Static provisioning and same-cycle eligibility metadata.
  final CreditContract contract;

  bool _suppressProviderPorts = false;

  @override
  Map<String, Logic> getPorts([Iterable<PairDirection>? tags]) {
    final ports = super.getPorts(tags);
    if (!_suppressProviderPorts ||
        (tags != null && !tags.contains(PairDirection.fromProvider))) {
      return ports;
    }
    return Map<String, Logic>.of(ports)
      ..remove(data.name)
      ..remove('valid');
  }

  /// Provider indication that [data] is transferred in this cycle.
  Logic get valid => port('valid');

  /// Consumer pulse returning one credit to the provider.
  Logic get creditReturn => port('creditReturn');

  /// Payload-independent debit and return accounting.
  late final CreditFlowControl creditFlow =
      CreditFlowControl(valid: valid, creditReturn: creditReturn);

  /// Creates a single-pool credit interface with the given payload shape.
  CreditInterface(
    this.data, {
    this.contract = const CreditContract.unspecified(),
  }) : super(
          portsFromProvider: [data, Logic.port('valid')],
          portsFromConsumer: [Logic.port('creditReturn')],
        );

  /// Connects this interface while retaining a structured payload port type.
  @override
  void connectIO(Module module, Interface<dynamic> srcInterface,
      {Iterable<PairDirection>? inputTags,
      Iterable<PairDirection>? outputTags,
      Iterable<PairDirection>? inOutTags,
      String Function(String original)? uniquify}) {
    if (srcInterface is CreditInterface<Logic> &&
        contract != srcInterface.contract) {
      throw ArgumentError(
        'Credit interface connection must preserve identical contract '
        'metadata (${contract.configurationIdentity} versus '
        '${srcInterface.contract.configurationIdentity}).',
      );
    }
    final inputTagSet = inputTags?.toSet();
    final outputTagSet = outputTags?.toSet();
    final inOutTagSet = inOutTags?.toSet();
    final inputIncludesProvider =
        inputTagSet?.contains(PairDirection.fromProvider) ?? false;
    final outputIncludesProvider =
        outputTagSet?.contains(PairDirection.fromProvider) ?? false;
    if ((inputIncludesProvider || outputIncludesProvider) &&
        (inOutTagSet?.contains(PairDirection.fromProvider) ?? false)) {
      throw PortTypeException.forIntendedName(
          data.name, 'Credit provider ports cannot also be inOut ports.');
    }
    final portName = (uniquify ?? (original) => original)(data.name);
    final validPortName = (uniquify ?? (original) => original)('valid');

    final source = inputIncludesProvider || outputIncludesProvider
        ? srcInterface.port(data.name)
        : null;
    if (source != null &&
        !rohdPayloadsCompatible([data, source], ignoreConstantNames: true)) {
      throw PortTypeException.forIntendedName(
          data.name, 'Credit payload shape does not match.');
    }
    if (inputIncludesProvider) {
      final bridge = cloneInterfacePayload<LogicType>(data)..gets(source!);
      data <= module.addTypedInput(portName, bridge);
      valid <= module.addInput(validPortName, srcInterface.port('valid'));
    }
    if (outputIncludesProvider) {
      final output = addTypedPayloadOutput(module, portName, data);
      output <= data;
      source! <= output;
      final validOutput = module.addOutput(validPortName);
      validOutput <= valid;
      srcInterface.port('valid') <= validOutput;
    }

    _suppressProviderPorts = inputIncludesProvider || outputIncludesProvider;
    try {
      super.connectIO(module, srcInterface,
          inputTags: inputTagSet,
          outputTags: outputTagSet,
          inOutTags: inOutTagSet,
          uniquify: uniquify);
    } finally {
      _suppressProviderPorts = false;
    }
  }

  @override
  CreditInterface<LogicType> clone() =>
      CreditInterface(cloneInterfacePayload<LogicType>(data),
          contract: contract);
}
