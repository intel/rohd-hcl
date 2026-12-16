// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// component_documentation_links_test.dart
// Tests that configurator documentation destinations exist.
//
// 2026 December 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd_hcl/src/component_config/components/component_registry.dart';
import 'package:test/test.dart';

// Confapp is not a dependency in the Dart-only package configuration.
// ignore: avoid_relative_lib_imports
import '../../confapp/lib/hcl/component_documentation.dart';

void main() {
  test('catalog documentation files and section anchors exist', () {
    const prefix = '/intel/rohd-hcl/blob/main/doc/';
    for (final component in componentRegistry) {
      final uri = componentDocumentation(component);
      expect(uri.host, 'github.com', reason: component.name);
      expect(uri.path, startsWith(prefix), reason: component.name);
      final file = File('doc/${uri.path.substring(prefix.length)}');
      expect(file.existsSync(), isTrue, reason: '${component.name}: $uri');
      if (uri.hasFragment) {
        final headings = file.readAsLinesSync().where(
              (line) => RegExp(r'^#{1,6}\s').hasMatch(line),
            );
        final anchors = headings.map((heading) => heading
            .replaceFirst(RegExp(r'^#{1,6}\s+'), '')
            .toLowerCase()
            .replaceAll(RegExp(r'[^\w\s-]'), '')
            .replaceAll(' ', '-'));
        expect(anchors, contains(uri.fragment),
            reason: '${component.name}: $uri');
      }
    }
  });
}
