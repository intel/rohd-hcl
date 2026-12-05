// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// codec_engine.dart
// Shared typed action boundary for scheduled or retained codec engines.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/protection/codec_payloads.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/static_or_runtime_control.dart';

/// Builds a clocked engine with a typed action boundary, not protocol ports.
typedef CodecEngineBuilder<Input extends Logic, Output extends Logic,
        Engine extends CodecEngine<Input, Output>>
    = Engine Function({
  required Logic clk,
  required Logic reset,
  required Logic accept,
  required CodecFrame<Input> inputFrame,
  required CodecFrame<Output> resultSchema,
  required StaticOrRuntimeParameter? consumeResult,
  required String name,
});

/// A protocol-neutral framed codec engine with caller-owned actions.
///
/// The engine qualifies [accept] with [canAccept]. A runtime consume control
/// retains results until consumed; omission declares a scheduled consumer.
/// Neither the boundary nor its payloads require a transport interface.
abstract class CodecEngine<Input extends Logic, Output extends Logic>
    extends Module {
  /// Registered input frame.
  late final CodecFrame<Input> inputFrame;

  /// Typed output frame associated with [resultValid].
  late final CodecFrame<Output> result;

  /// Whether an input action can be accepted.
  Logic get canAccept => output('canAccept');

  /// Whether a result is available.
  Logic get resultValid => output('resultValid');

  /// Caller-provided input action, qualified internally by the engine.
  Logic get accept => input('accept');

  /// Accepted input action.
  Logic get accepted => accept & canAccept;

  /// Resolved result-consumption action; constant high for scheduled consumers.
  late final Logic resultReady;

  /// Whether the engine retains results for a runtime consumer.
  final bool retainsResults;

  /// Registers a typed engine boundary.
  CodecEngine({
    required Logic accept,
    required CodecFrame<Input> inputFrame,
    required CodecFrame<Output> resultSchema,
    required String definitionName,
    StaticOrRuntimeParameter? consumeResult,
    super.name = 'codec_engine',
  })  : retainsResults = transferIsRetained(consumeResult),
        super(
          definitionName: '$definitionName'
              '${scheduledTransferSuffix(consumeResult, 'Scheduled')}',
        ) {
    const SynchronousActionAttachmentPolicy()
        .validateAction(accept, name: 'accept');
    addInput('accept', accept);
    this.inputFrame = addTypedInput('inputFrame', inputFrame);
    result = addTypedPayloadOutput(this, 'result', resultSchema);
    addOutput('canAccept');
    addOutput('resultValid');
    resultReady = resolveTransferControl(consumeResult, name: 'consumeResult')
        .getLogic(this);
  }
}
