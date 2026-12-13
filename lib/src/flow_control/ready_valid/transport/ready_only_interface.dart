// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_only_interface.dart
// Ready-only flow-control interface.
//
// 2026 July 31
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// A payload channel whose consumer marks accepted cycles with ready.
///
/// A ready-only provider supplies one item for every cycle in which ready is
/// asserted. It has no valid signal to indicate the absence of an item.
/// {@category Flow Control}
class ReadyOnlyInterface<LogicType extends Logic> extends PairInterface {
  /// Payload supplied by the provider.
  final LogicType data;

  /// Indicates that the consumer accepts this cycle's payload.
  Logic get ready => port('ready');

  /// Creates a ready-only interface with the given payload shape.
  ReadyOnlyInterface(this.data)
      : super(
            portsFromProvider: [data],
            portsFromConsumer: [Logic.port('ready')]);

  bool _suppressPayload = false;

  @override
  Map<String, Logic> getPorts([Iterable<PairDirection>? tags]) {
    final ports = super.getPorts(tags);
    if (!_suppressPayload) {
      return ports;
    }
    return Map<String, Logic>.of(ports)..remove(data.name);
  }

  @override
  void connectIO(
    Module module,
    Interface<dynamic> srcInterface, {
    Iterable<PairDirection>? inputTags,
    Iterable<PairDirection>? outputTags,
    Iterable<PairDirection>? inOutTags,
    String Function(String original)? uniquify,
  }) {
    final inputTagSet = inputTags?.toSet();
    final outputTagSet = outputTags?.toSet();
    final inOutTagSet = inOutTags?.toSet();
    final input = inputTagSet?.contains(PairDirection.fromProvider) ?? false;
    final output = outputTagSet?.contains(PairDirection.fromProvider) ?? false;
    if ((input || output) &&
        (inOutTagSet?.contains(PairDirection.fromProvider) ?? false)) {
      throw PortTypeException.forIntendedName(
          data.name, 'Ready-only provider ports cannot also be inOut ports.');
    }
    if (input || output) {
      final source = srcInterface.port(data.name);
      if (!rohdPayloadsCompatible([data, source], ignoreConstantNames: true)) {
        throw PortTypeException.forIntendedName(
            data.name, 'Ready-only payload shape does not match.');
      }
      final name = uniquify?.call(data.name) ?? data.name;
      if (input) {
        final bridge = data.cloneTyped(name: '${data.name}_input_bridge')
          ..gets(source);
        data <= module.addTypedInput(name, bridge);
      }
      if (output) {
        final registered = addTypedPayloadOutput(module, name, data);
        registered <= data;
        source <= registered;
      }
    }
    _suppressPayload = input || output;
    try {
      super.connectIO(module, srcInterface,
          inputTags: inputTagSet,
          outputTags: outputTagSet,
          inOutTags: inOutTagSet,
          uniquify: uniquify);
    } finally {
      _suppressPayload = false;
    }
  }

  @override
  ReadyOnlyInterface<LogicType> clone() =>
      ReadyOnlyInterface(cloneInterfacePayload<LogicType>(data));
}
