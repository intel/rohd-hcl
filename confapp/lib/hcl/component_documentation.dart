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
  AccumulatorConfigurator: 'components/arithmetic_primitives.md#accumulator',
  ApbCsrCompleterConfigurator: 'components/amba/apb.md',
  AsyncFifoConfigurator: 'components/async_fifo.md',
  BankedSynchronousMemoryConfigurator:
      'components/sram_mapping.md#banked-memories',
  BitwisePopcountConfigurator:
      'components/bit_operations.md#bitwise-population-count',
  BitonicSortConfigurator: 'components/sort.md',
  CircularPointerConfigurator:
      'components/arithmetic_primitives.md#circular-pointer',
  CeilDivideConfigurator:
      'components/arithmetic_primitives.md#division-and-logarithms',
  Compressor4Configurator:
      'components/multiplier_components.md#compression-tree',
  CountConfigurator: 'components/count.md',
  EccConfigurator: 'components/ecc.md',
  EdgeDetectorConfigurator: 'components/edge_detector.md',
  ExtremaConfigurator: 'components/extrema.md',
  FifoConfigurator: 'components/fifo.md',
  FindConfigurator: 'components/find.md',
  FindPatternConfigurator: 'components/find_pattern.md',
  FirstMatchPrefixConfigurator:
      'components/bit_operations.md#first-match-prefix',
  FixedLatencyTrackerConfigurator:
      'components/protocol_composition.md#choosing-a-boundary',
  FixedToFloatConfigurator: 'components/fixed_point.md#fixedtofloat',
  FixedPointSqrtConfigurator: 'components/fixed_point.md#fixedpointsqrt',
  Float8ToFixedConfigurator: 'components/fixed_point.md#float8tofixed',
  FloatToFixedConfigurator: 'components/fixed_point.md#floattofixed',
  FloatingPointSqrtConfigurator:
      'components/floating_point.md#floatingpointsqrt',
  LeadingDigitAnticipateConfigurator: 'components/leading_digit_anticipate.md',
  HammingEccConfigurator: 'components/ecc.md#hamming',
  HeadMetadataCacheConfigurator: 'components/memory.md#cache-metadata-sidecars',
  HsiaoEccConfigurator: 'components/ecc.md#hsiao',
  InferredSramConfigurator:
      'components/memory.md#shared-array-factories-and-sram',
  KvCacheBlockTableConfigurator:
      'components/memory.md#paged-kv-cache-block-table',
  MajorityConfigurator: 'components/bit_operations.md#majority',
  MuxConfigurator: 'components/bit_operations.md#multiplexers',
  NumericNarrowingConfigurator:
      'components/arithmetic_primitives.md#numeric-narrowing',
  OneHotConfigurator: 'components/onehot.md',
  PadConfigurator: 'components/bit_operations.md#padding-and-bit-replacement',
  ParallelPrefixAdderConfigurator: 'components/adder.md#parallel-prefix-adder',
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
  SetBitsConfigurator:
      'components/bit_operations.md#padding-and-bit-replacement',
  SparseToDenseConfigurator:
      'components/bit_operations.md#boolean-sparse-to-dense-scatter',
  SpiConfigurator: 'components/spi_gaskets.md',
  SynchronizerConfigurator: 'components/async_fifo.md#synchronizer-module',
  ToggleGateConfigurator: 'components/toggle_gate.md',
  TokenBucketConfigurator:
      'components/protocol_composition.md#transport-cores-and-their-shells',
  WithSetConfigurator:
      'components/bit_operations.md#padding-and-bit-replacement',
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
      (ComponentCategory.arithmetic, _) =>
        'components/arithmetic_primitives.md',
      (ComponentCategory.binaryMath, 'algebra' || 'finite-field') =>
        'components/binary_math.md#algebra-and-finite-fields',
      (ComponentCategory.binaryMath, 'recurrence') =>
        'components/binary_math.md#recurrences-and-signatures',
      (ComponentCategory.binaryMath, 'prbs') =>
        'components/binary_math.md#prbs-generation-and-checking',
      (ComponentCategory.binaryMath, _) => 'components/binary_math.md',
      (ComponentCategory.bitOperations, _) => 'components/bit_operations.md',
      (ComponentCategory.clocking, _) => 'components/clock_gating.md',
      (ComponentCategory.dataflow, 'layout') => 'components/layout.md',
      (ComponentCategory.dataflow, _) => 'components/dataflow.md',
      (ComponentCategory.encodings, 'gray') => 'components/binary_gray.md',
      (ComponentCategory.encodings, 'thermometer') =>
        'components/binary_gray.md#thermometer-conversion',
      (ComponentCategory.encodings, _) => 'README.md#encodings',
      (ComponentCategory.errorControl, 'bch') => 'components/ecc.md#bch',
      (ComponentCategory.errorControl, 'reed-solomon') =>
        'components/ecc.md#reed-solomon',
      (ComponentCategory.errorControl, 'ldpc') =>
        'components/ecc.md#ldpc-soft-reads',
      (ComponentCategory.errorControl, _) => 'components/ecc.md',
      (ComponentCategory.flowControl, 'arbitration') => 'components/arbiter.md',
      (ComponentCategory.flowControl, 'control') =>
        'components/protocol_composition.md#transport-cores-and-their-shells',
      (ComponentCategory.flowControl, 'tagged-allocation') =>
        'components/tagged_flow.md#allocation',
      (ComponentCategory.flowControl, 'tagged-completion') =>
        'components/tagged_flow.md#completion-and-retirement',
      (ComponentCategory.flowControl, 'tagged-scheduling') =>
        'components/tagged_flow.md#ordering-and-scheduling',
      (ComponentCategory.flowControl, 'tagged-memory') =>
        'components/tagged_flow.md#memory-ordering',
      (ComponentCategory.flowControl, 'tagged-recovery') =>
        'components/tagged_flow.md#recovery',
      (ComponentCategory.flowControl, 'tagged-state') =>
        'components/tagged_flow.md#state',
      (ComponentCategory.flowControl, final family)
          when family.startsWith('tagged-') =>
        'components/tagged_flow.md',
      (ComponentCategory.flowControl, _) => 'components/ready_valid.md',
      (ComponentCategory.inference, _) => 'components/inference.md',
      (ComponentCategory.interfaces, _) => 'components/standard_interfaces.md',
      (ComponentCategory.memory, 'csr') => 'components/csr.md',
      (ComponentCategory.memory, 'associative' || 'cache') =>
        'components/associative_memory.md',
      (ComponentCategory.memory, 'replacement') =>
        'components/associative_memory.md#replacement-policies',
      (ComponentCategory.memory, 'access') =>
        'components/memory.md#memory-access-composition',
      (ComponentCategory.memory, 'allocation') =>
        'components/memory.md#index-allocation',
      (ComponentCategory.memory, 'sequential') =>
        'components/memory.md#sequential-windows',
      (ComponentCategory.memory, 'tagged-state' || 'miss-status') =>
        'components/tagged_flow.md#state',
      (ComponentCategory.memory, _) => 'components/memory.md',
      (ComponentCategory.models, _) => 'components/behavioral_models.md',
      _ => 'README.md',
    };
