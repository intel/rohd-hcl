// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// credit_carry_save_multiplier_test.dart
// Checks independent multiplier link credits and ordered products under stall.
//
// 2026 December 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:async';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/test/icarus_test_utils.dart'
    show checkPackedIcarusVectors;
import 'package:test/test.dart';

class _CreditMultiplyLink extends Module {
  final clk = SimpleClockGenerator(10).clk;
  final reset = Logic();
  final sourceValid = Logic();
  final sinkReady = Logic();
  final sourceData = CarrySaveOperandPair(operandWidth: 3);

  _CreditMultiplyLink(CreditSameCyclePolicy resultPolicy) {
    final clock = addInput('clk', clk);
    final rst = addInput('reset', reset);
    final source = ReadyAndValidInterface(sourceData.clone());
    source.valid <= addInput('sourceValid', sourceValid);
    source.data <= addTypedInput('sourceData', sourceData);
    final operands = CreditInterface(
      source.data.clone(),
      contract: const CreditContract(initialCredits: 1, maximumCredits: 1),
    );
    final sender = ReadyValidToCreditAdapter(
      clk: clock,
      reset: rst,
      upstream: source,
      downstream: operands,
      depth: 1,
    );
    final products = CreditInterface(
      Logic(width: 6, name: 'word'),
      contract: CreditContract(
        initialCredits: 1,
        maximumCredits: 1,
        sameCyclePolicy: resultPolicy,
      ),
    );
    final multiply = CreditCarrySaveMultiplier(
      clk: clock,
      reset: rst,
      operands: operands,
      product: products,
      operandDepth: 1,
    );
    final sink = ReadyAndValidInterface(products.data.clone());
    sink.ready <= addInput('sinkReady', sinkReady);
    final receiver = CreditToReadyValidAdapter(
      clk: clock,
      reset: rst,
      upstream: products,
      downstream: sink,
      depth: 1,
    );
    addOutput('sourceReady') <= source.ready;
    addOutput('operandSent') <= operands.valid;
    addOutput('operandReleased') <= operands.creditReturn;
    addOutput('operandOccupancy') <= multiply.operandOccupancy;
    addOutput('operandCredits') <= sender.downstreamCredits;
    addOutput('productSent') <= products.valid;
    addOutput('productCredits') <= multiply.downstreamCredits;
    addOutput('productReceived') <= sink.accepted;
    addOutput('productWord', width: sink.data.width) <= sink.data;
    addOutput('creditError') <=
        sender.downstreamCreditOverflow |
            multiply.operandOverflow |
            multiply.downstreamCreditOverflow |
            receiver.overflow;
  }
}

Future<void> _settle() {
  final done = Completer<void>();
  Simulator.registerAction(Simulator.time + 1, done.complete);
  return done.future;
}

void main() {
  tearDown(Simulator.reset);

  for (final policy in CreditSameCyclePolicy.values) {
    test(
      'conserves independent operand and product credits: ${policy.name}',
      () async {
        final dut = _CreditMultiplyLink(policy);
        await dut.build();
        const offered = [
          (1, 2),
          (2, 3),
          (3, 3),
          (2, 5),
          (3, 4),
          (4, 4),
          (3, 5),
          (5, 4),
          (3, 7),
          (4, 6),
          (0, 7),
          (7, 7),
        ];
        final received = <int>[];
        final vectors = <Vector>[];
        var sourceAccepted = 0;
        var operandSent = 0;
        var dispatched = 0;
        var productSent = 0;
        var returnedBeforeProduct = false;
        var sawFullReplacement = false;
        var sawSaturatedStall = false;
        var sawEmptyBalanceReturn = false;

        int value(String port) => dut.output(port).value.toInt();
        bool high(String port) => value(port) == 1;
        void record({bool check = true}) {
          vectors
            ..add(
              Vector(
                {
                  for (final input in dut.inputs.entries)
                    input.key: input.value.value,
                  'clk': 0,
                },
                {
                  if (check)
                    for (final output in dut.outputs.entries)
                      if (output.key != 'productWord' ||
                          high('productReceived'))
                        output.key: output.value.value,
                },
              ),
            )
            ..add(Vector({'clk': 1}, {}));
        }

        unawaited(Simulator.run());
        try {
          dut.reset.inject(1);
          dut.sourceValid.inject(0);
          dut.sourceData.multiplicand.inject(0);
          dut.sourceData.multiplier.inject(0);
          dut.sinkReady.inject(0);
          await _settle();
          record(check: false);
          await dut.clk.nextPosedge;

          const resume = 24;
          for (var cycle = 0; cycle < 90; cycle++) {
            await dut.clk.nextNegedge;
            dut.reset.inject(0);
            final sourceOffers = sourceAccepted < offered.length;
            dut.sourceValid.inject(sourceOffers ? 1 : 0);
            if (sourceOffers) {
              final (a, b) = offered[sourceAccepted];
              dut.sourceData.multiplicand.inject(a);
              dut.sourceData.multiplier.inject(b);
            }
            dut.sinkReady.inject(cycle >= resume ? 1 : 0);
            await _settle();

            final queued = operandSent - dispatched;
            final inputBalance = 1 - operandSent + dispatched;
            final productBalance = 1 - productSent + received.length;
            expect(high('creditError'), isFalse);
            expect(value('operandOccupancy'), queued);
            expect(value('operandCredits'), inputBalance);
            expect(value('productCredits'), productBalance);
            expect(inputBalance, inInclusiveRange(0, 1));
            expect(productBalance, inInclusiveRange(0, 1));
            if (cycle == resume) {
              expect(productSent, 1, reason: 'Receiver has only one slot.');
            }
            if (cycle < resume && sourceOffers && !high('sourceReady')) {
              sawSaturatedStall = true;
            }
            if (sourceOffers && high('sourceReady')) {
              sourceAccepted++;
            }
            if (high('operandReleased')) {
              expect(queued, 1, reason: 'Return requires a retained operand.');
              dispatched++;
              returnedBeforeProduct |= productSent == 0 && !high('productSent');
              sawFullReplacement |= high('operandSent');
            }
            if (high('operandSent')) {
              expect(inputBalance + value('operandReleased'), greaterThan(0));
              operandSent++;
            }
            if (productBalance == 0 &&
                high('productReceived') &&
                received.length < offered.length - 1) {
              sawEmptyBalanceReturn = true;
              expect(
                high('productSent'),
                policy == CreditSameCyclePolicy.atomicNet,
              );
            }
            if (high('productSent')) {
              expect(
                productBalance > 0 ||
                    (policy == CreditSameCyclePolicy.atomicNet &&
                        high('productReceived')),
                isTrue,
              );
              productSent++;
            }
            if (high('productReceived')) {
              received.add(value('productWord'));
            }
            record();
            await dut.clk.nextPosedge;
            if (received.length == offered.length) {
              break;
            }
          }
          expect(sawSaturatedStall, isTrue);
          expect(returnedBeforeProduct, isTrue);
          expect(sawFullReplacement, isTrue);
          expect(sawEmptyBalanceReturn, isTrue);
          expect(sourceAccepted, offered.length);
          expect(operandSent, offered.length);
          expect(dispatched, offered.length);
          expect(productSent, offered.length);
          expect(received, [for (final (a, b) in offered) a * b]);
          await dut.clk.nextNegedge;
          expect(value('operandCredits'), 1);
          expect(value('productCredits'), 1);
        } finally {
          await Simulator.endSimulation();
        }
        await checkPackedIcarusVectors(dut, vectors);
      },
    );
  }

  test(
    'coordinated reset discards blocked work and restores credits',
    () async {
      final dut = _CreditMultiplyLink(CreditSameCyclePolicy.atomicNet);
      await dut.build();
      int value(String port) => dut.output(port).value.toInt();
      unawaited(Simulator.run());
      try {
        dut.reset.inject(1);
        dut.sourceValid.inject(0);
        dut.sourceData.multiplicand.inject(2);
        dut.sourceData.multiplier.inject(3);
        dut.sinkReady.inject(0);
        await dut.clk.nextPosedge;

        var stalled = false;
        for (var cycle = 0; cycle < 30 && !stalled; cycle++) {
          await dut.clk.nextNegedge;
          dut.reset.inject(0);
          dut.sourceValid.inject(1);
          await _settle();
          stalled = value('productCredits') == 0 &&
              value('operandOccupancy') == 1 &&
              value('sourceReady') == 0;
          await dut.clk.nextPosedge;
        }
        expect(stalled, isTrue);

        await dut.clk.nextNegedge;
        dut.reset.inject(1);
        dut.sourceValid.inject(0);
        await _settle();
        expect(value('operandReleased'), 0);
        expect(value('productSent'), 0);
        await dut.clk.nextPosedge;
        await dut.clk.nextNegedge;
        expect(value('operandCredits'), 1);
        expect(value('productCredits'), 1);

        dut.reset.inject(0);
        dut.sinkReady.inject(1);
        dut.sourceData.multiplicand.inject(7);
        dut.sourceData.multiplier.inject(7);
        var sent = false;
        final products = <int>[];
        for (var cycle = 0; cycle < 20; cycle++) {
          dut.sourceValid.inject(sent ? 0 : 1);
          await _settle();
          sent |= value('sourceReady') == 1;
          if (value('productReceived') == 1) {
            products.add(value('productWord'));
          }
          await dut.clk.nextPosedge;
          await dut.clk.nextNegedge;
        }
        expect(products, [49]);
        expect(value('creditError'), 0);
      } finally {
        await Simulator.endSimulation();
      }
    },
  );
}
