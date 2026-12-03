// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tagged_dataflow_configurator_test.dart
// Tests that the dataflow and tagged-flow configurators build their modules.
//
// 2026 December 2
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  final configurators = <Configurator Function()>[
    WrappingAgeSelectorConfigurator.new,
    AgeMatrixSelectorConfigurator.new,
    AgeMatrixTrackerConfigurator.new,
    DependencyTrackerConfigurator.new,
    MemoryAddressMatcherConfigurator.new,
    MemoryViolationDetectorConfigurator.new,
    OlderStoreMaskTrackerConfigurator.new,
    ReadyValidIssueQueueConfigurator.new,
    ReadyValidRecoverySequencerConfigurator.new,
    ReadyValidRenameUndoLogConfigurator.new,
    ReadyValidResourceClassifierConfigurator.new,
    ReadyValidRetirementSelectorConfigurator.new,
    ReadyValidTagAllocatorConfigurator.new,
    ReadyValidTagTranslatorConfigurator.new,
    ReadyValidTaggedCompletionBufferConfigurator.new,
    ReadyValidTaggedReplayBufferConfigurator.new,
    RenameCheckpointBankConfigurator.new,
    RenameMapConfigurator.new,
    ScoreboardConfigurator.new,
    SpeculationTagManagerConfigurator.new,
    StoreForwardSelectorConfigurator.new,
    TagGenerationTrackerConfigurator.new,
    TaggedLifecycleTrackerConfigurator.new,
    CombinationalTaggedStateTableConfigurator.new,
    TaggedStateTableConfigurator.new,
    AssociativeMatcherConfigurator.new,
    AssociativeMatchSelectorConfigurator.new,
    CombinationalMissStatusTableConfigurator.new,
    MissStatusTableConfigurator.new,
    ReadyValidIndexPoolConfigurator.new,
    ReadyValidResourceTrackerConfigurator.new,
    ReadyValidFramedLaneCompactorConfigurator.new,
  ];

  for (final create in configurators) {
    final configurator = create();
    test('${configurator.name} builds with its default knobs', () async {
      final module = configurator.createModule();
      await module.build();
      expect(module.dumpSystemVerilog(), contains(module.definitionName));
      create().loadJson(configurator.toJson());
    });
  }
}
