// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// scheduled_core_consumers_test.dart
// Tests memory cores generated for scheduled consumers, which take every
// result in the cycle it is presented and so need no retention.
//
// 2026 December 2
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../environment/icarus_test_utils.dart';

/// A runtime consume action for the retained form of a core.
StaticOrRuntimeParameter _runtime(Logic action, String name) =>
    StaticOrRuntimeParameter.runtime(action, name: name);

/// Lets values injected at this timestamp propagate before sampling.
Future<void> _settle() async {
  final settled = Completer<void>();
  Simulator.registerAction(Simulator.time + 1, settled.complete);
  await settled.future;
}

void _driveRandom(Logic signal, Random random) {
  final leaves = signal is LogicStructure ? signal.leafElements : [signal];
  for (final leaf in leaves) {
    leaf.inject(LogicValue.ofInt(random.nextInt(1 << leaf.width), leaf.width));
  }
}

/// Appends one clock cycle to [vectors] for replay in another simulator:
/// the present inputs of [dut], the known [expected] outputs before the clock
/// edge, and then the edge itself.
void _recordCycle(
    Module dut, List<Vector> vectors, Map<String, LogicValue> expected) {
  final inputs = {
    for (final MapEntry(key: name, value: port) in dut.inputs.entries)
      if (name != 'clk') name: port.value,
  };
  final known = {
    for (final MapEntry(key: name, :value) in expected.entries)
      if (value.isValid) name: value,
  };
  vectors
    ..add(Vector({...inputs, 'clk': 0}, known))
    ..add(Vector({...inputs, 'clk': 1}, <String, dynamic>{}));
}

/// Requires [scheduled] to behave as [retained] does while every action in
/// [alwaysTaken] is held high, in ROHD's simulator, and then replays what
/// [scheduled] did in Icarus Verilog.
///
/// Every signal in [stimulus] takes a new random value each cycle, except
/// that the one-bit offers in [rarely] are high in one cycle of eight.
/// [outputs] maps each compared output to the output that qualifies it, or to
/// null when it is meaningful in every cycle. Returns how many cycles each
/// qualifier was high, so a caller can require that results were produced.
Future<Map<String, int>> _expectSameAsAlwaysTaken({
  required Logic clk,
  required Logic reset,
  required Module scheduled,
  required Module retained,
  required List<Logic> stimulus,
  required List<Logic> alwaysTaken,
  required Map<String, String?> outputs,
  List<Logic> rarely = const [],
  int cycles = 300,
  int seed = 1,
}) async {
  await scheduled.build();
  await retained.build();
  unawaited(Simulator.run());
  final random = Random(seed);
  final qualified = <String, int>{
    for (final qualifier in outputs.values.whereType<String>()) qualifier: 0,
  };
  final vectors = <Vector>[];
  for (final action in alwaysTaken) {
    action.inject(1);
  }
  for (var cycle = 0; cycle < cycles; cycle++) {
    await clk.nextNegedge;
    reset.inject(cycle < 2 || random.nextInt(64) == 0 ? 1 : 0);
    for (final signal in stimulus) {
      _driveRandom(signal, random);
    }
    for (final offer in rarely) {
      offer.inject(random.nextInt(8) == 0 ? 1 : 0);
    }
    await _settle();
    for (final qualifier in qualified.keys) {
      if (retained.output(qualifier).value == LogicValue.one) {
        qualified[qualifier] = qualified[qualifier]! + 1;
      }
    }
    final compared = <String, LogicValue>{};
    for (final MapEntry(key: name, value: qualifier) in outputs.entries) {
      if (qualifier != null &&
          retained.output(qualifier).value != LogicValue.one) {
        continue;
      }
      expect(scheduled.output(name).value, retained.output(name).value,
          reason: '$name differs in cycle $cycle');
      compared[name] = scheduled.output(name).value;
    }
    _recordCycle(scheduled, vectors, compared);
  }
  await Simulator.endSimulation();
  checkIverilogVector(scheduled, vectors);
  return qualified;
}

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('a transfer control is scheduled unless it is a runtime action', () {
    final omitted = resolveTransferControl(null, name: 'consume');
    expect(omitted.isRuntime, isFalse);
    expect(omitted.staticConfig, isTrue);
    expect(transferIsRetained(null), isFalse);
    expect(scheduledTransferSuffix(null, 'Scheduled'), '_Scheduled');

    final scheduled =
        const SynchronousActionAttachmentPolicy().transferControl(name: 'take');
    expect(transferIsRetained(scheduled), isFalse);
    expect(resolveTransferControl(scheduled, name: 'consume').staticConfig,
        isTrue);

    final action = Logic(name: 'ready');
    final runtime = ReadyValidEgressAttachmentPolicy<Logic>()
        .transferControl(action, name: 'take');
    expect(transferIsRetained(runtime), isTrue);
    expect(scheduledTransferSuffix(runtime, 'Scheduled'), isEmpty);
    final resolved = resolveTransferControl(runtime, name: 'consume');
    expect(resolved.name, 'consume');
    expect(resolved.runtimeConfig, same(action));

    expect(
        () => resolveTransferControl(
            StaticOrRuntimeParameter.staticValue(value: false),
            name: 'consume'),
        throwsArgumentError);
  });

  group('scan associative memory', () {
    for (final entryCount in [1, 2, 5]) {
      for (final readLatency in [1, 2]) {
        for (final selection in AssociativeMatchSelection.values) {
          for (final shape in AssociativeResultShape.values) {
            test(
                'scheduled form matches an always-consumed response, '
                '$entryCount entries, latency $readLatency, '
                '${selection.name}, ${shape.name}', () async {
              final clk = SimpleClockGenerator(10).clk;
              final reset = Logic();
              final update = Logic();
              final lookup = Logic();
              final consume = Logic();
              final indexWidth = scheduledAssociativeIndexWidth(entryCount);
              // Three key bits make random lookups hit often.
              final updateRequest =
                  AssociativeUpdateRequest(keyWidth: 3, indexWidth: indexWidth);
              final lookupRequest = AssociativeLookupRequest(keyWidth: 3);
              SynchronousScanAssociativeMemory build(
                      StaticOrRuntimeParameter? consumeResponse) =>
                  SynchronousScanAssociativeMemory(
                    clk: clk,
                    reset: reset,
                    update: update,
                    updateRequest: updateRequest,
                    lookup: lookup,
                    lookupRequest: lookupRequest,
                    consumeResponse: consumeResponse,
                    entryCount: entryCount,
                    readLatency: readLatency,
                    matchSelection: selection,
                    resultShape: shape,
                    memoryFunctor: synchronousRegisterFileFunctor,
                  );
              final scheduled = build(null);
              final retained = build(_runtime(consume, 'consumeResponse'));
              expect(scheduled.retainsResponse, isFalse);
              expect(retained.retainsResponse, isTrue);
              expect(scheduled.definitionName,
                  isNot(equals(retained.definitionName)));

              final responses = await _expectSameAsAlwaysTaken(
                clk: clk,
                reset: reset,
                scheduled: scheduled,
                retained: retained,
                stimulus: [update, lookup, updateRequest, lookupRequest],
                alwaysTaken: [consume],
                outputs: const {
                  'canUpdate': null,
                  'canLookup': null,
                  'updateAccepted': null,
                  'lookupAccepted': null,
                  'busy': null,
                  'responseValid': null,
                  'response': 'responseValid',
                },
                seed: entryCount * 8 + readLatency,
              );
              expect(responses['responseValid'], greaterThan(3));
              expect(scheduled.tryInput('consumeResponse'), isNull);
              expect(retained.tryInput('consumeResponse'), isNotNull);
            });
          }
        }
      }
    }

    test('scheduled form generates no response register', () async {
      SynchronousScanAssociativeMemory build(
              StaticOrRuntimeParameter? consumeResponse) =>
          SynchronousScanAssociativeMemory(
            clk: Logic(),
            reset: Logic(),
            update: Logic(),
            updateRequest: AssociativeUpdateRequest(keyWidth: 8, indexWidth: 2),
            lookup: Logic(),
            lookupRequest: AssociativeLookupRequest(keyWidth: 8),
            consumeResponse: consumeResponse,
            entryCount: 4,
            readLatency: 1,
            memoryFunctor: synchronousRegisterFileFunctor,
          );
      final scheduled = build(null);
      final retained = build(_runtime(Logic(), 'consumeResponse'));
      await scheduled.build();
      await retained.build();
      expect(retained.dumpSystemVerilog(), contains('response_matches'));
      expect(
          scheduled.dumpSystemVerilog(), isNot(contains('response_matches')));
    });
  });

  group('associative invalidator', () {
    for (final (scheduledUpdates, scheduledCompletion) in [
      (true, false),
      (false, true),
      (true, true),
    ]) {
      for (final entryCount in [1, 2, 5]) {
        test(
            'scheduled form matches always-taken actions, $entryCount entries'
            '${scheduledUpdates ? ', updates' : ''}'
            '${scheduledCompletion ? ', completion' : ''}', () async {
          final clk = SimpleClockGenerator(10).clk;
          final reset = Logic();
          final load = Logic();
          final advance = Logic();
          final consume = Logic();
          final request =
              AssociativeInvalidationRequest(entryCount: entryCount);
          final scheduled = AssociativeInvalidator(
            clk: clk,
            reset: reset,
            load: load,
            request: request,
            advance: scheduledUpdates ? null : _runtime(advance, 'advance'),
            consumeCompletion: scheduledCompletion
                ? null
                : _runtime(consume, 'consumeCompletion'),
          );
          final retained = AssociativeInvalidator(
            clk: clk,
            reset: reset,
            load: load,
            request: request,
            advance: _runtime(advance, 'advance'),
            consumeCompletion: _runtime(consume, 'consumeCompletion'),
          );
          expect(scheduled.retainsUpdate, !scheduledUpdates);
          expect(scheduled.retainsCompletion, !scheduledCompletion);

          final seen = await _expectSameAsAlwaysTaken(
            clk: clk,
            reset: reset,
            scheduled: scheduled,
            retained: retained,
            stimulus: [
              load,
              request,
              if (!scheduledUpdates) advance,
              if (!scheduledCompletion) consume,
            ],
            alwaysTaken: [
              if (scheduledUpdates) advance,
              if (scheduledCompletion) consume,
            ],
            outputs: const {
              'canLoad': null,
              'loadAccepted': null,
              'updateValid': null,
              'updateIndex': 'updateValid',
              'completionValid': null,
              'busy': null,
            },
            seed: entryCount,
          );
          expect(seen['updateValid'], greaterThan(3));
          expect(scheduled.tryInput('advance'),
              scheduledUpdates ? isNull : isNotNull);
          expect(scheduled.tryInput('consumeCompletion'),
              scheduledCompletion ? isNull : isNotNull);
        });
      }
    }
  });

  test('KV block table passes scheduled consumers to its children', () async {
    final clk = SimpleClockGenerator(10).clk;
    final reset = Logic();
    final install = Logic();
    final lookup = Logic();
    final invalidate = Logic();
    final consumeResult = Logic();
    final consumeCompletion = Logic();
    final binding = KvCacheBlockBinding(
      entryCount: 4,
      sequenceIdWidth: 1,
      logicalBlockWidth: 2,
      physicalBlockWidth: 3,
      referenceCountWidth: 2,
    );
    final lookupRequest =
        KvCacheBlockLookup(sequenceIdWidth: 1, logicalBlockWidth: 2);
    final invalidation = AssociativeInvalidationRequest(entryCount: 4);
    KvCacheBlockTable build({required bool scheduled}) => KvCacheBlockTable(
          clk: clk,
          reset: reset,
          install: install,
          binding: binding,
          lookup: lookup,
          lookupRequest: lookupRequest,
          invalidate: invalidate,
          invalidation: invalidation,
          consumeResult:
              scheduled ? null : _runtime(consumeResult, 'consumeResult'),
          consumeInvalidationCompletion: scheduled
              ? null
              : _runtime(consumeCompletion, 'consumeInvalidationCompletion'),
        );
    final scheduled = build(scheduled: true);
    final retained = build(scheduled: false);
    expect(scheduled.retainsResult, isFalse);
    expect(scheduled.retainsInvalidationCompletion, isFalse);

    final seen = await _expectSameAsAlwaysTaken(
      clk: clk,
      reset: reset,
      scheduled: scheduled,
      retained: retained,
      stimulus: [lookup, binding, lookupRequest, invalidation],
      // Installs and invalidations have priority over lookups.
      rarely: [install, invalidate],
      alwaysTaken: [consumeResult, consumeCompletion],
      outputs: const {
        'canInstall': null,
        'installAccepted': null,
        'canLookup': null,
        'lookupAccepted': null,
        'canInvalidate': null,
        'invalidateAccepted': null,
        'resultValid': null,
        'result': 'resultValid',
        'invalidationCompletionValid': null,
        'invalidationBusy': null,
      },
      cycles: 600,
    );
    expect(seen['resultValid'], greaterThan(10));
    expect(scheduled.inputs.keys.where((name) => name.startsWith('consume')),
        isEmpty);
    expect(
        scheduled.subModules
            .whereType<SynchronousScanAssociativeMemory>()
            .single
            .retainsResponse,
        isFalse);
    final invalidator =
        scheduled.subModules.whereType<AssociativeInvalidator>().single;
    expect(invalidator.retainsCompletion, isFalse);
    // The table itself paces the invalidator's updates into the memory.
    expect(invalidator.retainsUpdate, isTrue);
  });

  group('memory port arbiter', () {
    const depth = 8;
    const addrWidth = 3;

    for (final readLatency in [1, 2]) {
      test(
          'scheduled clients pipeline reads without response buffers, '
          'latency $readLatency', () async {
        final clk = SimpleClockGenerator(10).clk;
        final reset = Logic();
        final offers = List.generate(3, (_) => Logic());
        final addresses = List.generate(3, (_) => Logic(width: addrWidth));
        final write = Logic();
        final writeRequest =
            MemoryWriteRequest(dataWidth: 8, addrWidth: addrWidth);
        final dut = MemoryPortArbiter(
          clk: clk,
          reset: reset,
          readOffers: offers,
          readAddresses: addresses,
          writeOffers: [write],
          writeRequests: [writeRequest],
          responseSchema: Logic(width: 8),
          depth: depth,
          // More than three one-deep response buffers could reserve, which
          // only bounds retained clients.
          maximumOutstandingReads: readLatency + 4,
          readLatency: readLatency,
          memoryFunctor: synchronousRegisterFileFunctor,
        );
        await dut.build();
        expect(dut.retainsResponse, everyElement(isFalse));
        expect(dut.responseOverflow, isNull);
        expect(dut.inputs.keys.where((name) => name.startsWith('consume')),
            isEmpty);
        expect(dut.subModules.whereType<MemoryReadResponseBuffer>(), isEmpty);
        unawaited(Simulator.run());

        final vectors = <Vector>[];
        // Records the cycle for replay and advances to the next one.
        Future<void> step([Map<String, LogicValue> expected = const {}]) async {
          await _settle();
          _recordCycle(dut, vectors, expected);
          await clk.nextNegedge;
        }

        reset.inject(1);
        write.inject(0);
        writeRequest.addr.inject(0);
        writeRequest.data.inject(0);
        for (var client = 0; client < offers.length; client++) {
          offers[client].inject(0);
          addresses[client].inject(0);
        }
        await step();
        await step();
        reset.inject(0);
        final contents = [for (var word = 0; word < depth; word++) 0xa0 + word];
        for (var word = 0; word < depth; word++) {
          write.inject(1);
          writeRequest.addr.inject(word);
          writeRequest.data.inject(contents[word]);
          await step();
        }
        write.inject(0);

        final random = Random(readLatency);
        // Cycle in which each accepted read's response is due.
        final due = <int, (int, int)>{};
        var accepted = 0;
        for (var cycle = 0; cycle < 200; cycle++) {
          final offered = [for (final _ in offers) random.nextInt(3) != 0];
          for (var client = 0; client < offers.length; client++) {
            offers[client].inject(offered[client] ? 1 : 0);
            addresses[client].inject(random.nextInt(depth));
          }
          await _settle();
          final winner = offered.indexOf(true);
          for (var client = 0; client < offers.length; client++) {
            expect(dut.readAccepted[client].value.toBool(), client == winner,
                reason: 'fixed priority, client $client, cycle $cycle');
            final expected = due[cycle];
            expect(dut.responseAvailable[client].value.toBool(),
                expected != null && expected.$1 == client,
                reason: 'response owner, client $client, cycle $cycle');
            if (expected != null && expected.$1 == client) {
              expect(dut.responseData[client].value.toInt(), expected.$2);
            }
          }
          if (winner >= 0) {
            accepted++;
            due[cycle + readLatency] =
                (winner, contents[addresses[winner].value.toInt()]);
          }
          expect(dut.unexpectedResponse.value.toBool(), isFalse);
          await step({
            for (var client = 0; client < offers.length; client++) ...{
              'readAccepted_$client': dut.readAccepted[client].value,
              'responseAvailable_$client': dut.responseAvailable[client].value,
              if (due[cycle]?.$1 == client)
                'responseData_$client': dut.responseData[client].value,
            },
          });
        }
        // Reads are accepted in nearly every cycle, back to back.
        expect(accepted, greaterThan(150));
        await Simulator.endSimulation();
        checkIverilogVector(dut, vectors);
      });
    }

    test('a scheduled client is not stalled by a retained client', () async {
      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();
      final offers = List.generate(2, (_) => Logic());
      final addresses = List.generate(2, (_) => Logic(width: addrWidth));
      final consume = Logic();
      final write = Logic();
      final writeRequest =
          MemoryWriteRequest(dataWidth: 8, addrWidth: addrWidth);
      final dut = MemoryPortArbiter(
        clk: clk,
        reset: reset,
        readOffers: offers,
        readAddresses: addresses,
        consumeResponses: [
          const SynchronousActionAttachmentPolicy()
              .transferControl(name: 'consumeResponse_0'),
          _runtime(consume, 'consumeResponse_1'),
        ],
        writeOffers: [write],
        writeRequests: [writeRequest],
        responseSchema: Logic(width: 8),
        depth: depth,
        maximumOutstandingReads: 3,
        memoryFunctor: synchronousRegisterFileFunctor,
      );
      await dut.build();
      expect(dut.retainsResponse, [false, true]);
      expect(dut.responseOverflow, isNotNull);
      expect(dut.tryInput('consumeResponse_0'), isNull);
      expect(dut.tryInput('consumeResponse_1'), isNotNull);
      expect(
          dut.subModules.whereType<MemoryReadResponseBuffer>(), hasLength(1));
      unawaited(Simulator.run());

      reset.inject(1);
      write.inject(0);
      consume.inject(0);
      offers[0].inject(0);
      offers[1].inject(0);
      await clk.nextNegedge;
      await clk.nextNegedge;
      reset.inject(0);
      for (final (address, data) in [(0, 0xa0), (1, 0xb1)]) {
        write.inject(1);
        writeRequest.addr.inject(address);
        writeRequest.data.inject(data);
        await clk.nextNegedge;
      }
      write.inject(0);

      // The retained client reads once and then leaves its response waiting.
      offers[1].inject(1);
      addresses[1].inject(1);
      await _settle();
      expect(dut.readAccepted[1].value.toBool(), isTrue);
      await clk.nextNegedge;
      // Its one buffer slot is reserved, so it cannot read again, while the
      // scheduled client reads in every cycle and is answered a cycle later.
      offers[0].inject(1);
      addresses[0].inject(0);
      for (var cycle = 0; cycle < 6; cycle++) {
        await _settle();
        expect(dut.readAccepted[0].value.toBool(), isTrue);
        expect(dut.readAccepted[1].value.toBool(), isFalse);
        if (cycle > 0) {
          expect(dut.responseAvailable[0].value.toBool(), isTrue);
          expect(dut.responseData[0].value.toInt(), 0xa0);
        }
        if (cycle > 1) {
          expect(dut.responseAvailable[1].value.toBool(), isTrue);
          expect(dut.responseData[1].value.toInt(), 0xb1);
        }
        await clk.nextNegedge;
      }
      consume.inject(1);
      await clk.nextNegedge;
      await _settle();
      expect(dut.responseAvailable[1].value.toBool(), isFalse);
      expect(dut.readAccepted[1].value.toBool(), isFalse,
          reason: 'the scheduled client has priority');
      expect(dut.responseOverflow!.value.toBool(), isFalse);
      await Simulator.endSimulation();
    });

    test('rejects a consumer that never takes its responses', () {
      expect(
          () => MemoryPortArbiter<Logic>(
                clk: Logic(),
                reset: Logic(),
                readOffers: [Logic()],
                readAddresses: [Logic(width: addrWidth)],
                consumeResponses: [
                  StaticOrRuntimeParameter.staticValue(value: false),
                ],
                writeOffers: const [],
                writeRequests: const [],
                responseSchema: Logic(width: 8),
                depth: depth,
                maximumOutstandingReads: 1,
                memoryFunctor: synchronousRegisterFileFunctor,
              ),
          throwsArgumentError);
    });
  });
}
