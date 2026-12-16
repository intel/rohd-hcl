// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_serialization_core_support.dart
// Implementation of scheduled serialization core support.
//
// 2026 October 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Returns a SystemVerilog-safe structural payload identity.
///
/// Includes nested layouts and declared semantic metadata.
String serializationPayloadShapeIdentity(Logic payload) =>
    payloadShapeIdentity(payload);

/// Checks every frame element that may be serialized into [output].
void validateSerializationPayload(Iterable<Logic> elements, Logic output) {
  if (!rohdPayloadsCompatible([...elements, output],
      allowRenamedClones: true)) {
    throw ArgumentError(
        'Serialized elements and the output payload must be compatible.');
  }
}

/// Drives [destination] from [source] slot by slot.
///
/// The scheduled deserializer core intentionally retains a packed frame. A
/// protocol shell may expose that frame through an unpacked typed-array port,
/// so this bridge checks the codec and corresponding element schemas, rather
/// than requiring identical outer array layouts.
void bridgeTypedFrameLayout<LogicType extends Logic>({
  required TypedLogicArray<LogicType, LogicValue> source,
  required TypedLogicArray<LogicType, LogicValue> destination,
  required String name,
}) {
  final inputs = source.arrayElements;
  final outputs = destination.arrayElements;
  if (!_sameDimensions(destination.dimensions, source.dimensions) ||
      !identical(source.valueCodec, destination.valueCodec) ||
      inputs.indexed.any((lane) => !rohdPayloadsCompatible(
          [lane.$2, outputs[lane.$1]],
          allowRenamedClones: true))) {
    throw ArgumentError('Deserialized frame elements and codec must match.');
  }
  for (var index = 0; index < outputs.length; index++) {
    // Keep an explicit scalar wire between packed and unpacked ports so
    // synthesis cannot collapse the bridge into an aggregate assignment.
    final lane = Logic(name: '${name}_lane_$index', width: inputs[index].width)
      ..gets(inputs[index].packed);
    connectPackedPayload(outputs[index], lane);
  }
}

bool _sameDimensions(List<int> first, List<int> second) {
  if (first.length != second.length) {
    return false;
  }
  for (var index = 0; index < first.length; index++) {
    if (first[index] != second[index]) {
      return false;
    }
  }
  return true;
}
