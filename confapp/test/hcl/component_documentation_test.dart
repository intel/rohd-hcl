// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// component_documentation_test.dart
// Tests for component documentation destinations.
//
// 2026 December 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:confapp/hcl/component_documentation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/component_config/components/component_registry.dart';

void main() {
  test('error-control configurators link to their guides', () {
    final destinations = <Configurator, String>{
      EccConfigurator(): 'components/ecc.md',
      HammingEccConfigurator(): 'components/ecc.md#hamming',
      HsiaoEccConfigurator(): 'components/ecc.md#hsiao',
      BchConfigurator(): 'components/ecc.md#bch',
      ReedSolomonConfigurator(): 'components/ecc.md#reed-solomon',
      LdpcConfigurator(): 'components/ecc.md#ldpc-soft-reads',
      ParityConfigurator(): 'components/parity.md',
    };

    for (final entry in destinations.entries) {
      expect(
        componentDocumentation(entry.key).toString(),
        'https://github.com/intel/rohd-hcl/blob/main/doc/${entry.value}',
        reason: entry.key.name,
      );
    }
  });

  test('other catalog components use their existing family guides', () {
    final destinations = <Configurator, String>{
      AccumulatorConfigurator():
          'components/arithmetic_primitives.md#accumulator',
      CeilDivideConfigurator():
          'components/arithmetic_primitives.md#division-and-logarithms',
      NumericNarrowingConfigurator():
          'components/arithmetic_primitives.md#numeric-narrowing',
      FixedToFloatConfigurator(): 'components/fixed_point.md#fixedtofloat',
      BitwisePopcountConfigurator():
          'components/bit_operations.md#bitwise-population-count',
      BinaryToGrayConfigurator(): 'components/binary_gray.md',
      BinaryToThermometerConfigurator():
          'components/binary_gray.md#thermometer-conversion',
    };

    for (final entry in destinations.entries) {
      expect(
        componentDocumentation(entry.key).toString(),
        'https://github.com/intel/rohd-hcl/blob/main/doc/${entry.value}',
        reason: entry.key.name,
      );
    }
  });

  test('components link to their specific existing guides', () {
    final destinations = <Configurator, String>{
      Compressor4Configurator():
          'components/multiplier_components.md#compression-tree',
      HeadMetadataCacheConfigurator():
          'components/memory.md#cache-metadata-sidecars',
      KvCacheBlockTableConfigurator():
          'components/memory.md#paged-kv-cache-block-table',
      ParallelPrefixAdderConfigurator():
          'components/adder.md#parallel-prefix-adder',
      FixedLatencyTrackerConfigurator():
          'components/protocol_composition.md#choosing-a-boundary',
      StorageQueueConfigurator():
          'components/protocol_composition.md#transport-cores-and-their-shells',
      FramedResourceOwnerConfigurator():
          'components/protocol_composition.md#transport-cores-and-their-shells',
      TokenBucketConfigurator():
          'components/protocol_composition.md#transport-cores-and-their-shells',
      SerialLfsrConfigurator():
          'components/binary_math.md#recurrences-and-signatures',
      ReadyValidIssueQueueConfigurator():
          'components/tagged_flow.md#ordering-and-scheduling',
      MemoryIndexAllocatorConfigurator():
          'components/memory.md#index-allocation',
    };

    for (final entry in destinations.entries) {
      expect(
        componentDocumentation(entry.key).toString(),
        'https://github.com/intel/rohd-hcl/blob/main/doc/${entry.value}',
        reason: entry.key.name,
      );
    }
  });

  test('catalog components link to guides rather than the index', () {
    for (final component in componentRegistry) {
      expect(
        componentDocumentation(component).path,
        isNot(endsWith('/README.md')),
        reason: component.name,
      );
    }
  });
}
