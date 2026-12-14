// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../../environment/icarus_test_utils.dart';

class _Domain extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;
  final bool badClone;

  _Domain(this.payloadShapeMetadata, {this.badClone = false, super.name})
      : super(width: 4);

  @override
  _Domain clone({String? name}) =>
      _Domain(badClone ? 'changed' : payloadShapeMetadata,
          name: name ?? this.name);
}

class _Payload extends LogicStructure {
  _Payload(Logic value, {String? name})
      : super([value, Logic(name: 'control', width: 4)], name: name ?? 'data');

  @override
  _Payload clone({String? name}) =>
      _Payload(elements[0].cloneTyped(), name: name ?? this.name);
}

Logic _first(Logic data) => data[6];
Logic _final(Logic data) => data[7];

ReadyValidFramedResourceOwner<Logic> _owner(Logic input, Logic output,
        {bool deferred = false, bool cancel = false}) =>
    ReadyValidFramedResourceOwner<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: IrrevocableReadyValidInterface(input),
      downstream: ReadyAndValidInterface(output),
      allocation: IrrevocableReadyValidInterface(Logic()),
      release: ReadyAndValidInterface(TagRelease(tagWidth: 1)),
      resourceCount: 2,
      isFirst: _first,
      isFinal: _final,
      completion: deferred ? Logic() : null,
      cancel: cancel ? Logic() : null,
    );

class _OwnerHarness extends Module {
  _OwnerHarness({required bool packedOutput}) {
    final upstream = IrrevocableReadyValidInterface<Logic>(
        _Payload(_Domain('a', name: 'value')));
    final downstream = ReadyAndValidInterface<Logic>(
        packedOutput ? Logic(width: 8) : _Payload(_Domain('a', name: 'value')));
    final allocation = IrrevocableReadyValidInterface<Logic>(Logic());
    final release = ReadyAndValidInterface(TagRelease(tagWidth: 1));
    upstream.valid <= addInput('valid', Logic());
    upstream.data <= addInput('dataIn', Logic(width: 8), width: 8);
    downstream.ready <= addInput('ready', Logic());
    allocation.valid <= addInput('allocationValid', Logic());
    allocation.data <= Const(1);
    release.ready <= addInput('releaseReady', Logic());
    final owner = ReadyValidFramedResourceOwner<Logic>(
      clk: addInput('clk', Logic()),
      reset: addInput('reset', Logic()),
      upstream: upstream,
      downstream: downstream,
      allocation: allocation,
      release: release,
      resourceCount: 2,
      isFirst: _first,
      isFinal: _final,
      completion: addInput('completion', Logic()),
    );
    addOutput('upReady') <= upstream.ready;
    addOutput('outValid') <= downstream.valid;
    addOutput('dataOut', width: 8) <= downstream.data;
    addOutput('allocateReady') <= allocation.ready;
    addOutput('active') <= owner.ownershipActive;
    addOutput('releaseValid') <= release.valid;
    addOutput('releaseTag') <= release.data.tag;
  }
}

void main() {
  tearDown(Simulator.reset);

  test('ownership validates endpoint shapes', () {
    Logic payload(String domain) => _Payload(_Domain(domain, name: 'value'));
    Logic packed() => Logic(width: 8, name: 'data');
    final bad = _Payload(_Domain('a', name: 'value', badClone: true));
    expect(() => _owner(payload('a'), payload('b')), throwsArgumentError);
    expect(() => _owner(payload('a'), packed()), returnsNormally);
    expect(() => _owner(packed(), payload('b')), returnsNormally);
    expect(() => _owner(bad, packed()), throwsA(isA<Exception>()));
    expect(_owner(payload('a'), packed()).definitionName,
        equals(_owner(payload('b'), packed()).definitionName));
    expect(_owner(packed(), packed()).definitionName,
        isNot(_owner(packed(), packed(), deferred: true).definitionName));
    expect(_owner(packed(), packed()).definitionName,
        isNot(_owner(packed(), packed(), cancel: true).definitionName));
  });

  for (final packedOutput in [false, true]) {
    test(
        'framed ownership retains resource across stalls; packed=$packedOutput',
        () async {
      final dut = _OwnerHarness(packedOutput: packedOutput);
      await dut.build();
      final value = LogicValue.ofString('11xz0101');
      final vectors = [
        Vector({
          'clk': 0,
          'reset': 1,
          'valid': 0,
          'ready': 0,
          'allocationValid': 0,
          'releaseReady': 0,
          'completion': 0,
          'dataIn': 0,
        }, {}),
        Vector({'clk': 1}, {'active': 0, 'releaseValid': 0}),
        Vector({
          'clk': 0,
          'reset': 0,
          'valid': 1,
          'ready': 0,
          'allocationValid': 1,
          'dataIn': value,
        }, {
          'outValid': 1,
          'upReady': 0,
          'dataOut': value,
          'allocateReady': 0
        }),
        Vector({'ready': 1}, {'upReady': 1, 'allocateReady': 1}),
        Vector({'clk': 1}, {'active': 1, 'releaseValid': 0}),
        Vector({'clk': 0, 'valid': 0, 'completion': 1}, {}),
        Vector({'clk': 1}, {'active': 1, 'releaseValid': 1, 'releaseTag': 1}),
        Vector(
            {'clk': 0, 'completion': 0}, {'releaseValid': 1, 'releaseTag': 1}),
        Vector({'clk': 1}, {'releaseValid': 1, 'releaseTag': 1}),
        Vector({'clk': 0, 'releaseReady': 1}, {}),
        Vector({'clk': 1}, {'active': 0, 'releaseValid': 0}),
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      checkIverilogVector(dut, vectors);
    });
  }
}
