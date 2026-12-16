// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// generate_module_source_assets.dart
// Statically generates confapp/lib/hcl/module_source_assets.dart from public
// Module declarations under lib/.
//
// 2026 December 11
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:io';

class _ClassDecl {
  final String name;
  final String? superclass;
  final bool isAbstract;
  final String filePath; // Relative to repo root, POSIX separators.
  final String assetPath; // Relative to assets/, e.g. rohd_src/...

  _ClassDecl({
    required this.name,
    required this.superclass,
    required this.isAbstract,
    required this.filePath,
    required this.assetPath,
  });
}

class _ExportEdge {
  final String targetPath;
  final Set<String>? showNames;
  final Set<String>? hideNames;

  _ExportEdge({
    required this.targetPath,
    required this.showNames,
    required this.hideNames,
  });
}

String _posix(String path) => path.replaceAll(r'\', '/');

String _stripCommentsAndStrings(String source) {
  final out = StringBuffer();
  var i = 0;
  final n = source.length;
  while (i < n) {
    final c = source[i];
    final next = i + 1 < n ? source[i + 1] : '';
    if (c == '/' && next == '/') {
      while (i < n && source[i] != '\n') {
        i++;
      }
      continue;
    }
    if (c == '/' && next == '*') {
      i += 2;
      while (i + 1 < n && !(source[i] == '*' && source[i + 1] == '/')) {
        i++;
      }
      i += 2;
      continue;
    }
    if (c == "'" || c == '"') {
      final triple = i + 2 < n && source[i + 1] == c && source[i + 2] == c;
      final quote = c;
      i += triple ? 3 : 1;
      out.write(' ');
      while (i < n) {
        if (!triple && source[i] == r'\') {
          i += 2;
          continue;
        }
        if (triple) {
          if (i + 2 < n &&
              source[i] == quote &&
              source[i + 1] == quote &&
              source[i + 2] == quote) {
            i += 3;
            break;
          }
        } else if (source[i] == quote) {
          i++;
          break;
        }
        i++;
      }
      continue;
    }
    out.write(c);
    i++;
  }
  return out.toString();
}

List<_ClassDecl> _parseClasses(String relPath, String rawSource) {
  final cleaned = _stripCommentsAndStrings(rawSource);
  final assetPath = relPath.replaceFirst('lib/src/', 'rohd_src/');
  final results = <_ClassDecl>[];

  // Match class declarations (including modifiers and generic parameters).
  final headerRe = RegExp(
    r'(?:^|\n)[ \t]*'
    r'(?<mods>(?:(?:abstract|base|final|interface|sealed|mixin)\s+)*)'
    r'class\s+(?<name>[A-Za-z_][A-Za-z0-9_]*)',
  );

  for (final match in headerRe.allMatches(cleaned)) {
    final mods = match.namedGroup('mods') ?? '';
    final name = match.namedGroup('name')!;
    // Skip classes annotated with @visibleForTesting or @internal.
    final lookbackStart = match.start > 160 ? match.start - 160 : 0;
    final preceding = cleaned.substring(lookbackStart, match.start);
    final lastStmtEnd = preceding.lastIndexOf(RegExp('[;{}]'));
    final annotations =
        lastStmtEnd >= 0 ? preceding.substring(lastStmtEnd + 1) : preceding;
    if (!name.startsWith('_') &&
        (annotations.contains('@visibleForTesting') ||
            annotations.contains('@internal'))) {
      continue;
    }
    final isAbstract = mods.contains('abstract');

    // Scan forward from end of class name to `{` or `;` to extract `extends`.
    var pos = match.end;
    var angleDepth = 0;
    final headerBuf = StringBuffer();
    while (pos < cleaned.length) {
      final ch = cleaned[pos];
      if (ch == '<') {
        angleDepth++;
      } else if (ch == '>') {
        if (angleDepth > 0) {
          angleDepth--;
        }
      } else if (angleDepth == 0 && (ch == '{' || ch == ';')) {
        break;
      } else if (angleDepth == 0) {
        headerBuf.write(ch);
      }
      pos++;
    }
    final clause = headerBuf.toString();
    final extMatch = RegExp(
            r'\bextends\s+(?:[A-Za-z_][A-Za-z0-9_]*\.)?([A-Za-z_][A-Za-z0-9_]*)')
        .firstMatch(clause);
    final superclass = extMatch?.group(1);

    results.add(_ClassDecl(
      name: name,
      superclass: superclass,
      isAbstract: isAbstract,
      filePath: relPath,
      assetPath: assetPath,
    ));
  }
  return results;
}

List<_ExportEdge> _parseExports(
  String filePath,
  String rawSource,
  String repoRoot,
) {
  final results = <_ExportEdge>[];
  final dirUri = File('$repoRoot/$filePath').parent.uri;
  final rootUri = Directory(repoRoot).uri;

  final exportRe = RegExp(
    r'''(?:^|\n)[ \t]*export\s+['"]([^'"]+)['"]([^;]*);''',
    multiLine: true,
  );
  for (final match in exportRe.allMatches(rawSource)) {
    final uriStr = match.group(1)!;
    final combinators = match.group(2) ?? '';
    String targetRel;
    if (uriStr.startsWith('package:rohd_hcl/')) {
      targetRel = 'lib/${uriStr.substring('package:rohd_hcl/'.length)}';
    } else if (uriStr.startsWith('package:') || uriStr.startsWith('dart:')) {
      continue;
    } else {
      final resolved = dirUri.resolve(uriStr);
      final resolvedPath = _posix(resolved.toFilePath());
      final rootPath = _posix(rootUri.toFilePath());
      if (!resolvedPath.startsWith(rootPath)) {
        continue;
      }
      targetRel = resolvedPath.substring(rootPath.length);
    }

    Set<String>? showNames;
    Set<String>? hideNames;
    final showMatch = RegExp(r'\bshow\s+([A-Za-z0-9_,\s]+?)(?=\bhide\b|$)')
        .firstMatch(combinators);
    if (showMatch != null) {
      showNames = showMatch
          .group(1)!
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toSet();
    }
    final hideMatch = RegExp(r'\bhide\s+([A-Za-z0-9_,\s]+?)(?=\bshow\b|$)')
        .firstMatch(combinators);
    if (hideMatch != null) {
      hideNames = hideMatch
          .group(1)!
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toSet();
    }

    results.add(_ExportEdge(
      targetPath: targetRel,
      showNames: showNames,
      hideNames: hideNames,
    ));
  }
  return results;
}

List<String> _parseParts(String filePath, String rawSource, String repoRoot) {
  final results = <String>[];
  final dirUri = File('$repoRoot/$filePath').parent.uri;
  final rootUri = Directory(repoRoot).uri;
  final partRe = RegExp(r'''(?:^|\n)[ \t]*part\s+['"]([^'"]+)['"]\s*;''');
  for (final match in partRe.allMatches(rawSource)) {
    final resolved = dirUri.resolve(match.group(1)!);
    final resolvedPath = _posix(resolved.toFilePath());
    final rootPath = _posix(rootUri.toFilePath());
    if (resolvedPath.startsWith(rootPath)) {
      results.add(resolvedPath.substring(rootPath.length));
    }
  }
  return results;
}

void main(List<String> args) {
  generateModuleSourceAssets(
      File.fromUri(Platform.script).parent.parent.parent.absolute);
}

/// Generates Confapp's source map and returns the assets it references.
Set<String> generateModuleSourceAssets(Directory rootDir) {
  final repoRoot = _posix(rootDir.path);

  // 1. Scan all lib/src/**/*.dart files for classes, exports, and parts.
  final allFiles = <String, String>{};
  final classesByFile = <String, List<_ClassDecl>>{};
  final allClassesByName = <String, List<_ClassDecl>>{};

  final libDir = Directory('$repoRoot/lib');
  for (final entity in libDir.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) {
      continue;
    }
    final relPath = _posix(entity.path).substring(repoRoot.length + 1);
    final content = entity.readAsStringSync();
    allFiles[relPath] = content;
    if (relPath.startsWith('lib/src/')) {
      final decls = _parseClasses(relPath, content);
      classesByFile[relPath] = decls;
      for (final decl in decls) {
        allClassesByName.putIfAbsent(decl.name, () => []).add(decl);
      }
    }
  }

  // 2. Helper: resolve exported class declarations from any library file.
  Map<String, _ClassDecl> resolveExportedClasses(String entryPath) {
    final visited = <String>{};

    Map<String, _ClassDecl> walk(String path) {
      if (!visited.add(path)) {
        return {};
      }
      final source = allFiles[path];
      if (source == null) {
        return {};
      }
      final exported = <String, _ClassDecl>{};
      for (final decl in classesByFile[path] ?? const <_ClassDecl>[]) {
        if (!decl.name.startsWith('_')) {
          exported[decl.name] = decl;
        }
      }
      for (final partPath in _parseParts(path, source, repoRoot)) {
        for (final decl in classesByFile[partPath] ?? const <_ClassDecl>[]) {
          if (!decl.name.startsWith('_')) {
            exported[decl.name] = decl;
          }
        }
      }
      for (final edge in _parseExports(path, source, repoRoot)) {
        final sub = walk(edge.targetPath);
        for (final entry in sub.entries) {
          if (edge.showNames != null && !edge.showNames!.contains(entry.key)) {
            continue;
          }
          if (edge.hideNames != null && edge.hideNames!.contains(entry.key)) {
            continue;
          }
          exported[entry.key] = entry.value;
        }
      }
      return exported;
    }

    return walk(entryPath);
  }

  // Known upstream ROHD Module base classes.
  const rohdModuleBases = {
    'Module',
    'ExternalSystemVerilogModule',
    'ExternalModule',
    'SystemVerilog',
  };

  bool isModuleDecl(_ClassDecl decl, Map<String, _ClassDecl> scope) {
    final seen = <String>{decl.name};
    var current = decl.superclass;
    while (current != null) {
      if (rohdModuleBases.contains(current)) {
        return true;
      }
      if (!seen.add(current)) {
        return false;
      }
      final next = scope[current] ?? allClassesByName[current]?.first;
      current = next?.superclass;
    }
    return false;
  }

  int inheritanceDepth(_ClassDecl decl, Map<String, _ClassDecl> scope) {
    final seen = <String>{decl.name};
    var depth = 0;
    var current = decl.superclass;
    while (current != null && !rohdModuleBases.contains(current)) {
      if (!seen.add(current)) {
        break;
      }
      depth++;
      final next = scope[current] ?? allClassesByName[current]?.first;
      current = next?.superclass;
    }
    return depth;
  }

  // 3. Collect barrel-exported concrete Module classes.
  final barrelExports = resolveExportedClasses('lib/rohd_hcl.dart');
  final barrelModules = <String, _ClassDecl>{
    for (final entry in barrelExports.entries)
      if (!entry.value.isAbstract && isModuleDecl(entry.value, barrelExports))
        entry.key: entry.value,
  };

  // 4. Collect secondary public entrypoints under lib/ (outside lib/src/).
  final secondaryEntrypoints = allFiles.keys
      .where((p) => p != 'lib/rohd_hcl.dart' && !p.startsWith('lib/src/'))
      .toList()
    ..sort();

  // Map secondary import URI -> concrete Module decls whose file differs from
  // barrel (or aren't in barrel).
  final secondaryImports = <String, List<_ClassDecl>>{};
  for (final entry in secondaryEntrypoints) {
    final exports = resolveExportedClasses(entry);
    final modules = <_ClassDecl>[];
    for (final e in exports.entries) {
      final decl = e.value;
      if (decl.isAbstract || !isModuleDecl(decl, exports)) {
        continue;
      }
      final barrelDecl = barrelModules[decl.name];
      if (barrelDecl == null || barrelDecl.filePath != decl.filePath) {
        modules.add(decl);
      }
    }
    if (modules.isNotEmpty) {
      final pkgUri = 'package:rohd_hcl/${entry.substring('lib/'.length)}';
      secondaryImports[pkgUri] = modules;
    }
  }

  // 5. Build the moduleSourceAssets map.
  // For names that exist in both barrel and secondary (e.g. PriorityMux,
  // SpiMain, SpiSub, AssociativeMatcher, AssociativeMatchSelector,
  // ParallelAssociativeMemory), prefer the secondary (modern typed) source
  // asset path as the canonical map value.
  final assetMap = <String, String>{};
  for (final entry in barrelModules.entries) {
    assetMap[entry.key] = entry.value.assetPath;
  }
  for (final decls in secondaryImports.values) {
    for (final decl in decls) {
      assetMap[decl.name] = decl.assetPath;
    }
  }
  // InferredSram is instantiated via a wrapper function rather than a direct
  // class name, so retain its explicit asset key.
  assetMap['InferredSram'] = 'rohd_src/memory/storage/inferred_sram.dart';

  final sortedAssetKeys = assetMap.keys.toList()..sort();

  // 6. Build switch cases sorted deepest-subclass-first so subclasses always
  // match before their base classes.
  final switchCases = <({
    int depth,
    String pattern,
    String key,
  })>[];

  for (final entry in secondaryImports.entries) {
    for (final decl in entry.value) {
      switchCases.add((
        depth: inheritanceDepth(decl, barrelExports) + 100,
        pattern: 'general.${decl.name}()',
        key: decl.name,
      ));
    }
  }
  for (final decl in barrelModules.values) {
    switchCases.add((
      depth: inheritanceDepth(decl, barrelExports),
      pattern: '${decl.name}()',
      key: decl.name,
    ));
  }

  switchCases.sort((a, b) {
    final cmp = b.depth.compareTo(a.depth);
    if (cmp != 0) {
      return cmp;
    }
    return a.pattern.compareTo(b.pattern);
  });

  // 7. Emit confapp/lib/hcl/module_source_assets.dart.
  final buf = StringBuffer()
    ..writeln('// Copyright (C) 2026 Intel Corporation')
    ..writeln('// SPDX-License-Identifier: BSD-3-Clause')
    ..writeln('//')
    ..writeln('// module_source_assets.dart')
    ..writeln('// GENERATED FILE - do not edit by hand.')
    ..writeln(
        '// Regenerate with: dart confapp/tool/generate_module_source_assets.dart')
    ..writeln('//')
    ..writeln('// Maps configurable modules to bundled ROHD source assets.')
    ..writeln()
    ..writeln(
      '// Generated switch matches deprecated and experimental modules as well.',
    )
    ..writeln(
      '// ignore_for_file: deprecated_member_use, experimental_member_use, '
      'lines_longer_than_80_chars',
    )
    ..writeln()
    ..writeln("import 'package:rohd/rohd.dart';");

  for (final pkgUri in secondaryImports.keys) {
    buf.writeln("import '$pkgUri' as general;");
  }
  buf
    ..writeln("import 'package:rohd_hcl/rohd_hcl.dart';")
    ..writeln()
    ..writeln(
      '/// Maps configurable module runtime types to bundled ROHD source assets.',
    )
    ..writeln('const moduleSourceAssets = <String, String>{');

  for (final key in sortedAssetKeys) {
    buf.writeln("  '$key': '${assetMap[key]}',");
  }
  buf
    ..writeln('};')
    ..writeln()
    ..writeln(
      '/// Returns the bundled ROHD source asset for [module], if one is indexed.',
    )
    ..writeln('String? moduleSourceAsset(Module module) => switch (module) {');

  for (final c in switchCases) {
    buf.writeln("      ${c.pattern} => moduleSourceAssets['${c.key}'],");
  }
  buf
    ..writeln(
      '      _ when InferredSramConfigurator.isConfiguredModule(module) =>',
    )
    ..writeln("        moduleSourceAssets['InferredSram'],")
    ..writeln('      _ => null,')
    ..writeln('    };')
    ..writeln()
    ..writeln(
      '/// Converts a logical ROHD source path to its Flutter asset-bundle key.',
    )
    ..writeln(
      r"String bundledSourceAssetPath(String sourceAsset) => 'assets/$sourceAsset';",
    );

  final outFile = File('$repoRoot/confapp/lib/hcl/module_source_assets.dart')
    ..writeAsStringSync(buf.toString());
  stdout.writeln(
    'Generated ${outFile.path} with ${sortedAssetKeys.length} source assets '
    'and ${switchCases.length} module patterns.',
  );
  return assetMap.values.toSet();
}
