// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// cache_model_backends.dart
// Backend capabilities for behavioral cache models.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_description.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_systemc.dart';
import 'package:rohd_hcl/src/memory/cache/cache_model_verilog.dart';

/// Legacy name for [CacheModelBackends].
@Deprecated('Use CacheModelBackends instead.')
typedef BehavioralCacheBackends = CacheModelBackends;

/// Backend capability for the built-in transactional cache contract.
class CacheModelBackends
    implements BehavioralModel, BehavioralSystemVerilogModel {
  @override
  final CacheModelDescription description;

  /// Creates exporters from immutable elaborated geometry.
  const CacheModelBackends(this.description);

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) =>
      generateCacheModelSystemC(description, className, options);

  @override
  String generateBehavioralSystemVerilog({required String moduleName}) =>
      CacheModelVerilog(description)
          .generateBehavioralSystemVerilog(moduleName: moduleName);
}
