// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// noc_packetizer.dart
// Protocol-neutral NoC packetizer and depacketizer cores reusing
// ScheduledSerializerCore and ScheduledDeserializerCore, plus ready/valid
// shells.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';

/// Multi-flit packet framing classification.
/// {@category Interconnect}
enum FlitType {
  /// A single-flit packet (both head and tail).
  single,

  /// First flit of a multi-flit packet.
  head,

  /// Middle flit of a multi-flit packet.
  body,

  /// Final flit of a multi-flit packet.
  tail,
}

/// A typed packet composed of a [Header] and a fixed-length array of [Body]
/// flit payloads.
/// {@category Interconnect}
class NocPacket<Header extends Logic, Body extends Logic> extends LogicStructure
    implements PayloadShapeMetadata {
  /// Number of body flits per packet.
  final int flitCount;

  /// Packet routing/control header.
  Header get header => elements[0] as Header;

  /// Fixed-length array of body flit payloads.
  TypedLogicArray<Body, LogicValue> get payload =>
      elements[1] as TypedLogicArray<Body, LogicValue>;

  @override
  String get payloadShapeMetadata => 'rohd_hcl.noc_packet.$flitCount';

  /// Creates a typed NoC packet schema.
  NocPacket({
    required Header header,
    required TypedLogicArray<Body, LogicValue> payload,
    String name = 'noc_packet',
  })  : flitCount = payload.dimensions.single,
        super([header, payload], name: name) {
    if (payload.dimensions.length != 1 || payload.dimensions.single < 1) {
      throw ArgumentError('payload must be a non-empty 1-D TypedLogicArray.');
    }
  }

  NocPacket._clone(NocPacket<Header, Body> source, {String? name})
      : flitCount = source.flitCount,
        super(source.elements.map((e) => e.cloneTyped()).toList(),
            name: name ?? source.name);

  @override
  NocPacket<Header, Body> clone({String? name}) =>
      NocPacket._clone(this, name: name);
}

/// One framed NoC flit carrying a [FlitType], [Header], and [Body] payload.
/// {@category Interconnect}
class NocFlit<Header extends Logic, Body extends Logic> extends LogicStructure
    implements PayloadShapeMetadata {
  /// Framing classification (`single`, `head`, `body`, or `tail`).
  LogicEnum<FlitType> get flitType => elements[0] as LogicEnum<FlitType>;

  /// Packet header (valid on head/single flits and retained across the packet).
  Header get header => elements[1] as Header;

  /// Flit body payload.
  Body get data => elements[2] as Body;

  /// High when this flit starts a packet (`head` or `single`).
  Logic get isHead => flitType.eq(FlitType.head) | flitType.eq(FlitType.single);

  /// High when this flit ends a packet (`tail` or `single`).
  Logic get isTail => flitType.eq(FlitType.tail) | flitType.eq(FlitType.single);

  @override
  String get payloadShapeMetadata => 'rohd_hcl.noc_flit';

  /// Creates a typed NoC flit schema.
  NocFlit({
    required Header header,
    required Body data,
    String name = 'noc_flit',
  }) : super([LogicEnum(FlitType.values), header, data], name: name);

  NocFlit._clone(NocFlit<Header, Body> source, {String? name})
      : super(source.elements.map((e) => e.cloneTyped()).toList(),
            name: name ?? source.name);

  @override
  NocFlit<Header, Body> clone({String? name}) =>
      NocFlit._clone(this, name: name);
}

/// Protocol-neutral NoC packetizer core built on [ScheduledSerializerCore].
///
/// Admits a [NocPacket] on `load` when [canLoad] is high and emits `flitCount`
/// framed [NocFlit] beats on [offerFlit] (driven by `advance`).
/// {@category Interconnect}
class NocPacketizer<Header extends Logic, Body extends Logic> extends Module {
  /// Number of flits emitted per loaded packet.
  final int flitCount;

  /// Current framed flit offer.
  late final NocFlit<Header, Body> offerFlit;

  /// High when a flit is available on [offerFlit].
  Logic get offerValid => output('offerValid');

  /// High when `load` can admit a new packet.
  Logic get canLoad => output('canLoad');

  /// High when `load` was admitted on this edge.
  Logic get loadAccepted => output('loadAccepted');

  /// High when the final flit of the active packet is advanced.
  Logic get packetReleased => output('packetReleased');

  /// Creates a protocol-neutral NoC packetizer core.
  NocPacketizer({
    required Logic clk,
    required Logic reset,
    required NocPacket<Header, Body> packet,
    required Logic load,
    required Logic advance,
    Logic? clear,
    super.name = 'noc_packetizer',
  })  : flitCount = packet.flitCount,
        super(
          definitionName: schemaQualifiedDefinitionName(
            'NocPacketizer_F${packet.flitCount}_',
            [packet],
          ),
        ) {
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final inPacket = addTypedInput('packet', packet);
    final loadIn = addInput('load', load);
    final advanceIn = addInput('advance', advance);
    final clearIn = clear == null ? Const(0) : addInput('clear', clear);

    final serializer = ScheduledSerializerCore<Body>(
      clk: clock,
      reset: rst,
      loadData: inPacket.payload,
      load: loadIn,
      advance: advanceIn,
      clear: clearIn,
      name: '${name}_serializer',
    );

    final latchedHeader = inPacket.header.cloneTyped(name: '${name}_header');
    Sequential(clock, reset: rst, [
      If(clearIn, then: [
        latchedHeader < 0,
      ], orElse: [
        If(serializer.loadAccepted, then: [
          latchedHeader < inPacket.header,
        ]),
      ]),
    ]);

    final isFirst = serializer.index.eq(0);
    final isLast = serializer.last;
    final flitOut = NocFlit<Header, Body>(
      header: inPacket.header.cloneTyped(),
      data: serializer.data.cloneTyped(),
      name: '${name}_flit_wire',
    );
    Logic encodeType(FlitType type) =>
        Const(type.index, width: flitOut.flitType.width);
    flitOut.flitType <=
        mux(
          isFirst & isLast,
          encodeType(FlitType.single),
          mux(
            isFirst,
            encodeType(FlitType.head),
            mux(isLast, encodeType(FlitType.tail), encodeType(FlitType.body)),
          ),
        );
    flitOut.header <= latchedHeader;
    flitOut.data <= serializer.data;

    offerFlit = addTypedPayloadOutput(this, 'offerFlit', flitOut)
      ..gets(flitOut);
    addOutput('offerValid') <= serializer.active;
    addOutput('canLoad') <= serializer.canLoad;
    addOutput('loadAccepted') <= serializer.loadAccepted;
    addOutput('packetReleased') <= serializer.frameReleased;
  }
}

/// Ready/valid shell around [NocPacketizer].
/// {@category Interconnect}
class ReadyValidNocPacketizer<Header extends Logic, Body extends Logic>
    extends Module {
  /// Upstream packet stream.
  late final ReadyValidInterface<NocPacket<Header, Body>> upstream;

  /// Downstream framed flit stream.
  late final IrrevocableReadyValidInterface<NocFlit<Header, Body>> downstream;

  /// Creates a ready/valid NoC packetizer.
  ReadyValidNocPacketizer({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<NocPacket<Header, Body>> upstream,
    required ReadyValidInterface<NocFlit<Header, Body>> downstream,
    Logic? clear,
    super.name = 'ready_valid_noc_packetizer',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidNocPacketizer_F${upstream.data.flitCount}_',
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
    final packetIn = this.upstream.data.cloneTyped();
    final advance = Logic(name: '${name}_advance');

    final core = NocPacketizer<Header, Body>(
      clk: clock,
      reset: rst,
      packet: packetIn,
      load: load,
      advance: advance,
      clear: clearIn,
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<NocPacket<Header, Body>>(
      supportsSameCycleReplacement: true,
      storageDepth: 1,
      coreGatesAccept: true,
    ).attach(
      upstream: this.upstream,
      canAccept: core.canLoad,
      accept: load,
      payload: packetIn,
    );
    final adaptedOut = this.downstream.data.cloneTyped(name: '${name}_out');
    adaptedOut.flitType <= core.offerFlit.flitType;
    adaptedOut.header <= core.offerFlit.header;
    adaptedOut.data <= core.offerFlit.data;
    ReadyValidEgressAttachmentPolicy<NocFlit<Header, Body>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: this.downstream,
      offerValid: core.offerValid,
      payload: adaptedOut,
      transfer: advance,
    );
  }
}

/// Protocol-neutral NoC depacketizer core built on [ScheduledDeserializerCore].
///
/// Collects framed [NocFlit] beats on `write` and retains the reassembled
/// [NocPacket] on [packet] while [outputOccupied] is high until `release`.
/// {@category Interconnect}
class NocDepacketizer<Header extends Logic, Body extends Logic> extends Module {
  /// Maximum number of body flits per reassembled packet.
  final int flitCount;

  /// Reassembled packet retained while [outputOccupied] is high.
  late final NocPacket<Header, Body> packet;

  /// High when a completed packet is retained on [packet].
  Logic get outputOccupied => output('outputOccupied');

  /// High when `write` can admit the next flit.
  Logic get canWrite => output('canWrite');

  /// High when `write` was admitted on this edge.
  Logic get writeAccepted => output('writeAccepted');

  /// Registered pulse after an admitted flit completes a packet.
  Logic get complete => output('complete');

  /// Asserted when an admitted flit has an unexpected framing type for the
  /// current beat position.
  Logic get framingError => output('framingError');

  /// Creates a protocol-neutral NoC depacketizer core.
  NocDepacketizer({
    required Logic clk,
    required Logic reset,
    required NocFlit<Header, Body> flit,
    required int flitCount,
    required Logic write,
    required Logic release,
    Logic? clear,
    super.name = 'noc_depacketizer',
  })  : flitCount = flitCount,
        super(
          definitionName: schemaQualifiedDefinitionName(
            'NocDepacketizer_F${flitCount}_',
            [flit],
          ),
        ) {
    if (flitCount < 1) {
      throw ArgumentError.value(flitCount, 'flitCount', 'Must be >= 1.');
    }
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final inFlit = addTypedInput('flit', flit);
    final writeIn = addInput('write', write);
    final releaseIn = addInput('releaseFrame', release);
    final clearIn = clear == null ? Const(0) : addInput('clear', clear);

    final deserializer = ScheduledDeserializerCore<Body>(
      clk: clock,
      reset: rst,
      element: inFlit.data,
      length: flitCount,
      write: writeIn,
      last: inFlit.isTail,
      clear: clearIn,
      release: releaseIn,
      name: '${name}_deserializer',
    );

    final isFirstSlot = deserializer.index.eq(0);
    final stagingHeader =
        inFlit.header.cloneTyped(name: '${name}_staging_header');
    final outputHeader =
        inFlit.header.cloneTyped(name: '${name}_output_header');
    final completingNow = deserializer.writeAccepted &
        (inFlit.isTail | deserializer.index.eq(flitCount - 1));
    final headerForCompleted = mux(
      isFirstSlot,
      inFlit.header,
      stagingHeader,
    );

    Sequential(clock, reset: rst, [
      If(clearIn, then: [
        stagingHeader < 0,
        outputHeader < 0,
      ], orElse: [
        If(deserializer.writeAccepted & isFirstSlot, then: [
          stagingHeader < inFlit.header,
        ]),
        If(completingNow, then: [
          outputHeader < headerForCompleted,
        ]),
      ]),
    ]);

    final outPacket = NocPacket<Header, Body>(
      header: inFlit.header.cloneTyped(),
      payload: deserializer.data.cloneTyped(),
      name: '${name}_packet_wire',
    );
    outPacket.header <= outputHeader;
    outPacket.payload <= deserializer.data;

    packet = addTypedPayloadOutput(this, 'packet', outPacket)..gets(outPacket);
    addOutput('outputOccupied') <= deserializer.outputOccupied;
    addOutput('canWrite') <= deserializer.canWrite;
    addOutput('writeAccepted') <= deserializer.writeAccepted;
    addOutput('complete') <= deserializer.complete;
    addOutput('framingError') <=
        deserializer.writeAccepted &
            ((isFirstSlot & ~inFlit.isHead) | (~isFirstSlot & inFlit.isHead));
  }
}

/// Ready/valid shell around [NocDepacketizer].
/// {@category Interconnect}
class ReadyValidNocDepacketizer<Header extends Logic, Body extends Logic>
    extends Module {
  /// Upstream framed flit stream.
  late final ReadyValidInterface<NocFlit<Header, Body>> upstream;

  /// Downstream reassembled packet stream.
  late final IrrevocableReadyValidInterface<NocPacket<Header, Body>> downstream;

  /// Asserted on framing-type mismatch at admission.
  Logic get framingError => output('framingError');

  /// Creates a ready/valid NoC depacketizer.
  ReadyValidNocDepacketizer({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<NocFlit<Header, Body>> upstream,
    required ReadyValidInterface<NocPacket<Header, Body>> downstream,
    Logic? clear,
    super.name = 'ready_valid_noc_depacketizer',
  }) : super(
          definitionName: schemaQualifiedDefinitionName(
            'ReadyValidNocDepacketizer_F${downstream.data.flitCount}_',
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
    final flitIn = this.upstream.data.cloneTyped();
    final release = Logic(name: '${name}_release');

    final core = NocDepacketizer<Header, Body>(
      clk: clock,
      reset: rst,
      flit: flitIn,
      flitCount: this.downstream.data.flitCount,
      write: write,
      release: release,
      clear: clearIn,
      name: '${name}_core',
    );

    ReadyValidIngressAttachmentPolicy<NocFlit<Header, Body>>(
      supportsSameCycleReplacement: true,
      storageDepth: 1,
      coreGatesAccept: true,
    ).attach(
      upstream: this.upstream,
      canAccept: core.canWrite,
      accept: write,
      payload: flitIn,
    );
    final adaptedOut = this.downstream.data.cloneTyped(name: '${name}_out');
    adaptedOut.header <= core.packet.header;
    for (var i = 0; i < adaptedOut.flitCount; i++) {
      adaptedOut.payload.elements[i] <= core.packet.payload.elements[i];
    }
    ReadyValidEgressAttachmentPolicy<NocPacket<Header, Body>>(
      coreGatesTransfer: true,
    ).attach(
      downstream: this.downstream,
      offerValid: core.outputOccupied,
      payload: adaptedOut,
      transfer: release,
    );
    addOutput('framingError') <= core.framingError;
  }
}
