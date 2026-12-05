// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// module_source_assets.dart
// Maps configurable modules to bundled ROHD source assets.
//
// 2026 August 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

// Retain the source mapping for the legacy FIFO.
// ignore_for_file: deprecated_member_use

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/bit_operations/selection/priority_mux.dart' as general;
import 'package:rohd_hcl/interfaces/spi/endpoints/spi_main.dart' as general;
import 'package:rohd_hcl/interfaces/spi/endpoints/spi_sub.dart' as general;
import 'package:rohd_hcl/memory/associative/associative_match_selector.dart'
    as general;
import 'package:rohd_hcl/memory/associative/associative_matcher.dart'
    as general;
import 'package:rohd_hcl/memory/associative/parallel_associative_memory.dart'
    as general;
import 'package:rohd_hcl/rohd_hcl.dart';

/// Maps configurable module runtime types to bundled ROHD source assets.
const moduleSourceAssets = <String, String>{
  'AssociativeInvalidator':
      'rohd_src/memory/associative/associative_invalidator.dart',
  'BankAddressMapper': 'rohd_src/memory/access/bank_address_mapper.dart',
  'BankedSynchronousMemory':
      'rohd_src/memory/storage/banked_synchronous_memory.dart',
  'ReadyValidFreeIndexQueue':
      'rohd_src/memory/allocation/free_index_queue.dart',
  'HeadMetadataCache': 'rohd_src/memory/cache/head_metadata_cache.dart',
  'KvCacheBlockTable': 'rohd_src/memory/cache/kv_cache_block_table_core.dart',
  'ReadyValidAssociativeInvalidator':
      'rohd_src/memory/associative/ready_valid_associative_invalidator.dart',
  'ReadyValidKvCacheBlockTable':
      'rohd_src/memory/cache/ready_valid_kv_cache_block_table.dart',
  'ReadyValidSramScanAssociativeMemory':
      'rohd_src/memory/associative/ready_valid_associative_memory.dart',
  'MemoryFrontBuffer': 'rohd_src/memory/access/memory_front_buffer.dart',
  'ReadyValidMemoryIndexAllocator':
      'rohd_src/memory/allocation/memory_index_allocator.dart',
  'ReadyValidMemoryPortArbiter':
      'rohd_src/memory/access/memory_port_arbiter.dart',
  'OutstandingRequestLimiter':
      'rohd_src/memory/access/outstanding_request_limiter.dart',
  'ReadResponseTracker': 'rohd_src/memory/access/read_response_tracker.dart',
  'SlidingWindow': 'rohd_src/memory/sequential/sliding_window.dart',
  'SramScanAssociativeMemory':
      'rohd_src/memory/associative/scheduled_associative_memory.dart',
  'SynchronousReadOnlyMemory':
      'rohd_src/memory/storage/synchronous_read_only_memory.dart',
  'TappedDelayLine': 'rohd_src/memory/sequential/tapped_delay_line.dart',
  'TrueDualPortSynchronousMemory':
      'rohd_src/memory/storage/true_dual_port_synchronous_memory.dart',
  'AbsoluteValue': 'rohd_src/arithmetic/normalization/absolute_value.dart',
  'Accumulator': 'rohd_src/arithmetic/accumulation/accumulator.dart',
  'ApbCsrCompleter':
      'rohd_src/interfaces/amba/endpoints/apb_csr_completer.dart',
  'AsyncFifo': 'rohd_src/flow_control/storage/async_fifo.dart',
  'BchEncoder': 'rohd_src/error_control/bch/bch_encoder.dart',
  'BchIterativeEncoder':
      'rohd_src/error_control/bch/bch_iterative_encoder.dart',
  'BchSingleErrorDecoder':
      'rohd_src/error_control/bch/bch_single_error_decoder.dart',
  'BchTwoErrorDecoder': 'rohd_src/error_control/bch/bch_two_error_decoder.dart',
  'BchGeneralDecoder': 'rohd_src/error_control/bch/bch_general_decoder.dart',
  'BchReadyValidDecoder':
      'rohd_src/error_control/bch/bch_ready_valid_decoder.dart',
  'BchPipelinedDecoder':
      'rohd_src/error_control/bch/bch_pipelined_decoder.dart',
  'BchTwoErrorPipelinedDecoder':
      'rohd_src/error_control/bch/bch_two_error_pipelined_decoder.dart',
  'BchGeneralPipelinedDecoder':
      'rohd_src/error_control/bch/bch_general_pipelined_decoder.dart',
  'BinaryToOneHot': 'rohd_src/encodings/one_hot/binary_to_one_hot.dart',
  'BinaryToGrayConverter': 'rohd_src/encodings/gray/binary_gray.dart',
  'BinaryLinearTransform':
      'rohd_src/binary_math/algebra/binary_linear_transform.dart',
  'BinaryLinearRecurrence':
      'rohd_src/binary_math/recurrence/binary_linear_recurrence.dart',
  'BinaryToThermometer': 'rohd_src/encodings/thermometer/thermometer_code.dart',
  'BitonicSort': 'rohd_src/dataflow/ordering/sort.dart',
  'BitwiseMux': 'rohd_src/bit_operations/selection/bitwise_mux.dart',
  'Cache': 'rohd_src/memory/cache/cache.dart',
  'CacheTransactionAdapter':
      'rohd_src/memory/cache/cache_transaction_adapter.dart',
  'Cam': 'rohd_src/memory/associative/cam.dart',
  'CarrySaveMultiplier':
      'rohd_src/arithmetic/multiplication/carry_save_multiplier.dart',
  'CarrySelectCompoundAdder':
      'rohd_src/arithmetic/addition/compound_adder.dart',
  'CarrySelectOnesComplementCompoundAdder':
      'rohd_src/arithmetic/addition/compound_adder.dart',
  'CaseOneHotToBinary':
      'rohd_src/encodings/one_hot/case_one_hot_to_binary.dart',
  'CeilDivide': 'rohd_src/arithmetic/division_and_roots/ceil_divide.dart',
  'CircularPointer': 'rohd_src/arithmetic/accumulation/circular_pointer.dart',
  'ClockGate': 'rohd_src/clocking/gating/clock_gating.dart',
  'ClockDivider': 'rohd_src/clocking/generation/clock_divider.dart',
  'CompressionTreeDotProduct':
      'rohd_src/arithmetic/multiply_accumulate/dotproduct.dart',
  'CompressionTreeMultiplyAccumulate':
      'rohd_src/arithmetic/multiply_accumulate/multiply_accumulate.dart',
  'CompressionTreeMultiplier':
      'rohd_src/arithmetic/multiplication/multiplier.dart',
  'Compressor4': 'rohd_src/arithmetic/multiplication/column_compressor.dart',
  'Counter': 'rohd_src/arithmetic/accumulation/counter.dart',
  'Count': 'rohd_src/bit_operations/population_count/count.dart',
  'CsrBlock': 'rohd_src/memory/csr/csr_block.dart',
  'CsrTop': 'rohd_src/memory/csr/csr_top.dart',
  'Deserializer': 'rohd_src/dataflow/serialization/serialization.dart',
  'EdgeDetector': 'rohd_src/clocking/event_detection/edge_detector.dart',
  'Extrema': 'rohd_src/dataflow/selection/extrema.dart',
  'Fifo': 'rohd_src/flow_control/storage/fifo.dart',
  'Find': 'rohd_src/bit_operations/search/find.dart',
  'FindPattern': 'rohd_src/bit_operations/search/find_pattern.dart',
  'FirstMatchPrefix': 'rohd_src/bit_operations/search/first_match_prefix.dart',
  'Float8ToFixed': 'rohd_src/arithmetic/conversion/float_to_fixed.dart',
  'FixedPointSqrt': 'rohd_src/arithmetic/division_and_roots/fixed_sqrt.dart',
  'FixedLatencyTracker':
      'rohd_src/flow_control/control/fixed_latency_tracker.dart',
  'FixedPriorityCacheScheduler':
      'rohd_src/memory/cache/fixed_priority_cache_scheduler.dart',
  'FixedToFloat': 'rohd_src/arithmetic/conversion/fixed_to_float.dart',
  'FloatToFixed': 'rohd_src/arithmetic/conversion/float_to_fixed.dart',
  'FloatingPointAdderDualPath':
      'rohd_src/arithmetic/floating_point/floating_point_adder_dualpath.dart',
  'FloatingPointAdderSinglePath':
      'rohd_src/arithmetic/floating_point/floating_point_adder_singlepath.dart',
  'FloatingPointMultiplierSimple':
      'rohd_src/arithmetic/floating_point/floating_point_multiplier_simple.dart',
  'FloatingPointSqrtSimple':
      'rohd_src/arithmetic/floating_point/floating_point_sqrt_simple.dart',
  'FloatingPointConverter':
      'rohd_src/arithmetic/floating_point/floating_point_converter.dart',
  'FloatingPointClassifier':
      'rohd_src/arithmetic/floating_point/floating_point_classification.dart',
  'FloatingPointComparator':
      'rohd_src/arithmetic/floating_point/floating_point_classification.dart',
  'GatedCounter': 'rohd_src/arithmetic/accumulation/gated_counter.dart',
  'GeneralDotProduct':
      'rohd_src/arithmetic/multiply_accumulate/dotproduct.dart',
  'GrayToBinaryConverter': 'rohd_src/encodings/gray/binary_gray.dart',
  'GfConstantMultiplier':
      'rohd_src/arithmetic/finite_field/gf_constant_multiplier.dart',
  'GfInverse': 'rohd_src/arithmetic/finite_field/gf_inverse.dart',
  'GfPolynomialEvaluator':
      'rohd_src/arithmetic/finite_field/gf_polynomial_evaluator.dart',
  'HammingEccReceiver': 'rohd_src/error_control/protection/ecc.dart',
  'HammingEccTransmitter': 'rohd_src/error_control/protection/ecc.dart',
  'HsiaoEccReceiver': 'rohd_src/error_control/protection/hsiao_ecc.dart',
  'HsiaoEccTransmitter': 'rohd_src/error_control/protection/hsiao_ecc.dart',
  'LdpcEncoder': 'rohd_src/error_control/ldpc/ldpc_encoder.dart',
  'LdpcReadyValidEncoder':
      'rohd_src/error_control/ldpc/ldpc_ready_valid_encoder.dart',
  'LdpcMinSumDecoder': 'rohd_src/error_control/ldpc/ldpc_min_sum_decoder.dart',
  'QcLdpcTriangularEncoder':
      'rohd_src/error_control/ldpc/qc_ldpc_triangular_encoder.dart',
  'QcLdpcLayeredMinSumDecoder':
      'rohd_src/error_control/ldpc/qc_ldpc_layered_min_sum_decoder.dart',
  'QcLdpcMemoryLayeredMinSumDecoder':
      'rohd_src/error_control/ldpc/qc_ldpc_memory_layered_min_sum_decoder.dart',
  'ReedSolomonEncoder':
      'rohd_src/error_control/reed_solomon/reed_solomon_encoder.dart',
  'ReedSolomonReadyValidEncoder':
      'rohd_src/error_control/reed_solomon/reed_solomon_ready_valid_encoder.dart',
  'ReedSolomonDecoder':
      'rohd_src/error_control/reed_solomon/reed_solomon_decoder.dart',
  'ReedSolomonReadyValidDecoder':
      'rohd_src/error_control/reed_solomon/reed_solomon_ready_valid_decoder.dart',
  'ReedSolomonErasureDecoder':
      'rohd_src/error_control/reed_solomon/reed_solomon_erasure_decoder.dart',
  'ReedSolomonErasureReadyValidDecoder':
      'rohd_src/error_control/reed_solomon/reed_solomon_erasure_ready_valid_decoder.dart',
  'InferredSram': 'rohd_src/memory/storage/inferred_sram.dart',
  'IterativeDividerEngine':
      'rohd_src/arithmetic/division_and_roots/iterative_divider_engine.dart',
  'LeadingDigitAnticipate':
      'rohd_src/arithmetic/normalization/leading_digit_anticipate.dart',
  'LeadingZeroAnticipate':
      'rohd_src/arithmetic/normalization/leading_digit_anticipate.dart',
  'LeadingZeroAnticipateCarry':
      'rohd_src/arithmetic/normalization/leading_digit_anticipate.dart',
  'MaskRoundRobinArbiter':
      'rohd_src/flow_control/arbitration/mask_round_robin_arbiter.dart',
  'Lfsr': 'rohd_src/binary_math/recurrence/lfsr.dart',
  'Majority': 'rohd_src/bit_operations/population_count/majority.dart',
  'MultiCycleDivider': 'rohd_src/arithmetic/division_and_roots/divider.dart',
  'MultiPortCache': 'rohd_src/memory/cache/cache.dart',
  'NativeMultiplier': 'rohd_src/arithmetic/multiplication/multiplier.dart',
  'NumericNarrowing': 'rohd_src/arithmetic/conversion/numeric_narrowing.dart',
  'OneHotMux': 'rohd_src/bit_operations/selection/one_hot_mux.dart',
  'OnesComplementAdder':
      'rohd_src/arithmetic/addition/ones_complement_adder.dart',
  'ParallelPrefixAdder':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParallelPrefixDecr':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParallelPrefixIncr':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParallelAssociativeMemory':
      'rohd_src/memory/associative/parallel_associative_memory.dart',
  'ParallelLfsr': 'rohd_src/binary_math/recurrence/parallel_lfsr.dart',
  'ParallelPrefixOrScan':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParallelPrefixScan':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParallelPrefixPriorityEncoder':
      'rohd_src/encodings/priority/priority_encoder.dart',
  'ParallelPrefixPriorityFinder':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParityReceiver': 'rohd_src/error_control/protection/parity.dart',
  'ParityTransmitter': 'rohd_src/error_control/protection/parity.dart',
  'Pad': 'rohd_src/bit_operations/shifting/pad.dart',
  'PriorityArbiter': 'rohd_src/flow_control/arbitration/priority_arbiter.dart',
  'PriorityMux': 'rohd_src/bit_operations/selection/priority_mux.dart',
  'PrbsChecker': 'rohd_src/binary_math/prbs/prbs_checker.dart',
  'PrbsGenerator': 'rohd_src/binary_math/prbs/prbs_generator.dart',
  'ReadyValidFixedLatency':
      'rohd_src/flow_control/ready_valid/transport/ready_valid_fixed_latency.dart',
  'ReadyValidIterativeDivider':
      'rohd_src/arithmetic/division_and_roots/ready_valid_iterative_divider.dart',
  'ReadyValidFifo':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_fifo.dart',
  'ReadyValidQueue':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_queue.dart',
  'CountedQueue': 'rohd_src/flow_control/control/counted_queue_core.dart',
  'FramedResourceOwner':
      'rohd_src/flow_control/control/framed_resource_owner_core.dart',
  'QueueBank': 'rohd_src/flow_control/control/queue_bank_core.dart',
  'RamLifo': 'rohd_src/flow_control/control/ram_lifo_core.dart',
  'ReadyValidCountedQueue':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_counted_queue.dart',
  'ReadyValidFramedResourceOwner':
      'rohd_src/flow_control/ready_valid/control/ready_valid_framed_resource_owner.dart',
  'ReadyValidQueueBank':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_queue_bank.dart',
  'ReadyValidRamLifo':
      'rohd_src/flow_control/ready_valid/stacks/ready_valid_lifo.dart',
  'ReadyValidRecoveryBarrier':
      'rohd_src/flow_control/ready_valid/control/ready_valid_recovery_barrier.dart',
  'ReadyValidStorageQueue':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_storage_queue.dart',
  'ReadyValidTokenBucket':
      'rohd_src/flow_control/credit/adapters/ready_valid_token_bucket.dart',
  'RecoveryBarrier': 'rohd_src/flow_control/control/recovery_barrier_core.dart',
  'StorageQueue': 'rohd_src/flow_control/control/storage_queue_core.dart',
  'TokenBucket': 'rohd_src/flow_control/credit/accounting/token_bucket.dart',
  'RecursiveModulePriorityEncoder':
      'rohd_src/encodings/priority/priority_encoder.dart',
  'RecursivePriorityEncoder':
      'rohd_src/encodings/priority/priority_encoder.dart',
  'RegisterFile': 'rohd_src/memory/storage/register_file.dart',
  'ReductionTree': 'rohd_src/dataflow/reduction/reduction_tree.dart',
  'RippleCarryAdder': 'rohd_src/arithmetic/addition/ripple_carry_adder.dart',
  'RotateLeft': 'rohd_src/bit_operations/shifting/rotate.dart',
  'RotateLeftFixed': 'rohd_src/bit_operations/shifting/rotate.dart',
  'RotateRight': 'rohd_src/bit_operations/shifting/rotate.dart',
  'RotateRightFixed': 'rohd_src/bit_operations/shifting/rotate.dart',
  'RotateRoundRobinArbiter':
      'rohd_src/flow_control/arbitration/rotate_round_robin_arbiter.dart',
  'RoundRobinReplacement':
      'rohd_src/memory/replacement/round_robin_replacement.dart',
  'SerializedCache': 'rohd_src/memory/cache/serialized_cache.dart',
  'Serializer': 'rohd_src/dataflow/serialization/serialization.dart',
  'SerialLfsr': 'rohd_src/binary_math/recurrence/serial_lfsr.dart',
  'SetBits': 'rohd_src/bit_operations/shifting/set_bits.dart',
  'ShiftRegister': 'rohd_src/memory/sequential/shift_register.dart',
  'SignatureAnalyzer':
      'rohd_src/binary_math/recurrence/signature_analyzer.dart',
  'SignMagnitudeAdder':
      'rohd_src/arithmetic/addition/sign_magnitude_adder.dart',
  'SignMagnitudeDualAdder':
      'rohd_src/arithmetic/addition/sign_magnitude_adder.dart',
  'SignedShifter': 'rohd_src/bit_operations/shifting/signed_shifter.dart',
  'SparseToDense': 'rohd_src/bit_operations/selection/sparse_to_dense.dart',
  'SpiMain': 'rohd_src/interfaces/spi/endpoints/spi_main.dart',
  'SpiSub': 'rohd_src/interfaces/spi/endpoints/spi_sub.dart',
  'Sum': 'rohd_src/arithmetic/accumulation/sum.dart',
  'Synchronizer': 'rohd_src/clocking/cdc/synchronizer.dart',
  'ThermometerToBinary': 'rohd_src/encodings/thermometer/thermometer_code.dart',
  'ToggleGate': 'rohd_src/clocking/gating/toggle_gate.dart',
  'TreeOneHotToBinary':
      'rohd_src/encodings/one_hot/tree_one_hot_to_binary.dart',
  'TreePseudoLruReplacement':
      'rohd_src/memory/replacement/tree_pseudo_lru_replacement.dart',
  'WithSet': 'rohd_src/bit_operations/shifting/with_set.dart',
  'ValidOnlyCarrySaveMultiplier':
      'rohd_src/arithmetic/multiplication/valid_only_carry_save_multiplier.dart',
  'XnorPopcount': 'rohd_src/bit_operations/population_count/xnor_popcount.dart',
  'XorPopcount': 'rohd_src/bit_operations/population_count/xor_popcount.dart',
  'MixedPrecisionDotProduct':
      'rohd_src/inference/mixed_precision_dot_product.dart',
  'VectorReduce': 'rohd_src/inference/vector_reduce.dart',
  'GroupScaleApply': 'rohd_src/inference/group_scale_apply.dart',
  'FixedPointApproximation':
      'rohd_src/inference/fixed_point_approximation.dart',
  'OnlineSoftmaxMerge': 'rohd_src/inference/online_softmax_state.dart',
  'OnlineSoftmaxWeightedMerge':
      'rohd_src/inference/online_softmax_weighted_state.dart',
  'RmsNorm': 'rohd_src/inference/rms_norm.dart',
  'DynamicNumericNarrowing':
      'rohd_src/arithmetic/conversion/numeric_narrowing.dart',
  'FixedPointAttention': 'rohd_src/inference/fixed_point_attention.dart',
  'FixedPointAttentionRowEngine':
      'rohd_src/inference/fixed_point_attention_row_engine.dart',
  'ScratchpadFixedPointAttention':
      'rohd_src/inference/scratchpad_fixed_point_attention.dart',
  'TensorScratchpad': 'rohd_src/inference/tensor_scratchpad.dart',
  'TensorMaskedSramBank': 'rohd_src/inference/tensor_masked_sram_bank.dart',
  'TensorAccumulatingMemoryBank':
      'rohd_src/inference/tensor_accumulating_memory_bank.dart',
  'TensorTileTranspose': 'rohd_src/inference/tensor_layout_transform.dart',
  'SystolicMatrixTranspose':
      'rohd_src/dataflow/layout/systolic_matrix_transpose.dart',
  'ReadyValidTensorTileTiler':
      'rohd_src/inference/tensor_layout_ready_valid.dart',
  'TensorTileMulticastCore': 'rohd_src/inference/tensor_multicast.dart',
  'GroupedQueryAttentionTileDistributor':
      'rohd_src/inference/grouped_query_attention_distribution.dart',
  'TensorStridedAddress': 'rohd_src/inference/tensor_strided_address.dart',
  'TensorStridedAddressGenerator':
      'rohd_src/inference/tensor_strided_address_generator.dart',
  'TensorTileIterator': 'rohd_src/inference/tensor_tile_iterator.dart',
  'PoolingWindowSequencer': 'rohd_src/inference/pooling_window_sequencer.dart',
  'TensorDmaEngine': 'rohd_src/inference/tensor_dma.dart',
  'ReadyValidFramedLaneCompactor':
      'rohd_src/dataflow/layout/ready_valid_lane_compactor.dart',
  'ReadyValidIndexPool':
      'rohd_src/flow_control/tagged/allocation/ready_valid_index_pool.dart',
  'ReadyValidTagAllocator':
      'rohd_src/flow_control/tagged/allocation/ready_valid_tag_allocator.dart',
  'ReadyValidTagTranslator':
      'rohd_src/flow_control/tagged/allocation/ready_valid_tag_translator.dart',
  'ReadyValidTaggedCompletionBuffer':
      'rohd_src/flow_control/tagged/completion/ready_valid_tagged_completion_buffer.dart',
  'ReadyValidRetirementSelector':
      'rohd_src/flow_control/tagged/completion/ready_valid_retirement_selector.dart',
  'ReadyValidIssueQueue':
      'rohd_src/flow_control/tagged/scheduling/ready_valid_issue_queue.dart',
  'DependencyTracker':
      'rohd_src/flow_control/tagged/scheduling/dependency_tracker.dart',
  'AgeMatrixTracker':
      'rohd_src/flow_control/tagged/scheduling/age_matrix_tracker.dart',
  'AgeMatrixSelector':
      'rohd_src/flow_control/tagged/scheduling/age_selectors.dart',
  'WrappingAgeSelector':
      'rohd_src/flow_control/tagged/scheduling/age_selectors.dart',
  'ReadyValidResourceClassifier':
      'rohd_src/flow_control/tagged/scheduling/ready_valid_resource_classifier.dart',
  'ReadyValidResourceTracker':
      'rohd_src/flow_control/tagged/scheduling/ready_valid_resource_tracker.dart',
  'MemoryAddressMatcher':
      'rohd_src/flow_control/tagged/memory/memory_address_matcher.dart',
  'StoreForwardSelector':
      'rohd_src/flow_control/tagged/memory/store_forward_selector.dart',
  'OlderStoreMaskTracker':
      'rohd_src/flow_control/tagged/memory/older_store_mask_tracker.dart',
  'MemoryViolationDetector':
      'rohd_src/flow_control/tagged/memory/memory_violation_detector.dart',
  'ReadyValidTaggedReplayBuffer':
      'rohd_src/flow_control/tagged/memory/ready_valid_tagged_replay_buffer.dart',
  'RenameMap': 'rohd_src/flow_control/tagged/recovery/rename_map.dart',
  'RenameCheckpointBank':
      'rohd_src/flow_control/tagged/recovery/rename_checkpoint_bank.dart',
  'ReadyValidRenameUndoLog':
      'rohd_src/flow_control/tagged/recovery/ready_valid_rename_undo_log.dart',
  'SpeculationTagManager':
      'rohd_src/flow_control/tagged/recovery/speculation_tag_manager.dart',
  'TagGenerationTracker':
      'rohd_src/flow_control/tagged/recovery/tag_generation_tracker.dart',
  'ReadyValidRecoverySequencer':
      'rohd_src/flow_control/tagged/recovery/ready_valid_recovery_sequencer.dart',
  'Scoreboard': 'rohd_src/flow_control/tagged/state/scoreboard.dart',
  'TaggedLifecycleTracker':
      'rohd_src/flow_control/tagged/state/tagged_lifecycle_tracker.dart',
  'AssociativeMatcher': 'rohd_src/memory/associative/associative_matcher.dart',
  'AssociativeMatchSelector':
      'rohd_src/memory/associative/associative_match_selector.dart',
  'CombinationalTaggedStateTable':
      'rohd_src/memory/tagged_state/combinational_tagged_state_table.dart',
  'TaggedStateTable': 'rohd_src/memory/tagged_state/tagged_state_table.dart',
  'CombinationalMissStatusTable':
      'rohd_src/memory/miss_status/combinational_miss_status_table.dart',
  'MissStatusTable': 'rohd_src/memory/miss_status/miss_status_table.dart',
};

/// Returns the bundled ROHD source asset for [module], if one is indexed.
String? moduleSourceAsset(Module module) => switch (module) {
      // Subclasses precede their ShiftRegister base below.
      SlidingWindow() => moduleSourceAssets['SlidingWindow'],
      TappedDelayLine() => moduleSourceAssets['TappedDelayLine'],
      AssociativeInvalidator() => moduleSourceAssets['AssociativeInvalidator'],
      BankAddressMapper() => moduleSourceAssets['BankAddressMapper'],
      BankedSynchronousMemory() =>
        moduleSourceAssets['BankedSynchronousMemory'],
      FreeIndexQueue() ||
      ReadyValidFreeIndexQueue() =>
        moduleSourceAssets['ReadyValidFreeIndexQueue'],
      HeadMetadataCache() => moduleSourceAssets['HeadMetadataCache'],
      KvCacheBlockTable() => moduleSourceAssets['KvCacheBlockTable'],
      ReadyValidAssociativeInvalidator() =>
        moduleSourceAssets['ReadyValidAssociativeInvalidator'],
      ReadyValidKvCacheBlockTable() =>
        moduleSourceAssets['ReadyValidKvCacheBlockTable'],
      ReadyValidSramScanAssociativeMemory() =>
        moduleSourceAssets['ReadyValidSramScanAssociativeMemory'],
      MemoryFrontBuffer() => moduleSourceAssets['MemoryFrontBuffer'],
      MemoryIndexAllocator() ||
      ReadyValidMemoryIndexAllocator() =>
        moduleSourceAssets['ReadyValidMemoryIndexAllocator'],
      MemoryPortArbiter() ||
      ReadyValidMemoryPortArbiter() =>
        moduleSourceAssets['ReadyValidMemoryPortArbiter'],
      OutstandingRequestLimiter() =>
        moduleSourceAssets['OutstandingRequestLimiter'],
      ReadResponseTracker() => moduleSourceAssets['ReadResponseTracker'],
      SramScanAssociativeMemory() =>
        moduleSourceAssets['SramScanAssociativeMemory'],
      SynchronousReadOnlyMemory() =>
        moduleSourceAssets['SynchronousReadOnlyMemory'],
      TrueDualPortSynchronousMemory() =>
        moduleSourceAssets['TrueDualPortSynchronousMemory'],
      AbsoluteValue() => moduleSourceAssets['AbsoluteValue'],
      Accumulator() => moduleSourceAssets['Accumulator'],
      ApbCsrCompleter() => moduleSourceAssets['ApbCsrCompleter'],
      AsyncFifo() => moduleSourceAssets['AsyncFifo'],
      BchEncoder() => moduleSourceAssets['BchEncoder'],
      BchIterativeEncoder() => moduleSourceAssets['BchIterativeEncoder'],
      BchSingleErrorDecoder() => moduleSourceAssets['BchSingleErrorDecoder'],
      BchTwoErrorDecoder() => moduleSourceAssets['BchTwoErrorDecoder'],
      BchGeneralDecoder() => moduleSourceAssets['BchGeneralDecoder'],
      BchReadyValidDecoder() => moduleSourceAssets['BchReadyValidDecoder'],
      BchPipelinedDecoder() => moduleSourceAssets['BchPipelinedDecoder'],
      BchTwoErrorPipelinedDecoder() =>
        moduleSourceAssets['BchTwoErrorPipelinedDecoder'],
      BchGeneralPipelinedDecoder() =>
        moduleSourceAssets['BchGeneralPipelinedDecoder'],
      BinaryToOneHot() => moduleSourceAssets['BinaryToOneHot'],
      BinaryToGrayConverter() => moduleSourceAssets['BinaryToGrayConverter'],
      BinaryLinearTransform() => moduleSourceAssets['BinaryLinearTransform'],
      PrbsChecker() => moduleSourceAssets['PrbsChecker'],
      PrbsGenerator() => moduleSourceAssets['PrbsGenerator'],
      Lfsr() => moduleSourceAssets['Lfsr'],
      ParallelLfsr() => moduleSourceAssets['ParallelLfsr'],
      SerialLfsr() => moduleSourceAssets['SerialLfsr'],
      BinaryLinearRecurrence() => moduleSourceAssets['BinaryLinearRecurrence'],
      BinaryToThermometer() => moduleSourceAssets['BinaryToThermometer'],
      BitonicSort() => moduleSourceAssets['BitonicSort'],
      BitwiseMux() => moduleSourceAssets['BitwiseMux'],
      // Experimental cache components are intentionally exposed in Confapp.
      // ignore: experimental_member_use
      Cache() => moduleSourceAssets['Cache'],
      // The catalog intentionally exposes this experimental adapter.
      // ignore: experimental_member_use
      CacheTransactionAdapter() =>
        moduleSourceAssets['CacheTransactionAdapter'],
      Cam() => moduleSourceAssets['Cam'],
      CarrySaveMultiplier() => moduleSourceAssets['CarrySaveMultiplier'],
      CarrySelectCompoundAdder() =>
        moduleSourceAssets['CarrySelectCompoundAdder'],
      CarrySelectOnesComplementCompoundAdder() =>
        moduleSourceAssets['CarrySelectOnesComplementCompoundAdder'],
      CaseOneHotToBinary() => moduleSourceAssets['CaseOneHotToBinary'],
      CeilDivide() => moduleSourceAssets['CeilDivide'],
      CircularPointer() => moduleSourceAssets['CircularPointer'],
      ClockGate() => moduleSourceAssets['ClockGate'],
      ClockDivider() => moduleSourceAssets['ClockDivider'],
      CompressionTreeDotProduct() =>
        moduleSourceAssets['CompressionTreeDotProduct'],
      CompressionTreeMultiplyAccumulate() =>
        moduleSourceAssets['CompressionTreeMultiplyAccumulate'],
      CompressionTreeMultiplier() =>
        moduleSourceAssets['CompressionTreeMultiplier'],
      Compressor4() => moduleSourceAssets['Compressor4'],
      GatedCounter() => moduleSourceAssets['GatedCounter'],
      Counter() => moduleSourceAssets['Counter'],
      Count() => moduleSourceAssets['Count'],
      CsrBlock() => moduleSourceAssets['CsrBlock'],
      CsrTop() => moduleSourceAssets['CsrTop'],
      Deserializer() => moduleSourceAssets['Deserializer'],
      EdgeDetector() => moduleSourceAssets['EdgeDetector'],
      Extrema() => moduleSourceAssets['Extrema'],
      Fifo() => moduleSourceAssets['Fifo'],
      Find() => moduleSourceAssets['Find'],
      FindPattern() => moduleSourceAssets['FindPattern'],
      FirstMatchPrefix() => moduleSourceAssets['FirstMatchPrefix'],
      Float8ToFixed() => moduleSourceAssets['Float8ToFixed'],
      FixedPointSqrt() => moduleSourceAssets['FixedPointSqrt'],
      FixedLatencyTracker() => moduleSourceAssets['FixedLatencyTracker'],
      // The catalog intentionally exposes this experimental scheduler.
      // ignore: experimental_member_use
      FixedPriorityCacheScheduler() =>
        moduleSourceAssets['FixedPriorityCacheScheduler'],
      FixedToFloat() => moduleSourceAssets['FixedToFloat'],
      FloatToFixed() => moduleSourceAssets['FloatToFixed'],
      FloatingPointAdderDualPath() =>
        moduleSourceAssets['FloatingPointAdderDualPath'],
      FloatingPointAdderSinglePath() =>
        moduleSourceAssets['FloatingPointAdderSinglePath'],
      FloatingPointMultiplierSimple() =>
        moduleSourceAssets['FloatingPointMultiplierSimple'],
      FloatingPointSqrtSimple() =>
        moduleSourceAssets['FloatingPointSqrtSimple'],
      FloatingPointConverter() => moduleSourceAssets['FloatingPointConverter'],
      FloatingPointClassifier() =>
        moduleSourceAssets['FloatingPointClassifier'],
      FloatingPointComparator() =>
        moduleSourceAssets['FloatingPointComparator'],
      GeneralDotProduct() => moduleSourceAssets['GeneralDotProduct'],
      GrayToBinaryConverter() => moduleSourceAssets['GrayToBinaryConverter'],
      GfConstantMultiplier() => moduleSourceAssets['GfConstantMultiplier'],
      GfInverse() => moduleSourceAssets['GfInverse'],
      GfPolynomialEvaluator() => moduleSourceAssets['GfPolynomialEvaluator'],
      HammingEccReceiver() => moduleSourceAssets['HammingEccReceiver'],
      HammingEccTransmitter() => moduleSourceAssets['HammingEccTransmitter'],
      HsiaoEccReceiver() => moduleSourceAssets['HsiaoEccReceiver'],
      HsiaoEccTransmitter() => moduleSourceAssets['HsiaoEccTransmitter'],
      LdpcEncoder() => moduleSourceAssets['LdpcEncoder'],
      LdpcReadyValidEncoder() => moduleSourceAssets['LdpcReadyValidEncoder'],
      LdpcMinSumDecoder() => moduleSourceAssets['LdpcMinSumDecoder'],
      QcLdpcTriangularEncoder() =>
        moduleSourceAssets['QcLdpcTriangularEncoder'],
      QcLdpcLayeredMinSumDecoder() =>
        moduleSourceAssets['QcLdpcLayeredMinSumDecoder'],
      QcLdpcMemoryLayeredMinSumDecoder() =>
        moduleSourceAssets['QcLdpcMemoryLayeredMinSumDecoder'],
      ReedSolomonEncoder() => moduleSourceAssets['ReedSolomonEncoder'],
      ReedSolomonReadyValidEncoder() =>
        moduleSourceAssets['ReedSolomonReadyValidEncoder'],
      ReedSolomonDecoder() => moduleSourceAssets['ReedSolomonDecoder'],
      ReedSolomonReadyValidDecoder() =>
        moduleSourceAssets['ReedSolomonReadyValidDecoder'],
      ReedSolomonErasureDecoder() =>
        moduleSourceAssets['ReedSolomonErasureDecoder'],
      ReedSolomonErasureReadyValidDecoder() =>
        moduleSourceAssets['ReedSolomonErasureReadyValidDecoder'],
      InferredSram() => moduleSourceAssets['InferredSram'],
      IterativeDividerEngine() => moduleSourceAssets['IterativeDividerEngine'],
      LeadingDigitAnticipate() => moduleSourceAssets['LeadingDigitAnticipate'],
      LeadingZeroAnticipate() => moduleSourceAssets['LeadingZeroAnticipate'],
      LeadingZeroAnticipateCarry() =>
        moduleSourceAssets['LeadingZeroAnticipateCarry'],
      MaskRoundRobinArbiter() => moduleSourceAssets['MaskRoundRobinArbiter'],
      MultiCycleDivider() => moduleSourceAssets['MultiCycleDivider'],
      // The catalog intentionally exposes this experimental controller.
      // ignore: experimental_member_use
      MultiPortCache() => moduleSourceAssets['MultiPortCache'],
      NativeMultiplier() => moduleSourceAssets['NativeMultiplier'],
      NumericNarrowing() => moduleSourceAssets['NumericNarrowing'],
      Majority() => moduleSourceAssets['Majority'],
      OneHotMux() => moduleSourceAssets['OneHotMux'],
      OnesComplementAdder() => moduleSourceAssets['OnesComplementAdder'],
      ParallelPrefixAdder() => moduleSourceAssets['ParallelPrefixAdder'],
      ParallelPrefixDecr() => moduleSourceAssets['ParallelPrefixDecr'],
      ParallelPrefixIncr() => moduleSourceAssets['ParallelPrefixIncr'],
      ParallelPrefixOrScan() => moduleSourceAssets['ParallelPrefixOrScan'],
      ParallelPrefixScan() => moduleSourceAssets['ParallelPrefixScan'],
      ParallelPrefixPriorityEncoder() =>
        moduleSourceAssets['ParallelPrefixPriorityEncoder'],
      ParallelPrefixPriorityFinder() =>
        moduleSourceAssets['ParallelPrefixPriorityFinder'],
      ParityReceiver() => moduleSourceAssets['ParityReceiver'],
      ParityTransmitter() => moduleSourceAssets['ParityTransmitter'],
      Pad() => moduleSourceAssets['Pad'],
      PriorityArbiter() => moduleSourceAssets['PriorityArbiter'],
      general.PriorityMux() ||
      PriorityMux() =>
        moduleSourceAssets['PriorityMux'],
      ReadyValidFifo() => moduleSourceAssets['ReadyValidFifo'],
      ReadyValidFixedLatency() => moduleSourceAssets['ReadyValidFixedLatency'],
      ReadyValidIterativeDivider() =>
        moduleSourceAssets['ReadyValidIterativeDivider'],
      ReadyValidQueue() => moduleSourceAssets['ReadyValidQueue'],
      CountedQueue() => moduleSourceAssets['CountedQueue'],
      FramedResourceOwner() => moduleSourceAssets['FramedResourceOwner'],
      QueueBank() => moduleSourceAssets['QueueBank'],
      RamLifo() => moduleSourceAssets['RamLifo'],
      ReadyValidCountedQueue() => moduleSourceAssets['ReadyValidCountedQueue'],
      ReadyValidFramedResourceOwner() =>
        moduleSourceAssets['ReadyValidFramedResourceOwner'],
      ReadyValidQueueBank() => moduleSourceAssets['ReadyValidQueueBank'],
      ReadyValidRamLifo() => moduleSourceAssets['ReadyValidRamLifo'],
      ReadyValidRecoveryBarrier() =>
        moduleSourceAssets['ReadyValidRecoveryBarrier'],
      ReadyValidStorageQueue() => moduleSourceAssets['ReadyValidStorageQueue'],
      ReadyValidTokenBucket() => moduleSourceAssets['ReadyValidTokenBucket'],
      RecoveryBarrier() => moduleSourceAssets['RecoveryBarrier'],
      StorageQueue() => moduleSourceAssets['StorageQueue'],
      TokenBucket() => moduleSourceAssets['TokenBucket'],
      general.ParallelAssociativeMemory() ||
      ParallelAssociativeMemory() =>
        moduleSourceAssets['ParallelAssociativeMemory'],
      RecursiveModulePriorityEncoder() =>
        moduleSourceAssets['RecursiveModulePriorityEncoder'],
      RecursivePriorityEncoder() =>
        moduleSourceAssets['RecursivePriorityEncoder'],
      RegisterFile() => moduleSourceAssets['RegisterFile'],
      ReductionTree() => moduleSourceAssets['ReductionTree'],
      RippleCarryAdder() => moduleSourceAssets['RippleCarryAdder'],
      RotateLeft() => moduleSourceAssets['RotateLeft'],
      RotateLeftFixed() => moduleSourceAssets['RotateLeftFixed'],
      RotateRight() => moduleSourceAssets['RotateRight'],
      RotateRightFixed() => moduleSourceAssets['RotateRightFixed'],
      RotateRoundRobinArbiter() =>
        moduleSourceAssets['RotateRoundRobinArbiter'],
      RoundRobinReplacement() => moduleSourceAssets['RoundRobinReplacement'],
      // The catalog intentionally exposes this experimental controller.
      // ignore: experimental_member_use
      SerializedCache() => moduleSourceAssets['SerializedCache'],
      Serializer() => moduleSourceAssets['Serializer'],
      SetBits() => moduleSourceAssets['SetBits'],
      Synchronizer() => moduleSourceAssets['Synchronizer'],
      ThermometerToBinary() => moduleSourceAssets['ThermometerToBinary'],
      ShiftRegister() => moduleSourceAssets['ShiftRegister'],
      SignatureAnalyzer() => moduleSourceAssets['SignatureAnalyzer'],
      SignMagnitudeAdder() => moduleSourceAssets['SignMagnitudeAdder'],
      SignMagnitudeDualAdder() => moduleSourceAssets['SignMagnitudeDualAdder'],
      SignedShifter() => moduleSourceAssets['SignedShifter'],
      SparseToDense() => moduleSourceAssets['SparseToDense'],
      general.SpiMain() || SpiMain() => moduleSourceAssets['SpiMain'],
      general.SpiSub() || SpiSub() => moduleSourceAssets['SpiSub'],
      Sum() => moduleSourceAssets['Sum'],
      ToggleGate() => moduleSourceAssets['ToggleGate'],
      TreeOneHotToBinary() => moduleSourceAssets['TreeOneHotToBinary'],
      TreePseudoLruReplacement() =>
        moduleSourceAssets['TreePseudoLruReplacement'],
      WithSet() => moduleSourceAssets['WithSet'],
      ValidOnlyCarrySaveMultiplier() =>
        moduleSourceAssets['ValidOnlyCarrySaveMultiplier'],
      XnorPopcount() => moduleSourceAssets['XnorPopcount'],
      XorPopcount() => moduleSourceAssets['XorPopcount'],
      MixedPrecisionDotProduct() =>
        moduleSourceAssets['MixedPrecisionDotProduct'],
      VectorReduce() => moduleSourceAssets['VectorReduce'],
      GroupScaleApply() => moduleSourceAssets['GroupScaleApply'],
      FixedPointApproximation() =>
        moduleSourceAssets['FixedPointApproximation'],
      OnlineSoftmaxMerge() ||
      OnlineSoftmaxUpdate() =>
        moduleSourceAssets['OnlineSoftmaxMerge'],
      OnlineSoftmaxWeightedMerge() ||
      OnlineSoftmaxWeightedUpdate() ||
      OnlineSoftmaxNormalize() =>
        moduleSourceAssets['OnlineSoftmaxWeightedMerge'],
      RmsNorm() => moduleSourceAssets['RmsNorm'],
      DynamicNumericNarrowing() =>
        moduleSourceAssets['DynamicNumericNarrowing'],
      FixedPointAttentionCore() ||
      FixedPointAttention() =>
        moduleSourceAssets['FixedPointAttention'],
      FixedPointAttentionRowCore() ||
      FixedPointAttentionRowEngine() =>
        moduleSourceAssets['FixedPointAttentionRowEngine'],
      ScratchpadFixedPointAttention() =>
        moduleSourceAssets['ScratchpadFixedPointAttention'],
      TensorScratchpadCore() ||
      TensorScratchpad() =>
        moduleSourceAssets['TensorScratchpad'],
      TensorMaskedSramBank() => moduleSourceAssets['TensorMaskedSramBank'],
      TensorAccumulatingMemoryBank() ||
      ReadyValidTensorAccumulatingMemoryBank() =>
        moduleSourceAssets['TensorAccumulatingMemoryBank'],
      TensorTileTranspose() ||
      TensorTileTiler() ||
      TensorTileUntiler() =>
        moduleSourceAssets['TensorTileTranspose'],
      SystolicMatrixTranspose() =>
        moduleSourceAssets['SystolicMatrixTranspose'],
      ReadyValidTensorTileTiler() ||
      ReadyValidTensorTileUntiler() =>
        moduleSourceAssets['ReadyValidTensorTileTiler'],
      TensorTileMulticastCore() =>
        moduleSourceAssets['TensorTileMulticastCore'],
      GroupedQueryAttentionTileDistributor() =>
        moduleSourceAssets['GroupedQueryAttentionTileDistributor'],
      TensorStridedAddress() => moduleSourceAssets['TensorStridedAddress'],
      TensorStridedAddressGeneratorCore() ||
      TensorStridedAddressGenerator() =>
        moduleSourceAssets['TensorStridedAddressGenerator'],
      TensorTileIterator() => moduleSourceAssets['TensorTileIterator'],
      PoolingWindowSequencer() => moduleSourceAssets['PoolingWindowSequencer'],
      TensorDmaEngine() => moduleSourceAssets['TensorDmaEngine'],
      ReadyValidFramedLaneCompactor() =>
        moduleSourceAssets['ReadyValidFramedLaneCompactor'],
      ReadyValidIndexPool() => moduleSourceAssets['ReadyValidIndexPool'],
      ReadyValidTagAllocator() => moduleSourceAssets['ReadyValidTagAllocator'],
      ReadyValidTagTranslator() =>
        moduleSourceAssets['ReadyValidTagTranslator'],
      ReadyValidTaggedCompletionBuffer() =>
        moduleSourceAssets['ReadyValidTaggedCompletionBuffer'],
      ReadyValidRetirementSelector() =>
        moduleSourceAssets['ReadyValidRetirementSelector'],
      ReadyValidIssueQueue() => moduleSourceAssets['ReadyValidIssueQueue'],
      DependencyTracker() => moduleSourceAssets['DependencyTracker'],
      AgeMatrixTracker() => moduleSourceAssets['AgeMatrixTracker'],
      AgeMatrixSelector() => moduleSourceAssets['AgeMatrixSelector'],
      WrappingAgeSelector() => moduleSourceAssets['WrappingAgeSelector'],
      ReadyValidResourceClassifier() =>
        moduleSourceAssets['ReadyValidResourceClassifier'],
      ReadyValidResourceTracker() =>
        moduleSourceAssets['ReadyValidResourceTracker'],
      MemoryAddressMatcher() => moduleSourceAssets['MemoryAddressMatcher'],
      StoreForwardSelector() => moduleSourceAssets['StoreForwardSelector'],
      OlderStoreMaskTracker() => moduleSourceAssets['OlderStoreMaskTracker'],
      MemoryViolationDetector() =>
        moduleSourceAssets['MemoryViolationDetector'],
      ReadyValidTaggedReplayBuffer() =>
        moduleSourceAssets['ReadyValidTaggedReplayBuffer'],
      RenameMap() => moduleSourceAssets['RenameMap'],
      RenameCheckpointBank() => moduleSourceAssets['RenameCheckpointBank'],
      ReadyValidRenameUndoLog() =>
        moduleSourceAssets['ReadyValidRenameUndoLog'],
      SpeculationTagManager() => moduleSourceAssets['SpeculationTagManager'],
      TagGenerationTracker() => moduleSourceAssets['TagGenerationTracker'],
      ReadyValidRecoverySequencer() =>
        moduleSourceAssets['ReadyValidRecoverySequencer'],
      Scoreboard() => moduleSourceAssets['Scoreboard'],
      TaggedLifecycleTracker() => moduleSourceAssets['TaggedLifecycleTracker'],
      general.AssociativeMatcher() => moduleSourceAssets['AssociativeMatcher'],
      general.AssociativeMatchSelector() ||
      // The index-only configuration uses the compatibility selector.
      AssociativeMatchSelector() =>
        moduleSourceAssets['AssociativeMatchSelector'],
      CombinationalTaggedStateTable() =>
        moduleSourceAssets['CombinationalTaggedStateTable'],
      TaggedStateTable() => moduleSourceAssets['TaggedStateTable'],
      CombinationalMissStatusTable() =>
        moduleSourceAssets['CombinationalMissStatusTable'],
      MissStatusTable() => moduleSourceAssets['MissStatusTable'],
      _ when InferredSramConfigurator.isConfiguredModule(module) =>
        moduleSourceAssets['InferredSram'],
      _ => null,
    };

/// Converts a logical ROHD source path to its Flutter asset-bundle key.
String bundledSourceAssetPath(String sourceAsset) => 'assets/$sourceAsset';
