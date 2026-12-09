// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// valid_only_delay.dart
// Implementation of Valid Only Delay.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/ready_valid/transport/valid_only_interface.dart';
import 'package:rohd_hcl/src/interfaces/interface_port_helpers.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:rohd_hcl/src/pipeline_timing_contract.dart';

/// Delays a valid-only payload and its validity by a fixed number of clocks.
///
/// Data and validity advance only when the `advance` input is high, including
/// bubbles.
/// A delayed payload is meaningful only when the corresponding delayed valid
/// signal is high. The `flush` input discards all in-flight valid payloads
/// regardless of `advance`.
/// {@category Flow Control}
class ValidOnlyDelay<LogicType extends Logic> extends Module {
  /// Number of clocks between input and output.
  final int latency;

  /// Static timing and global-stall behavior of this delay.
  final PipelineTimingContract timing;

  late final ValidOnlyInterface<LogicType> _upstream;
  late final ValidOnlyInterface<LogicType> _downstream;

  /// Creates a globally stallable fixed-latency valid-only delay.
  ValidOnlyDelay({
    required Logic clk,
    required Logic reset,
    required ValidOnlyInterface<LogicType> upstream,
    required ValidOnlyInterface<LogicType> downstream,
    required this.latency,
    Logic? advance,
    Logic? flush,
    String name = 'valid_only_delay',
  })  : timing = PipelineTimingContract(
          latency: latency,
          initiationInterval: 1,
          stallability: PipelineStallability.globalAdvance,
          acceptsBubbles: true,
          supportsFlush: flush != null,
          maximumInFlight: latency,
        ),
        super(
          definitionName: 'ValidOnlyDelay_L${latency}_W${upstream.data.width}'
              '_A${advance == null ? 0 : 1}_F${flush == null ? 0 : 1}_'
              'I${upstream.data.name}_O${downstream.data.name}_'
              '${payloadShapesIdentity([upstream.data, downstream.data])}',
          name: name,
        ) {
    if (latency < 1 ||
        !rohdPayloadsCompatible([upstream.data, downstream.data],
            ignoreConstantNames: true)) {
      throw ArgumentError('Latency must be positive and payloads compatible.');
    }
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    advance = advance == null ? Const(1) : addInput('advance', advance);
    flush = flush == null ? Const(0) : addInput('flush', flush);
    _upstream = addPairInterface(upstream, PairRole.consumer,
        uniquify: (original) => 'upstream_$original');
    _downstream = addPairInterface(downstream, PairRole.provider,
        uniquify: (original) => 'downstream_$original');

    final dataStages = List<LogicType>.generate(
      latency,
      (index) => _upstream.data.cloneTyped(name: '${name}_data_$index'),
    );
    final validStages = List<Logic>.generate(
        latency, (index) => Logic(name: '${name}_valid_$index'));
    _downstream.data <= dataStages.last;
    _downstream.valid <= validStages.last;

    Sequential(clk, reset: reset, resetValues: {
      for (final valid in validStages) valid: 0,
    }, [
      If(flush, then: [
        for (final valid in validStages) valid < 0,
      ], orElse: [
        If(advance, then: [
          dataStages.first < _upstream.data,
          validStages.first < _upstream.valid,
          for (var stage = 1; stage < latency; stage++) ...[
            dataStages[stage] < dataStages[stage - 1],
            validStages[stage] < validStages[stage - 1],
          ],
        ]),
      ]),
    ]);
  }
}
