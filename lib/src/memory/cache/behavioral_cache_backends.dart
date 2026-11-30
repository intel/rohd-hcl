// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// behavioral_cache_backends.dart
// Backend capabilities for behavioral cache models.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/cache/behavioral_cache_description.dart';
import 'package:rohd_hcl/src/memory/cache/behavioral_cache_systemc.dart';
import 'package:rohd_hcl/src/memory/cache/behavioral_cache_verilog.dart';

/// Backend capability for the built-in transactional cache contract.
class BehavioralCacheBackends
    implements BehavioralModel, BehavioralSystemVerilogModel {
  @override
  final BehavioralCacheDescription description;

  /// Creates exporters from immutable elaborated geometry.
  const BehavioralCacheBackends(this.description);

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) =>
      generateCacheSystemC(description, className, options);

  @override
  String generateBehavioralSystemVerilog({required String moduleName}) =>
      BehavioralCacheVerilog(description)
          .generateBehavioralSystemVerilog(moduleName: moduleName);
}
