// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_codec.dart
// Ready/valid codec interfaces and attachment-based engine shells.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/error_control/protection/codec_engine.dart';
import 'package:rohd_hcl/src/error_control/protection/codec_payloads.dart';
import 'package:rohd_hcl/src/flow_control/attachments/directional_attachments.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/ready_valid_interface.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

export 'package:rohd_hcl/src/error_control/protection/codec_payloads.dart';

/// A ready/valid channel for framed codec input or output.
///
/// The default contract is irrevocable: a stalled beat, including its frame
/// markers, must remain stable until accepted.
class ReadyValidCodecInterface<LogicType extends Logic>
    extends ReadyValidInterface<CodecFrame<LogicType>> {
  /// Creates a framed codec channel.
  ReadyValidCodecInterface(
    LogicType data, {
    super.contract = ReadyValidContract.irrevocable,
    String? name,
  }) : super(CodecFrame<LogicType>(data, name: name));

  @override
  ReadyValidCodecInterface<LogicType> clone() =>
      ReadyValidCodecInterface<LogicType>(
        cloneInterfacePayload<LogicType>(data.data),
        contract: contract,
        name: data.name,
      );
}

/// Attaches ready/valid transport to a protocol-neutral codec engine.
///
/// Concrete shells retain their existing constructors and forward status
/// outputs while this class owns only registration and directional attachment.
class ReadyValidCodecEngineShell<Input extends Logic, Output extends Logic,
    Engine extends CodecEngine<Input, Output>> extends Module {
  /// Registered upstream interface.
  late final ReadyValidCodecInterface<Input> upstream;

  /// Registered downstream interface.
  late final ReadyValidCodecInterface<Output> downstream;

  /// The independently usable codec engine.
  late final Engine engine;

  /// Creates an attachment-based codec shell.
  ReadyValidCodecEngineShell({
    required Logic clk,
    required Logic reset,
    required ReadyValidCodecInterface<Input> upstream,
    required ReadyValidCodecInterface<Output> downstream,
    required CodecEngineBuilder<Input, Output, Engine> buildEngine,
    required String definitionName,
    bool supportsSameCycleReplacement = true,
    String name = 'ready_valid_codec_engine',
  }) : super(name: name, definitionName: definitionName) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    this.upstream = addPairInterfacePorts(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    this.downstream = addPairInterfacePorts(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');
    final frame = cloneTypedPayload(this.upstream.data, name: 'input_frame');
    final accept = Logic(name: 'accept');
    final consume = Logic(name: 'consume_result');
    final egress = ReadyValidEgressAttachmentPolicy<CodecFrame<Output>>(
        coreGatesTransfer: true);
    engine = buildEngine(
      clk: clk,
      reset: reset,
      accept: accept,
      inputFrame: frame,
      resultSchema: this.downstream.data,
      consumeResult: egress.transferControl(consume, name: 'consumeResult'),
      name: '${name}_engine',
    );
    ReadyValidIngressAttachmentPolicy<CodecFrame<Input>>(
      supportsSameCycleReplacement: supportsSameCycleReplacement,
      coreGatesAccept: true,
    ).attach(
      upstream: this.upstream,
      canAccept: engine.canAccept,
      accept: accept,
      payload: frame,
    );
    egress.attach(
      downstream: this.downstream,
      offerValid: engine.resultValid,
      payload: engine.result,
      transfer: consume,
    );
  }
}
