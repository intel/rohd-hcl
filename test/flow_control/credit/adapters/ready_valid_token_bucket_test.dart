// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_token_bucket_test.dart
// Tests generic costed token-bucket admission.
//
// 2026 September 22
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('spends only accepted cost and admits on periodic refill', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final cost = Logic(name: 'cost', width: 3);
    final upstream = ReadyValidInterface<Logic>(Logic(name: 'input', width: 8),
        contract: ReadyValidContract.validThenReady);
    final downstream = ReadyValidInterface<Logic>(
        Logic(name: 'output', width: 8),
        contract: ReadyValidContract.readyAndValid);
    final bucket = ReadyValidTokenBucket<Logic>(
        clk: clk,
        reset: reset,
        upstream: upstream,
        downstream: downstream,
        cost: cost,
        capacity: 4,
        initialTokens: 2,
        refillAmount: 1,
        refillPeriod: 4);
    await bucket.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.ready.inject(0);
    cost.inject(0);
    await clk.nextPosedge;
    reset.inject(0);

    // A stalled downstream must not consume the available two tokens.
    upstream.data.inject(0x11);
    upstream.valid.inject(1);
    cost.inject(2);
    await clk.nextPosedge;
    expect(bucket.tokens.value, LogicValue.ofInt(2, 3));

    // The accepted transfer consumes both tokens.
    downstream.ready.inject(1);
    await clk.nextPosedge;
    expect(bucket.tokens.value, LogicValue.ofInt(0, 3));

    // Before the refill edge, an otherwise valid transfer is blocked.
    upstream.data.inject(0x22);
    cost.inject(1);
    await clk.nextPosedge;
    expect(bucket.rateLimited.previousValue, LogicValue.one);
    expect(downstream.valid.value, LogicValue.one);

    // The periodic policy supplies a token on the next edge and admission
    // resumes without spending a token while the channel was blocked.
    await clk.nextPosedge;
    upstream.valid.inject(0);
    expect(bucket.tokens.value, LogicValue.ofInt(0, 3));
    await Simulator.endSimulation();
  });

  test('checks payload schemas and allows a packed bridge', () {
    ReadyValidTokenBucket<Logic> bucket(Logic input, Logic output) =>
        ReadyValidTokenBucket<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: ReadyValidInterface<Logic>(input,
                contract: ReadyValidContract.validThenReady),
            downstream: ReadyAndValidInterface<Logic>(output),
            cost: Logic(width: 2),
            capacity: 2,
            refillAmount: 1,
            refillPeriod: 1);
    Logic packed() => Logic(name: 'data', width: 8);

    // Same width, different fields.
    expect(() => bucket(_Fields([4, 4]), _Fields([2, 6])), throwsArgumentError);
    expect(() => bucket(_Fields([4, 4]), _Fields([4, 4])), returnsNormally);
    expect(() => bucket(_Fields([4, 4]), packed()), returnsNormally);
    expect(() => bucket(packed(), _Fields([2, 6])), returnsNormally);
  });
}

class _Fields extends LogicStructure {
  final List<int> widths;

  _Fields(this.widths, {String? name})
      : super([
          for (var field = 0; field < widths.length; field++)
            Logic(name: 'field$field', width: widths[field]),
        ], name: name ?? 'fields');

  @override
  _Fields clone({String? name}) => _Fields(widths, name: name);
}
