// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// read_response_buffer.dart
// Buffers raw synchronous-memory responses for ready/valid consumers.
//
// 2026 September 22
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Converts an unbackpressured memory response into an irrevocable stream.
///
/// A raw synchronous memory response has `valid` and `data`, but no `ready`.
/// The owning controller must issue a request only when `responseReady` is
/// high, guaranteeing that its eventual response can be retained. The
/// resulting `downstream` offer remains stable until accepted.
/// {@category Memory}
class ReadResponseBuffer<LogicType extends Logic>
    extends MemoryFrontBuffer<LogicType> {
  /// Creates a one-response buffer.
  ReadResponseBuffer({
    required super.clk,
    required super.reset,
    required super.responseValid,
    required super.responseData,
    required super.downstream,
    super.name = 'read_response_buffer',
  }) : super(depth: 1);
}
