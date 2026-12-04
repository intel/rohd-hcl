// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_pool_credit_interface.dart
// Typed independent-pool credit-controlled channel interface.
//
// 2026 July 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';

import 'package:rohd_hcl/src/flow_control/credit/transport/credit_flow_control.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A typed credit-controlled channel with independently returned pools.
///
/// [pool] selects the pool consumed by a [valid] transfer. [creditReturn] has
/// one bit per pool and may return credits to multiple pools in the same cycle.
/// This models virtual channels, traffic classes, or independent resource
/// planes without assigning protocol-specific meaning to the pool index.
/// {@category Flow Control}
class MultiPoolCreditInterface<LogicType extends Logic> extends PairInterface {
  static int _poolWidth(int poolCount) =>
      poolCount < 2 ? 1 : poolCount.log2Ceil;

  /// Payload carried by the credit-controlled channel.
  final LogicType data;

  /// Number of independently provisioned credit pools.
  final int poolCount;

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
      ..remove('pool')
      ..remove('valid');
  }

  /// Index of the credit pool consumed by a valid transfer.
  Logic get pool => port('pool');

  /// Provider indication that [data] transfers using [pool] in this cycle.
  Logic get valid => port('valid');

  /// One returned-credit pulse bit per pool.
  Logic get creditReturn => port('creditReturn');

  /// Payload-independent debit and return accounting.
  late final CreditFlowControl creditFlow =
      CreditFlowControl(valid: valid, pool: pool, creditReturn: creditReturn);

  /// Width required to select one of [poolCount] pools.
  int get poolWidth => max(1, poolCount.log2Ceil);

  /// Creates a multi-pool credit channel with the given payload shape.
  MultiPoolCreditInterface(this.data, {required this.poolCount})
      : super(portsFromProvider: [
          data,
          Logic.port('pool', _poolWidth(poolCount)),
          Logic.port('valid')
        ], portsFromConsumer: [
          Logic.port('creditReturn', poolCount)
        ]) {
    if (poolCount < 1) {
      throw ArgumentError.value(poolCount, 'poolCount', 'Must be positive.');
    }
  }

  /// Connects this interface while retaining a structured payload port type.
  @override
  void connectIO(Module module, Interface<dynamic> srcInterface,
      {Iterable<PairDirection>? inputTags,
      Iterable<PairDirection>? outputTags,
      Iterable<PairDirection>? inOutTags,
      String Function(String original)? uniquify}) {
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
    final rename = uniquify ?? (original) => original;
    final dataName = rename(data.name);
    final poolName = rename('pool');
    final validName = rename('valid');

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
      data <= module.addTypedInput(dataName, bridge);
      pool <=
          module.addInput(poolName, srcInterface.port('pool'),
              width: poolWidth);
      valid <= module.addInput(validName, srcInterface.port('valid'));
    }
    if (outputIncludesProvider) {
      final output = addTypedPayloadOutput(module, dataName, data);
      output <= data;
      source! <= output;
      final poolOutput = module.addOutput(poolName, width: poolWidth);
      poolOutput <= pool;
      srcInterface.port('pool') <= poolOutput;
      final validOutput = module.addOutput(validName);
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
  MultiPoolCreditInterface<LogicType> clone() =>
      MultiPoolCreditInterface(cloneInterfacePayload<LogicType>(data),
          poolCount: poolCount);
}
