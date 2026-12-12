// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// flit_width_converter.dart
// Protocol-neutral framed flit width downsizer and upsizer cores reusing
// ScheduledSerializerCore and ScheduledDeserializerCore, plus ready/valid
// shells.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Protocol-neutral flit width downsizer built on [ScheduledSerializerCore].
///
/// Accepts a wide framed beat (`Frame<TypedLogicArray<Narrow, LogicValue>>`)
/// and emits `ratio` narrow framed beats (`Frame<Narrow>`), asserting the
/// narrow `last` bit only on the final lane of a wide beat whose `last` was
/// asserted.
/// {@category Interconnect}
class FlitWidthDownsizer<Narrow extends Logic> extends Module {
  /// Number of narrow beats per wide beat.
  final int ratio;

  /// Current narrow framed beat offer.
  late final Frame<Narrow> offerBeat;

  /// High when [offerBeat] is valid.
  Logic get offerValid => output('offerValid');

  /// High when `load` can admit a wide beat.
  Logic get canLoad => output('canLoad');

  /// High when the final narrow beat of a wide beat is advanced.
  Logic get frameReleased => output('frameReleased');

  /// Creates a protocol-neutral flit width downsizer core.
  FlitWidthDownsizer({
    required Logic clk,
    required Logic reset,
    required Frame<TypedLogicArray<Narrow, LogicValue>> wideBeat,
    required Logic load,
    required Logic advance,
    Logic? clear,
    super.name = 'flit_width_downsizer',
  })  : ratio = wideBeat.data.dimensions.single,
        super(
          definitionName: schemaQualifiedDefinitionName(
            'FlitWidthDownsizer_R${wideBeat.data.dimensions.single}_',
            [wideBeat],
          ),
        ) {
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final inWide = addTypedInput('wideBeat', wideBeat);
    final loadIn = addInput('load', load);
    final advanceIn = addInput('advance', advance);
    final clearIn = clear == null ? Const(0) : addInput('clear', clear);

    final serializer = ScheduledSerializerCore<Narrow>(
      clk: clock,
      reset: rst,
      loadData: inWide.data,
      load: loadIn,
      advance: advanceIn,
      clear: clearIn,
      name: '${name}_serializer',
    );

    final wideLast = Logic(name: '${name}_wide_last');
    Sequential(clock, reset: rst, resetValues: {
      wideLast: 0
    }, [
      If(clearIn, then: [
        wideLast < 0,
      ], orElse: [
        If(serializer.loadAccepted, then: [
          wideLast < inWide.last,
        ]),
      ]),
    ]);

    final outFrame = Frame<Narrow>(
      serializer.data.cloneTyped(),
      name: '${name}_narrow_wire',
    );
    outFrame.data <= serializer.data;
    outFrame.last <= wideLast & serializer.last;

    offerBeat = addTypedPayloadOutput(this, 'offerBeat', outFrame)
      ..gets(outFrame);
    addOutput('offerValid') <= serializer.active;
    addOutput('canLoad') <= serializer.canLoad;
    addOutput('frameReleased') <= serializer.frameReleased;
  }
}

/// Ready/valid shell around [FlitWidthDownsizer].
/// {@category Interconnect}
class ReadyValidFlitWidthDownsizer<Narrow extends Logic> extends Module {
  /// Wide framed upstream.
  late final ReadyValidInterface<Frame<TypedLogicArray<Narrow, LogicValue>>>
      upstream;

  /// Narrow framed downstream.
  late final IrrevocableReadyValidInterface<Frame<Narrow>> downstream;

  /// Creates a ready/valid flit width downsizer.
  ReadyValidFlitWidthDownsizer({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Frame<TypedLogicArray<Narrow, LogicValue>>>
        upstream,
    required ReadyValidInterface<Frame<Narrow>> downstream,
    Logic? clear,
    super.name = 'ready_valid_flit_width_downsizer',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidFlitWidthDownsizer_'
            'R${upstream.data.data.dimensions.single}_',
            [upstream.data, downstream.data],
          ),
        ) {
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final clearIn = clear == null ? null : addInput('clear', clear);

    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (s) => 'in_$s',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface(downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (s) => 'out_$s',
    );

    final load = Logic(name: '${name}_load');
    final wideIn = this.upstream.data.cloneTyped();
    final advance = Logic(name: '${name}_advance');

    final core = FlitWidthDownsizer<Narrow>(
      clk: clock,
      reset: rst,
      wideBeat: wideIn,
      load: load,
      advance: advance,
      clear: clearIn,
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<
        Frame<TypedLogicArray<Narrow, LogicValue>>>(
      supportsSameCycleReplacement: true,
      storageDepth: 1,
      coreGatesAccept: true,
    ).attach(
      upstream: this.upstream,
      canAccept: core.canLoad,
      accept: load,
      payload: wideIn,
    );
    final adaptedOut = this.downstream.data.cloneTyped(name: '${name}_out');
    adaptedOut.data <= core.offerBeat.data;
    adaptedOut.last <= core.offerBeat.last;
    ReadyValidEgressAttachmentPolicy<Frame<Narrow>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: this.downstream,
      offerValid: core.offerValid,
      payload: adaptedOut,
      transfer: advance,
    );
  }
}

/// Protocol-neutral flit width upsizer built on [ScheduledDeserializerCore].
///
/// Collects up to [ratio] narrow framed beats (`Frame<Narrow>`) into one wide
/// framed beat (`Frame<TypedLogicArray<Narrow, LogicValue>>`). An asserted
/// narrow `last` completes a short wide beat early and sets the wide output's
/// `last` bit.
/// {@category Interconnect}
class FlitWidthUpsizer<Narrow extends Logic> extends Module {
  /// Number of narrow beats packed into one wide beat.
  final int ratio;

  /// Retained completed wide framed beat.
  late final Frame<TypedLogicArray<Narrow, LogicValue>> wideBeat;

  /// High when a completed wide beat is retained on [wideBeat].
  Logic get outputOccupied => output('outputOccupied');

  /// High when `write` can admit the next narrow beat.
  Logic get canWrite => output('canWrite');

  /// Creates a protocol-neutral flit width upsizer core.
  FlitWidthUpsizer({
    required Logic clk,
    required Logic reset,
    required Frame<Narrow> narrowBeat,
    required this.ratio,
    required Logic write,
    required Logic release,
    Logic? clear,
    super.name = 'flit_width_upsizer',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'FlitWidthUpsizer_R${ratio}_',
            [narrowBeat],
          ),
        ) {
    if (ratio < 1) {
      throw ArgumentError.value(ratio, 'ratio', 'Must be >= 1.');
    }
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final inNarrow = addTypedInput('narrowBeat', narrowBeat);
    final writeIn = addInput('write', write);
    final releaseIn = addInput('releaseFrame', release);
    final clearIn = clear == null ? Const(0) : addInput('clear', clear);

    final deserializer = ScheduledDeserializerCore<Narrow>(
      clk: clock,
      reset: rst,
      element: inNarrow.data,
      length: ratio,
      write: writeIn,
      last: inNarrow.last,
      clear: clearIn,
      release: releaseIn,
      name: '${name}_deserializer',
    );

    final outputLast = Logic(name: '${name}_output_last');
    final completingNow = deserializer.writeAccepted &
        (inNarrow.last | deserializer.index.eq(ratio - 1));
    Sequential(clock, reset: rst, resetValues: {
      outputLast: 0
    }, [
      If(clearIn, then: [
        outputLast < 0,
      ], orElse: [
        If(completingNow, then: [
          outputLast < inNarrow.last,
        ]),
      ]),
    ]);

    final outWide = Frame<TypedLogicArray<Narrow, LogicValue>>(
      deserializer.data.cloneTyped(),
      name: '${name}_wide_wire',
    );
    outWide.data <= deserializer.data;
    outWide.last <= outputLast;

    wideBeat = addTypedPayloadOutput(this, 'wideBeat', outWide)..gets(outWide);
    addOutput('outputOccupied') <= deserializer.outputOccupied;
    addOutput('canWrite') <= deserializer.canWrite;
  }
}

/// Ready/valid shell around [FlitWidthUpsizer].
/// {@category Interconnect}
class ReadyValidFlitWidthUpsizer<Narrow extends Logic> extends Module {
  /// Narrow framed upstream.
  late final ReadyValidInterface<Frame<Narrow>> upstream;

  /// Wide framed downstream.
  late final IrrevocableReadyValidInterface<
      Frame<TypedLogicArray<Narrow, LogicValue>>> downstream;

  /// Creates a ready/valid flit width upsizer.
  ReadyValidFlitWidthUpsizer({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Frame<Narrow>> upstream,
    required ReadyValidInterface<Frame<TypedLogicArray<Narrow, LogicValue>>>
        downstream,
    Logic? clear,
    super.name = 'ready_valid_flit_width_upsizer',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidFlitWidthUpsizer_'
            'R${downstream.data.data.dimensions.single}_',
            [upstream.data, downstream.data],
          ),
        ) {
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final clearIn = clear == null ? null : addInput('clear', clear);

    this.upstream = addPairInterface(
      upstream,
      PairRole.consumer,
      uniquify: (s) => 'in_$s',
    );
    this.downstream = addPairInterfaceFrom(
      IrrevocableReadyValidInterface(downstream.data.cloneTyped()),
      downstream,
      PairRole.provider,
      uniquify: (s) => 'out_$s',
    );

    final write = Logic(name: '${name}_write');
    final narrowIn = this.upstream.data.cloneTyped();
    final release = Logic(name: '${name}_release');

    final core = FlitWidthUpsizer<Narrow>(
      clk: clock,
      reset: rst,
      narrowBeat: narrowIn,
      ratio: this.downstream.data.data.dimensions.single,
      write: write,
      release: release,
      clear: clearIn,
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<Frame<Narrow>>(
      supportsSameCycleReplacement: true,
      storageDepth: 1,
      coreGatesAccept: true,
    ).attach(
      upstream: this.upstream,
      canAccept: core.canWrite,
      accept: write,
      payload: narrowIn,
    );
    final adaptedOut = this.downstream.data.cloneTyped(name: '${name}_out');
    for (var i = 0; i < adaptedOut.data.elements.length; i++) {
      adaptedOut.data.elements[i] <= core.wideBeat.data.elements[i];
    }
    adaptedOut.last <= core.wideBeat.last;
    ReadyValidEgressAttachmentPolicy<
        Frame<TypedLogicArray<Narrow, LogicValue>>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: this.downstream,
      offerValid: core.outputOccupied,
      payload: adaptedOut,
      transfer: release,
    );
  }
}
