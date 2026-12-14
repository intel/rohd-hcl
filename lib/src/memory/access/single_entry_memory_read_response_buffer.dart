// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// single_entry_memory_read_response_buffer.dart
// Buffers raw synchronous-memory responses for ready/valid consumers.
//
// 2026 September 22
// Updated: 2026 December 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Converts an unbackpressured memory response into an irrevocable stream.
///
/// A raw synchronous memory response has `valid` and `data`, but no `ready`.
/// `responseReady` indicates capacity in the current cycle, not a reservation
/// for a future response. The owning controller must reserve space for each
/// issued read until its response is consumed. The resulting `downstream`
/// offer remains stable until accepted.
/// {@category Memory}
class SingleEntryMemoryReadResponseBuffer<LogicType extends Logic>
    extends MemoryReadResponseBuffer<LogicType> {
  /// Creates a one-response buffer.
  SingleEntryMemoryReadResponseBuffer({
    required super.clk,
    required super.reset,
    required super.responseValid,
    required super.responseData,
    required super.downstream,
    super.name = 'single_entry_memory_read_response_buffer',
  }) : super(depth: 1);
}
