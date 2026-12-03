// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// configuration_yaml.dart
// YAML serialization and file handling for component settings.
//
// 2026 December 3
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:convert';

import 'package:confapp/hcl/view/screen/browser_interop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
// Drafts use the same constructors as the Confapp catalog.
// ignore: implementation_imports
import 'package:rohd_hcl/src/component_config/components/component_registry.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

const _yamlFiles = XTypeGroup(
  label: 'YAML',
  extensions: ['yaml', 'yml'],
  uniformTypeIdentifiers: ['public.yaml'],
);

/// Presents the configurator's saved-settings schema as editable YAML.
String encodeConfigurationYaml(Configurator component) {
  final yaml = YamlEditor('')..update([], jsonDecode(component.toJson()));
  return '${yaml.toString().trimRight()}\n';
}

/// Validates settings without changing [component], returning the merged JSON.
String validateConfigurationYaml(String text, Configurator component) {
  final Object? document;
  try {
    document = loadYaml(text);
  } on YamlException catch (error) {
    throw FormatException('Invalid YAML: $error');
  }
  if (document is! YamlMap ||
      document['name'] is! String ||
      document['knobs'] is! YamlMap) {
    throw const FormatException('Expected a component name and a knobs map.');
  }
  if (document['name'] != component.name) {
    throw FormatException(
        'Settings are for "${document['name']}", not "${component.name}".');
  }
  if (document.keys.any((key) => key != 'name' && key != 'knobs')) {
    throw const FormatException('Only name and knobs are allowed at the top.');
  }
  final String input;
  try {
    input = jsonEncode(document);
    // Nested YAML mappings must use JSON-compatible keys and values.
    // ignore: avoid_catching_errors
  } on JsonUnsupportedObjectError {
    throw const FormatException(
        'Knob names must be strings and settings must be JSON-compatible.');
  }

  final draft = componentRegistry.firstWhere(
    (candidate) =>
        candidate.runtimeType == component.runtimeType &&
        candidate.name == component.name,
    orElse: () => throw FormatException(
        'No catalog configuration is available for "${component.name}".'),
  );
  FormatException invalid(Object error) =>
      FormatException('Invalid settings for "${component.name}": $error');
  try {
    draft
      ..loadJson(component.toJson())
      ..loadJson(input)
      ..createModule();
    return draft.toJson();
  } on RohdHclException catch (error) {
    throw invalid(error.message);
  } on Exception catch (error) {
    throw invalid(error);
    // Knob loaders throw on range, type, or unavailable-choice errors.
    // ignore: avoid_catching_errors
  } on ArgumentError catch (error) {
    throw invalid(error);
    // Incorrectly typed YAML can fail a typed cast in a knob loader.
    // ignore: avoid_catching_errors
  } on TypeError catch (error) {
    throw invalid(error);
    // An unavailable choice can fail the loader's lookup.
    // ignore: avoid_catching_errors
  } on StateError catch (error) {
    throw invalid(error);
  }
}

/// Opens a YAML document; returns null when the user cancels the picker.
Future<String?> readConfigurationYamlFile() async {
  final file = await openFile(acceptedTypeGroups: const [_yamlFiles]);
  return file == null ? null : await file.readAsString();
}

/// Saves YAML using a browser download or the platform save dialog.
Future<void> writeConfigurationYamlFile(String text, String fileName) async {
  if (kIsWeb) {
    downloadFile(content: text, fileName: fileName);
    return;
  }
  final target = await getSaveLocation(
    acceptedTypeGroups: const [_yamlFiles],
    suggestedName: fileName,
  );
  if (target != null) {
    final file = XFile.fromData(utf8.encode(text), name: fileName);
    await file.saveTo(target.path);
  }
}
