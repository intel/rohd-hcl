// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_contract_test.dart
// Tests zero-port credit provisioning metadata and resolution.
//
// 2026 October 10
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _ConnectionHarness extends Module {
  _ConnectionHarness(
    CreditInterface<Logic> target,
    CreditInterface<Logic> source,
  ) {
    target.pairConnectIO(this, source, PairRole.consumer);
  }
}

class _DerivedCreditFifo extends CreditFifo<Logic> {
  _DerivedCreditFifo({
    required super.clk,
    required super.reset,
    required super.upstream,
    required super.downstream,
    required super.depth,
    super.initialDownstreamCredits,
    super.maximumDownstreamCredits,
    super.sameCyclePolicy,
  });
}

void main() {
  tearDown(Simulator.reset);

  test('legacy constructor defaults to an unspecified contract', () {
    final interface = CreditInterface<Logic>(Logic(width: 8));
    expect(interface.contract.isSpecified, isFalse);
    expect(interface.contract.configurationIdentity, 'unspecified');
    final resolved = interface.contract.resolve(
      context: 'legacy link',
      defaultInitialCredits: 0,
      defaultMaximumCredits: 2,
      defaultSameCyclePolicy: CreditSameCyclePolicy.debitThenReturn,
    );
    expect(resolved.configurationIdentity, 'I0_M2_PD');
  });

  test('specified contracts have non-null, consistent policy identities', () {
    for (final (policy, identity) in [
      (CreditSameCyclePolicy.atomicNet, 'I1_M2_PA'),
      (CreditSameCyclePolicy.debitThenReturn, 'I1_M2_PD'),
    ]) {
      final contract = CreditContract(
        initialCredits: 1,
        maximumCredits: 2,
        sameCyclePolicy: policy,
      );
      expect(contract.sameCyclePolicy, policy);
      expect(contract.configurationIdentity, identity);
      expect(
        contract.resolve(context: 'specified link').configurationIdentity,
        identity,
      );
    }
  });

  test(
    'specified constructor rejects a dynamic null policy at its boundary',
    () {
      expect(
        () => Function.apply(CreditContract.new, const [], <Symbol, dynamic>{
          #initialCredits: 1,
          #maximumCredits: 1,
          #sameCyclePolicy: null,
        }),
        throwsA(isA<TypeError>()),
      );
    },
  );

  test('clone preserves immutable provisioning metadata', () {
    const contract = CreditContract(
      initialCredits: 2,
      maximumCredits: 4,
      sameCyclePolicy: CreditSameCyclePolicy.debitThenReturn,
    );
    final interface = CreditInterface<Logic>(
      Logic(width: 8),
      contract: contract,
    );
    final clone = interface.clone();
    expect(clone.contract, same(contract));
    expect(clone.contract.configurationIdentity, 'I2_M4_PD');
  });

  test('interface connection rejects dropped or changed metadata', () {
    final source = CreditInterface<Logic>(
      Logic(width: 8),
      contract: const CreditContract(initialCredits: 1, maximumCredits: 2),
    );
    final target = CreditInterface<Logic>(Logic(width: 8));
    expect(() => _ConnectionHarness(target, source), throwsArgumentError);
  });

  test('resolution accepts agreeing overrides and rejects mismatches', () {
    const contract = CreditContract(initialCredits: 1, maximumCredits: 3);
    final resolved = contract.resolve(
      context: 'test link',
      initialCredits: 1,
      maximumCredits: 3,
      sameCyclePolicy: CreditSameCyclePolicy.atomicNet,
    );
    expect(resolved.initialCredits, 1);
    expect(resolved.maximumCredits, 3);
    expect(resolved.sameCyclePolicy, CreditSameCyclePolicy.atomicNet);
    expect(
      () => contract.resolve(context: 'test link', initialCredits: 2),
      throwsArgumentError,
    );
    expect(
      () => contract.requireConfiguration(
        initialCredits: 1,
        maximumCredits: 4,
        context: 'receiver',
      ),
      throwsArgumentError,
    );
  });

  test('CreditFifo derives configuration and reset reprovisions it', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final upstream = CreditInterface<Logic>(
      Logic(width: 8, name: 'payload'),
      contract: const CreditContract(initialCredits: 2, maximumCredits: 2),
    );
    final downstream = CreditInterface<Logic>(
      Logic(width: 8, name: 'payload'),
      contract: const CreditContract(initialCredits: 2, maximumCredits: 3),
    );
    final fifo = CreditFifo<Logic>(
      clk: clk,
      reset: reset,
      upstream: upstream,
      downstream: downstream,
      depth: 2,
    );
    expect(fifo.initialDownstreamCredits, 2);
    expect(fifo.maximumDownstreamCredits, 3);
    expect(fifo.sameCyclePolicy, CreditSameCyclePolicy.atomicNet);
    expect(fifo.definitionName, contains('I2_M3_PA'));
    await fifo.build();
    unawaited(Simulator.run());

    reset.inject(1);
    upstream.valid.inject(0);
    downstream.creditReturn.inject(0);
    await clk.nextPosedge;
    reset.inject(0);
    expect(fifo.downstreamCredits.value.toInt(), 2);

    upstream.valid.inject(1);
    upstream.data.inject(0x43);
    await clk.nextPosedge;
    upstream.valid.inject(0);
    await clk.nextPosedge;
    expect(fifo.downstreamCredits.value.toInt(), 1);

    reset.inject(1);
    await clk.nextPosedge;
    expect(fifo.downstreamCredits.value.toInt(), 2);

    await Simulator.endSimulation();
  });

  test('CreditFifo accepts compatible overrides and rejects disagreement', () {
    final upstream = CreditInterface<Logic>(
      Logic(width: 8),
      contract: const CreditContract(initialCredits: 2, maximumCredits: 2),
    );
    final downstream = CreditInterface<Logic>(
      Logic(width: 8),
      contract: const CreditContract(
        initialCredits: 1,
        maximumCredits: 3,
        sameCyclePolicy: CreditSameCyclePolicy.debitThenReturn,
      ),
    );
    final compatible = CreditFifo<Logic>(
      clk: Logic(),
      reset: Logic(),
      upstream: upstream,
      downstream: downstream,
      depth: 2,
      initialDownstreamCredits: 1,
      maximumDownstreamCredits: 3,
      sameCyclePolicy: CreditSameCyclePolicy.debitThenReturn,
    );
    expect(compatible.maximumDownstreamCredits, 3);
    expect(
      () => CreditFifo<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: upstream,
        downstream: downstream,
        depth: 2,
        initialDownstreamCredits: 2,
      ),
      throwsArgumentError,
    );
  });

  test(
    'CreditFifo remains subclassable through its unnamed constructor',
    () async {
      final upstream = CreditInterface<Logic>(
        Logic(width: 8),
        contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
      );
      final downstream = CreditInterface<Logic>(
        Logic(width: 8),
        contract: const CreditContract(initialCredits: 0, maximumCredits: 1),
      );
      final fifo = _DerivedCreditFifo(
        clk: Logic(),
        reset: Logic(),
        upstream: upstream,
        downstream: downstream,
        depth: 1,
        initialDownstreamCredits: 0,
        maximumDownstreamCredits: 1,
        sameCyclePolicy: CreditSameCyclePolicy.atomicNet,
      );
      await fifo.build();
      expect(fifo.initialDownstreamCredits, 0);
      expect(fifo.maximumDownstreamCredits, 1);
    },
  );

  test('CreditFifo rejects upstream provisioning beyond its capacity', () {
    final upstream = CreditInterface<Logic>(
      Logic(width: 8),
      contract: const CreditContract(initialCredits: 3, maximumCredits: 3),
    );
    final downstream = CreditInterface<Logic>(
      Logic(width: 8),
      contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
    );
    expect(
      () => CreditFifo<Logic>(
        clk: Logic(),
        reset: Logic(),
        upstream: upstream,
        downstream: downstream,
        depth: 2,
      ),
      throwsArgumentError,
    );
  });
}
