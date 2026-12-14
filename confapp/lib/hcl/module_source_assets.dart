// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// module_source_assets.dart
// GENERATED FILE - do not edit by hand.
// Regenerate with: dart confapp/tool/generate_module_source_assets.dart
//
// Maps configurable modules to bundled ROHD source assets.

// Generated switch matches deprecated and experimental modules as well.
// ignore_for_file: deprecated_member_use, experimental_member_use, lines_longer_than_80_chars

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
  'AbsoluteValue': 'rohd_src/arithmetic/normalization/absolute_value.dart',
  'Accumulator': 'rohd_src/arithmetic/accumulation/accumulator.dart',
  'AgeMatrixSelector':
      'rohd_src/flow_control/tagged/scheduling/age_selectors.dart',
  'AgeMatrixTracker':
      'rohd_src/flow_control/tagged/scheduling/age_matrix_tracker.dart',
  'ApbAddressDecoder':
      'rohd_src/interfaces/amba/endpoints/apb_address_decoder.dart',
  'ApbCsrCompleter':
      'rohd_src/interfaces/amba/endpoints/apb_csr_completer.dart',
  'ApbParityChecker': 'rohd_src/interfaces/amba/apb_parity.dart',
  'ApbParityGenerator': 'rohd_src/interfaces/amba/apb_parity.dart',
  'AssociativeInvalidateMemory':
      'rohd_src/memory/associative/associative_invalidate_memory.dart',
  'AssociativeInvalidator':
      'rohd_src/memory/associative/associative_invalidator.dart',
  'AssociativeMatchSelector':
      'rohd_src/memory/associative/typed_associative_match_selector.dart',
  'AssociativeMatcher':
      'rohd_src/memory/associative/typed_associative_matcher.dart',
  'AsyncFifo': 'rohd_src/flow_control/storage/async_fifo.dart',
  'AtomicDispatchCoordinator':
      'rohd_src/flow_control/tagged/payloads/atomic_dispatch_coordinator.dart',
  'AxiStreamMeshEgressBridge':
      'rohd_src/interconnect/network_on_chip/packetization/axi_stream_network_interface.dart',
  'AxiStreamMeshIngressBridge':
      'rohd_src/interconnect/network_on_chip/packetization/axi_stream_network_interface.dart',
  'BankAddressMapper': 'rohd_src/memory/access/bank_address_mapper.dart',
  'BankedIndexPool':
      'rohd_src/flow_control/tagged/allocation/banked_index_pool_core.dart',
  'BankedSynchronousMemory':
      'rohd_src/memory/storage/banked_synchronous_memory.dart',
  'BchBerlekampMassey': 'rohd_src/error_control/bch/bch_berlekamp_massey.dart',
  'BchChienSearch': 'rohd_src/error_control/bch/bch_chien_search.dart',
  'BchCorrectionStage': 'rohd_src/error_control/bch/bch_correction_stage.dart',
  'BchEncoder': 'rohd_src/error_control/bch/bch_encoder.dart',
  'BchGeneralDecoder': 'rohd_src/error_control/bch/bch_general_decoder.dart',
  'BchGeneralPipelinedDecoder':
      'rohd_src/error_control/bch/bch_general_pipelined_decoder.dart',
  'BchIterativeEncoder':
      'rohd_src/error_control/bch/bch_iterative_encoder.dart',
  'BchSingleErrorDecoder':
      'rohd_src/error_control/bch/bch_single_error_decoder.dart',
  'BchSingleErrorPipelinedDecoder':
      'rohd_src/error_control/bch/bch_single_error_pipelined_decoder.dart',
  'BchSyndromeCalculator':
      'rohd_src/error_control/bch/bch_syndrome_calculator.dart',
  'BchTwoErrorDecoder': 'rohd_src/error_control/bch/bch_two_error_decoder.dart',
  'BchTwoErrorLocator': 'rohd_src/error_control/bch/bch_two_error_locator.dart',
  'BchTwoErrorPipelinedDecoder':
      'rohd_src/error_control/bch/bch_two_error_pipelined_decoder.dart',
  'BinaryLinearRecurrence':
      'rohd_src/binary_math/recurrence/binary_linear_recurrence.dart',
  'BinaryLinearTransform':
      'rohd_src/binary_math/algebra/binary_linear_transform.dart',
  'BinaryToGrayConverter': 'rohd_src/encodings/gray/binary_gray.dart',
  'BinaryToOneHot': 'rohd_src/encodings/one_hot/binary_to_one_hot.dart',
  'BinaryToThermometer': 'rohd_src/encodings/thermometer/thermometer_code.dart',
  'BipartiteArbiter':
      'rohd_src/flow_control/arbitration/bipartite_arbiter.dart',
  'BitonicSort': 'rohd_src/dataflow/ordering/sort.dart',
  'BitwiseMux': 'rohd_src/bit_operations/selection/bitwise_mux.dart',
  'BlockInterleaver': 'rohd_src/dataflow/layout/block_interleaver.dart',
  'BrentKung':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ByteMaskedStoreForwarder':
      'rohd_src/flow_control/tagged/memory/byte_masked_store_forwarder.dart',
  'Cache': 'rohd_src/memory/cache/cache.dart',
  'CacheMissRefillTable': 'rohd_src/memory/cache/cache_miss_refill_table.dart',
  'CacheModel': 'rohd_src/memory/cache/cache_model.dart',
  'CacheTransactionAdapter':
      'rohd_src/memory/cache/cache_transaction_adapter.dart',
  'CachedHeadSharedMultiQueueCore':
      'rohd_src/flow_control/tagged/allocation/parallel_head_shared_multi_queue_core.dart',
  'Cam': 'rohd_src/memory/associative/cam.dart',
  'CarrySaveMultiplier':
      'rohd_src/arithmetic/multiplication/carry_save_multiplier.dart',
  'CarrySelectCompoundAdder':
      'rohd_src/arithmetic/addition/compound_adder.dart',
  'CarrySelectOnesComplementCompoundAdder':
      'rohd_src/arithmetic/addition/compound_adder.dart',
  'CaseAssociativeMemory':
      'rohd_src/memory/associative/case_associative_memory.dart',
  'CaseOneHotToBinary':
      'rohd_src/encodings/one_hot/case_one_hot_to_binary.dart',
  'CeilDivide': 'rohd_src/arithmetic/division_and_roots/ceil_divide.dart',
  'CircularPointer': 'rohd_src/arithmetic/accumulation/circular_pointer.dart',
  'CircularWindowPayloadMemory':
      'rohd_src/memory/sequential/circular_window_payload_memory.dart',
  'ClockDivider': 'rohd_src/clocking/generation/clock_divider.dart',
  'ClockGate': 'rohd_src/clocking/gating/clock_gating.dart',
  'ColumnCompressor':
      'rohd_src/arithmetic/multiplication/column_compressor.dart',
  'CombinationalMissStatusTable':
      'rohd_src/memory/miss_status/combinational_miss_status_table.dart',
  'CombinationalTaggedStateTable':
      'rohd_src/memory/tagged_state/combinational_tagged_state_table.dart',
  'CompactedLaneRetentionBuffer':
      'rohd_src/flow_control/ready_valid/payloads/compacted_lane_retention_buffer.dart',
  'CompressionTreeDotProduct':
      'rohd_src/arithmetic/multiply_accumulate/dotproduct.dart',
  'CompressionTreeMultiplier':
      'rohd_src/arithmetic/multiplication/multiplier.dart',
  'CompressionTreeMultiplyAccumulate':
      'rohd_src/arithmetic/multiply_accumulate/multiply_accumulate.dart',
  'Compressor2': 'rohd_src/arithmetic/multiplication/column_compressor.dart',
  'Compressor3': 'rohd_src/arithmetic/multiplication/column_compressor.dart',
  'Compressor4': 'rohd_src/arithmetic/multiplication/column_compressor.dart',
  'ConservativeLoadStoreQueue':
      'rohd_src/flow_control/tagged/memory/conservative_load_store_queue_core.dart',
  'Count': 'rohd_src/bit_operations/population_count/count.dart',
  'CountLeadingZeros':
      'rohd_src/bit_operations/search/count_leading_trailing_zeros.dart',
  'CountTrailingZeros':
      'rohd_src/bit_operations/search/count_leading_trailing_zeros.dart',
  'CountedCreditCounter':
      'rohd_src/flow_control/credit/accounting/counted_credit_counter.dart',
  'CountedQueue': 'rohd_src/flow_control/control/counted_queue_core.dart',
  'Counter': 'rohd_src/arithmetic/accumulation/counter.dart',
  'CreditAsyncFifoBridge':
      'rohd_src/flow_control/credit/cdc/credit_async_fifo_bridge.dart',
  'CreditCarrySaveMultiplier':
      'rohd_src/flow_control/credit/adapters/credit_carry_save_multiplier.dart',
  'CreditCounter':
      'rohd_src/flow_control/credit/accounting/credit_counter.dart',
  'CreditDeserializer':
      'rohd_src/dataflow/serialization/credit_deserializers.dart',
  'CreditFifo': 'rohd_src/flow_control/credit/queues/credit_fifo.dart',
  'CreditPolicyMux':
      'rohd_src/flow_control/credit/routing/credit_policy_mux.dart',
  'CreditReturnCoalescer':
      'rohd_src/flow_control/credit/accounting/credit_return_coalescer.dart',
  'CreditRoundRobinMux':
      'rohd_src/flow_control/credit/routing/credit_policy_mux.dart',
  'CreditSelectiveFork':
      'rohd_src/flow_control/credit/routing/credit_selective_fork.dart',
  'CreditSerializer': 'rohd_src/dataflow/serialization/credit_serializers.dart',
  'CreditToReadyValidAdapter':
      'rohd_src/flow_control/credit/adapters/credit_to_ready_valid_adapter.dart',
  'CreditToReadyValidDeserializer':
      'rohd_src/dataflow/serialization/credit_deserializers.dart',
  'CreditToReadyValidPolicyMux':
      'rohd_src/flow_control/credit/routing/mixed_policy_mux.dart',
  'CreditToReadyValidRoundRobinMux':
      'rohd_src/flow_control/credit/routing/mixed_policy_mux.dart',
  'CreditToReadyValidSelectiveFork':
      'rohd_src/flow_control/credit/routing/mixed_selective_fork.dart',
  'CreditToReadyValidSerializer':
      'rohd_src/dataflow/serialization/credit_serializers.dart',
  'Crossbar': 'rohd_src/flow_control/control/crossbar_core.dart',
  'CsrBlock': 'rohd_src/memory/csr/csr_block.dart',
  'CsrBlockModel': 'rohd_src/memory/csr/csr_block_factory.dart',
  'CsrTop': 'rohd_src/memory/csr/csr_top.dart',
  'DependencyTracker':
      'rohd_src/flow_control/tagged/scheduling/dependency_tracker.dart',
  'Deserializer': 'rohd_src/dataflow/serialization/deserializer.dart',
  'DimensionOrderedRouteComputer':
      'rohd_src/interconnect/network_on_chip/routing/dimension_ordered_route_computer.dart',
  'DotProductBase': 'rohd_src/arithmetic/multiply_accumulate/dotproduct.dart',
  'DynamicNumericNarrowing':
      'rohd_src/arithmetic/conversion/numeric_narrowing.dart',
  'EdgeDetector': 'rohd_src/clocking/event_detection/edge_detector.dart',
  'Exp2Approximation': 'rohd_src/inference/fixed_point_approximation.dart',
  'ExternalAssociativeMemory':
      'rohd_src/memory/associative/external_associative_memory.dart',
  'ExternalMultiPortSynchronousMemory':
      'rohd_src/memory/storage/external_multi_port_synchronous_memory.dart',
  'ExternalRegisterFile': 'rohd_src/memory/storage/external_register_file.dart',
  'ExternalSynchronousRam':
      'rohd_src/memory/storage/external_synchronous_ram.dart',
  'ExternalTrueDualPortSynchronousMemory':
      'rohd_src/memory/storage/external_true_dual_port_synchronous_memory.dart',
  'ExternallyAllocatedLoadStoreState':
      'rohd_src/flow_control/tagged/memory/externally_allocated_load_store_state_core.dart',
  'Extrema': 'rohd_src/dataflow/selection/extrema.dart',
  'Fifo': 'rohd_src/flow_control/storage/fifo.dart',
  'Find': 'rohd_src/bit_operations/search/find.dart',
  'FindPattern': 'rohd_src/bit_operations/search/find_pattern.dart',
  'FirstMatchPrefix': 'rohd_src/bit_operations/search/first_match_prefix.dart',
  'FixedLatencyTracker':
      'rohd_src/flow_control/control/fixed_latency_tracker.dart',
  'FixedPointAttention': 'rohd_src/inference/fixed_point_attention.dart',
  'FixedPointAttentionCore': 'rohd_src/inference/fixed_point_attention.dart',
  'FixedPointAttentionRowCore':
      'rohd_src/inference/fixed_point_attention_row_engine.dart',
  'FixedPointAttentionRowEngine':
      'rohd_src/inference/fixed_point_attention_row_engine.dart',
  'FixedPointSqrt': 'rohd_src/arithmetic/division_and_roots/fixed_sqrt.dart',
  'FixedPriorityCacheScheduler':
      'rohd_src/memory/cache/fixed_priority_cache_scheduler.dart',
  'FixedPriorityCacheSchedulerModel':
      'rohd_src/memory/cache/cache_scheduler_model.dart',
  'FixedToFloat': 'rohd_src/arithmetic/conversion/fixed_to_float.dart',
  'FlitWidthDownsizer':
      'rohd_src/interconnect/network_on_chip/packetization/flit_width_converter.dart',
  'FlitWidthUpsizer':
      'rohd_src/interconnect/network_on_chip/packetization/flit_width_converter.dart',
  'Float8ToFixed': 'rohd_src/arithmetic/conversion/float_to_fixed.dart',
  'FloatToFixed': 'rohd_src/arithmetic/conversion/float_to_fixed.dart',
  'FloatingPointAdderDualPath':
      'rohd_src/arithmetic/floating_point/floating_point_adder_dualpath.dart',
  'FloatingPointAdderSinglePath':
      'rohd_src/arithmetic/floating_point/floating_point_adder_singlepath.dart',
  'FloatingPointClassifier':
      'rohd_src/arithmetic/floating_point/floating_point_classification.dart',
  'FloatingPointComparator':
      'rohd_src/arithmetic/floating_point/floating_point_classification.dart',
  'FloatingPointConditionalSwap':
      'rohd_src/arithmetic/floating_point/floating_point_utilities.dart',
  'FloatingPointConverter':
      'rohd_src/arithmetic/floating_point/floating_point_converter.dart',
  'FloatingPointMultiplierSimple':
      'rohd_src/arithmetic/floating_point/floating_point_multiplier_simple.dart',
  'FloatingPointSort':
      'rohd_src/arithmetic/floating_point/floating_point_utilities.dart',
  'FloatingPointSortByExp':
      'rohd_src/arithmetic/floating_point/floating_point_utilities.dart',
  'FloatingPointSqrtSimple':
      'rohd_src/arithmetic/floating_point/floating_point_sqrt_simple.dart',
  'FramedResourceOwner':
      'rohd_src/flow_control/control/framed_resource_owner_core.dart',
  'FreeIndexQueue': 'rohd_src/memory/allocation/free_index_queue.dart',
  'FullAdder': 'rohd_src/arithmetic/addition/adder.dart',
  'GatedCounter': 'rohd_src/arithmetic/accumulation/gated_counter.dart',
  'GeneralDotProduct':
      'rohd_src/arithmetic/multiply_accumulate/dotproduct.dart',
  'GenerationTaggedReferenceValidator':
      'rohd_src/flow_control/tagged/recovery/generation_tagged_reference.dart',
  'GenerationalTagObservationBridge':
      'rohd_src/flow_control/tagged/recovery/generational_tag_observation_bridge.dart',
  'GenericMultiplyAccumulate':
      'rohd_src/arithmetic/multiply_accumulate/multiply_accumulate.dart',
  'GfConstantMultiplier':
      'rohd_src/arithmetic/finite_field/gf_constant_multiplier.dart',
  'GfInverse': 'rohd_src/arithmetic/finite_field/gf_inverse.dart',
  'GfPolynomialEvaluator':
      'rohd_src/arithmetic/finite_field/gf_polynomial_evaluator.dart',
  'GrayCumulativeCreditCdc':
      'rohd_src/flow_control/credit/cdc/gray_cumulative_credit_cdc.dart',
  'GrayToBinaryConverter': 'rohd_src/encodings/gray/binary_gray.dart',
  'GroupScaleApply': 'rohd_src/inference/group_scale_apply.dart',
  'GroupedBipartiteArbiter':
      'rohd_src/flow_control/arbitration/grouped_bipartite_arbiter.dart',
  'GroupedCompletionTracker':
      'rohd_src/flow_control/tagged/completion/grouped_completion_tracker_core.dart',
  'GroupedParityReceiver':
      'rohd_src/error_control/protection/grouped_parity.dart',
  'GroupedParityTransmitter':
      'rohd_src/error_control/protection/grouped_parity.dart',
  'GroupedQueryAttentionTileDistributor':
      'rohd_src/inference/grouped_query_attention_distribution.dart',
  'HammingEccReceiver': 'rohd_src/error_control/protection/ecc.dart',
  'HammingEccTransmitter': 'rohd_src/error_control/protection/ecc.dart',
  'HeadMetadataCache': 'rohd_src/memory/cache/head_metadata_cache.dart',
  'HsiaoEccReceiver': 'rohd_src/error_control/protection/hsiao_ecc.dart',
  'HsiaoEccTransmitter': 'rohd_src/error_control/protection/hsiao_ecc.dart',
  'InFlightWindowCore':
      'rohd_src/flow_control/control/in_flight_window_core.dart',
  'InOrderWriteCoalescingBuffer':
      'rohd_src/memory/access/in_order_write_coalescing_buffer.dart',
  'IndexedMemoryWriteBypass':
      'rohd_src/memory/access/indexed_memory_write_bypass.dart',
  'IndexedRecoveryEventDecorator':
      'rohd_src/flow_control/tagged/recovery/indexed_recovery_event_decorator.dart',
  'InferredSram': 'rohd_src/memory/storage/inferred_sram.dart',
  'InvalidatingAssociativeCache':
      'rohd_src/memory/cache/invalidating_associative_cache.dart',
  'IterativeBipartiteArbiter':
      'rohd_src/flow_control/arbitration/iterative_bipartite_arbiter.dart',
  'IterativeDividerEngine':
      'rohd_src/arithmetic/division_and_roots/iterative_divider_engine.dart',
  'KoggeStone':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'KvCacheBlockTable': 'rohd_src/memory/cache/kv_cache_block_table_core.dart',
  'LaneCompactor': 'rohd_src/dataflow/layout/lane_compactor.dart',
  'LaneReliabilitySummary':
      'rohd_src/error_control/protection/lane_reliability.dart',
  'LdpcEncoder': 'rohd_src/error_control/ldpc/ldpc_encoder.dart',
  'LdpcMinSumCheckNode':
      'rohd_src/error_control/ldpc/ldpc_min_sum_check_node.dart',
  'LdpcMinSumDecoder': 'rohd_src/error_control/ldpc/ldpc_min_sum_decoder.dart',
  'LdpcSyndromeCalculator':
      'rohd_src/error_control/ldpc/ldpc_syndrome_calculator.dart',
  'LeadingDigitAnticipate':
      'rohd_src/arithmetic/normalization/leading_digit_anticipate.dart',
  'LeadingZeroAnticipate':
      'rohd_src/arithmetic/normalization/leading_digit_anticipate.dart',
  'LeadingZeroAnticipateCarry':
      'rohd_src/arithmetic/normalization/leading_digit_anticipate.dart',
  'Lfsr': 'rohd_src/binary_math/recurrence/lfsr.dart',
  'Lifo': 'rohd_src/flow_control/storage/lifo.dart',
  'LoadStoreQueuePolicy':
      'rohd_src/flow_control/tagged/memory/load_store_queue_policy.dart',
  'Log2Ceil': 'rohd_src/arithmetic/log2_ceil.dart',
  'LookaheadRouteComputer':
      'rohd_src/interconnect/network_on_chip/routing/mesh_route_computer.dart',
  'Majority': 'rohd_src/bit_operations/population_count/majority.dart',
  'MaskRoundRobinArbiter':
      'rohd_src/flow_control/arbitration/mask_round_robin_arbiter.dart',
  'MemoryAddressMatcher':
      'rohd_src/flow_control/tagged/memory/memory_address_matcher.dart',
  'MemoryBankAdmission': 'rohd_src/memory/access/memory_bank_admission.dart',
  'MemoryIndexAllocator':
      'rohd_src/memory/allocation/memory_index_allocator.dart',
  'MemoryModel': 'rohd_src/models/memory/memory_model.dart',
  'MemoryPortArbiter': 'rohd_src/memory/access/memory_port_arbiter.dart',
  'MemoryReadResponseBuffer':
      'rohd_src/memory/access/memory_read_response_buffer.dart',
  'MemoryViolationDetector':
      'rohd_src/flow_control/tagged/memory/memory_violation_detector.dart',
  'MeshNetwork':
      'rohd_src/interconnect/network_on_chip/topologies/mesh_network.dart',
  'MeshRouteCandidateComputer':
      'rohd_src/interconnect/network_on_chip/routing/mesh_route_computer.dart',
  'MeshRouter':
      'rohd_src/interconnect/network_on_chip/routers/mesh_router.dart',
  'MinimumAndSecondMinimum':
      'rohd_src/dataflow/selection/minimum_and_second_minimum.dart',
  'MissStatusTable': 'rohd_src/memory/miss_status/miss_status_table.dart',
  'MissStatusTableController':
      'rohd_src/memory/miss_status/miss_status_table_controller.dart',
  'MixedPrecisionDotProduct':
      'rohd_src/inference/mixed_precision_dot_product.dart',
  'ModuloCreditTracker':
      'rohd_src/flow_control/credit/accounting/modulo_credit_tracker.dart',
  'MultiAgeMatrixTracker':
      'rohd_src/flow_control/tagged/scheduling/multi_age_matrix_tracker.dart',
  'MultiCycleDivider': 'rohd_src/arithmetic/division_and_roots/divider.dart',
  'MultiIndexPool':
      'rohd_src/flow_control/tagged/allocation/multi_index_pool_core.dart',
  'MultiIssueQueue':
      'rohd_src/flow_control/tagged/scheduling/multi_issue_queue_core.dart',
  'MultiMetadataTable':
      'rohd_src/flow_control/tagged/state/multi_metadata_table_core.dart',
  'MultiPoolCreditAdmissionController':
      'rohd_src/flow_control/credit/control/multi_pool_credit_admission_controller.dart',
  'MultiPoolCreditAsyncFifoBridge':
      'rohd_src/flow_control/credit/cdc/multi_pool_credit_async_fifo_bridge.dart',
  'MultiPoolCreditToReadyValidAdapter':
      'rohd_src/flow_control/credit/adapters/multi_pool_credit_to_ready_valid_adapter.dart',
  'MultiPoolLaneAllocationPlan':
      'rohd_src/flow_control/tagged/allocation/multi_pool_lane_allocation_plan.dart',
  'MultiPortCache': 'rohd_src/memory/cache/cache.dart',
  'MultiPortSynchronousMemory':
      'rohd_src/memory/storage/multi_port_synchronous_memory.dart',
  'MultiRetirementSelector':
      'rohd_src/flow_control/tagged/completion/multi_retirement_selector_core.dart',
  'MultiScoreboard':
      'rohd_src/flow_control/tagged/state/multi_scoreboard_core.dart',
  'MultiTagGenerationTracker':
      'rohd_src/flow_control/tagged/recovery/multi_tag_generation_tracker.dart',
  'NativeAdder': 'rohd_src/arithmetic/addition/adder.dart',
  'NativeMultiplier': 'rohd_src/arithmetic/multiplication/multiplier.dart',
  'NocDepacketizer':
      'rohd_src/interconnect/network_on_chip/packetization/noc_packetizer.dart',
  'NocPacketizer':
      'rohd_src/interconnect/network_on_chip/packetization/noc_packetizer.dart',
  'NonblockingCache': 'rohd_src/memory/cache/nonblocking_cache.dart',
  'NumericNarrowing': 'rohd_src/arithmetic/conversion/numeric_narrowing.dart',
  'OlderStoreMaskTracker':
      'rohd_src/flow_control/tagged/memory/older_store_mask_tracker.dart',
  'OneHotMux': 'rohd_src/bit_operations/selection/one_hot_mux.dart',
  'OnesComplementAdder':
      'rohd_src/arithmetic/addition/ones_complement_adder.dart',
  'OnlineSoftmaxMerge': 'rohd_src/inference/online_softmax_state.dart',
  'OnlineSoftmaxNormalize':
      'rohd_src/inference/online_softmax_weighted_state.dart',
  'OnlineSoftmaxUpdate': 'rohd_src/inference/online_softmax_state.dart',
  'OnlineSoftmaxWeightedMerge':
      'rohd_src/inference/online_softmax_weighted_state.dart',
  'OnlineSoftmaxWeightedUpdate':
      'rohd_src/inference/online_softmax_weighted_state.dart',
  'OrderedBipartiteCapacityArbiter':
      'rohd_src/flow_control/arbitration/ordered_bipartite_capacity_arbiter.dart',
  'OutOfOrderMemoryRecoveryEpochGuard':
      'rohd_src/flow_control/tagged/memory/ooo_memory_transport.dart',
  'OutOfOrderMemoryReplayReferenceRelease':
      'rohd_src/flow_control/tagged/memory/ooo_memory_transport.dart',
  'OutOfOrderMemoryTransportBoundary':
      'rohd_src/flow_control/tagged/memory/ooo_memory_transport.dart',
  'OutstandingRequestLimiter':
      'rohd_src/memory/access/outstanding_request_limiter.dart',
  'PackedLanePacker': 'rohd_src/dataflow/layout/packed_lane_packer.dart',
  'PackedLaneUnpacker': 'rohd_src/dataflow/layout/packed_lane_unpacker.dart',
  'Pad': 'rohd_src/bit_operations/shifting/pad.dart',
  'ParallelAssociativeMemory':
      'rohd_src/memory/associative/typed_parallel_associative_memory.dart',
  'ParallelAssociativeMemoryModel':
      'rohd_src/memory/associative/associative_model.dart',
  'ParallelCrc': 'rohd_src/error_control/crc/parallel_crc.dart',
  'ParallelLfsr': 'rohd_src/binary_math/recurrence/parallel_lfsr.dart',
  'ParallelPrefix':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParallelPrefixAdder':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParallelPrefixDecr':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParallelPrefixIncr':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParallelPrefixOrScan':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParallelPrefixPriorityEncoder':
      'rohd_src/encodings/priority/priority_encoder.dart',
  'ParallelPrefixPriorityFinder':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParallelPrefixScan':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'ParityReceiver': 'rohd_src/error_control/protection/parity.dart',
  'ParityTransmitter': 'rohd_src/error_control/protection/parity.dart',
  'PartialProduct':
      'rohd_src/arithmetic/multiplication/partial_product_generator.dart',
  'PhasedRecoveryCoordinator':
      'rohd_src/flow_control/tagged/recovery/phased_recovery_coordinator.dart',
  'PhysicalRegisterState':
      'rohd_src/flow_control/tagged/state/physical_register_state_core.dart',
  'PolicyArbiter': 'rohd_src/flow_control/arbitration/policy_arbiter.dart',
  'PolicyMuxCore': 'rohd_src/flow_control/control/policy_mux_core.dart',
  'PoolingWindowSequencer': 'rohd_src/inference/pooling_window_sequencer.dart',
  'PrbsChecker': 'rohd_src/binary_math/prbs/prbs_checker.dart',
  'PrbsGenerator': 'rohd_src/binary_math/prbs/prbs_generator.dart',
  'PreciseCommitEffectGate':
      'rohd_src/flow_control/tagged/completion/precise_commit.dart',
  'PreciseStoreCommitBoundary':
      'rohd_src/flow_control/tagged/completion/precise_commit.dart',
  'PrefetchedIndexPool':
      'rohd_src/flow_control/tagged/allocation/prefetched_index_pool_core.dart',
  'PriorityArbiter': 'rohd_src/flow_control/arbitration/priority_arbiter.dart',
  'PriorityMux': 'rohd_src/bit_operations/selection/typed_priority_mux.dart',
  'ProducerDependencyMatrix':
      'rohd_src/flow_control/tagged/scheduling/producer_dependency_matrix.dart',
  'ProtectedMemoryRmwController':
      'rohd_src/memory/protection/protected_memory_rmw_controller.dart',
  'ProtectedMemoryWriteMerger':
      'rohd_src/memory/protection/protected_memory_write_merger.dart',
  'ProtectedSynchronousMemory':
      'rohd_src/memory/protection/protected_synchronous_memory.dart',
  'QcLdpcBankedDecoderState':
      'rohd_src/error_control/ldpc/qc_ldpc_decoder_state.dart',
  'QcLdpcLayeredMinSumDecoder':
      'rohd_src/error_control/ldpc/qc_ldpc_layered_min_sum_decoder.dart',
  'QcLdpcMemoryLayeredMinSumDecoder':
      'rohd_src/error_control/ldpc/qc_ldpc_memory_layered_min_sum_decoder.dart',
  'QcLdpcTriangularEncoder':
      'rohd_src/error_control/ldpc/qc_ldpc_triangular_encoder.dart',
  'QueueBank': 'rohd_src/flow_control/control/queue_bank_core.dart',
  'RamLifo': 'rohd_src/flow_control/control/ram_lifo_core.dart',
  'ReadResponseTracker': 'rohd_src/memory/access/read_response_tracker.dart',
  'ReadThroughCache': 'rohd_src/memory/cache/read_through_cache.dart',
  'ReadyOnlyToReadyValidAdapter':
      'rohd_src/flow_control/ready_valid/adapters/valid_only_adapters.dart',
  'ReadyValidAssociativeInvalidator':
      'rohd_src/memory/associative/ready_valid_associative_invalidator.dart',
  'ReadyValidAsyncFifo':
      'rohd_src/flow_control/ready_valid/cdc/ready_valid_async_fifo.dart',
  'ReadyValidAtomicCommitBoundary':
      'rohd_src/flow_control/tagged/completion/ready_valid_atomic_commit_boundary.dart',
  'ReadyValidBankedIndexPool':
      'rohd_src/flow_control/tagged/allocation/ready_valid_banked_index_pool.dart',
  'ReadyValidBchEncoder': 'rohd_src/error_control/bch/bch_encoder.dart',
  'ReadyValidBchGeneralPipelinedDecoder':
      'rohd_src/error_control/bch/bch_general_pipelined_decoder.dart',
  'ReadyValidBchIterativeEncoder':
      'rohd_src/error_control/bch/bch_iterative_encoder.dart',
  'ReadyValidBchSingleErrorDecoder':
      'rohd_src/error_control/bch/ready_valid_bch_single_error_decoder.dart',
  'ReadyValidBchSingleErrorPipelinedDecoder':
      'rohd_src/error_control/bch/bch_single_error_pipelined_decoder.dart',
  'ReadyValidBchTwoErrorPipelinedDecoder':
      'rohd_src/error_control/bch/bch_two_error_pipelined_decoder.dart',
  'ReadyValidBlockInterleaver':
      'rohd_src/dataflow/layout/ready_valid_block_interleaver.dart',
  'ReadyValidBroadcastFork':
      'rohd_src/flow_control/ready_valid/routing/ready_valid_routing.dart',
  'ReadyValidBufferedMetadataAdapter':
      'rohd_src/flow_control/ready_valid/adapters/ready_valid_metadata_adapter.dart',
  'ReadyValidBufferedResponseRetirement':
      'rohd_src/flow_control/ready_valid/control/ready_valid_response_retirement.dart',
  'ReadyValidCachedHeadSharedMultiQueue':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_cached_head_shared_multi_queue.dart',
  'ReadyValidCarrySaveMultiplier':
      'rohd_src/arithmetic/multiplication/ready_valid_carry_save_multiplier.dart',
  'ReadyValidCodecEngineShell':
      'rohd_src/flow_control/ready_valid/adapters/ready_valid_codec.dart',
  'ReadyValidCompletionIdentityValidator':
      'rohd_src/flow_control/tagged/completion/ready_valid_completion_identity_validator.dart',
  'ReadyValidCompressedRetirementSelector':
      'rohd_src/flow_control/tagged/scheduling/compressed_order_window.dart',
  'ReadyValidConservativeLoadStoreQueue':
      'rohd_src/flow_control/tagged/memory/ready_valid_conservative_load_store_queue.dart',
  'ReadyValidCountedLaneWindow':
      'rohd_src/dataflow/serialization/ready_valid_counted_lane_window.dart',
  'ReadyValidCountedQueue':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_counted_queue.dart',
  'ReadyValidCountedSpeedupSwitch':
      'rohd_src/interconnect/switching/ready_valid_counted_speedup_switch.dart',
  'ReadyValidCreditGate':
      'rohd_src/flow_control/credit/adapters/ready_valid_credit_gate.dart',
  'ReadyValidCrossbar':
      'rohd_src/flow_control/ready_valid/routing/ready_valid_routing.dart',
  'ReadyValidDemux':
      'rohd_src/flow_control/ready_valid/routing/ready_valid_routing.dart',
  'ReadyValidDepacketizer':
      'rohd_src/dataflow/serialization/ready_valid_depacketizer.dart',
  'ReadyValidDeserializer':
      'rohd_src/dataflow/serialization/ready_valid_deserializer.dart',
  'ReadyValidElasticPipeline':
      'rohd_src/flow_control/ready_valid/buffers/ready_valid_pipeline.dart',
  'ReadyValidExternallyAllocatedLoadStoreState':
      'rohd_src/flow_control/tagged/memory/ready_valid_externally_allocated_load_store_state.dart',
  'ReadyValidFallThroughBuffer':
      'rohd_src/flow_control/ready_valid/buffers/ready_valid_fall_through_buffer.dart',
  'ReadyValidFifo':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_fifo.dart',
  'ReadyValidFifoIdTracker':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_fifo_id_tracker.dart',
  'ReadyValidFixedLatency':
      'rohd_src/flow_control/ready_valid/transport/ready_valid_fixed_latency.dart',
  'ReadyValidFlitWidthDownsizer':
      'rohd_src/interconnect/network_on_chip/packetization/flit_width_converter.dart',
  'ReadyValidFlitWidthUpsizer':
      'rohd_src/interconnect/network_on_chip/packetization/flit_width_converter.dart',
  'ReadyValidFragmenter':
      'rohd_src/dataflow/serialization/ready_valid_fragmenter.dart',
  'ReadyValidFrameLockingRoundRobinMux':
      'rohd_src/flow_control/ready_valid/routing/ready_valid_routing.dart',
  'ReadyValidFramePacker':
      'rohd_src/dataflow/serialization/ready_valid_width_adapter.dart',
  'ReadyValidFrameSwitch':
      'rohd_src/flow_control/ready_valid/routing/ready_valid_switch.dart',
  'ReadyValidFrameUnpacker':
      'rohd_src/dataflow/serialization/ready_valid_width_adapter.dart',
  'ReadyValidFramedLaneCompactor':
      'rohd_src/dataflow/layout/ready_valid_lane_compactor.dart',
  'ReadyValidFramedOffsetCountedLaneAligner':
      'rohd_src/dataflow/serialization/ready_valid_framed_offset_counted_lane_aligner.dart',
  'ReadyValidFramedResourceOwner':
      'rohd_src/flow_control/ready_valid/control/ready_valid_framed_resource_owner.dart',
  'ReadyValidFreeIndexQueue':
      'rohd_src/memory/allocation/free_index_queue.dart',
  'ReadyValidGroupedCompletionTracker':
      'rohd_src/flow_control/tagged/completion/grouped_completion_tracker.dart',
  'ReadyValidHammingEccAdapter':
      'rohd_src/error_control/protection/ready_valid_ecc_adapter.dart',
  'ReadyValidInOrderWriteCoalescingBuffer':
      'rohd_src/memory/access/ready_valid_in_order_write_coalescing_buffer.dart',
  'ReadyValidIndexPool':
      'rohd_src/flow_control/tagged/allocation/ready_valid_index_pool.dart',
  'ReadyValidIssueQueue':
      'rohd_src/flow_control/tagged/scheduling/ready_valid_issue_queue.dart',
  'ReadyValidIterativeDivider':
      'rohd_src/arithmetic/division_and_roots/ready_valid_iterative_divider.dart',
  'ReadyValidJoin':
      'rohd_src/flow_control/ready_valid/routing/ready_valid_routing.dart',
  'ReadyValidKvCacheBlockTable':
      'rohd_src/memory/cache/ready_valid_kv_cache_block_table.dart',
  'ReadyValidLaneCompactor':
      'rohd_src/dataflow/layout/ready_valid_lane_compactor.dart',
  'ReadyValidLaneTagAllocator':
      'rohd_src/flow_control/tagged/allocation/ready_valid_lane_tag_allocator.dart',
  'ReadyValidLdpcEncoder':
      'rohd_src/error_control/ldpc/ready_valid_ldpc_encoder.dart',
  'ReadyValidLdpcMinSumDecoder':
      'rohd_src/error_control/ldpc/ldpc_min_sum_decoder.dart',
  'ReadyValidLifo':
      'rohd_src/flow_control/ready_valid/stacks/ready_valid_lifo.dart',
  'ReadyValidLoadStoreIssueBoundary':
      'rohd_src/flow_control/tagged/memory/ready_valid_load_store_issue_boundary.dart',
  'ReadyValidMemoryIndexAllocator':
      'rohd_src/memory/allocation/memory_index_allocator.dart',
  'ReadyValidMemoryPortArbiter':
      'rohd_src/memory/access/memory_port_arbiter.dart',
  'ReadyValidMeshNetwork':
      'rohd_src/interconnect/network_on_chip/topologies/mesh_network.dart',
  'ReadyValidMeshRouter':
      'rohd_src/interconnect/network_on_chip/routers/ready_valid_mesh_router.dart',
  'ReadyValidMetadataAdapter':
      'rohd_src/flow_control/ready_valid/adapters/ready_valid_metadata_adapter.dart',
  'ReadyValidMultiIndexPool':
      'rohd_src/flow_control/tagged/allocation/ready_valid_multi_index_pool.dart',
  'ReadyValidMultiIssueQueue':
      'rohd_src/flow_control/tagged/scheduling/ready_valid_multi_issue_queue.dart',
  'ReadyValidMultiLifecycleTracker':
      'rohd_src/flow_control/tagged/state/ready_valid_multi_lifecycle_tracker.dart',
  'ReadyValidMultiMetadataTable':
      'rohd_src/flow_control/tagged/state/ready_valid_multi_metadata_table.dart',
  'ReadyValidMultiPoolCreditGate':
      'rohd_src/flow_control/credit/adapters/ready_valid_multi_pool_credit_gate.dart',
  'ReadyValidMultiResourceAllocationBoundary':
      'rohd_src/flow_control/tagged/allocation/ready_valid_multi_resource_allocation_boundary.dart',
  'ReadyValidMultiRetirementSelector':
      'rohd_src/flow_control/tagged/completion/ready_valid_multi_retirement_selector.dart',
  'ReadyValidMultiScoreboard':
      'rohd_src/flow_control/tagged/state/ready_valid_multi_scoreboard.dart',
  'ReadyValidMultiTaggedCompletionTable':
      'rohd_src/flow_control/tagged/completion/ready_valid_multi_tagged_completion_table.dart',
  'ReadyValidNocDepacketizer':
      'rohd_src/interconnect/network_on_chip/packetization/noc_packetizer.dart',
  'ReadyValidNocPacketizer':
      'rohd_src/interconnect/network_on_chip/packetization/noc_packetizer.dart',
  'ReadyValidOrderWindowRetirementAdapter':
      'rohd_src/flow_control/tagged/completion/ready_valid_order_window_retirement_adapter.dart',
  'ReadyValidOrderedChannelGate':
      'rohd_src/flow_control/ready_valid/control/ready_valid_ordered_channel_gate.dart',
  'ReadyValidOutstandingWindow':
      'rohd_src/flow_control/ready_valid/control/ready_valid_outstanding_window.dart',
  'ReadyValidPackedLaneHammingAdapter':
      'rohd_src/error_control/protection/ready_valid_ecc_adapter.dart',
  'ReadyValidPacketizer':
      'rohd_src/dataflow/serialization/ready_valid_packetizer.dart',
  'ReadyValidPhysicalRegisterState':
      'rohd_src/flow_control/tagged/state/ready_valid_physical_register_state.dart',
  'ReadyValidPolicyMux':
      'rohd_src/flow_control/ready_valid/routing/ready_valid_routing.dart',
  'ReadyValidPrefetchedIndexPool':
      'rohd_src/flow_control/tagged/allocation/ready_valid_prefetched_index_pool.dart',
  'ReadyValidPriorityMux':
      'rohd_src/flow_control/ready_valid/routing/ready_valid_routing.dart',
  'ReadyValidQcLdpcLayeredMinSumDecoder':
      'rohd_src/error_control/ldpc/qc_ldpc_layered_min_sum_decoder.dart',
  'ReadyValidQcLdpcMemoryLayeredMinSumDecoder':
      'rohd_src/error_control/ldpc/qc_ldpc_memory_layered_min_sum_decoder.dart',
  'ReadyValidQueue':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_queue.dart',
  'ReadyValidQueueBank':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_queue_bank.dart',
  'ReadyValidQuiesceGate':
      'rohd_src/flow_control/ready_valid/control/ready_valid_quiesce_gate.dart',
  'ReadyValidRamLifo':
      'rohd_src/flow_control/ready_valid/stacks/ready_valid_lifo.dart',
  'ReadyValidReassembler':
      'rohd_src/dataflow/serialization/ready_valid_reassembler.dart',
  'ReadyValidRecoverableVirtualChannelRouter':
      'rohd_src/interconnect/network_on_chip/routers/ready_valid_recoverable_virtual_channel_router.dart',
  'ReadyValidRecoveryBarrier':
      'rohd_src/flow_control/ready_valid/control/ready_valid_recovery_barrier.dart',
  'ReadyValidRecoveryContextLatch':
      'rohd_src/flow_control/tagged/recovery/ready_valid_recovery_context_latch.dart',
  'ReadyValidRecoverySequencer':
      'rohd_src/flow_control/tagged/recovery/ready_valid_recovery_sequencer.dart',
  'ReadyValidReedSolomonDecoder':
      'rohd_src/error_control/reed_solomon/ready_valid_reed_solomon_decoder.dart',
  'ReadyValidReedSolomonEccAdapter':
      'rohd_src/error_control/reed_solomon/ready_valid_reed_solomon_ecc_adapter.dart',
  'ReadyValidReedSolomonEncoder':
      'rohd_src/error_control/reed_solomon/ready_valid_reed_solomon_encoder.dart',
  'ReadyValidReedSolomonErasureDecoder':
      'rohd_src/error_control/reed_solomon/ready_valid_reed_solomon_erasure_decoder.dart',
  'ReadyValidRegister':
      'rohd_src/flow_control/ready_valid/buffers/ready_valid_register.dart',
  'ReadyValidRegisterSlice':
      'rohd_src/flow_control/ready_valid/buffers/ready_valid_register_slice.dart',
  'ReadyValidRenameUndoLog':
      'rohd_src/flow_control/tagged/recovery/ready_valid_rename_undo_log.dart',
  'ReadyValidRequestResponseFabric':
      'rohd_src/interconnect/request_response/ready_valid_request_response_fabric.dart',
  'ReadyValidRequestResponseRouter':
      'rohd_src/interconnect/request_response/ready_valid_request_response_router.dart',
  'ReadyValidResourceClassifier':
      'rohd_src/flow_control/tagged/scheduling/ready_valid_resource_classifier.dart',
  'ReadyValidResourceTracker':
      'rohd_src/flow_control/tagged/scheduling/ready_valid_resource_tracker.dart',
  'ReadyValidResponseRetirementGate':
      'rohd_src/flow_control/ready_valid/control/ready_valid_response_retirement.dart',
  'ReadyValidRetirementSelector':
      'rohd_src/flow_control/tagged/completion/ready_valid_retirement_selector.dart',
  'ReadyValidRewindableOrderWindow':
      'rohd_src/flow_control/tagged/payloads/ready_valid_rewindable_order_window.dart',
  'ReadyValidRingNetwork':
      'rohd_src/interconnect/network_on_chip/topologies/ring_network.dart',
  'ReadyValidRoundRobinMux':
      'rohd_src/flow_control/ready_valid/routing/ready_valid_routing.dart',
  'ReadyValidSelectiveFork':
      'rohd_src/flow_control/ready_valid/routing/ready_valid_routing.dart',
  'ReadyValidSerializer':
      'rohd_src/dataflow/serialization/ready_valid_serializer.dart',
  'ReadyValidSharedMultiQueue':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_shared_multi_queue.dart',
  'ReadyValidSkidBuffer':
      'rohd_src/flow_control/ready_valid/buffers/ready_valid_skid_buffer.dart',
  'ReadyValidStorageQueue':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_storage_queue.dart',
  'ReadyValidSwitch':
      'rohd_src/flow_control/ready_valid/routing/ready_valid_switch.dart',
  'ReadyValidSynchronousCachedHeadSharedMultiQueue':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_synchronous_cached_head_shared_multi_queue.dart',
  'ReadyValidSynchronousPrefetchedCountedQueue':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_synchronous_prefetched_counted_queue.dart',
  'ReadyValidSynchronousScanAssociativeMemory':
      'rohd_src/memory/associative/ready_valid_associative_memory.dart',
  'ReadyValidTagAllocator':
      'rohd_src/flow_control/tagged/allocation/ready_valid_tag_allocator.dart',
  'ReadyValidTagTranslator':
      'rohd_src/flow_control/tagged/allocation/ready_valid_tag_translator.dart',
  'ReadyValidTaggedCompletionBuffer':
      'rohd_src/flow_control/tagged/completion/ready_valid_tagged_completion_buffer.dart',
  'ReadyValidTaggedJoin':
      'rohd_src/flow_control/tagged/completion/ready_valid_tagged_join.dart',
  'ReadyValidTaggedReplayBuffer':
      'rohd_src/flow_control/tagged/memory/ready_valid_tagged_replay_buffer.dart',
  'ReadyValidTensorAccumulatingMemoryBank':
      'rohd_src/inference/tensor_accumulating_memory_bank.dart',
  'ReadyValidTensorTileMulticast': 'rohd_src/inference/tensor_multicast.dart',
  'ReadyValidTensorTileTiler':
      'rohd_src/inference/tensor_layout_ready_valid.dart',
  'ReadyValidTensorTileTranspose':
      'rohd_src/inference/tensor_layout_ready_valid.dart',
  'ReadyValidTensorTileUntiler':
      'rohd_src/inference/tensor_layout_ready_valid.dart',
  'ReadyValidThermometerPopFifo':
      'rohd_src/flow_control/ready_valid/queues/ready_valid_thermometer_pop_fifo.dart',
  'ReadyValidToCreditAdapter':
      'rohd_src/flow_control/credit/adapters/ready_valid_to_credit_adapter.dart',
  'ReadyValidToCreditDeserializer':
      'rohd_src/dataflow/serialization/credit_deserializers.dart',
  'ReadyValidToCreditPolicyMux':
      'rohd_src/flow_control/credit/routing/mixed_policy_mux.dart',
  'ReadyValidToCreditRoundRobinMux':
      'rohd_src/flow_control/credit/routing/mixed_policy_mux.dart',
  'ReadyValidToCreditSelectiveFork':
      'rohd_src/flow_control/credit/routing/mixed_selective_fork.dart',
  'ReadyValidToCreditSerializer':
      'rohd_src/dataflow/serialization/credit_serializers.dart',
  'ReadyValidToValidOnlyAdapter':
      'rohd_src/flow_control/ready_valid/adapters/valid_only_adapters.dart',
  'ReadyValidTokenBucket':
      'rohd_src/flow_control/credit/adapters/ready_valid_token_bucket.dart',
  'ReadyValidTypedFramePacker':
      'rohd_src/dataflow/serialization/ready_valid_typed_frame_packer.dart',
  'ReadyValidVirtualChannelRecoveryEndpoint':
      'rohd_src/interconnect/network_on_chip/routers/ready_valid_virtual_channel_recovery_endpoint.dart',
  'ReadyValidVirtualChannelRouter':
      'rohd_src/interconnect/network_on_chip/routers/ready_valid_virtual_channel_router.dart',
  'ReadyValidVirtualOutputQueueSwitch':
      'rohd_src/interconnect/switching/ready_valid_virtual_output_queue_switch.dart',
  'ReciprocalApproximation':
      'rohd_src/inference/fixed_point_approximation.dart',
  'ReciprocalSqrtApproximation':
      'rohd_src/inference/fixed_point_approximation.dart',
  'RecoveryBarrier': 'rohd_src/flow_control/control/recovery_barrier_core.dart',
  'RecoveryParticipantAcknowledgmentBoundary':
      'rohd_src/flow_control/tagged/recovery/recovery_participant_acknowledgments.dart',
  'RecoveryParticipantBoundary':
      'rohd_src/flow_control/control/recovery_participant_boundary.dart',
  'RecursiveModulePriorityEncoder':
      'rohd_src/encodings/priority/priority_encoder.dart',
  'RecursiveModulePriorityEncoderNode':
      'rohd_src/encodings/priority/priority_encoder.dart',
  'RecursivePriorityEncoder':
      'rohd_src/encodings/priority/priority_encoder.dart',
  'ReductionTree': 'rohd_src/dataflow/reduction/reduction_tree.dart',
  'ReedSolomonBerlekampMassey':
      'rohd_src/error_control/reed_solomon/reed_solomon_berlekamp_massey.dart',
  'ReedSolomonChienSearch':
      'rohd_src/error_control/reed_solomon/reed_solomon_chien_search.dart',
  'ReedSolomonCombinedLocator':
      'rohd_src/error_control/reed_solomon/reed_solomon_combined_locator.dart',
  'ReedSolomonCorrection':
      'rohd_src/error_control/reed_solomon/reed_solomon_correction.dart',
  'ReedSolomonDecoder':
      'rohd_src/error_control/reed_solomon/reed_solomon_decoder.dart',
  'ReedSolomonEncoder':
      'rohd_src/error_control/reed_solomon/reed_solomon_encoder.dart',
  'ReedSolomonErasureDecoder':
      'rohd_src/error_control/reed_solomon/reed_solomon_erasure_decoder.dart',
  'ReedSolomonErasureLocator':
      'rohd_src/error_control/reed_solomon/reed_solomon_erasure_locator.dart',
  'ReedSolomonForneyMagnitude':
      'rohd_src/error_control/reed_solomon/reed_solomon_forney_magnitude.dart',
  'ReedSolomonModifiedSyndrome':
      'rohd_src/error_control/reed_solomon/reed_solomon_modified_syndrome.dart',
  'ReedSolomonSyndromeCalculator':
      'rohd_src/error_control/reed_solomon/reed_solomon_syndrome_calculator.dart',
  'ReferenceCountedAssociativeTable':
      'rohd_src/memory/associative/reference_counted_associative_table.dart',
  'RegisterFile': 'rohd_src/memory/storage/register_file.dart',
  'RegisteredGenerationalTagObservationBridge':
      'rohd_src/flow_control/tagged/recovery/registered_generational_tag_observation_bridge.dart',
  'RenameCheckpointBank':
      'rohd_src/flow_control/tagged/recovery/rename_checkpoint_bank.dart',
  'RenameMap': 'rohd_src/flow_control/tagged/recovery/rename_map.dart',
  'RenameUndoLog':
      'rohd_src/flow_control/tagged/recovery/rename_undo_log_core.dart',
  'ReplacementPolicyModel':
      'rohd_src/memory/replacement/replacement_policy_model.dart',
  'ReplacementReservations':
      'rohd_src/memory/replacement/replacement_reservations.dart',
  'RequestResponseFabric':
      'rohd_src/interconnect/request_response/request_response_fabric.dart',
  'RequestResponseRouter':
      'rohd_src/interconnect/request_response/request_response_router.dart',
  'ResourceSelectionEncoder':
      'rohd_src/flow_control/tagged/scheduling/resource_selection_encoder.dart',
  'RetirementSelector':
      'rohd_src/flow_control/tagged/completion/retirement_selector_core.dart',
  'RewindableOrderWindow':
      'rohd_src/flow_control/tagged/payloads/rewindable_order_window_core.dart',
  'RingNetwork':
      'rohd_src/interconnect/network_on_chip/topologies/ring_network.dart',
  'RingRouteComputer':
      'rohd_src/interconnect/network_on_chip/routing/ring_route_computer.dart',
  'RingRouter':
      'rohd_src/interconnect/network_on_chip/topologies/ring_network.dart',
  'Ripple':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'RippleCarryAdder': 'rohd_src/arithmetic/addition/ripple_carry_adder.dart',
  'RmsNorm': 'rohd_src/inference/rms_norm.dart',
  'RotateLeft': 'rohd_src/bit_operations/shifting/rotate.dart',
  'RotateLeftFixed': 'rohd_src/bit_operations/shifting/rotate.dart',
  'RotateRight': 'rohd_src/bit_operations/shifting/rotate.dart',
  'RotateRightFixed': 'rohd_src/bit_operations/shifting/rotate.dart',
  'RotateRoundRobinArbiter':
      'rohd_src/flow_control/arbitration/rotate_round_robin_arbiter.dart',
  'RoundRobinReplacement':
      'rohd_src/memory/replacement/round_robin_replacement.dart',
  'RoundRobinSharedPoolAdapter':
      'rohd_src/flow_control/credit/adapters/round_robin_shared_pool_adapter.dart',
  'ScheduledCountedLaneWindow':
      'rohd_src/dataflow/serialization/scheduled_counted_lane_window.dart',
  'ScheduledDeserializerCore':
      'rohd_src/dataflow/serialization/scheduled_deserializer_core.dart',
  'ScheduledDeserializerEngine':
      'rohd_src/dataflow/serialization/scheduled_deserializer_engine.dart',
  'ScheduledFragmenterEngine':
      'rohd_src/dataflow/serialization/scheduled_fragmenter_engine.dart',
  'ScheduledFrameUnpacker':
      'rohd_src/dataflow/serialization/scheduled_frame_unpacker.dart',
  'ScheduledFramedLaneAligner':
      'rohd_src/dataflow/serialization/scheduled_framed_lane_aligner.dart',
  'ScheduledLaneCompactor':
      'rohd_src/dataflow/layout/scheduled_lane_compactor.dart',
  'ScheduledPermutationEngine':
      'rohd_src/dataflow/layout/scheduled_permutation_engine.dart',
  'ScheduledReassemblerEngine':
      'rohd_src/dataflow/serialization/scheduled_reassembler_engine.dart',
  'ScheduledSerializerCore':
      'rohd_src/dataflow/serialization/scheduled_serializer_core.dart',
  'ScheduledSerializerEngine':
      'rohd_src/dataflow/serialization/scheduled_serializer_engine.dart',
  'ScheduledTypedFramePacker':
      'rohd_src/dataflow/serialization/scheduled_typed_frame_packer.dart',
  'Scoreboard': 'rohd_src/flow_control/tagged/state/scoreboard.dart',
  'ScratchpadFixedPointAttention':
      'rohd_src/inference/scratchpad_fixed_point_attention.dart',
  'SelectablePermutation':
      'rohd_src/dataflow/layout/selectable_permutation.dart',
  'SelectiveForkCore': 'rohd_src/flow_control/control/selective_fork_core.dart',
  'SerialCrc': 'rohd_src/error_control/crc/serial_crc.dart',
  'SerialLfsr': 'rohd_src/binary_math/recurrence/serial_lfsr.dart',
  'SerializedCache': 'rohd_src/memory/cache/serialized_cache.dart',
  'Serializer': 'rohd_src/dataflow/serialization/serializer.dart',
  'SetAssociativeCacheSidecars':
      'rohd_src/memory/cache/set_associative_cache_sidecars.dart',
  'SetBits': 'rohd_src/bit_operations/shifting/set_bits.dart',
  'SharedMultiQueueCore':
      'rohd_src/flow_control/tagged/allocation/shared_multi_queue_core.dart',
  'SharedPoolCreditAsyncFifoBridge':
      'rohd_src/flow_control/credit/cdc/shared_pool_credit_async_fifo_bridge.dart',
  'SharedPoolCreditToReadyValidAdapter':
      'rohd_src/flow_control/credit/adapters/shared_pool_credit_to_ready_valid_adapter.dart',
  'SharedStorageChannelTracking':
      'rohd_src/flow_control/storage/shared_storage_channel_tracking.dart',
  'SharedStorageQueue':
      'rohd_src/flow_control/storage/shared_storage_queue.dart',
  'ShiftRegister': 'rohd_src/memory/sequential/shift_register.dart',
  'SignMagnitudeAdder':
      'rohd_src/arithmetic/addition/sign_magnitude_adder.dart',
  'SignMagnitudeDualAdder':
      'rohd_src/arithmetic/addition/sign_magnitude_adder.dart',
  'SignatureAnalyzer':
      'rohd_src/binary_math/recurrence/signature_analyzer.dart',
  'SignedShifter': 'rohd_src/bit_operations/shifting/signed_shifter.dart',
  'SingleEntryMemoryReadResponseBuffer':
      'rohd_src/memory/access/single_entry_memory_read_response_buffer.dart',
  'Sklansky':
      'rohd_src/arithmetic/prefix_networks/parallel_prefix_operations.dart',
  'SlidingWindow': 'rohd_src/memory/sequential/sliding_window.dart',
  'SparseToDense': 'rohd_src/bit_operations/selection/sparse_to_dense.dart',
  'SpeculationTagManager':
      'rohd_src/flow_control/tagged/recovery/speculation_tag_manager.dart',
  'SpiMain': 'rohd_src/interfaces/spi/endpoints/typed_spi_main.dart',
  'SpiSub': 'rohd_src/interfaces/spi/endpoints/typed_spi_sub.dart',
  'StaticPermutation': 'rohd_src/dataflow/layout/static_permutation.dart',
  'StorageLdpcPageDecoderAssembler':
      'rohd_src/error_control/ldpc/storage_ldpc_page.dart',
  'StorageLdpcPageEncoder':
      'rohd_src/error_control/ldpc/storage_ldpc_page.dart',
  'StorageLdpcReliabilityMonitor':
      'rohd_src/error_control/ldpc/storage_ldpc_reliability_monitor.dart',
  'StorageLdpcRetryController':
      'rohd_src/error_control/ldpc/storage_ldpc_retry_controller.dart',
  'StorageQueue': 'rohd_src/flow_control/control/storage_queue_core.dart',
  'StoreForwardSelector':
      'rohd_src/flow_control/tagged/memory/store_forward_selector.dart',
  'StoreSetPredictor':
      'rohd_src/flow_control/tagged/memory/store_set_predictor.dart',
  'SubwordAccess': 'rohd_src/memory/access/subword_access.dart',
  'Sum': 'rohd_src/arithmetic/accumulation/sum.dart',
  'Switch': 'rohd_src/flow_control/control/switch_core.dart',
  'Synchronizer': 'rohd_src/clocking/cdc/synchronizer.dart',
  'SynchronousAssociativeMemoryModel':
      'rohd_src/memory/associative/synchronous_associative_memory_model.dart',
  'SynchronousParallelAssociativeMemory':
      'rohd_src/memory/associative/synchronous_parallel_associative_memory.dart',
  'SynchronousReadOnlyMemory':
      'rohd_src/memory/storage/synchronous_read_only_memory.dart',
  'SynchronousRegisterFile':
      'rohd_src/memory/contracts/synchronous_memory.dart',
  'SynchronousScanAssociativeMemory':
      'rohd_src/memory/associative/scheduled_associative_memory.dart',
  'SystolicMatrixTranspose':
      'rohd_src/dataflow/layout/systolic_matrix_transpose.dart',
  'TableRouteComputer':
      'rohd_src/interconnect/network_on_chip/routing/table_route_computer.dart',
  'TagGenerationTracker':
      'rohd_src/flow_control/tagged/recovery/tag_generation_tracker.dart',
  'TaggedCompletionBuffer':
      'rohd_src/flow_control/tagged/completion/tagged_completion_buffer_core.dart',
  'TaggedLifecycleTracker':
      'rohd_src/flow_control/tagged/state/tagged_lifecycle_tracker.dart',
  'TaggedReplayBuffer':
      'rohd_src/flow_control/tagged/memory/tagged_replay_buffer_core.dart',
  'TaggedStateTable': 'rohd_src/memory/tagged_state/tagged_state_table.dart',
  'TappedDelayLine': 'rohd_src/memory/sequential/tapped_delay_line.dart',
  'TensorAccumulatingMemoryBank':
      'rohd_src/inference/tensor_accumulating_memory_bank.dart',
  'TensorDmaEngine': 'rohd_src/inference/tensor_dma.dart',
  'TensorMaskedSramBank': 'rohd_src/inference/tensor_masked_sram_bank.dart',
  'TensorScratchpad': 'rohd_src/inference/tensor_scratchpad.dart',
  'TensorScratchpadCore': 'rohd_src/inference/tensor_scratchpad.dart',
  'TensorStridedAddress': 'rohd_src/inference/tensor_strided_address.dart',
  'TensorStridedAddressGenerator':
      'rohd_src/inference/tensor_strided_address_generator.dart',
  'TensorStridedAddressGeneratorCore':
      'rohd_src/inference/tensor_strided_address_generator.dart',
  'TensorTileIterator': 'rohd_src/inference/tensor_tile_iterator.dart',
  'TensorTileMulticastCore': 'rohd_src/inference/tensor_multicast.dart',
  'TensorTileTiler': 'rohd_src/inference/tensor_layout_transform.dart',
  'TensorTileTranspose': 'rohd_src/inference/tensor_layout_transform.dart',
  'TensorTileUntiler': 'rohd_src/inference/tensor_layout_transform.dart',
  'ThermometerToBinary': 'rohd_src/encodings/thermometer/thermometer_code.dart',
  'ToggleGate': 'rohd_src/clocking/gating/toggle_gate.dart',
  'TokenBucket': 'rohd_src/flow_control/credit/accounting/token_bucket.dart',
  'TreeOneHotToBinary':
      'rohd_src/encodings/one_hot/tree_one_hot_to_binary.dart',
  'TreePseudoLruReplacement':
      'rohd_src/memory/replacement/tree_pseudo_lru_replacement.dart',
  'TrivialCompoundAdder': 'rohd_src/arithmetic/addition/compound_adder.dart',
  'TrueDualPortSynchronousMemory':
      'rohd_src/memory/storage/true_dual_port_synchronous_memory.dart',
  'TypedSelectablePermutation':
      'rohd_src/dataflow/layout/typed_selectable_permutation.dart',
  'TypedStaticPermutation':
      'rohd_src/dataflow/layout/typed_static_permutation.dart',
  'UnsignedAddWithOverflow':
      'rohd_src/arithmetic/addition/unsigned_add_with_overflow.dart',
  'UnsignedMulWithOverflow':
      'rohd_src/arithmetic/multiplication/unsigned_mul_with_overflow.dart',
  'ValidOnlyCarrySaveMultiplier':
      'rohd_src/arithmetic/multiplication/valid_only_carry_save_multiplier.dart',
  'ValidOnlyDelay':
      'rohd_src/flow_control/ready_valid/transport/valid_only_delay.dart',
  'ValidOnlyToReadyValidDropAdapter':
      'rohd_src/flow_control/ready_valid/adapters/valid_only_adapters.dart',
  'VectorReduce': 'rohd_src/inference/vector_reduce.dart',
  'VirtualChannelRecoveryEndpointCore':
      'rohd_src/interconnect/network_on_chip/routers/virtual_channel_recovery_endpoint_core.dart',
  'VirtualChannelRouter':
      'rohd_src/interconnect/network_on_chip/routers/virtual_channel_router.dart',
  'VirtualOutputQueueSwitch':
      'rohd_src/interconnect/switching/virtual_output_queue_switch.dart',
  'WithSet': 'rohd_src/bit_operations/shifting/with_set.dart',
  'WrappingAgeMask':
      'rohd_src/flow_control/tagged/scheduling/wrapping_age_mask.dart',
  'WrappingAgeSelector':
      'rohd_src/flow_control/tagged/scheduling/age_selectors.dart',
  'XnorPopcount': 'rohd_src/bit_operations/population_count/xnor_popcount.dart',
  'XorErrorInjector':
      'rohd_src/error_control/protection/ready_valid_ecc_adapter.dart',
  'XorPopcount': 'rohd_src/bit_operations/population_count/xor_popcount.dart',
};

/// Returns the bundled ROHD source asset for [module], if one is indexed.
String? moduleSourceAsset(Module module) => switch (module) {
      general.ParallelAssociativeMemory() =>
        moduleSourceAssets['ParallelAssociativeMemory'],
      general.AssociativeMatchSelector() =>
        moduleSourceAssets['AssociativeMatchSelector'],
      general.AssociativeMatcher() => moduleSourceAssets['AssociativeMatcher'],
      general.PriorityMux() => moduleSourceAssets['PriorityMux'],
      general.SpiMain() => moduleSourceAssets['SpiMain'],
      general.SpiSub() => moduleSourceAssets['SpiSub'],
      CircularWindowPayloadMemory() =>
        moduleSourceAssets['CircularWindowPayloadMemory'],
      BankedSynchronousMemory() =>
        moduleSourceAssets['BankedSynchronousMemory'],
      CarrySelectCompoundAdder() =>
        moduleSourceAssets['CarrySelectCompoundAdder'],
      CarrySelectOnesComplementCompoundAdder() =>
        moduleSourceAssets['CarrySelectOnesComplementCompoundAdder'],
      GatedCounter() => moduleSourceAssets['GatedCounter'],
      LdpcMinSumDecoder() => moduleSourceAssets['LdpcMinSumDecoder'],
      Lfsr() => moduleSourceAssets['Lfsr'],
      MaskRoundRobinArbiter() => moduleSourceAssets['MaskRoundRobinArbiter'],
      ParallelAssociativeMemory() =>
        moduleSourceAssets['ParallelAssociativeMemory'],
      PolicyArbiter() => moduleSourceAssets['PolicyArbiter'],
      PrbsChecker() => moduleSourceAssets['PrbsChecker'],
      PrbsGenerator() => moduleSourceAssets['PrbsGenerator'],
      QcLdpcLayeredMinSumDecoder() =>
        moduleSourceAssets['QcLdpcLayeredMinSumDecoder'],
      QcLdpcMemoryLayeredMinSumDecoder() =>
        moduleSourceAssets['QcLdpcMemoryLayeredMinSumDecoder'],
      RotateRoundRobinArbiter() =>
        moduleSourceAssets['RotateRoundRobinArbiter'],
      SignMagnitudeAdder() => moduleSourceAssets['SignMagnitudeAdder'],
      SignMagnitudeDualAdder() => moduleSourceAssets['SignMagnitudeDualAdder'],
      SlidingWindow() => moduleSourceAssets['SlidingWindow'],
      SynchronousAssociativeMemoryModel() =>
        moduleSourceAssets['SynchronousAssociativeMemoryModel'],
      SynchronousParallelAssociativeMemory() =>
        moduleSourceAssets['SynchronousParallelAssociativeMemory'],
      SynchronousRegisterFile() =>
        moduleSourceAssets['SynchronousRegisterFile'],
      TrivialCompoundAdder() => moduleSourceAssets['TrivialCompoundAdder'],
      ApbCsrCompleter() => moduleSourceAssets['ApbCsrCompleter'],
      AssociativeMatchSelector() =>
        moduleSourceAssets['AssociativeMatchSelector'],
      AssociativeMatcher() => moduleSourceAssets['AssociativeMatcher'],
      BchGeneralPipelinedDecoder() =>
        moduleSourceAssets['BchGeneralPipelinedDecoder'],
      BchIterativeEncoder() => moduleSourceAssets['BchIterativeEncoder'],
      BchSingleErrorPipelinedDecoder() =>
        moduleSourceAssets['BchSingleErrorPipelinedDecoder'],
      BchTwoErrorPipelinedDecoder() =>
        moduleSourceAssets['BchTwoErrorPipelinedDecoder'],
      BitonicSort() => moduleSourceAssets['BitonicSort'],
      BrentKung() => moduleSourceAssets['BrentKung'],
      CarrySaveMultiplier() => moduleSourceAssets['CarrySaveMultiplier'],
      CaseOneHotToBinary() => moduleSourceAssets['CaseOneHotToBinary'],
      CompressionTreeDotProduct() =>
        moduleSourceAssets['CompressionTreeDotProduct'],
      CompressionTreeMultiplier() =>
        moduleSourceAssets['CompressionTreeMultiplier'],
      CompressionTreeMultiplyAccumulate() =>
        moduleSourceAssets['CompressionTreeMultiplyAccumulate'],
      Compressor2() => moduleSourceAssets['Compressor2'],
      Compressor3() => moduleSourceAssets['Compressor3'],
      Compressor4() => moduleSourceAssets['Compressor4'],
      CountLeadingZeros() => moduleSourceAssets['CountLeadingZeros'],
      CountTrailingZeros() => moduleSourceAssets['CountTrailingZeros'],
      Counter() => moduleSourceAssets['Counter'],
      CreditRoundRobinMux() => moduleSourceAssets['CreditRoundRobinMux'],
      CreditToReadyValidRoundRobinMux() =>
        moduleSourceAssets['CreditToReadyValidRoundRobinMux'],
      CsrBlock() => moduleSourceAssets['CsrBlock'],
      CsrBlockModel() => moduleSourceAssets['CsrBlockModel'],
      CsrTop() => moduleSourceAssets['CsrTop'],
      Exp2Approximation() => moduleSourceAssets['Exp2Approximation'],
      ExternalRegisterFile() => moduleSourceAssets['ExternalRegisterFile'],
      FixedPointSqrt() => moduleSourceAssets['FixedPointSqrt'],
      FloatingPointAdderDualPath() =>
        moduleSourceAssets['FloatingPointAdderDualPath'],
      FloatingPointAdderSinglePath() =>
        moduleSourceAssets['FloatingPointAdderSinglePath'],
      FloatingPointConditionalSwap() =>
        moduleSourceAssets['FloatingPointConditionalSwap'],
      FloatingPointMultiplierSimple() =>
        moduleSourceAssets['FloatingPointMultiplierSimple'],
      FloatingPointSort() => moduleSourceAssets['FloatingPointSort'],
      FloatingPointSortByExp() => moduleSourceAssets['FloatingPointSortByExp'],
      FloatingPointSqrtSimple() =>
        moduleSourceAssets['FloatingPointSqrtSimple'],
      FullAdder() => moduleSourceAssets['FullAdder'],
      GeneralDotProduct() => moduleSourceAssets['GeneralDotProduct'],
      GenericMultiplyAccumulate() =>
        moduleSourceAssets['GenericMultiplyAccumulate'],
      GroupedParityReceiver() => moduleSourceAssets['GroupedParityReceiver'],
      GroupedParityTransmitter() =>
        moduleSourceAssets['GroupedParityTransmitter'],
      HammingEccReceiver() => moduleSourceAssets['HammingEccReceiver'],
      HammingEccTransmitter() => moduleSourceAssets['HammingEccTransmitter'],
      HsiaoEccReceiver() => moduleSourceAssets['HsiaoEccReceiver'],
      HsiaoEccTransmitter() => moduleSourceAssets['HsiaoEccTransmitter'],
      InferredSram() => moduleSourceAssets['InferredSram'],
      KoggeStone() => moduleSourceAssets['KoggeStone'],
      LeadingZeroAnticipate() => moduleSourceAssets['LeadingZeroAnticipate'],
      LeadingZeroAnticipateCarry() =>
        moduleSourceAssets['LeadingZeroAnticipateCarry'],
      MemoryModel() => moduleSourceAssets['MemoryModel'],
      NativeAdder() => moduleSourceAssets['NativeAdder'],
      NativeMultiplier() => moduleSourceAssets['NativeMultiplier'],
      OnesComplementAdder() => moduleSourceAssets['OnesComplementAdder'],
      ParallelAssociativeMemoryModel() =>
        moduleSourceAssets['ParallelAssociativeMemoryModel'],
      ParallelLfsr() => moduleSourceAssets['ParallelLfsr'],
      ParallelPrefixAdder() => moduleSourceAssets['ParallelPrefixAdder'],
      ParallelPrefixPriorityEncoder() =>
        moduleSourceAssets['ParallelPrefixPriorityEncoder'],
      ParityReceiver() => moduleSourceAssets['ParityReceiver'],
      ParityTransmitter() => moduleSourceAssets['ParityTransmitter'],
      PartialProduct() => moduleSourceAssets['PartialProduct'],
      PriorityArbiter() => moduleSourceAssets['PriorityArbiter'],
      PriorityMux() => moduleSourceAssets['PriorityMux'],
      ReadyValidBchGeneralPipelinedDecoder() =>
        moduleSourceAssets['ReadyValidBchGeneralPipelinedDecoder'],
      ReadyValidBchIterativeEncoder() =>
        moduleSourceAssets['ReadyValidBchIterativeEncoder'],
      ReadyValidBchSingleErrorPipelinedDecoder() =>
        moduleSourceAssets['ReadyValidBchSingleErrorPipelinedDecoder'],
      ReadyValidBchTwoErrorPipelinedDecoder() =>
        moduleSourceAssets['ReadyValidBchTwoErrorPipelinedDecoder'],
      ReadyValidLdpcMinSumDecoder() =>
        moduleSourceAssets['ReadyValidLdpcMinSumDecoder'],
      ReadyValidMultiLifecycleTracker() =>
        moduleSourceAssets['ReadyValidMultiLifecycleTracker'],
      ReadyValidMultiTaggedCompletionTable() =>
        moduleSourceAssets['ReadyValidMultiTaggedCompletionTable'],
      ReadyValidQcLdpcLayeredMinSumDecoder() =>
        moduleSourceAssets['ReadyValidQcLdpcLayeredMinSumDecoder'],
      ReadyValidQcLdpcMemoryLayeredMinSumDecoder() =>
        moduleSourceAssets['ReadyValidQcLdpcMemoryLayeredMinSumDecoder'],
      ReadyValidRoundRobinMux() =>
        moduleSourceAssets['ReadyValidRoundRobinMux'],
      ReadyValidSynchronousScanAssociativeMemory() =>
        moduleSourceAssets['ReadyValidSynchronousScanAssociativeMemory'],
      ReadyValidToCreditRoundRobinMux() =>
        moduleSourceAssets['ReadyValidToCreditRoundRobinMux'],
      ReciprocalApproximation() =>
        moduleSourceAssets['ReciprocalApproximation'],
      ReciprocalSqrtApproximation() =>
        moduleSourceAssets['ReciprocalSqrtApproximation'],
      RecursiveModulePriorityEncoder() =>
        moduleSourceAssets['RecursiveModulePriorityEncoder'],
      RecursivePriorityEncoder() =>
        moduleSourceAssets['RecursivePriorityEncoder'],
      RegisterFile() => moduleSourceAssets['RegisterFile'],
      ReplacementPolicyModel() => moduleSourceAssets['ReplacementPolicyModel'],
      Ripple() => moduleSourceAssets['Ripple'],
      RippleCarryAdder() => moduleSourceAssets['RippleCarryAdder'],
      RotateLeft() => moduleSourceAssets['RotateLeft'],
      RotateLeftFixed() => moduleSourceAssets['RotateLeftFixed'],
      RotateRight() => moduleSourceAssets['RotateRight'],
      RotateRightFixed() => moduleSourceAssets['RotateRightFixed'],
      RoundRobinReplacement() => moduleSourceAssets['RoundRobinReplacement'],
      SerialCrc() => moduleSourceAssets['SerialCrc'],
      SerialLfsr() => moduleSourceAssets['SerialLfsr'],
      SingleEntryMemoryReadResponseBuffer() =>
        moduleSourceAssets['SingleEntryMemoryReadResponseBuffer'],
      Sklansky() => moduleSourceAssets['Sklansky'],
      SpiMain() => moduleSourceAssets['SpiMain'],
      SpiSub() => moduleSourceAssets['SpiSub'],
      Sum() => moduleSourceAssets['Sum'],
      Synchronizer() => moduleSourceAssets['Synchronizer'],
      TappedDelayLine() => moduleSourceAssets['TappedDelayLine'],
      TreeOneHotToBinary() => moduleSourceAssets['TreeOneHotToBinary'],
      TreePseudoLruReplacement() =>
        moduleSourceAssets['TreePseudoLruReplacement'],
      XnorPopcount() => moduleSourceAssets['XnorPopcount'],
      XorPopcount() => moduleSourceAssets['XorPopcount'],
      AbsoluteValue() => moduleSourceAssets['AbsoluteValue'],
      Accumulator() => moduleSourceAssets['Accumulator'],
      AgeMatrixSelector() => moduleSourceAssets['AgeMatrixSelector'],
      AgeMatrixTracker() => moduleSourceAssets['AgeMatrixTracker'],
      ApbAddressDecoder() => moduleSourceAssets['ApbAddressDecoder'],
      ApbParityChecker() => moduleSourceAssets['ApbParityChecker'],
      ApbParityGenerator() => moduleSourceAssets['ApbParityGenerator'],
      AssociativeInvalidateMemory() =>
        moduleSourceAssets['AssociativeInvalidateMemory'],
      AssociativeInvalidator() => moduleSourceAssets['AssociativeInvalidator'],
      AsyncFifo() => moduleSourceAssets['AsyncFifo'],
      AtomicDispatchCoordinator() =>
        moduleSourceAssets['AtomicDispatchCoordinator'],
      AxiStreamMeshEgressBridge() =>
        moduleSourceAssets['AxiStreamMeshEgressBridge'],
      AxiStreamMeshIngressBridge() =>
        moduleSourceAssets['AxiStreamMeshIngressBridge'],
      BankAddressMapper() => moduleSourceAssets['BankAddressMapper'],
      BankedIndexPool() => moduleSourceAssets['BankedIndexPool'],
      BchBerlekampMassey() => moduleSourceAssets['BchBerlekampMassey'],
      BchChienSearch() => moduleSourceAssets['BchChienSearch'],
      BchCorrectionStage() => moduleSourceAssets['BchCorrectionStage'],
      BchEncoder() => moduleSourceAssets['BchEncoder'],
      BchGeneralDecoder() => moduleSourceAssets['BchGeneralDecoder'],
      BchSingleErrorDecoder() => moduleSourceAssets['BchSingleErrorDecoder'],
      BchSyndromeCalculator() => moduleSourceAssets['BchSyndromeCalculator'],
      BchTwoErrorDecoder() => moduleSourceAssets['BchTwoErrorDecoder'],
      BchTwoErrorLocator() => moduleSourceAssets['BchTwoErrorLocator'],
      BinaryLinearRecurrence() => moduleSourceAssets['BinaryLinearRecurrence'],
      BinaryLinearTransform() => moduleSourceAssets['BinaryLinearTransform'],
      BinaryToGrayConverter() => moduleSourceAssets['BinaryToGrayConverter'],
      BinaryToOneHot() => moduleSourceAssets['BinaryToOneHot'],
      BinaryToThermometer() => moduleSourceAssets['BinaryToThermometer'],
      BipartiteArbiter() => moduleSourceAssets['BipartiteArbiter'],
      BitwiseMux() => moduleSourceAssets['BitwiseMux'],
      BlockInterleaver() => moduleSourceAssets['BlockInterleaver'],
      ByteMaskedStoreForwarder() =>
        moduleSourceAssets['ByteMaskedStoreForwarder'],
      Cache() => moduleSourceAssets['Cache'],
      CacheMissRefillTable() => moduleSourceAssets['CacheMissRefillTable'],
      CacheModel() => moduleSourceAssets['CacheModel'],
      CacheTransactionAdapter() =>
        moduleSourceAssets['CacheTransactionAdapter'],
      CachedHeadSharedMultiQueueCore() =>
        moduleSourceAssets['CachedHeadSharedMultiQueueCore'],
      Cam() => moduleSourceAssets['Cam'],
      CaseAssociativeMemory() => moduleSourceAssets['CaseAssociativeMemory'],
      CeilDivide() => moduleSourceAssets['CeilDivide'],
      CircularPointer() => moduleSourceAssets['CircularPointer'],
      ClockDivider() => moduleSourceAssets['ClockDivider'],
      ClockGate() => moduleSourceAssets['ClockGate'],
      ColumnCompressor() => moduleSourceAssets['ColumnCompressor'],
      CombinationalMissStatusTable() =>
        moduleSourceAssets['CombinationalMissStatusTable'],
      CombinationalTaggedStateTable() =>
        moduleSourceAssets['CombinationalTaggedStateTable'],
      CompactedLaneRetentionBuffer() =>
        moduleSourceAssets['CompactedLaneRetentionBuffer'],
      ConservativeLoadStoreQueue() =>
        moduleSourceAssets['ConservativeLoadStoreQueue'],
      Count() => moduleSourceAssets['Count'],
      CountedCreditCounter() => moduleSourceAssets['CountedCreditCounter'],
      CountedQueue() => moduleSourceAssets['CountedQueue'],
      CreditAsyncFifoBridge() => moduleSourceAssets['CreditAsyncFifoBridge'],
      CreditCarrySaveMultiplier() =>
        moduleSourceAssets['CreditCarrySaveMultiplier'],
      CreditCounter() => moduleSourceAssets['CreditCounter'],
      CreditDeserializer() => moduleSourceAssets['CreditDeserializer'],
      CreditFifo() => moduleSourceAssets['CreditFifo'],
      CreditPolicyMux() => moduleSourceAssets['CreditPolicyMux'],
      CreditReturnCoalescer() => moduleSourceAssets['CreditReturnCoalescer'],
      CreditSelectiveFork() => moduleSourceAssets['CreditSelectiveFork'],
      CreditSerializer() => moduleSourceAssets['CreditSerializer'],
      CreditToReadyValidAdapter() =>
        moduleSourceAssets['CreditToReadyValidAdapter'],
      CreditToReadyValidDeserializer() =>
        moduleSourceAssets['CreditToReadyValidDeserializer'],
      CreditToReadyValidPolicyMux() =>
        moduleSourceAssets['CreditToReadyValidPolicyMux'],
      CreditToReadyValidSelectiveFork() =>
        moduleSourceAssets['CreditToReadyValidSelectiveFork'],
      CreditToReadyValidSerializer() =>
        moduleSourceAssets['CreditToReadyValidSerializer'],
      Crossbar() => moduleSourceAssets['Crossbar'],
      DependencyTracker() => moduleSourceAssets['DependencyTracker'],
      Deserializer() => moduleSourceAssets['Deserializer'],
      DimensionOrderedRouteComputer() =>
        moduleSourceAssets['DimensionOrderedRouteComputer'],
      DotProductBase() => moduleSourceAssets['DotProductBase'],
      DynamicNumericNarrowing() =>
        moduleSourceAssets['DynamicNumericNarrowing'],
      EdgeDetector() => moduleSourceAssets['EdgeDetector'],
      ExternalAssociativeMemory() =>
        moduleSourceAssets['ExternalAssociativeMemory'],
      ExternalMultiPortSynchronousMemory() =>
        moduleSourceAssets['ExternalMultiPortSynchronousMemory'],
      ExternalSynchronousRam() => moduleSourceAssets['ExternalSynchronousRam'],
      ExternalTrueDualPortSynchronousMemory() =>
        moduleSourceAssets['ExternalTrueDualPortSynchronousMemory'],
      ExternallyAllocatedLoadStoreState() =>
        moduleSourceAssets['ExternallyAllocatedLoadStoreState'],
      Extrema() => moduleSourceAssets['Extrema'],
      Fifo() => moduleSourceAssets['Fifo'],
      Find() => moduleSourceAssets['Find'],
      FindPattern() => moduleSourceAssets['FindPattern'],
      FirstMatchPrefix() => moduleSourceAssets['FirstMatchPrefix'],
      FixedLatencyTracker() => moduleSourceAssets['FixedLatencyTracker'],
      FixedPointAttention() => moduleSourceAssets['FixedPointAttention'],
      FixedPointAttentionCore() =>
        moduleSourceAssets['FixedPointAttentionCore'],
      FixedPointAttentionRowCore() =>
        moduleSourceAssets['FixedPointAttentionRowCore'],
      FixedPointAttentionRowEngine() =>
        moduleSourceAssets['FixedPointAttentionRowEngine'],
      FixedPriorityCacheScheduler() =>
        moduleSourceAssets['FixedPriorityCacheScheduler'],
      FixedPriorityCacheSchedulerModel() =>
        moduleSourceAssets['FixedPriorityCacheSchedulerModel'],
      FixedToFloat() => moduleSourceAssets['FixedToFloat'],
      FlitWidthDownsizer() => moduleSourceAssets['FlitWidthDownsizer'],
      FlitWidthUpsizer() => moduleSourceAssets['FlitWidthUpsizer'],
      Float8ToFixed() => moduleSourceAssets['Float8ToFixed'],
      FloatToFixed() => moduleSourceAssets['FloatToFixed'],
      FloatingPointClassifier() =>
        moduleSourceAssets['FloatingPointClassifier'],
      FloatingPointComparator() =>
        moduleSourceAssets['FloatingPointComparator'],
      FloatingPointConverter() => moduleSourceAssets['FloatingPointConverter'],
      FramedResourceOwner() => moduleSourceAssets['FramedResourceOwner'],
      FreeIndexQueue() => moduleSourceAssets['FreeIndexQueue'],
      GenerationTaggedReferenceValidator() =>
        moduleSourceAssets['GenerationTaggedReferenceValidator'],
      GenerationalTagObservationBridge() =>
        moduleSourceAssets['GenerationalTagObservationBridge'],
      GfConstantMultiplier() => moduleSourceAssets['GfConstantMultiplier'],
      GfInverse() => moduleSourceAssets['GfInverse'],
      GfPolynomialEvaluator() => moduleSourceAssets['GfPolynomialEvaluator'],
      GrayCumulativeCreditCdc() =>
        moduleSourceAssets['GrayCumulativeCreditCdc'],
      GrayToBinaryConverter() => moduleSourceAssets['GrayToBinaryConverter'],
      GroupScaleApply() => moduleSourceAssets['GroupScaleApply'],
      GroupedBipartiteArbiter() =>
        moduleSourceAssets['GroupedBipartiteArbiter'],
      GroupedCompletionTracker() =>
        moduleSourceAssets['GroupedCompletionTracker'],
      GroupedQueryAttentionTileDistributor() =>
        moduleSourceAssets['GroupedQueryAttentionTileDistributor'],
      HeadMetadataCache() => moduleSourceAssets['HeadMetadataCache'],
      InFlightWindowCore() => moduleSourceAssets['InFlightWindowCore'],
      InOrderWriteCoalescingBuffer() =>
        moduleSourceAssets['InOrderWriteCoalescingBuffer'],
      IndexedMemoryWriteBypass() =>
        moduleSourceAssets['IndexedMemoryWriteBypass'],
      IndexedRecoveryEventDecorator() =>
        moduleSourceAssets['IndexedRecoveryEventDecorator'],
      InvalidatingAssociativeCache() =>
        moduleSourceAssets['InvalidatingAssociativeCache'],
      IterativeBipartiteArbiter() =>
        moduleSourceAssets['IterativeBipartiteArbiter'],
      IterativeDividerEngine() => moduleSourceAssets['IterativeDividerEngine'],
      KvCacheBlockTable() => moduleSourceAssets['KvCacheBlockTable'],
      LaneCompactor() => moduleSourceAssets['LaneCompactor'],
      LaneReliabilitySummary() => moduleSourceAssets['LaneReliabilitySummary'],
      LdpcEncoder() => moduleSourceAssets['LdpcEncoder'],
      LdpcMinSumCheckNode() => moduleSourceAssets['LdpcMinSumCheckNode'],
      LdpcSyndromeCalculator() => moduleSourceAssets['LdpcSyndromeCalculator'],
      LeadingDigitAnticipate() => moduleSourceAssets['LeadingDigitAnticipate'],
      Lifo() => moduleSourceAssets['Lifo'],
      LoadStoreQueuePolicy() => moduleSourceAssets['LoadStoreQueuePolicy'],
      Log2Ceil() => moduleSourceAssets['Log2Ceil'],
      LookaheadRouteComputer() => moduleSourceAssets['LookaheadRouteComputer'],
      Majority() => moduleSourceAssets['Majority'],
      MemoryAddressMatcher() => moduleSourceAssets['MemoryAddressMatcher'],
      MemoryBankAdmission() => moduleSourceAssets['MemoryBankAdmission'],
      MemoryIndexAllocator() => moduleSourceAssets['MemoryIndexAllocator'],
      MemoryPortArbiter() => moduleSourceAssets['MemoryPortArbiter'],
      MemoryReadResponseBuffer() =>
        moduleSourceAssets['MemoryReadResponseBuffer'],
      MemoryViolationDetector() =>
        moduleSourceAssets['MemoryViolationDetector'],
      MeshNetwork() => moduleSourceAssets['MeshNetwork'],
      MeshRouteCandidateComputer() =>
        moduleSourceAssets['MeshRouteCandidateComputer'],
      MeshRouter() => moduleSourceAssets['MeshRouter'],
      MinimumAndSecondMinimum() =>
        moduleSourceAssets['MinimumAndSecondMinimum'],
      MissStatusTable() => moduleSourceAssets['MissStatusTable'],
      MissStatusTableController() =>
        moduleSourceAssets['MissStatusTableController'],
      MixedPrecisionDotProduct() =>
        moduleSourceAssets['MixedPrecisionDotProduct'],
      ModuloCreditTracker() => moduleSourceAssets['ModuloCreditTracker'],
      MultiAgeMatrixTracker() => moduleSourceAssets['MultiAgeMatrixTracker'],
      MultiCycleDivider() => moduleSourceAssets['MultiCycleDivider'],
      MultiIndexPool() => moduleSourceAssets['MultiIndexPool'],
      MultiIssueQueue() => moduleSourceAssets['MultiIssueQueue'],
      MultiMetadataTable() => moduleSourceAssets['MultiMetadataTable'],
      MultiPoolCreditAdmissionController() =>
        moduleSourceAssets['MultiPoolCreditAdmissionController'],
      MultiPoolCreditAsyncFifoBridge() =>
        moduleSourceAssets['MultiPoolCreditAsyncFifoBridge'],
      MultiPoolCreditToReadyValidAdapter() =>
        moduleSourceAssets['MultiPoolCreditToReadyValidAdapter'],
      MultiPoolLaneAllocationPlan() =>
        moduleSourceAssets['MultiPoolLaneAllocationPlan'],
      MultiPortCache() => moduleSourceAssets['MultiPortCache'],
      MultiPortSynchronousMemory() =>
        moduleSourceAssets['MultiPortSynchronousMemory'],
      MultiRetirementSelector() =>
        moduleSourceAssets['MultiRetirementSelector'],
      MultiScoreboard() => moduleSourceAssets['MultiScoreboard'],
      MultiTagGenerationTracker() =>
        moduleSourceAssets['MultiTagGenerationTracker'],
      NocDepacketizer() => moduleSourceAssets['NocDepacketizer'],
      NocPacketizer() => moduleSourceAssets['NocPacketizer'],
      NonblockingCache() => moduleSourceAssets['NonblockingCache'],
      NumericNarrowing() => moduleSourceAssets['NumericNarrowing'],
      OlderStoreMaskTracker() => moduleSourceAssets['OlderStoreMaskTracker'],
      OneHotMux() => moduleSourceAssets['OneHotMux'],
      OnlineSoftmaxMerge() => moduleSourceAssets['OnlineSoftmaxMerge'],
      OnlineSoftmaxNormalize() => moduleSourceAssets['OnlineSoftmaxNormalize'],
      OnlineSoftmaxUpdate() => moduleSourceAssets['OnlineSoftmaxUpdate'],
      OnlineSoftmaxWeightedMerge() =>
        moduleSourceAssets['OnlineSoftmaxWeightedMerge'],
      OnlineSoftmaxWeightedUpdate() =>
        moduleSourceAssets['OnlineSoftmaxWeightedUpdate'],
      OrderedBipartiteCapacityArbiter() =>
        moduleSourceAssets['OrderedBipartiteCapacityArbiter'],
      OutOfOrderMemoryRecoveryEpochGuard() =>
        moduleSourceAssets['OutOfOrderMemoryRecoveryEpochGuard'],
      OutOfOrderMemoryReplayReferenceRelease() =>
        moduleSourceAssets['OutOfOrderMemoryReplayReferenceRelease'],
      OutOfOrderMemoryTransportBoundary() =>
        moduleSourceAssets['OutOfOrderMemoryTransportBoundary'],
      OutstandingRequestLimiter() =>
        moduleSourceAssets['OutstandingRequestLimiter'],
      PackedLanePacker() => moduleSourceAssets['PackedLanePacker'],
      PackedLaneUnpacker() => moduleSourceAssets['PackedLaneUnpacker'],
      Pad() => moduleSourceAssets['Pad'],
      ParallelCrc() => moduleSourceAssets['ParallelCrc'],
      ParallelPrefix() => moduleSourceAssets['ParallelPrefix'],
      ParallelPrefixDecr() => moduleSourceAssets['ParallelPrefixDecr'],
      ParallelPrefixIncr() => moduleSourceAssets['ParallelPrefixIncr'],
      ParallelPrefixOrScan() => moduleSourceAssets['ParallelPrefixOrScan'],
      ParallelPrefixPriorityFinder() =>
        moduleSourceAssets['ParallelPrefixPriorityFinder'],
      ParallelPrefixScan() => moduleSourceAssets['ParallelPrefixScan'],
      PhasedRecoveryCoordinator() =>
        moduleSourceAssets['PhasedRecoveryCoordinator'],
      PhysicalRegisterState() => moduleSourceAssets['PhysicalRegisterState'],
      PolicyMuxCore() => moduleSourceAssets['PolicyMuxCore'],
      PoolingWindowSequencer() => moduleSourceAssets['PoolingWindowSequencer'],
      PreciseCommitEffectGate() =>
        moduleSourceAssets['PreciseCommitEffectGate'],
      PreciseStoreCommitBoundary() =>
        moduleSourceAssets['PreciseStoreCommitBoundary'],
      PrefetchedIndexPool() => moduleSourceAssets['PrefetchedIndexPool'],
      ProducerDependencyMatrix() =>
        moduleSourceAssets['ProducerDependencyMatrix'],
      ProtectedMemoryRmwController() =>
        moduleSourceAssets['ProtectedMemoryRmwController'],
      ProtectedMemoryWriteMerger() =>
        moduleSourceAssets['ProtectedMemoryWriteMerger'],
      ProtectedSynchronousMemory() =>
        moduleSourceAssets['ProtectedSynchronousMemory'],
      QcLdpcBankedDecoderState() =>
        moduleSourceAssets['QcLdpcBankedDecoderState'],
      QcLdpcTriangularEncoder() =>
        moduleSourceAssets['QcLdpcTriangularEncoder'],
      QueueBank() => moduleSourceAssets['QueueBank'],
      RamLifo() => moduleSourceAssets['RamLifo'],
      ReadResponseTracker() => moduleSourceAssets['ReadResponseTracker'],
      ReadThroughCache() => moduleSourceAssets['ReadThroughCache'],
      ReadyOnlyToReadyValidAdapter() =>
        moduleSourceAssets['ReadyOnlyToReadyValidAdapter'],
      ReadyValidAssociativeInvalidator() =>
        moduleSourceAssets['ReadyValidAssociativeInvalidator'],
      ReadyValidAsyncFifo() => moduleSourceAssets['ReadyValidAsyncFifo'],
      ReadyValidAtomicCommitBoundary() =>
        moduleSourceAssets['ReadyValidAtomicCommitBoundary'],
      ReadyValidBankedIndexPool() =>
        moduleSourceAssets['ReadyValidBankedIndexPool'],
      ReadyValidBchEncoder() => moduleSourceAssets['ReadyValidBchEncoder'],
      ReadyValidBchSingleErrorDecoder() =>
        moduleSourceAssets['ReadyValidBchSingleErrorDecoder'],
      ReadyValidBlockInterleaver() =>
        moduleSourceAssets['ReadyValidBlockInterleaver'],
      ReadyValidBroadcastFork() =>
        moduleSourceAssets['ReadyValidBroadcastFork'],
      ReadyValidBufferedMetadataAdapter() =>
        moduleSourceAssets['ReadyValidBufferedMetadataAdapter'],
      ReadyValidBufferedResponseRetirement() =>
        moduleSourceAssets['ReadyValidBufferedResponseRetirement'],
      ReadyValidCachedHeadSharedMultiQueue() =>
        moduleSourceAssets['ReadyValidCachedHeadSharedMultiQueue'],
      ReadyValidCarrySaveMultiplier() =>
        moduleSourceAssets['ReadyValidCarrySaveMultiplier'],
      ReadyValidCodecEngineShell() =>
        moduleSourceAssets['ReadyValidCodecEngineShell'],
      ReadyValidCompletionIdentityValidator() =>
        moduleSourceAssets['ReadyValidCompletionIdentityValidator'],
      ReadyValidCompressedRetirementSelector() =>
        moduleSourceAssets['ReadyValidCompressedRetirementSelector'],
      ReadyValidConservativeLoadStoreQueue() =>
        moduleSourceAssets['ReadyValidConservativeLoadStoreQueue'],
      ReadyValidCountedLaneWindow() =>
        moduleSourceAssets['ReadyValidCountedLaneWindow'],
      ReadyValidCountedQueue() => moduleSourceAssets['ReadyValidCountedQueue'],
      ReadyValidCountedSpeedupSwitch() =>
        moduleSourceAssets['ReadyValidCountedSpeedupSwitch'],
      ReadyValidCreditGate() => moduleSourceAssets['ReadyValidCreditGate'],
      ReadyValidCrossbar() => moduleSourceAssets['ReadyValidCrossbar'],
      ReadyValidDemux() => moduleSourceAssets['ReadyValidDemux'],
      ReadyValidDepacketizer() => moduleSourceAssets['ReadyValidDepacketizer'],
      ReadyValidDeserializer() => moduleSourceAssets['ReadyValidDeserializer'],
      ReadyValidElasticPipeline() =>
        moduleSourceAssets['ReadyValidElasticPipeline'],
      ReadyValidExternallyAllocatedLoadStoreState() =>
        moduleSourceAssets['ReadyValidExternallyAllocatedLoadStoreState'],
      ReadyValidFallThroughBuffer() =>
        moduleSourceAssets['ReadyValidFallThroughBuffer'],
      ReadyValidFifo() => moduleSourceAssets['ReadyValidFifo'],
      ReadyValidFifoIdTracker() =>
        moduleSourceAssets['ReadyValidFifoIdTracker'],
      ReadyValidFixedLatency() => moduleSourceAssets['ReadyValidFixedLatency'],
      ReadyValidFlitWidthDownsizer() =>
        moduleSourceAssets['ReadyValidFlitWidthDownsizer'],
      ReadyValidFlitWidthUpsizer() =>
        moduleSourceAssets['ReadyValidFlitWidthUpsizer'],
      ReadyValidFragmenter() => moduleSourceAssets['ReadyValidFragmenter'],
      ReadyValidFrameLockingRoundRobinMux() =>
        moduleSourceAssets['ReadyValidFrameLockingRoundRobinMux'],
      ReadyValidFramePacker() => moduleSourceAssets['ReadyValidFramePacker'],
      ReadyValidFrameSwitch() => moduleSourceAssets['ReadyValidFrameSwitch'],
      ReadyValidFrameUnpacker() =>
        moduleSourceAssets['ReadyValidFrameUnpacker'],
      ReadyValidFramedLaneCompactor() =>
        moduleSourceAssets['ReadyValidFramedLaneCompactor'],
      ReadyValidFramedOffsetCountedLaneAligner() =>
        moduleSourceAssets['ReadyValidFramedOffsetCountedLaneAligner'],
      ReadyValidFramedResourceOwner() =>
        moduleSourceAssets['ReadyValidFramedResourceOwner'],
      ReadyValidFreeIndexQueue() =>
        moduleSourceAssets['ReadyValidFreeIndexQueue'],
      ReadyValidGroupedCompletionTracker() =>
        moduleSourceAssets['ReadyValidGroupedCompletionTracker'],
      ReadyValidHammingEccAdapter() =>
        moduleSourceAssets['ReadyValidHammingEccAdapter'],
      ReadyValidInOrderWriteCoalescingBuffer() =>
        moduleSourceAssets['ReadyValidInOrderWriteCoalescingBuffer'],
      ReadyValidIndexPool() => moduleSourceAssets['ReadyValidIndexPool'],
      ReadyValidIssueQueue() => moduleSourceAssets['ReadyValidIssueQueue'],
      ReadyValidIterativeDivider() =>
        moduleSourceAssets['ReadyValidIterativeDivider'],
      ReadyValidJoin() => moduleSourceAssets['ReadyValidJoin'],
      ReadyValidKvCacheBlockTable() =>
        moduleSourceAssets['ReadyValidKvCacheBlockTable'],
      ReadyValidLaneCompactor() =>
        moduleSourceAssets['ReadyValidLaneCompactor'],
      ReadyValidLaneTagAllocator() =>
        moduleSourceAssets['ReadyValidLaneTagAllocator'],
      ReadyValidLdpcEncoder() => moduleSourceAssets['ReadyValidLdpcEncoder'],
      ReadyValidLifo() => moduleSourceAssets['ReadyValidLifo'],
      ReadyValidLoadStoreIssueBoundary() =>
        moduleSourceAssets['ReadyValidLoadStoreIssueBoundary'],
      ReadyValidMemoryIndexAllocator() =>
        moduleSourceAssets['ReadyValidMemoryIndexAllocator'],
      ReadyValidMemoryPortArbiter() =>
        moduleSourceAssets['ReadyValidMemoryPortArbiter'],
      ReadyValidMeshNetwork() => moduleSourceAssets['ReadyValidMeshNetwork'],
      ReadyValidMeshRouter() => moduleSourceAssets['ReadyValidMeshRouter'],
      ReadyValidMetadataAdapter() =>
        moduleSourceAssets['ReadyValidMetadataAdapter'],
      ReadyValidMultiIndexPool() =>
        moduleSourceAssets['ReadyValidMultiIndexPool'],
      ReadyValidMultiIssueQueue() =>
        moduleSourceAssets['ReadyValidMultiIssueQueue'],
      ReadyValidMultiMetadataTable() =>
        moduleSourceAssets['ReadyValidMultiMetadataTable'],
      ReadyValidMultiPoolCreditGate() =>
        moduleSourceAssets['ReadyValidMultiPoolCreditGate'],
      ReadyValidMultiResourceAllocationBoundary() =>
        moduleSourceAssets['ReadyValidMultiResourceAllocationBoundary'],
      ReadyValidMultiRetirementSelector() =>
        moduleSourceAssets['ReadyValidMultiRetirementSelector'],
      ReadyValidMultiScoreboard() =>
        moduleSourceAssets['ReadyValidMultiScoreboard'],
      ReadyValidNocDepacketizer() =>
        moduleSourceAssets['ReadyValidNocDepacketizer'],
      ReadyValidNocPacketizer() =>
        moduleSourceAssets['ReadyValidNocPacketizer'],
      ReadyValidOrderWindowRetirementAdapter() =>
        moduleSourceAssets['ReadyValidOrderWindowRetirementAdapter'],
      ReadyValidOrderedChannelGate() =>
        moduleSourceAssets['ReadyValidOrderedChannelGate'],
      ReadyValidOutstandingWindow() =>
        moduleSourceAssets['ReadyValidOutstandingWindow'],
      ReadyValidPackedLaneHammingAdapter() =>
        moduleSourceAssets['ReadyValidPackedLaneHammingAdapter'],
      ReadyValidPacketizer() => moduleSourceAssets['ReadyValidPacketizer'],
      ReadyValidPhysicalRegisterState() =>
        moduleSourceAssets['ReadyValidPhysicalRegisterState'],
      ReadyValidPolicyMux() => moduleSourceAssets['ReadyValidPolicyMux'],
      ReadyValidPrefetchedIndexPool() =>
        moduleSourceAssets['ReadyValidPrefetchedIndexPool'],
      ReadyValidPriorityMux() => moduleSourceAssets['ReadyValidPriorityMux'],
      ReadyValidQueue() => moduleSourceAssets['ReadyValidQueue'],
      ReadyValidQueueBank() => moduleSourceAssets['ReadyValidQueueBank'],
      ReadyValidQuiesceGate() => moduleSourceAssets['ReadyValidQuiesceGate'],
      ReadyValidRamLifo() => moduleSourceAssets['ReadyValidRamLifo'],
      ReadyValidReassembler() => moduleSourceAssets['ReadyValidReassembler'],
      ReadyValidRecoverableVirtualChannelRouter() =>
        moduleSourceAssets['ReadyValidRecoverableVirtualChannelRouter'],
      ReadyValidRecoveryBarrier() =>
        moduleSourceAssets['ReadyValidRecoveryBarrier'],
      ReadyValidRecoveryContextLatch() =>
        moduleSourceAssets['ReadyValidRecoveryContextLatch'],
      ReadyValidRecoverySequencer() =>
        moduleSourceAssets['ReadyValidRecoverySequencer'],
      ReadyValidReedSolomonDecoder() =>
        moduleSourceAssets['ReadyValidReedSolomonDecoder'],
      ReadyValidReedSolomonEccAdapter() =>
        moduleSourceAssets['ReadyValidReedSolomonEccAdapter'],
      ReadyValidReedSolomonEncoder() =>
        moduleSourceAssets['ReadyValidReedSolomonEncoder'],
      ReadyValidReedSolomonErasureDecoder() =>
        moduleSourceAssets['ReadyValidReedSolomonErasureDecoder'],
      ReadyValidRegister() => moduleSourceAssets['ReadyValidRegister'],
      ReadyValidRegisterSlice() =>
        moduleSourceAssets['ReadyValidRegisterSlice'],
      ReadyValidRenameUndoLog() =>
        moduleSourceAssets['ReadyValidRenameUndoLog'],
      ReadyValidRequestResponseFabric() =>
        moduleSourceAssets['ReadyValidRequestResponseFabric'],
      ReadyValidRequestResponseRouter() =>
        moduleSourceAssets['ReadyValidRequestResponseRouter'],
      ReadyValidResourceClassifier() =>
        moduleSourceAssets['ReadyValidResourceClassifier'],
      ReadyValidResourceTracker() =>
        moduleSourceAssets['ReadyValidResourceTracker'],
      ReadyValidResponseRetirementGate() =>
        moduleSourceAssets['ReadyValidResponseRetirementGate'],
      ReadyValidRetirementSelector() =>
        moduleSourceAssets['ReadyValidRetirementSelector'],
      ReadyValidRewindableOrderWindow() =>
        moduleSourceAssets['ReadyValidRewindableOrderWindow'],
      ReadyValidRingNetwork() => moduleSourceAssets['ReadyValidRingNetwork'],
      ReadyValidSelectiveFork() =>
        moduleSourceAssets['ReadyValidSelectiveFork'],
      ReadyValidSerializer() => moduleSourceAssets['ReadyValidSerializer'],
      ReadyValidSharedMultiQueue() =>
        moduleSourceAssets['ReadyValidSharedMultiQueue'],
      ReadyValidSkidBuffer() => moduleSourceAssets['ReadyValidSkidBuffer'],
      ReadyValidStorageQueue() => moduleSourceAssets['ReadyValidStorageQueue'],
      ReadyValidSwitch() => moduleSourceAssets['ReadyValidSwitch'],
      ReadyValidSynchronousCachedHeadSharedMultiQueue() =>
        moduleSourceAssets['ReadyValidSynchronousCachedHeadSharedMultiQueue'],
      ReadyValidSynchronousPrefetchedCountedQueue() =>
        moduleSourceAssets['ReadyValidSynchronousPrefetchedCountedQueue'],
      ReadyValidTagAllocator() => moduleSourceAssets['ReadyValidTagAllocator'],
      ReadyValidTagTranslator() =>
        moduleSourceAssets['ReadyValidTagTranslator'],
      ReadyValidTaggedCompletionBuffer() =>
        moduleSourceAssets['ReadyValidTaggedCompletionBuffer'],
      ReadyValidTaggedJoin() => moduleSourceAssets['ReadyValidTaggedJoin'],
      ReadyValidTaggedReplayBuffer() =>
        moduleSourceAssets['ReadyValidTaggedReplayBuffer'],
      ReadyValidTensorAccumulatingMemoryBank() =>
        moduleSourceAssets['ReadyValidTensorAccumulatingMemoryBank'],
      ReadyValidTensorTileMulticast() =>
        moduleSourceAssets['ReadyValidTensorTileMulticast'],
      ReadyValidTensorTileTiler() =>
        moduleSourceAssets['ReadyValidTensorTileTiler'],
      ReadyValidTensorTileTranspose() =>
        moduleSourceAssets['ReadyValidTensorTileTranspose'],
      ReadyValidTensorTileUntiler() =>
        moduleSourceAssets['ReadyValidTensorTileUntiler'],
      ReadyValidThermometerPopFifo() =>
        moduleSourceAssets['ReadyValidThermometerPopFifo'],
      ReadyValidToCreditAdapter() =>
        moduleSourceAssets['ReadyValidToCreditAdapter'],
      ReadyValidToCreditDeserializer() =>
        moduleSourceAssets['ReadyValidToCreditDeserializer'],
      ReadyValidToCreditPolicyMux() =>
        moduleSourceAssets['ReadyValidToCreditPolicyMux'],
      ReadyValidToCreditSelectiveFork() =>
        moduleSourceAssets['ReadyValidToCreditSelectiveFork'],
      ReadyValidToCreditSerializer() =>
        moduleSourceAssets['ReadyValidToCreditSerializer'],
      ReadyValidToValidOnlyAdapter() =>
        moduleSourceAssets['ReadyValidToValidOnlyAdapter'],
      ReadyValidTokenBucket() => moduleSourceAssets['ReadyValidTokenBucket'],
      ReadyValidTypedFramePacker() =>
        moduleSourceAssets['ReadyValidTypedFramePacker'],
      ReadyValidVirtualChannelRecoveryEndpoint() =>
        moduleSourceAssets['ReadyValidVirtualChannelRecoveryEndpoint'],
      ReadyValidVirtualChannelRouter() =>
        moduleSourceAssets['ReadyValidVirtualChannelRouter'],
      ReadyValidVirtualOutputQueueSwitch() =>
        moduleSourceAssets['ReadyValidVirtualOutputQueueSwitch'],
      RecoveryBarrier() => moduleSourceAssets['RecoveryBarrier'],
      RecoveryParticipantAcknowledgmentBoundary() =>
        moduleSourceAssets['RecoveryParticipantAcknowledgmentBoundary'],
      RecoveryParticipantBoundary() =>
        moduleSourceAssets['RecoveryParticipantBoundary'],
      RecursiveModulePriorityEncoderNode() =>
        moduleSourceAssets['RecursiveModulePriorityEncoderNode'],
      ReductionTree() => moduleSourceAssets['ReductionTree'],
      ReedSolomonBerlekampMassey() =>
        moduleSourceAssets['ReedSolomonBerlekampMassey'],
      ReedSolomonChienSearch() => moduleSourceAssets['ReedSolomonChienSearch'],
      ReedSolomonCombinedLocator() =>
        moduleSourceAssets['ReedSolomonCombinedLocator'],
      ReedSolomonCorrection() => moduleSourceAssets['ReedSolomonCorrection'],
      ReedSolomonDecoder() => moduleSourceAssets['ReedSolomonDecoder'],
      ReedSolomonEncoder() => moduleSourceAssets['ReedSolomonEncoder'],
      ReedSolomonErasureDecoder() =>
        moduleSourceAssets['ReedSolomonErasureDecoder'],
      ReedSolomonErasureLocator() =>
        moduleSourceAssets['ReedSolomonErasureLocator'],
      ReedSolomonForneyMagnitude() =>
        moduleSourceAssets['ReedSolomonForneyMagnitude'],
      ReedSolomonModifiedSyndrome() =>
        moduleSourceAssets['ReedSolomonModifiedSyndrome'],
      ReedSolomonSyndromeCalculator() =>
        moduleSourceAssets['ReedSolomonSyndromeCalculator'],
      ReferenceCountedAssociativeTable() =>
        moduleSourceAssets['ReferenceCountedAssociativeTable'],
      RegisteredGenerationalTagObservationBridge() =>
        moduleSourceAssets['RegisteredGenerationalTagObservationBridge'],
      RenameCheckpointBank() => moduleSourceAssets['RenameCheckpointBank'],
      RenameMap() => moduleSourceAssets['RenameMap'],
      RenameUndoLog() => moduleSourceAssets['RenameUndoLog'],
      ReplacementReservations() =>
        moduleSourceAssets['ReplacementReservations'],
      RequestResponseFabric() => moduleSourceAssets['RequestResponseFabric'],
      RequestResponseRouter() => moduleSourceAssets['RequestResponseRouter'],
      ResourceSelectionEncoder() =>
        moduleSourceAssets['ResourceSelectionEncoder'],
      RetirementSelector() => moduleSourceAssets['RetirementSelector'],
      RewindableOrderWindow() => moduleSourceAssets['RewindableOrderWindow'],
      RingNetwork() => moduleSourceAssets['RingNetwork'],
      RingRouteComputer() => moduleSourceAssets['RingRouteComputer'],
      RingRouter() => moduleSourceAssets['RingRouter'],
      RmsNorm() => moduleSourceAssets['RmsNorm'],
      RoundRobinSharedPoolAdapter() =>
        moduleSourceAssets['RoundRobinSharedPoolAdapter'],
      ScheduledCountedLaneWindow() =>
        moduleSourceAssets['ScheduledCountedLaneWindow'],
      ScheduledDeserializerCore() =>
        moduleSourceAssets['ScheduledDeserializerCore'],
      ScheduledDeserializerEngine() =>
        moduleSourceAssets['ScheduledDeserializerEngine'],
      ScheduledFragmenterEngine() =>
        moduleSourceAssets['ScheduledFragmenterEngine'],
      ScheduledFrameUnpacker() => moduleSourceAssets['ScheduledFrameUnpacker'],
      ScheduledFramedLaneAligner() =>
        moduleSourceAssets['ScheduledFramedLaneAligner'],
      ScheduledLaneCompactor() => moduleSourceAssets['ScheduledLaneCompactor'],
      ScheduledPermutationEngine() =>
        moduleSourceAssets['ScheduledPermutationEngine'],
      ScheduledReassemblerEngine() =>
        moduleSourceAssets['ScheduledReassemblerEngine'],
      ScheduledSerializerCore() =>
        moduleSourceAssets['ScheduledSerializerCore'],
      ScheduledSerializerEngine() =>
        moduleSourceAssets['ScheduledSerializerEngine'],
      ScheduledTypedFramePacker() =>
        moduleSourceAssets['ScheduledTypedFramePacker'],
      Scoreboard() => moduleSourceAssets['Scoreboard'],
      ScratchpadFixedPointAttention() =>
        moduleSourceAssets['ScratchpadFixedPointAttention'],
      SelectablePermutation() => moduleSourceAssets['SelectablePermutation'],
      SelectiveForkCore() => moduleSourceAssets['SelectiveForkCore'],
      SerializedCache() => moduleSourceAssets['SerializedCache'],
      Serializer() => moduleSourceAssets['Serializer'],
      SetAssociativeCacheSidecars() =>
        moduleSourceAssets['SetAssociativeCacheSidecars'],
      SetBits() => moduleSourceAssets['SetBits'],
      SharedMultiQueueCore() => moduleSourceAssets['SharedMultiQueueCore'],
      SharedPoolCreditAsyncFifoBridge() =>
        moduleSourceAssets['SharedPoolCreditAsyncFifoBridge'],
      SharedPoolCreditToReadyValidAdapter() =>
        moduleSourceAssets['SharedPoolCreditToReadyValidAdapter'],
      SharedStorageChannelTracking() =>
        moduleSourceAssets['SharedStorageChannelTracking'],
      SharedStorageQueue() => moduleSourceAssets['SharedStorageQueue'],
      ShiftRegister() => moduleSourceAssets['ShiftRegister'],
      SignatureAnalyzer() => moduleSourceAssets['SignatureAnalyzer'],
      SignedShifter() => moduleSourceAssets['SignedShifter'],
      SparseToDense() => moduleSourceAssets['SparseToDense'],
      SpeculationTagManager() => moduleSourceAssets['SpeculationTagManager'],
      StaticPermutation() => moduleSourceAssets['StaticPermutation'],
      StorageLdpcPageDecoderAssembler() =>
        moduleSourceAssets['StorageLdpcPageDecoderAssembler'],
      StorageLdpcPageEncoder() => moduleSourceAssets['StorageLdpcPageEncoder'],
      StorageLdpcReliabilityMonitor() =>
        moduleSourceAssets['StorageLdpcReliabilityMonitor'],
      StorageLdpcRetryController() =>
        moduleSourceAssets['StorageLdpcRetryController'],
      StorageQueue() => moduleSourceAssets['StorageQueue'],
      StoreForwardSelector() => moduleSourceAssets['StoreForwardSelector'],
      StoreSetPredictor() => moduleSourceAssets['StoreSetPredictor'],
      SubwordAccess() => moduleSourceAssets['SubwordAccess'],
      Switch() => moduleSourceAssets['Switch'],
      SynchronousReadOnlyMemory() =>
        moduleSourceAssets['SynchronousReadOnlyMemory'],
      SynchronousScanAssociativeMemory() =>
        moduleSourceAssets['SynchronousScanAssociativeMemory'],
      SystolicMatrixTranspose() =>
        moduleSourceAssets['SystolicMatrixTranspose'],
      TableRouteComputer() => moduleSourceAssets['TableRouteComputer'],
      TagGenerationTracker() => moduleSourceAssets['TagGenerationTracker'],
      TaggedCompletionBuffer() => moduleSourceAssets['TaggedCompletionBuffer'],
      TaggedLifecycleTracker() => moduleSourceAssets['TaggedLifecycleTracker'],
      TaggedReplayBuffer() => moduleSourceAssets['TaggedReplayBuffer'],
      TaggedStateTable() => moduleSourceAssets['TaggedStateTable'],
      TensorAccumulatingMemoryBank() =>
        moduleSourceAssets['TensorAccumulatingMemoryBank'],
      TensorDmaEngine() => moduleSourceAssets['TensorDmaEngine'],
      TensorMaskedSramBank() => moduleSourceAssets['TensorMaskedSramBank'],
      TensorScratchpad() => moduleSourceAssets['TensorScratchpad'],
      TensorScratchpadCore() => moduleSourceAssets['TensorScratchpadCore'],
      TensorStridedAddress() => moduleSourceAssets['TensorStridedAddress'],
      TensorStridedAddressGenerator() =>
        moduleSourceAssets['TensorStridedAddressGenerator'],
      TensorStridedAddressGeneratorCore() =>
        moduleSourceAssets['TensorStridedAddressGeneratorCore'],
      TensorTileIterator() => moduleSourceAssets['TensorTileIterator'],
      TensorTileMulticastCore() =>
        moduleSourceAssets['TensorTileMulticastCore'],
      TensorTileTiler() => moduleSourceAssets['TensorTileTiler'],
      TensorTileTranspose() => moduleSourceAssets['TensorTileTranspose'],
      TensorTileUntiler() => moduleSourceAssets['TensorTileUntiler'],
      ThermometerToBinary() => moduleSourceAssets['ThermometerToBinary'],
      ToggleGate() => moduleSourceAssets['ToggleGate'],
      TokenBucket() => moduleSourceAssets['TokenBucket'],
      TrueDualPortSynchronousMemory() =>
        moduleSourceAssets['TrueDualPortSynchronousMemory'],
      TypedSelectablePermutation() =>
        moduleSourceAssets['TypedSelectablePermutation'],
      TypedStaticPermutation() => moduleSourceAssets['TypedStaticPermutation'],
      UnsignedAddWithOverflow() =>
        moduleSourceAssets['UnsignedAddWithOverflow'],
      UnsignedMulWithOverflow() =>
        moduleSourceAssets['UnsignedMulWithOverflow'],
      ValidOnlyCarrySaveMultiplier() =>
        moduleSourceAssets['ValidOnlyCarrySaveMultiplier'],
      ValidOnlyDelay() => moduleSourceAssets['ValidOnlyDelay'],
      ValidOnlyToReadyValidDropAdapter() =>
        moduleSourceAssets['ValidOnlyToReadyValidDropAdapter'],
      VectorReduce() => moduleSourceAssets['VectorReduce'],
      VirtualChannelRecoveryEndpointCore() =>
        moduleSourceAssets['VirtualChannelRecoveryEndpointCore'],
      VirtualChannelRouter() => moduleSourceAssets['VirtualChannelRouter'],
      VirtualOutputQueueSwitch() =>
        moduleSourceAssets['VirtualOutputQueueSwitch'],
      WithSet() => moduleSourceAssets['WithSet'],
      WrappingAgeMask() => moduleSourceAssets['WrappingAgeMask'],
      WrappingAgeSelector() => moduleSourceAssets['WrappingAgeSelector'],
      XorErrorInjector() => moduleSourceAssets['XorErrorInjector'],
      _ when InferredSramConfigurator.isConfiguredModule(module) =>
        moduleSourceAssets['InferredSram'],
      _ => null,
    };

/// Converts a logical ROHD source path to its Flutter asset-bundle key.
String bundledSourceAssetPath(String sourceAsset) => 'assets/$sourceAsset';
