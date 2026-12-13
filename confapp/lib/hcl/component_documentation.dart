// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// component_documentation.dart
// Markdown destinations for component configuration controls.
//
// 2026 December 3
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';

final _documentationBase =
    Uri.parse('https://github.com/intel/rohd-hcl/blob/main/doc/');

const _componentGuides = <Type, String>{
  AbsoluteValueConfigurator:
      'components/arithmetic_primitives.md#absolute-value',
  ApbCsrCompleterConfigurator: 'components/amba/apb.md',
  AsyncFifoConfigurator: 'components/async_fifo.md',
  BitonicSortConfigurator: 'components/sort.md',
  CircularPointerConfigurator:
      'components/arithmetic_primitives.md#circular-pointer',
  CountConfigurator: 'components/count.md',
  EccConfigurator: 'components/ecc.md',
  EdgeDetectorConfigurator: 'components/edge_detector.md',
  ExtremaConfigurator: 'components/extrema.md',
  FifoConfigurator: 'components/fifo.md',
  FindConfigurator: 'components/find.md',
  FindPatternConfigurator: 'components/find_pattern.md',
  FixedPointSqrtConfigurator: 'components/fixed_point.md#fixedpointsqrt',
  FloatingPointSqrtConfigurator:
      'components/floating_point.md#floatingpointsqrt',
  LeadingDigitAnticipateConfigurator: 'components/leading_digit_anticipate.md',
  OneHotConfigurator: 'components/onehot.md',
  ParityConfigurator: 'components/parity.md',
  PriorityEncoderConfigurator: 'components/priority_encoder.md',
  ReadyValidFixedLatencyConfigurator:
      'components/ready_valid.md#fixed-latency-compute',
  ReadyValidQueueConfigurator: 'components/ready_valid.md#readyvalidqueue',
  ReductionTreeConfigurator: 'components/reduction_tree.md',
  RegisterFileConfigurator: 'components/memory.md#register-files',
  RotateConfigurator: 'components/rotate.md',
  SerializationConfigurator: 'components/serialization.md',
  ShiftRegisterConfigurator: 'components/shift_register.md',
  SignedShifterConfigurator: 'components/shifter.md',
  SpiConfigurator: 'components/spi_gaskets.md',
  SynchronizerConfigurator: 'components/async_fifo.md#synchronizer-module',
  ToggleGateConfigurator: 'components/toggle_gate.md',
};

/// Finds the most specific available Markdown guide for [component].
Uri componentDocumentation(Configurator component) {
  final path = switch (component) {
    ConfiguratorDocumentation(:final documentationPath) => documentationPath,
    _ => _componentGuides[component.runtimeType] ?? _familyGuide(component),
  };
  return _documentationBase.resolve(path);
}

String _familyGuide(Configurator component) =>
    switch ((component.category, component.subcategory)) {
      (ComponentCategory.arithmetic, 'addition') => 'components/adder.md',
      (ComponentCategory.arithmetic, 'accumulation') =>
        'components/summation.md',
      (
        ComponentCategory.arithmetic,
        'multiplication' || 'multiply-accumulate'
      ) =>
        'components/multiplier.md',
      (ComponentCategory.arithmetic, 'division-and-roots') =>
        'components/divider.md',
      (ComponentCategory.arithmetic, 'floating-point') =>
        'components/floating_point.md',
      (ComponentCategory.arithmetic, 'prefix-networks') =>
        'components/parallel_prefix_operations.md',
      (ComponentCategory.arithmetic, _) => 'README.md#arithmetic',
      (ComponentCategory.binaryMath, _) => 'components/binary_math.md',
      (ComponentCategory.bitOperations, _) => 'README.md#bit-operations',
      (ComponentCategory.clocking, _) => 'components/clock_gating.md',
      (ComponentCategory.dataflow, 'layout') => 'components/layout.md',
      (ComponentCategory.dataflow, _) => 'components/dataflow.md',
      (ComponentCategory.encodings, _) => 'README.md#encodings',
      (ComponentCategory.errorControl, _) => 'README.md#error-control',
      (ComponentCategory.flowControl, 'arbitration') => 'components/arbiter.md',
      (ComponentCategory.flowControl, final family)
          when family.startsWith('tagged-') =>
        'components/tagged_flow.md',
      (ComponentCategory.flowControl, _) => 'components/ready_valid.md',
      (ComponentCategory.inference, _) => 'components/inference.md',
      (ComponentCategory.interfaces, _) => 'README.md#interfaces',
      (ComponentCategory.memory, 'csr') => 'components/csr.md',
      (ComponentCategory.memory, 'associative' || 'cache' || 'replacement') =>
        'components/associative_memory.md',
      (ComponentCategory.memory, 'tagged-state' || 'miss-status') =>
        'components/tagged_flow.md#state',
      (ComponentCategory.memory, _) => 'components/memory.md',
      (ComponentCategory.models, _) => 'components/behavioral_models.md',
      _ => 'README.md',
    };
