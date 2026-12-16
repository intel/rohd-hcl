// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// analyze_confapp.dart
// Generates the Confapp source map and analyzes the Flutter package.
//
// 2026 December 16
// Author: Max Korbel and Copilot

import 'dart:io';

import 'confapp_tool_utils.dart';
import 'generate_module_source_assets.dart' show generateModuleSourceAssets;

Future<void> main() => runConfappCli(() async {
      final root = confappWorkspace;
      generateModuleSourceAssets(root);
      final app = Directory.fromUri(root.uri.resolve('confapp'));
      final status = await runToolProcess(
        findConfappFlutter(),
        ['analyze', '--fatal-infos'],
        app,
      );
      return status;
    });
