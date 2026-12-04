// Copyright (C) 2024-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi5_test.dart
// Tests for the AXI5 interface.
//
// 2025 August
// Author: Josh Kimmel <joshua1.kimmel@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class Axi5Subordinate extends Module {
  Axi5Subordinate(Axi5SystemInterface sIntf, List<Axi5Cluster> lanes) {
    sIntf = addPairInterfacePorts(sIntf, PairRole.consumer);

    final lanesL = <Axi5Cluster>[];
    for (var i = 0; i < lanes.length; i++) {
      lanesL.add(addPairInterfacePorts(lanes[i], PairRole.consumer));
    }
  }
}

class Axi5Main extends Module {
  Axi5Main(Axi5SystemInterface sIntf, List<Axi5Cluster> lanes) {
    sIntf = addPairInterfacePorts(sIntf, PairRole.consumer);

    final lanesL = <Axi5Cluster>[];
    for (var i = 0; i < lanes.length; i++) {
      lanesL.add(addPairInterfacePorts(lanes[i], PairRole.provider));
    }
  }
}

class Axi5Pair extends Module {
  Axi5Pair(
    Logic clk,
    Logic reset, {
    int numLanes = 1,
  }) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);

    final sIntf = Axi5SystemInterface();
    sIntf.clk <= clk;
    sIntf.resetN <= ~reset;

    final lanes = <Axi5Cluster>[];
    for (var i = 0; i < numLanes; i++) {
      final ar = Axi5ArChannelInterface(config: Axi5ArChannelConfig());
      final r = Axi5RChannelInterface(config: Axi5RChannelConfig());
      final aw = Axi5AwChannelInterface(config: Axi5AwChannelConfig());
      final w = Axi5WChannelInterface(config: Axi5WChannelConfig());
      final b = Axi5BChannelInterface(config: Axi5BChannelConfig());
      final ac = Axi5AcChannelInterface();
      final cr = Axi5CrChannelInterface();

      lanes.add(Axi5Cluster(
          read: Axi5ReadCluster(ar: ar, r: r),
          write: Axi5WriteCluster(aw: aw, w: w, b: b),
          snoop: Axi5SnoopCluster(ac: ac, cr: cr)));
    }

    Axi5Main(sIntf, lanes);
    Axi5Subordinate(sIntf, lanes);
  }
}

class Axi5LiteSubordinate extends Module {
  Axi5LiteSubordinate(Axi5SystemInterface sIntf, List<Axi5LiteCluster> lanes) {
    sIntf = addPairInterfacePorts(sIntf, PairRole.consumer);

    final lanesL = <Axi5LiteCluster>[];
    for (var i = 0; i < lanes.length; i++) {
      lanesL.add(addPairInterfacePorts(lanes[i], PairRole.consumer));
    }
  }
}

class Axi5LiteMain extends Module {
  Axi5LiteMain(Axi5SystemInterface sIntf, List<Axi5LiteCluster> lanes) {
    sIntf = addPairInterfacePorts(sIntf, PairRole.consumer);

    final lanesL = <Axi5LiteCluster>[];
    for (var i = 0; i < lanes.length; i++) {
      lanesL.add(addPairInterfacePorts(lanes[i], PairRole.provider));
    }
  }
}

class Axi5LitePair extends Module {
  Axi5LitePair(
    Logic clk,
    Logic reset, {
    int numLanes = 1,
  }) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);

    final sIntf = Axi5SystemInterface();
    sIntf.clk <= clk;
    sIntf.resetN <= ~reset;

    final lanes = <Axi5LiteCluster>[];
    for (var i = 0; i < numLanes; i++) {
      final ar = Axi5LiteArChannelInterface(config: Axi5LiteArChannelConfig());
      final r = Axi5LiteRChannelInterface(config: Axi5LiteRChannelConfig());
      final aw = Axi5LiteAwChannelInterface(config: Axi5LiteAwChannelConfig());
      final w = Axi5LiteWChannelInterface(config: Axi5LiteWChannelConfig());
      final b = Axi5LiteBChannelInterface(config: Axi5LiteBChannelConfig());

      lanes.add(Axi5LiteCluster(
        read: Axi5LiteReadCluster(ar: ar, r: r),
        write: Axi5LiteWriteCluster(aw: aw, w: w, b: b),
      ));
    }

    Axi5LiteMain(sIntf, lanes);
    Axi5LiteSubordinate(sIntf, lanes);
  }
}

class Ace5LiteSubordinate extends Module {
  Ace5LiteSubordinate(Axi5SystemInterface sIntf, List<Ace5LiteCluster> lanes) {
    sIntf = addPairInterfacePorts(sIntf, PairRole.consumer);

    final lanesL = <Ace5LiteCluster>[];
    for (var i = 0; i < lanes.length; i++) {
      lanesL.add(addPairInterfacePorts(lanes[i], PairRole.consumer));
    }
  }
}

class Ace5LiteMain extends Module {
  Ace5LiteMain(Axi5SystemInterface sIntf, List<Ace5LiteCluster> lanes) {
    sIntf = addPairInterfacePorts(sIntf, PairRole.consumer);

    final lanesL = <Ace5LiteCluster>[];
    for (var i = 0; i < lanes.length; i++) {
      lanesL.add(addPairInterfacePorts(lanes[i], PairRole.provider));
    }
  }
}

class Ace5LitePair extends Module {
  Ace5LitePair(
    Logic clk,
    Logic reset, {
    int numLanes = 1,
  }) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);

    final sIntf = Axi5SystemInterface();
    sIntf.clk <= clk;
    sIntf.resetN <= ~reset;

    final lanes = <Ace5LiteCluster>[];
    for (var i = 0; i < numLanes; i++) {
      final ar = Ace5LiteArChannelInterface(config: Ace5LiteArChannelConfig());
      final r = Ace5LiteRChannelInterface(config: Ace5LiteRChannelConfig());
      final aw = Ace5LiteAwChannelInterface(config: Ace5LiteAwChannelConfig());
      final w = Ace5LiteWChannelInterface(config: Ace5LiteWChannelConfig());
      final b = Ace5LiteBChannelInterface(config: Ace5LiteBChannelConfig());

      lanes.add(Ace5LiteCluster(
        read: Ace5LiteReadCluster(ar: ar, r: r),
        write: Ace5LiteWriteCluster(aw: aw, w: w, b: b),
      ));
    }

    Ace5LiteMain(sIntf, lanes);
    Ace5LiteSubordinate(sIntf, lanes);
  }
}

class Axi5StreamSubordinate extends Module {
  Axi5StreamSubordinate(
      Axi5SystemInterface sIntf, List<Axi5StreamInterface> lanes) {
    sIntf = addPairInterfacePorts(sIntf, PairRole.consumer);

    final lanesL = <Axi5StreamInterface>[];
    for (var i = 0; i < lanes.length; i++) {
      lanesL.add(addPairInterfacePorts(lanes[i], PairRole.consumer));
    }
  }
}

class Axi5StreamMain extends Module {
  Axi5StreamMain(Axi5SystemInterface sIntf, List<Axi5StreamInterface> lanes) {
    sIntf = addPairInterfacePorts(sIntf, PairRole.consumer);

    final lanesL = <Axi5StreamInterface>[];
    for (var i = 0; i < lanes.length; i++) {
      lanesL.add(addPairInterfacePorts(lanes[i], PairRole.provider));
    }
  }
}

class Axi5StreamPair extends Module {
  Axi5StreamPair(
    Logic clk,
    Logic reset, {
    int numLanes = 1,
  }) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);

    final sIntf = Axi5SystemInterface();
    sIntf.clk <= clk;
    sIntf.resetN <= ~reset;

    final lanes = <Axi5StreamInterface>[];
    for (var i = 0; i < numLanes; i++) {
      lanes.add(Axi5StreamInterface());
    }

    Axi5StreamMain(sIntf, lanes);
    Axi5StreamSubordinate(sIntf, lanes);
  }
}

class _CreditPorts extends Module {
  _CreditPorts(Axi5TransportInterface channel) {
    addPairInterfacePorts(channel, PairRole.provider);
  }
}

class _MalformedCreditedR extends Axi5RChannelInterface {
  _MalformedCreditedR()
      : super(config: Axi5RChannelConfig(respWidth: 2), useCrediting: true) {
    setPorts([
      Logic.port('RREADY'),
      Logic.port('RRP'),
      Logic.port('RBUSY', 2),
    ], [
      PairDirection.fromProvider
    ]);
    setPorts([Logic.port('RCHUNKV')], [PairDirection.fromConsumer]);
  }

  @override
  _MalformedCreditedR clone() => _MalformedCreditedR();
}

void main() {
  test('validates independent credited pools and wide optional AXI5 pins', () {
    final read = Axi5ReadCluster(
      ar: Axi5ArChannelInterface(
        config: Axi5ArChannelConfig(
          addrWidth: 64,
          idWidth: 32,
          useIdUnq: true,
          userWidth: 128,
          tracePresent: true,
          loopWidth: 8,
        ),
        useCrediting: true,
        numRp: 8,
        sharedCredits: true,
        idMixInEnable: true,
        userMixInEnable: true,
        debugMixInEnable: true,
      ),
      r: Axi5RChannelInterface(
        config: Axi5RChannelConfig(
          dataWidth: 1024,
          idWidth: 32,
          useIdUnq: true,
          respWidth: 3,
          userWidth: 528,
          tracePresent: true,
          loopWidth: 8,
          useBusy: true,
          usePoison: true,
        ),
        useCrediting: true,
        idMixInEnable: true,
        userMixInEnable: true,
        debugMixInEnable: true,
      ),
    );
    final write = Axi5WriteCluster(
      aw: Axi5AwChannelInterface(
        config: Axi5AwChannelConfig(
          addrWidth: 64,
          idWidth: 1,
          useIdUnq: true,
          userWidth: 128,
          tracePresent: true,
          loopWidth: 1,
        ),
        useCrediting: true,
        numRp: 3,
        sharedCredits: true,
        idMixInEnable: true,
        userMixInEnable: true,
        debugMixInEnable: true,
      ),
      w: Axi5WChannelInterface(
        config: Axi5WChannelConfig(
          dataWidth: 1024,
          strbWidth: 128,
          userWidth: 512,
          tracePresent: true,
          usePoison: true,
        ),
        useCrediting: true,
        numRp: 3,
        userMixInEnable: true,
        debugMixInEnable: true,
      ),
      b: Axi5BChannelInterface(
        config: Axi5BChannelConfig(
          idWidth: 1,
          useIdUnq: true,
          respWidth: 2,
          tracePresent: true,
          loopWidth: 1,
          useBusy: true,
        ),
        useCrediting: true,
        idMixInEnable: true,
        userMixInEnable: true,
        debugMixInEnable: true,
      ),
    );
    expect(
        checkAxi5PinConfiguration(
            sys: Axi5SystemInterface(), read: read, write: write),
        isEmpty);
  });

  test('checks actual widths and common properties without assuming mixins',
      () {
    final read = Axi5ReadCluster(
      ar: Axi5ArChannelInterface(
        config: Axi5ArChannelConfig(
          addrWidth: 65,
          idWidth: 33,
          useIdUnq: true,
          lenWidth: 4,
          tracePresent: true,
        ),
        idMixInEnable: true,
        debugMixInEnable: true,
      ),
      r: Axi5RChannelInterface(
        config: Axi5RChannelConfig(dataWidth: 24),
        idMixInEnable: true,
        userMixInEnable: true,
      ),
    );
    final write = Axi5WriteCluster(
      aw: Axi5AwChannelInterface(
          config: Axi5AwChannelConfig(), idMixInEnable: true),
      w: Axi5WChannelInterface(config: Axi5WChannelConfig(strbWidth: 4)),
      b: Axi5BChannelInterface(config: Axi5BChannelConfig(respWidth: 1)),
    );
    final diagnostics = checkAxi5PinConfiguration(
        sys: Axi5SystemInterface(), read: read, write: write);
    for (final issue in [
      'ARADDR has width 65',
      'ARID has width 33',
      'ARLEN has width 4',
      'RDATA has width 24',
      'RRESP has width 4',
      'WSTRB has width 4; expected 8 bits',
      'BRESP has width 1',
      'ID_R_WIDTH mismatch: ARID width 33 differs from RID width 4',
      'ID_W_WIDTH mismatch: AWID width 4 differs from BID width 0',
      'Unique_ID_Support mismatch: ARIDUNQ width 1 differs from RIDUNQ width 0',
      'ADDR_WIDTH mismatch:',
      'DATA_WIDTH mismatch:',
      'RUSER width 32 must equal WUSER width 0 plus BUSER width 0',
      'Trace_Signals requires RTRACE, AWTRACE, WTRACE, BTRACE',
    ]) {
      expect(diagnostics, contains(contains(issue)));
    }
  });

  test('distinguishes omitted pins from legacy width defaults', () {
    final read = Axi5ReadCluster(
      ar: Axi5LiteArChannelInterface(
          config: Axi5LiteArChannelConfig(addrWidth: 1, idWidth: 32)),
      r: Axi5LiteRChannelInterface(
          config:
              Axi5LiteRChannelConfig(dataWidth: 8, idWidth: 1, respWidth: 0)),
    );
    expect(
        checkAxi5PinConfiguration(
          sys: Axi5SystemInterface(),
          read: read,
          profile: Axi5PinProfile.axi5Lite,
        ),
        isEmpty);
  });

  test('rejects misplaced receiver pins and wrong response directions', () {
    final read = Axi5ReadCluster(
      ar: Axi5ArChannelInterface(
          config: Axi5ArChannelConfig(), useCrediting: true),
      r: _MalformedCreditedR(),
    );
    expect(
      checkAxi5PinConfiguration(sys: Axi5SystemInterface(), read: read),
      [
        'RREADY must be absent for this transport configuration.',
        'RRP must be absent for this transport configuration.',
        'RBUSY must be tagged fromConsumer; found fromProvider.',
        'RCHUNKV is outside the checked AXI5 pin profile.',
      ],
    );
  });

  test('reports mismatched link transport and AW/W plane declarations', () {
    final read = Axi5ReadCluster(
      ar: Axi5ArChannelInterface(config: Axi5ArChannelConfig()),
      r: Axi5RChannelInterface(config: Axi5RChannelConfig(respWidth: 2)),
    );
    final write = Axi5WriteCluster(
      aw: Axi5AwChannelInterface(
          config: Axi5AwChannelConfig(), useCrediting: true, numRp: 3),
      w: Axi5WChannelInterface(
          config: Axi5WChannelConfig(), useCrediting: true, numRp: 4),
      b: Axi5BChannelInterface(
          config: Axi5BChannelConfig(respWidth: 2), useCrediting: true),
    );
    expect(
        checkAxi5PinConfiguration(
            sys: Axi5SystemInterface(), read: read, write: write),
        [
          startsWith('AXI_Transport must match'),
          'Num_RP_AWW mismatch: AW has 3 planes and W has 4 planes.',
        ]);
    expect(
        checkAxi5PinConfiguration(
          sys: Axi5SystemInterface(),
          write: write,
          profile: Axi5PinProfile.axi5Lite,
        ),
        contains('AXI5-Lite does not support credited transport.'));
  });

  test('checks AXI5-Lite exclusions on the pins, not the class name', () {
    final read = Axi5ReadCluster(
      ar: Axi5LiteArChannelInterface(config: Axi5ArChannelConfig()),
      r: Axi5LiteRChannelInterface(
          config: Axi5RChannelConfig(respWidth: 2, useBusy: true)),
    );
    expect(
        checkAxi5PinConfiguration(
          sys: Axi5SystemInterface(),
          read: read,
          profile: Axi5PinProfile.axi5Lite,
        ),
        unorderedEquals([
          for (final pin in [
            'ARLEN',
            'ARBURST',
            'ARCACHE',
            'ARREGION',
            'ARQOS',
            'RLAST',
            'RBUSY',
          ])
            '$pin must be absent in AXI5-Lite.',
        ]));
  });

  test('reports ACE5-Lite as outside the AXI5 pin check', () {
    final read = Axi5ReadCluster(
      ar: Ace5LiteArChannelInterface(config: Ace5LiteArChannelConfig()),
      r: Ace5LiteRChannelInterface(config: Ace5LiteRChannelConfig()),
    );
    expect(
      checkAxi5PinConfiguration(sys: Axi5SystemInterface(), read: read),
      [
        'AR is ACE5-Lite, not checked here.',
        'R is ACE5-Lite, not checked here.',
      ],
    );
  });

  test('credited single-plane shape, cloning, and response directions', () {
    final channels = <Axi5TransportInterface>[
      Axi5ArChannelInterface(config: Axi5ArChannelConfig(), useCrediting: true),
      Axi5AwChannelInterface(config: Axi5AwChannelConfig(), useCrediting: true),
      Axi5WChannelInterface(config: Axi5WChannelConfig(), useCrediting: true),
      Axi5RChannelInterface(config: Axi5RChannelConfig(), useCrediting: true),
      Axi5BChannelInterface(config: Axi5BChannelConfig(), useCrediting: true),
    ];
    for (final channel in channels) {
      expect(channel.numRp, 1);
      expect(channel.crdt!.width, 1);
      expect(channel.rp, isNull);
      expect(channel.ready, isNull);
      expect(
          channel.clone(),
          isA<Axi5TransportInterface>()
              .having((copy) => copy.crdt!.width, 'credit return width', 1)
              .having((copy) => copy.rp, 'implicit plane zero', isNull));
      final module = _CreditPorts(channel);
      expect(module.inputs.containsKey('${channel.prefix}CRDT'), channel.main);
      expect(
          module.outputs.containsKey('${channel.prefix}CRDT'), !channel.main);
    }
  });

  test('shared credit view retains AXI plane identity', () {
    final channel = Axi5AwChannelInterface(
        config: Axi5AwChannelConfig(),
        useCrediting: true,
        numRp: 3,
        sharedCredits: true);
    final flow = channel.creditFlow!;
    channel.valid.put(1);
    channel.rp!.put(2);
    channel.sharedCrd!.put(0);
    channel.crdt!.put(5);
    channel.crdtSh!.put(1);
    expect(flow.debit.value.toInt(), 4);
    expect(flow.creditReturn.value.toInt(), 13);
    channel.sharedCrd!.put(1);
    expect(flow.debit.value.toInt(), 8);
    expect(channel.rp!.value.toInt(), 2);
    final copy = channel.clone();
    expect(copy.numRp, 3);
    expect(copy.sharedCredits, isTrue);
    expect(copy.rp!.width, 2);
    expect(copy.creditFlow!.poolCount, 4);
  });

  test('invalid credited channel configurations are rejected', () {
    for (final planes in [-1, 9]) {
      expect(
          () => Axi5ArChannelInterface(
              config: Axi5ArChannelConfig(), useCrediting: true, numRp: planes),
          throwsArgumentError);
    }
    expect(
        () => Axi5ArChannelInterface(
            config: Axi5ArChannelConfig(),
            useCrediting: true,
            sharedCredits: true),
        throwsArgumentError);
    expect(
        () => Axi5ArChannelInterface(
            config: Axi5ArChannelConfig(), sharedCredits: true),
        throwsArgumentError);
    expect(
        () => Axi5RChannelInterface(
            config: Axi5RChannelConfig(), useCrediting: true, numRp: 2),
        throwsArgumentError);
    expect(
        () => Axi5BChannelInterface(
            config: Axi5BChannelConfig(),
            useCrediting: true,
            numRp: 2,
            sharedCredits: true),
        throwsArgumentError);
  });

  test('connect axi5 modules', () async {
    final axi5Pair = Axi5Pair(Logic(), Logic());
    await axi5Pair.build();
  });

  test('connect axi5-lite modules', () async {
    final axi5Pair = Axi5LitePair(Logic(), Logic());
    await axi5Pair.build();
  });

  test('connect ace5-lite modules', () async {
    final axi5Pair = Axi5Pair(Logic(), Logic());
    await axi5Pair.build();
  });

  test('connect axi5-s modules', () async {
    final axi5Pair = Axi5StreamPair(Logic(), Logic());
    await axi5Pair.build();
  });
}
