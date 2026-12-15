// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_associative_memory_model_miter_test.dart
// Cross-validates the generic behavioral associative model against RTL.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/memory/associative/synchronous_associative_lookup_port_interface.dart';
import 'package:rohd_hcl/rohd_hcl.dart'
    hide SynchronousAssociativeLookupPortInterface;
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

import '../backend_miter_utils.dart';

typedef _Configuration = ({
  int latency,
  AssociativeMatchSelection selection,
  AssociativeUpdateCollisionPolicy collision,
  AssociativeLookupUpdatePolicy ordering,
});

class _AssociativeDevice extends MiterDevice {
  _AssociativeDevice(_Configuration configuration, {required bool model})
      : super('associative_miter') {
    final updates = [
      for (var i = 0; i < 2; i++)
        TypedAssociativeUpdatePortInterface(Logic(width: 3), indexWidth: 2)
          ..en.gets(stimulate('ue$i', 1))
          ..index.gets(stimulate('ui$i', 2))
          ..key.gets(stimulate('uk$i', 3))
          ..entryValid.gets(stimulate('uv$i', 1)),
    ];
    final lookups = [
      for (var i = 0; i < 2; i++)
        SynchronousAssociativeLookupPortInterface(Logic(width: 3),
            indexWidth: 2, matchEntryCount: 4)
          ..en.gets(stimulate('le$i', 1))
          ..key.gets(stimulate('lk$i', 3)),
    ];
    final functor = model
        ? synchronousAssociativeMemoryModelFunctor
        : synchronousParallelAssociativeMemoryFunctor;
    functor(
      clk: clk,
      reset: reset,
      updatePorts: updates,
      lookupPorts: lookups,
      entryCount: 4,
      lookupLatency: configuration.latency,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
      matchSelection: configuration.selection,
      resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
      lookupUpdatePolicy: configuration.ordering,
      updateCollisionPolicy: configuration.collision,
      requiredResetBehavior: AssociativeMemoryResetBehavior.clearValidity,
      name: 'associative',
    );
    for (var i = 0; i < 2; i++) {
      observe('valid$i', lookups[i].valid);
      observe('hit$i', lookups[i].hit);
      observe('index$i', lookups[i].index);
      observe('matches$i', lookups[i].matchVector!);
    }
  }
}

/// Checks validity after reset, and results only when a result completes.
Map<String, Object> _completedResults(
    int step, Map<String, LogicValue> outputs) {
  if (step < 4) {
    return const {};
  }
  return {
    for (var i = 0; i < 2; i++) ...{
      'valid$i': outputs['valid$i']!.toInt(),
      if (outputs['valid$i'] == LogicValue.one)
        for (final name in ['hit$i', 'index$i', 'matches$i'])
          name: outputs[name]!.toInt(),
    },
  };
}

void main() {
  tearDown(Simulator.reset);

  final configurations = <_Configuration>[
    (
      latency: 1,
      selection: AssociativeMatchSelection.lowestIndex,
      collision: AssociativeUpdateCollisionPolicy.highestPortWins,
      ordering: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
    ),
    (
      latency: 2,
      selection: AssociativeMatchSelection.highestIndex,
      collision: AssociativeUpdateCollisionPolicy.lowestPortWins,
      ordering: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
    ),
    (
      latency: 1,
      selection: AssociativeMatchSelection.highestIndex,
      collision: AssociativeUpdateCollisionPolicy.highestPortWins,
      ordering: AssociativeLookupUpdatePolicy.lookupBeforeUpdate,
    ),
    (
      latency: 3,
      selection: AssociativeMatchSelection.lowestIndex,
      collision: AssociativeUpdateCollisionPolicy.lowestPortWins,
      ordering: AssociativeLookupUpdatePolicy.lookupBeforeUpdate,
    ),
  ];
  for (final configuration in configurations) {
    test(
        'behavioral synchronous associative memory matches RTL at latency '
        '${configuration.latency}, ${configuration.selection.name}, '
        '${configuration.collision.name}, ${configuration.ordering.name}',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      await checkBackendMiter(
        rtl: _AssociativeDevice(configuration, model: false),
        model: () => _AssociativeDevice(configuration, model: true),
        select: (module) => module is SynchronousAssociativeMemoryModel,
        expectations: _completedResults,
        verify: (device) => expect(
            device.subModules.whereType<SynchronousAssociativeMemoryModel>(),
            hasLength(1)),
        cycles: 60,
      );
    });
  }

  test(
      'a model-backed scope selects the behavioral memory through the RTL '
      'functor',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final configuration = configurations.first;
    await checkBackendMiter(
      rtl: _AssociativeDevice(configuration, model: false),
      model: () => MemoryConfigurationScope.run(
          const MemoryConfiguration(backing: MemoryBacking.model),
          () => _AssociativeDevice(configuration, model: false)),
      select: (module) => module is SynchronousAssociativeMemoryModel,
      expectations: _completedResults,
      verify: (device) => expect(
          device.subModules.whereType<SynchronousAssociativeMemoryModel>(),
          hasLength(1)),
      cycles: 60,
    );
  });

  test('a model-backed scope selects the zero-latency behavioral memory', () {
    AssociativeMemoryBinding bind() => parallelAssociativeMemoryFunctor(
          clk: Logic(),
          reset: Logic(),
          updatePorts: [
            TypedAssociativeUpdatePortInterface(Logic(width: 3), indexWidth: 2)
          ],
          lookupPorts: [
            TypedAssociativeLookupPortInterface(Logic(width: 3), indexWidth: 2)
          ],
          entryCount: 4,
          lookupLatency: 0,
          duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
          matchSelection: AssociativeMatchSelection.lowestIndex,
          resultShape: AssociativeResultShape.selectedIndex,
          lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
          updateCollisionPolicy:
              AssociativeUpdateCollisionPolicy.highestPortWins,
          requiredResetBehavior: AssociativeMemoryResetBehavior.clearValidity,
          name: 'tags',
        );
    expect(bind().memory, isNot(isA<ParallelAssociativeMemoryModel>()));
    expect(
        MemoryConfigurationScope.run(
                const MemoryConfiguration(backing: MemoryBacking.model), bind)
            .memory,
        isA<ParallelAssociativeMemoryModel>());
  });

  test('generic associative model Verilog compiles with its own port names',
      () async {
    final model = AssociativeModel(AssociativeMemoryRequest(
      keyWidth: 4,
      indexWidth: 2,
      entryCount: 3,
      updatePortCount: 2,
      lookupPortCount: 1,
      lookupLatency: 2,
      updateLatency: 1,
      duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.disallow,
      matchSelection: AssociativeMatchSelection.highestIndex,
      resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
      matchMode: AssociativeMatchMode.masked,
      lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupBeforeUpdate,
      updateCollisionPolicy: AssociativeUpdateCollisionPolicy.disallow,
      requiredResetBehavior: AssociativeMemoryResetBehavior.clearValidity,
      requiredResetTiming: AssociativeMemoryResetTiming.asynchronous,
    ));
    final verilog = generateModelSystemVerilog(model, 'associative_model');
    expect(verilog, isNotNull);
    for (final port in [
      ...model.description.inputPorts.keys,
      ...model.description.outputPorts.keys
    ]) {
      expect(verilog, contains(port));
    }
    final dir = await Directory.systemTemp.createTemp('associative_verilog_');
    try {
      await File('${dir.path}/model.sv').writeAsString(verilog!);
      if (!SimCompare.canRunIcarus(buildOnly: true)) {
        return;
      }
      final compile = await Process.run('iverilog',
          ['-g2012', '-o', '${dir.path}/model', '${dir.path}/model.sv']);
      expect(compile.exitCode, 0,
          reason: '${compile.stdout}\n${compile.stderr}');
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
