// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// indexed_recovery_event_decorator.dart
// Protocol-neutral decoration of indexed recovery data.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/tagged/state/tagged_lifecycle.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/utils.dart';

/// Decorates indexed data as a write-enabled [RecoveryEvent].
///
/// [data] and [index] remain entirely caller-owned. This combinational module
/// only identifies the final configured entry and constructs the event; it
/// does not capture data, advance an index, or own transport acceptance.
/// {@category Flow Control}
class IndexedRecoveryEventDecorator<LogicType extends Logic> extends Module {
  /// Number of entries in the indexed recovery walk.
  final int entryCount;

  /// Data being decorated.
  late final LogicType data;

  /// Index associated with [data].
  late final Logic index;

  /// Decorated recovery event.
  late final RecoveryEvent<LogicType> event;

  /// Creates a combinational indexed recovery-event decorator.
  IndexedRecoveryEventDecorator({
    required LogicType data,
    required Logic index,
    required this.entryCount,
    super.name = 'indexed_recovery_event_decorator',
  }) : super(
          definitionName:
              'IndexedRecoveryEventDecorator_E${entryCount}_W${data.width}_'
              '${payloadShapeIdentity(data)}',
        ) {
    if (entryCount < 1 || index.width != widthFor(entryCount)) {
      throw ArgumentError(
        'Entry count must be positive and index width must match it.',
      );
    }

    this.data = addTypedInput('data', data);
    this.index = addInput('index', index, width: index.width);
    event = addTypedPayloadOutput(
      this,
      'recoveryEvent',
      RecoveryEvent<LogicType>(
        this.data.cloneTyped(),
        indexWidth: index.width,
      ),
    );

    event.data <= this.data;
    event.index <= this.index;
    event.finalEntry <= this.index.eq(entryCount - 1);
    event.writeEnable <= Const(1);
  }
}
