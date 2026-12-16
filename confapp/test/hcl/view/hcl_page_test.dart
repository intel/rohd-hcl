// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// hcl_page_test.dart
// Tests for the app
//
// 2023 December
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:convert';
import 'dart:io';

import 'package:confapp/hcl/cubit/component_cubit.dart';
import 'package:confapp/hcl/cubit/system_verilog_cubit.dart';
import 'package:confapp/hcl/hcl.dart';
import 'package:confapp/hcl/view/screen/configuration_yaml.dart';
import 'package:confapp/hcl/view/screen/dart_syntax_code_controller.dart';
import 'package:confapp/hcl/view/screen/sidebar_widget.dart';
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' as flutter_widgets;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rohd/rohd.dart' show SourceTracer;
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/component_config/components/component_registry.dart';
import 'package:rohd_schematic_viewer/schematic_viewer.dart'
    show EmbeddedSchematicViewer;
import 'package:url_launcher/link.dart';
import 'package:yaml/yaml.dart';

String? observeOutput(WidgetTester tester) {
  final widget = tester.widget<TextField>(
    find.byKey(const Key('generatedSV')),
  );
  return widget.controller?.text;
}

List<Configurator> components = componentRegistry;

const _missingToggleGateAsset =
    'assets/rohd_src/clocking/gating/toggle_gate.dart';

class _YamlFileSelector extends FileSelectorPlatform {
  XFile? fileToOpen;
  String? savePath;
  String? suggestedName;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async =>
      fileToOpen;

  @override
  Future<FileSaveLocation?> getSaveLocation({
    List<XTypeGroup>? acceptedTypeGroups,
    SaveDialogOptions options = const SaveDialogOptions(),
  }) async {
    suggestedName = options.suggestedName;
    final path = savePath;
    return path == null ? null : FileSaveLocation(path);
  }
}

class _MissingSourceAssetBundle extends CachingAssetBundle {
  _MissingSourceAssetBundle(this.missingAsset);

  final String missingAsset;

  @override
  Future<ByteData> load(String key) {
    if (key == missingAsset) {
      return Future<ByteData>.error(
        FlutterError('Unable to load asset: "$key".'),
      );
    }
    return rootBundle.load(key);
  }
}

class _StubSourceAssetBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) {
    if (key.startsWith('assets/rohd_src/')) {
      return Future.value(
          ByteData.sublistView(Uint8List.fromList(utf8.encode('// source'))));
    }
    return rootBundle.load(key);
  }
}

Future<void> pumpHclPage(
  WidgetTester tester, {
  AssetBundle? assetBundle,
}) async {
  await tester.binding.setSurfaceSize(const Size(1440, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  await tester.pumpWidget(
    MaterialApp(
      home: flutter_widgets.DefaultAssetBundle(
        bundle: assetBundle ?? rootBundle,
        child: HCLPage(
          components: components,
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> showOnlyGeneratedSv(WidgetTester tester) async {
  await tester.tap(find.byTooltip('ROHD Schematic'));
  await tester.pump();
  await tester.tap(find.byTooltip('ROHD Source'));
  await tester.pump();
}

Future<void> tapSidebarComponent(WidgetTester tester, String name) async {
  await tester.pump(const Duration(milliseconds: 300));
  final component =
      components.singleWhere((component) => component.name == name);
  final scrollable = find
      .descendant(
        of: find.byType(ComponentsSidebar),
        matching: find.byType(Scrollable),
      )
      .first;
  final category = find.byKey(PageStorageKey<String>(
    'component-category-${component.category.id}',
  ));
  await tester.scrollUntilVisible(category, 250, scrollable: scrollable);
  final group = find.byKey(PageStorageKey<String>(
    'component-group-${component.category.id}-${component.subcategory}',
  ));
  if (group.evaluate().isEmpty) {
    await tester.tap(
      find.descendant(of: category, matching: find.byType(ListTile)).first,
    );
    await tester.pump(const Duration(milliseconds: 300));
  }
  await tester.ensureVisible(group);
  await tester.pump(const Duration(milliseconds: 300));
  final tile = find.byKey(ObjectKey(component));
  if (tile.evaluate().isEmpty) {
    await tester.tap(
      find.descendant(of: group, matching: find.byType(ListTile)).first,
    );
    await tester.pump(const Duration(milliseconds: 300));
  }
  await tester.scrollUntilVisible(
    tile,
    250,
    scrollable: scrollable,
  );
  await tester.pump(const Duration(milliseconds: 300));
  await tester.ensureVisible(tile);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(tile);
}

Future<void> pumpUntilOutputContains(
  WidgetTester tester,
  String expected,
) async {
  for (var i = 0; i < 100; i++) {
    final output = find.byKey(const Key('generatedSV'));
    if (tester.any(output) &&
        tester.widget<TextField>(output).controller!.text.contains(expected)) {
      return;
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(observeOutput(tester), contains(expected));
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Complete the shared asset-backed initialization outside fake time.
    await DartSyntaxHighlighter.load();
  });

  testWidgets('YAML tab validates edits and regenerates the selected component',
      (tester) async {
    final previous = components;
    final rotate = RotateConfigurator();
    components = [rotate];
    addTearDown(() => components = previous);
    await pumpHclPage(tester, assetBundle: _StubSourceAssetBundle());
    await tester.tap(find.byTooltip('ROHD Source'));
    await tester.pump();
    await tester.tap(find.widgetWithText(Tab, 'Generated SV'));
    await tester.pumpAndSettle();
    final toggle = find.byTooltip('YAML Configuration');
    final editor = find.byKey(const Key('configurationYaml'));
    final schematic = find.byType(EmbeddedSchematicViewer, skipOffstage: false);
    String? schematicJson() =>
        tester.widget<EmbeddedSchematicViewer>(schematic).schematicJson;
    expect(
        tester.getTopLeft(toggle).dx,
        greaterThan(
            tester.getTopLeft(find.byTooltip('Synth Schematic (Yosys)')).dx));
    expect(editor, findsNothing);
    await tester.tap(find.byKey(const Key('generateRTL')));
    await pumpUntilOutputContains(tester, 'module RotateRight');
    final originalSchematic = schematicJson();
    expect(originalSchematic, contains('"RotateRight"'));

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final preview =
        loadYaml(tester.widget<TextField>(editor).controller!.text) as YamlMap;
    expect(preview['name'], 'Rotate');
    expect((preview['knobs'] as YamlMap).keys, contains('Original Width'));

    for (final (text, message) in [
      (
        '''
name: Rotate
knobs:
  Direction: {value: RotateDirection.left}
  Original Width: {value: 0}
''',
        'Must be at least 1'
      ),
      ('name: Rotate\nknobs: {Typo: {value: 1}}', 'Unknown knob "Typo"'),
      ('name: Rotate\nknobs: {', 'Invalid YAML'),
    ]) {
      await tester.enterText(editor, text);
      await tester.tap(find.text('Apply & Generate'));
      await tester.pumpAndSettle();
      expect(find.textContaining(message), findsOneWidget);
      expect(rotate.directionKnob.value, RotateDirection.right);
      expect(rotate.originalWidthKnob.value, 16);
    }
    await tester.tap(find.widgetWithText(Tab, 'Generated SV'));
    await tester.pumpAndSettle();
    expect(observeOutput(tester), contains('module RotateRight'));
    expect(schematicJson(), originalSchematic);

    await tester.tap(find.widgetWithText(Tab, 'YAML'));
    await tester.pumpAndSettle();
    await tester.enterText(editor, '''
name: Rotate
knobs:
  Fixed Rotate Amount: {value: 2}
  Fixed Rotation: {value: true}
  Original Width: {value: 12}
  Direction: {value: RotateDirection.left}
''');
    await tester.tap(find.text('Apply & Generate'));
    await tester.pump();
    expect(rotate.fixedAmountKnob.value, 2);
    expect(rotate.originalWidthKnob.value, 12);
    final width = find.descendant(
      of: find.byKey(const Key('Original Width')),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(width).controller.text, '12');
    final fixedAmount = find.descendant(
      of: find.byKey(const Key('Fixed Rotate Amount')),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(fixedAmount).controller.text, '2');
    expect(schematic, findsNothing);

    await tester.tap(find.widgetWithText(Tab, 'Generated SV'));
    await tester.pumpAndSettle();
    await pumpUntilOutputContains(tester, 'module RotateLeftFixed_W12');
    expect(schematicJson(), contains('"RotateLeftFixed_W12"'));
  });

  testWidgets('a knob edit invalidates generation started by YAML Apply',
      (tester) async {
    final previous = components;
    final rotate = RotateConfigurator();
    components = [rotate];
    addTearDown(() => components = previous);
    await pumpHclPage(tester, assetBundle: _StubSourceAssetBundle());
    await showOnlyGeneratedSv(tester);
    await tester.tap(find.byTooltip('YAML Configuration'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('configurationYaml')),
        'name: Rotate\nknobs: {Original Width: {value: 12}}');
    await tester.tap(find.text('Apply & Generate'));
    await tester.pump(const Duration(milliseconds: 20));

    final width = find.descendant(
      of: find.byKey(const Key('Original Width')),
      matching: find.byType(EditableText),
    );
    final outputs = tester.element(width).read<SystemVerilogCubit>();
    expect(outputs.state.generationState, GenerationState.loading);
    await tester.enterText(width, '13');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(rotate.originalWidthKnob.value, 13);
    expect(outputs.state.generationState, GenerationState.initial);
  });

  testWidgets('YAML file actions validate before applying or saving',
      (tester) async {
    final previous = components;
    final rotate = RotateConfigurator()..fixedKnob.value = true;
    components = [rotate];
    addTearDown(() => components = previous);
    final originalSelector = FileSelectorPlatform.instance;
    final selector = _YamlFileSelector();
    FileSelectorPlatform.instance = selector;
    addTearDown(() => FileSelectorPlatform.instance = originalSelector);
    await pumpHclPage(tester, assetBundle: _StubSourceAssetBundle());
    await showOnlyGeneratedSv(tester);
    await tester.tap(find.byTooltip('YAML Configuration'));
    await tester.pumpAndSettle();
    final editor = find.byKey(const Key('configurationYaml'));

    const invalid = 'name: CSR Example\nknobs: {}\n';
    selector.fileToOpen =
        XFile.fromData(utf8.encode(invalid), name: 'wrong.yml');
    await tester.tap(find.text('Open YAML'));
    await tester.pumpAndSettle();
    expect(find.textContaining('not "Rotate"'), findsOneWidget);
    expect(rotate.fixedKnob.value, isTrue);
    await tester.tap(find.text('Save YAML'));
    await tester.pumpAndSettle();
    expect(selector.suggestedName, isNull);

    final original = RotateConfigurator()..originalWidthKnob.value = 20;
    final savedYaml = encodeConfigurationYaml(original);
    selector.fileToOpen =
        XFile.fromData(utf8.encode(savedYaml), name: 'Rotate.yaml');
    await tester.tap(find.text('Open YAML'));
    await tester.pumpAndSettle();
    expect(rotate.fixedKnob.value, isFalse);
    expect(rotate.originalWidthKnob.value, 20);
    expect(tester.widget<TextField>(editor).controller!.text, savedYaml);

    await tester.enterText(editor, savedYaml.replaceFirst('20', '24'));
    await tester.tap(find.text('Save YAML'));
    await tester.pumpAndSettle();
    expect(selector.suggestedName, 'Rotate.yaml');
    expect(rotate.originalWidthKnob.value, 20);
  });

  test('YAML file helpers save and read the complete document', () async {
    final originalSelector = FileSelectorPlatform.instance;
    final dir = Directory.systemTemp.createTempSync('confapp_yaml_test_');
    final path = '${dir.path}/rotate.yaml';
    final selector = _YamlFileSelector()..savePath = path;
    FileSelectorPlatform.instance = selector;
    addTearDown(() {
      FileSelectorPlatform.instance = originalSelector;
      final file = File(path);
      if (file.existsSync()) {
        file.deleteSync();
      }
      dir.deleteSync();
    });
    final text = encodeConfigurationYaml(RotateConfigurator());
    await writeConfigurationYamlFile(text, 'rotate.yaml');
    expect(await File(path).readAsString(), text);
    selector.fileToOpen = XFile(path);
    expect(await readConfigurationYamlFile(), text);
  });

  testWidgets('attention formats are named, shared, and safely removable',
      (tester) async {
    final previous = components;
    final cfg = FixedPointAttentionConfigurator();
    components = [cfg];
    addTearDown(() => components = previous);
    await pumpHclPage(tester, assetBundle: _StubSourceAssetBundle());
    await showOnlyGeneratedSv(tester);
    expect(
      tester
          .widget<IconButton>(
            find.byWidgetPredicate((widget) =>
                widget is IconButton &&
                widget.tooltip == 'At least 6 entries are required.'),
          )
          .onPressed,
      isNull,
    );
    expect(find.text('Format 0: Query/Key'), findsOneWidget);
    expect(find.text('Query/Key Format'), findsOneWidget);
    expect(find.text('Format 5: Reciprocal'), findsOneWidget);
    final add = find.byTooltip('Add entry');
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(cfg.formatsKnob.definitionsKnob.count, 7);
    expect(find.text('Count: 7'), findsOneWidget);
    final removeUnused = find.byTooltip('Remove last entry');
    await tester.ensureVisible(removeUnused);
    await tester.tap(removeUnused);
    await tester.pumpAndSettle();
    expect(cfg.formatsKnob.definitionsKnob.count, 6);
    final label = find.byKey(const Key('Label')).first;
    await tester.ensureVisible(label);
    await tester.enterText(label, 'Shared keys');
    await tester.pump();
    expect(
      tester
          .widget<EditableText>(
            find.descendant(of: label, matching: find.byType(EditableText)),
          )
          .focusNode
          .hasFocus,
      isTrue,
    );
    expect(find.text('Format 0: Shared keys'), findsOneWidget);
    expect(find.text('Shared keys Format'), findsOneWidget);
    final lastRole = find.byKey(const Key('Reciprocal'));
    await tester.ensureVisible(lastRole);
    await tester.tap(lastRole);
    await tester.pumpAndSettle();
    await tester.tap(find.text('0: Shared keys').last);
    await tester.pumpAndSettle();
    expect(
      cfg.formatsKnob.assignments[AttentionFormatRole.reciprocal]!.value,
      0,
    );
    final enabledRemove = find.byTooltip('Remove last entry');
    await tester.ensureVisible(enabledRemove);
    await tester.tap(enabledRemove);
    await tester.pumpAndSettle();
    expect(cfg.formatsKnob.definitionsKnob.count, 5);
    expect(find.text('Format 5: Reciprocal'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Reed-Solomon architecture changes controls and generates RTL',
      (tester) async {
    await pumpHclPage(tester);
    await showOnlyGeneratedSv(tester);
    await tapSidebarComponent(tester, 'Reed-Solomon');
    await tester.pump();

    expect(find.byKey(const Key('Correction Capacity')), findsOneWidget);
    expect(find.byKey(const Key('Erasure Count')), findsNothing);
    final architecture = find.byKey(const Key('Architecture'));
    await tester.ensureVisible(architecture);
    await tester.tap(architecture);
    await tester.pump(const Duration(milliseconds: 300));
    final erasureChoice = find.text('Errors and Erasures Decoder').last;
    await tester.ensureVisible(erasureChoice);
    await tester.tap(erasureChoice);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('Erasure Count')), findsOneWidget);

    final generate = find.byKey(const Key('generateRTL'));
    await tester.ensureVisible(generate);
    await tester.tap(generate);
    await pumpUntilOutputContains(tester, 'ReedSolomonErasureDecoder');
    expect(tester.takeException(), isNull);
  });

  test('sorts components alphabetically without mutating the input', () {
    final input = <Configurator>[
      RotateConfigurator(),
      ApbCsrCompleterConfigurator(),
      CountConfigurator(),
    ];
    final originalOrder = input.map((component) => component.name).toList();
    final cubit = ComponentCubit(input);
    addTearDown(cubit.close);

    expect(
      cubit.components.map((component) => component.name),
      orderedEquals(['APB CSR Completer', 'Count', 'Rotate']),
    );
    expect(cubit.state, same(input.first));
    expect(
      input.map((component) => component.name),
      orderedEquals(originalOrder),
    );
  });

  testWidgets('should return message to click generate when page load',
      (tester) async {
    await pumpHclPage(tester);

    expect(
      find.text('Click "Generate" to see the ROHD schematic'),
      findsOneWidget,
    );
  });

  testWidgets('edits binary and nested compressor configuration controls',
      (tester) async {
    final prbs = components.whereType<PrbsCheckerConfigurator>().single;
    final mac = components.whereType<MultiplyAccumulateConfigurator>().single;
    addTearDown(() {
      prbs.customPolynomialKnob.value = false;
      prbs.polynomialKnob.value = 'c1';
      mac.customDelayKnob.value = false;
      (mac.compressionDelayKnob.subKnobs['3:2 Sum']! as StringConfigKnob)
          .value = '1, 1, 1';
    });

    await pumpHclPage(tester, assetBundle: _StubSourceAssetBundle());
    await showOnlyGeneratedSv(tester);
    await tapSidebarComponent(tester, 'PRBS Checker');
    await tester.pump();
    await tester.tap(find.descendant(
      of: find.byKey(const Key('Custom Polynomial')),
      matching: find.byType(Checkbox),
    ));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('Polynomial (hex)')), '13');
    expect(prbs.polynomialKnob.value, '13');

    await tapSidebarComponent(tester, 'Compression Tree Multiply-Accumulate');
    await tester.pump();
    final customDelay = find.byKey(const Key('Custom Delay Tables'));
    await tester.ensureVisible(customDelay);
    await tester.tap(find.descendant(
      of: customDelay,
      matching: find.byType(Checkbox),
    ));
    await tester.pump();
    final sum = find.byKey(const Key('3:2 Sum'));
    await tester.ensureVisible(sum);
    await tester.enterText(sum, '2, 3, 4');
    expect(mac.compressionDelayKnob.resolve().compressor3.sum, [2, 3, 4]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows a popup when a ROHD source asset is missing',
      (tester) async {
    await pumpHclPage(
      tester,
      assetBundle: _MissingSourceAssetBundle(_missingToggleGateAsset),
    );
    await tester.tap(find.byTooltip('ROHD Schematic'));
    await tester.pump();
    await tapSidebarComponent(tester, 'Toggle Gate');
    await tester.pump();
    await tester.tap(find.byKey(const Key('generateRTL')));

    for (var i = 0; i < 100; i++) {
      if (tester.any(find.text('Missing source asset'))) {
        break;
      }
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Missing source asset'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining(_missingToggleGateAsset),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  });

  testWidgets('loads Reed-Solomon source from the app bundle', (tester) async {
    final previous = components;
    components = [ReedSolomonConfigurator()];
    addTearDown(() => components = previous);
    await pumpHclPage(tester);
    await tester.tap(find.widgetWithText(Tab, 'ROHD Source'));
    await tester.pump();

    final source = find.byWidgetPredicate((widget) =>
        widget is TextField &&
        (widget.controller?.text.contains('class ReedSolomonDecoder') ??
            false));
    for (var i = 0; i < 100 && source.evaluate().isEmpty; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(source, findsOneWidget);
    expect(find.text('Missing source asset'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows component taxonomy categories and subcategories',
      (tester) async {
    await pumpHclPage(tester);

    expect(find.text('Arithmetic'), findsOneWidget);
    expect(find.text('Accumulation'), findsNothing);
    await tester.tap(find.text('Arithmetic'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Accumulation'), findsOneWidget);
  });

  testWidgets('selects and generates experimental cache RTL', (tester) async {
    await pumpHclPage(tester);
    await showOnlyGeneratedSv(tester);
    await tapSidebarComponent(tester, 'Serialized Cache (Experimental)');
    await tester.pump();

    expect(find.text('Transaction Port Count'), findsOneWidget);
    expect(find.textContaining('Behavioral'), findsNothing);
    await tester.tap(find.byKey(const Key('generateRTL')));
    await pumpUntilOutputContains(tester, 'module SerializedCache_');
    expect(observeOutput(tester), contains('module InferredSram_'));
    await tester.tap(find.byTooltip('ROHD Source'));
    for (var i = 0; i < 100; i++) {
      if (tester.any(find.text('serialized_cache.dart'))) {
        break;
      }
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('serialized_cache.dart'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('uses a bundled monospace font for generated source',
      (tester) async {
    await pumpHclPage(tester);
    await showOnlyGeneratedSv(tester);

    await tester.tap(find.byKey(const Key('generateRTL')));
    await pumpUntilOutputContains(tester, 'module');

    final generatedSv = find.byKey(const Key('generatedSV'));
    final generatedSvField = tester.widget<TextField>(generatedSv);
    expect(generatedSvField.style?.fontFamily, 'RobotoMono');
    expect(generatedSvField.style?.fontFamilyFallback, contains('monospace'));

    final horizontalScrollbar = find.ancestor(
      of: generatedSv,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollbar &&
            widget.scrollbarOrientation == ScrollbarOrientation.top,
      ),
    );
    expect(horizontalScrollbar, findsOneWidget);

    final scrollbar = tester.widget<Scrollbar>(horizontalScrollbar);
    final scrollController = scrollbar.controller!;
    expect(scrollController.position.maxScrollExtent, greaterThan(0));

    scrollController.jumpTo(scrollController.position.maxScrollExtent / 2);
    await tester.pump();

    const materialScrollbarMargin = 2.0;
    const minimumContentGap = 2.0;
    final minimumClearance =
        scrollbar.thickness! + materialScrollbarMargin + minimumContentGap;
    final actualClearance = tester.getTopLeft(generatedSv).dy -
        tester.getTopLeft(horizontalScrollbar).dy;

    expect(actualClearance, greaterThanOrEqualTo(minimumClearance));
  });

  testWidgets('an 80-column line scrolls only when the code pane is narrower',
      (tester) async {
    final line = '//'.padRight(80, 'M');
    await pumpHclPage(tester, assetBundle: _StubSourceAssetBundle());
    await tester.binding.setSurfaceSize(const Size(2000, 900));
    await tester.pump();
    await showOnlyGeneratedSv(tester);
    tester
        .element(find.byKey(const Key('generateRTL')))
        .read<SystemVerilogCubit>()
        .setRTL(line, '', 'test', 'WideSource');
    await tester.pump();
    final source = find.byKey(const Key('generatedSV'));
    final scrollbar = find.ancestor(
      of: source,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Scrollbar &&
            widget.scrollbarOrientation == ScrollbarOrientation.top,
      ),
    );
    final position = tester.widget<Scrollbar>(scrollbar).controller!.position;
    expect(tester.getSize(source).width, position.viewportDimension);
    expect(position.maxScrollExtent, 0);
    final wideWidth = position.viewportDimension;
    final lineHeight = tester.getSize(source).height;

    await tester.binding.setSurfaceSize(const Size(800, 900));
    await tester.pump();
    expect(position.viewportDimension, lessThan(wideWidth));
    expect(position.maxScrollExtent, greaterThan(0));
    expect(tester.getSize(source).height, lineHeight);
  });

  testWidgets('knob panel links to the selected component or family guide',
      (tester) async {
    final previous = components;
    final csr = CsrExampleConfigurator();
    final lfsr = SerialLfsrConfigurator();
    components = [csr, lfsr];
    addTearDown(() => components = previous);
    await pumpHclPage(tester, assetBundle: _StubSourceAssetBundle());

    final link = find.byKey(const Key('componentDocumentation'));
    expect(
        find.ancestor(of: link, matching: find.byType(Form)), findsOneWidget);
    expect(find.descendant(of: link, matching: find.text('csr.md')),
        findsOneWidget);
    expect(
      tester.widget<Link>(link).uri.toString(),
      'https://github.com/intel/rohd-hcl/blob/main/doc/components/csr.md'
      '#csr-configurator',
    );

    tester.element(link).read<ComponentCubit>().setSelectedComponent(lfsr);
    await tester.pump();
    expect(find.descendant(of: link, matching: find.text('binary_math.md')),
        findsOneWidget);
    expect(
      tester.widget<Link>(link).uri.toString(),
      'https://github.com/intel/rohd-hcl/blob/main/doc/components/binary_math.md'
      '#recurrences-and-signatures',
    );
  });

  testWidgets('retains nested source traces while the source tab is hidden',
      (tester) async {
    await pumpHclPage(tester);
    await showOnlyGeneratedSv(tester);
    await tapSidebarComponent(tester, 'Ripple Carry Adder');
    await tester.pump();

    await tester.tap(find.byKey(const Key('generateRTL')));
    await pumpUntilOutputContains(tester, 'RippleCarryAdder');
    expect(SourceTracer.isActive, isFalse);

    await tester.tap(find.byTooltip('ROHD Source'));
    for (var i = 0; i < 100; i++) {
      if (tester.any(find.text('adder.dart'))) {
        break;
      }
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('adder.dart'), findsOneWidget);
    expect(find.text('ripple_carry_adder.dart'), findsOneWidget);
    expect(SourceTracer.isActive, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('should return changes when fields is manipulated',
      (tester) async {
    await pumpHclPage(tester);
    await showOnlyGeneratedSv(tester);

    final directionKnob = find.byKey(const Key('Direction'));
    final btnGenerateRTL = find.byKey(const Key('generateRTL'));

    // tap on the rotate direction field
    await tester.tap(directionKnob);
    await tester.pump(const Duration(milliseconds: 300));

    // change the text to left
    final rightButton = find.text('left').last;
    await tester.tap(rightButton);
    await tester.pump(const Duration(milliseconds: 300));

    // tap on the generate RTL button
    await tester.tap(btnGenerateRTL);

    await pumpUntilOutputContains(tester, 'RotateLeft');

    expect(observeOutput(tester), contains('RotateLeft'));
  });

  testWidgets('integer parameters validate, step and generate with the edit',
      (tester) async {
    await pumpHclPage(tester);
    await showOnlyGeneratedSv(tester);
    await tapSidebarComponent(tester, 'Rotate');
    await tester.pump();
    final rotate =
        components.singleWhere((component) => component is RotateConfigurator)
            as RotateConfigurator;
    final field = find.descendant(
      of: find.byKey(const Key('Original Width')),
      matching: find.byType(TextFormField),
    );
    final original = rotate.originalWidthKnob.value;
    await tester.enterText(field, '0');
    await tester.pump();
    expect(rotate.originalWidthKnob.value, original);
    await tester.tap(find.byKey(const Key('generateRTL')));
    await tester.pump();
    expect(find.text('Must be at least 1'), findsOneWidget);

    await tester.enterText(field, '0x10');
    await tester.pump();
    expect(rotate.originalWidthKnob.value, 16);
    await tester.tap(find.byTooltip('Increase Original Width'));
    await tester.pump();
    expect(rotate.originalWidthKnob.value, 17);
    await tester.tap(find.byKey(const Key('generateRTL')));
    await pumpUntilOutputContains(tester, 'input logic [16:0]');
    expect(tester.takeException(), isNull);
  });

  testWidgets('output toolbar unpinned by lock icon slides in on hover',
      (tester) async {
    Finder tooltip(String message) => find.byWidgetPredicate(
          (w) => w is Tooltip && w.message == message,
        );

    await pumpHclPage(tester);
    expect(tooltip('Unpin output toolbar'), findsOneWidget);
    final barTop = tester.getTopLeft(find.byType(AppBar).last).dy;
    final barCenterX = tester.getCenter(find.byType(AppBar).last).dx;

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(Offset(barCenterX, barTop + 60));
    await tester.pump();

    await tester.tap(tooltip('Unpin output toolbar'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tooltip('Pin output toolbar'), findsOneWidget);
    expect(tester.getTopLeft(tooltip('Pin output toolbar')).dy,
        lessThan(barTop - 20));

    await mouse.moveTo(Offset(barCenterX, barTop + 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getTopLeft(tooltip('Pin output toolbar')).dy,
        greaterThanOrEqualTo(barTop - 1));

    await mouse.moveTo(Offset(barCenterX, barTop + 200));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getTopLeft(tooltip('Pin output toolbar')).dy,
        lessThan(barTop - 20));
  });

  testWidgets('components menu unpinned by lock icon slides in on hover',
      (tester) async {
    Finder tooltip(String message) => find.byWidgetPredicate(
          (w) => w is Tooltip && w.message == message,
        );

    await pumpHclPage(tester);
    expect(tooltip('Unpin components menu'), findsOneWidget);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(const Offset(800, 450));
    await tester.pump();

    await tester.tap(tooltip('Unpin components menu'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tooltip('Pin components menu'), findsOneWidget);
    expect(tester.getTopLeft(tooltip('Pin components menu')).dx, lessThan(0));

    await mouse.moveTo(const Offset(4, 450));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
        tester.getTopLeft(tooltip('Pin components menu')).dx, greaterThan(0));

    await mouse.moveTo(const Offset(800, 450));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getTopLeft(tooltip('Pin components menu')).dx, lessThan(0));

    await mouse.moveTo(const Offset(4, 450));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(tooltip('Pin components menu'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tooltip('Unpin components menu'), findsOneWidget);
    expect(
        tester.getTopLeft(tooltip('Unpin components menu')).dx, greaterThan(0));
  });

  testWidgets('shows stable labels for type-valued choices', (tester) async {
    await pumpHclPage(tester);

    await tapSidebarComponent(tester, 'One-hot Converter');
    await tester.pump();

    final directionKnob = find.byKey(const Key('Direction'));
    expect(
      find.descendant(
        of: directionKnob,
        matching: find.text('OneHotToBinary'),
      ),
      findsOneWidget,
    );

    await tester.tap(directionKnob);
    await tester.pump();

    expect(find.text('BinaryToOneHot').last, findsOneWidget);
  });

  testWidgets('should transit to another component when clicked on sidebar',
      (tester) async {
    await pumpHclPage(tester);
    await showOnlyGeneratedSv(tester);

    final btnGenerateRTL = find.byKey(const Key('generateRTL'));

    // tap on the priority Arbiter located in the sidebar
    await tapSidebarComponent(tester, 'Priority Arbiter');

    await tester.pump();

    // tap on the generate RTL button
    await tester.tap(btnGenerateRTL);

    await pumpUntilOutputContains(tester, 'PriorityArbiter');

    expect(observeOutput(tester), contains('PriorityArbiter'));
  });

  testWidgets('discards generation when the selected component changes',
      (tester) async {
    await pumpHclPage(tester);
    await showOnlyGeneratedSv(tester);

    await tester.tap(find.byKey(const Key('generateRTL')));
    await tester.pump(const Duration(milliseconds: 20));
    await tapSidebarComponent(tester, 'Priority Arbiter');
    await tester.pump(const Duration(milliseconds: 300));

    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('generateRTL')));
    await pumpUntilOutputContains(tester, 'PriorityArbiter');

    expect(observeOutput(tester), contains('PriorityArbiter'));
  });
}
