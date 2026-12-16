# ROHD-HCL Configuration App Development

## Package Setup

The root `rohd_hcl` package is a standalone Dart package, and `confapp` is a
separate Flutter package that overrides `rohd_hcl` to `..` in
`confapp/pubspec.yaml`. Resolve each package from its own directory:

```shell
dart pub get
cd confapp
flutter pub get
cd ..
```

For Confapp builds and tests, `dart confapp/tool/generate_confapp_assets.dart`
creates an ignored project in `build/confapp`, including a generated
`pubspec.yaml` and a mirror of `lib/src/`. Asset entries are written to that
generated manifest, not to either `pubspec_overrides.yaml`. The generated
`confapp/lib/hcl/module_source_assets.dart` is not checked in; run
`dart confapp/tool/analyze_confapp.dart` to regenerate the map and analyze
Confapp in one step.
The generated
source-asset link `confapp/assets/rohd_src` points to `lib/src/` and is
ignored by Git; the generator creates it if needed and refuses to replace an
unexpected path. The generated project reuses `confapp/pubspec.lock` when
present and merges existing dependency overrides without modifying them. It
links to the Confapp source and tests, using directory junctions on Windows.
Rerun the generator after changing ROHD-HCL source files, dependencies,
overrides, or static assets. It does not require Bash or `rsync`.

In VS Code, open the repository root or the
[multi-package workspace](../rohd-hcl-multipackage.code-workspace).
**Generate Confapp Assets** runs the generator, and **Flutter: Run all Tests**
runs it before launching tests from the generated project. The tasks use
the SDK on the terminal's `PATH`. After an SDK upgrade, fully restart VS Code
and check `flutter --version` in a new integrated terminal. If it still shows
the old version, check the Dart extension's `dart.flutterSdkPath` setting.

Each package owns its own `pubspec.lock` and `.dart_tool/package_config.json`.
Confapp and any local `pubspec_overrides.yaml` are excluded from the published
`rohd_hcl` package.

Each package declares only its direct dependencies. The root `rohd_hcl` package
depends directly on `rohd`, while the Flutter, schematic-viewer, hierarchy,
widget, and source-navigator dependencies belong to `confapp/pubspec.yaml`. The
helper writes temporary Confapp dependency overrides to
`confapp/pubspec_overrides.yaml` while preserving the `rohd_hcl: { path: .. }`
override from `confapp/pubspec.yaml`.

## Dependency sources

The checked-in manifests use hosted release constraints (plus the local
`rohd_hcl` path override in `confapp/pubspec.yaml`). After resolving root
dependencies with `dart pub get`, the helper updates the ignored Confapp
override file when a dependency source differs from its manifest entry:

```shell
# Set the ROHD-family packages and viewer independently.
dart confapp/tool/confapp_dev_mode.dart configure-group all hosted
dart confapp/tool/confapp_dev_mode.dart configure-group schematic hosted
```

The Dart command runs on Windows, Linux, and macOS. Pass `--pub-get` to
refresh Confapp's dependencies after a group change, as the VS Code tasks do.

The **Configure ROHD Dependency**, **Configure Package Dependencies**,
**Configure Widget Dependencies**, and **Configure Schematic Dependency** tasks
accept `hosted`, `git`, or `local` and preserve the other source selections.

The group commands write an ignored `.confapp_dependency_sources` state file.
Selecting Hosted removes that package's override so Pub uses its
`pubspec.yaml` constraint. Only the selected dependencies are changed;
unrelated existing entries and other override settings are preserved. Prefer
one source for the ROHD companion packages unless deliberately validating a
mixed graph.

Before a Configure task changes an existing override, it copies the file to a
sibling `pubspec_overrides.yaml.disabled`. If that backup already exists, the
task uses `.disabled.1`, `.disabled.2`, and so on. If a selected dependency was
overridden at the root, the helper removes that entry there before writing the
new selection in Confapp; the root workspace declaration and unrelated entries
are preserved. This can leave the tracked root override modified in Git.

Older checkouts may have an ignored root `pubspec_overrides.yaml` containing
dependency overrides. Back it up before updating to a revision that tracks the
file. Move any overrides you still need to `confapp/pubspec_overrides.yaml`,
adjusting relative paths for its new location, or reselect them using the
Configure tasks.

The common local shortcuts are:

```shell
dart confapp/tool/confapp_dev_mode.dart local-rohd
dart confapp/tool/confapp_dev_mode.dart local-viewer
dart confapp/tool/confapp_dev_mode.dart local-all
```

The defaults are `~/max/rohd` and
`~/true-release/rohd-schematic-viewer`; override them with `ROHD_LOCAL_PATH`
and `SCHEMATIC_VIEWER_LOCAL_PATH`.

Use **Configure All ROHD Dependency Sources** to set the four published
ROHD-family packages at once. The web build and run tasks use the selected
source configuration without changing it.

Each **Configure** task first collects the source in VS Code Quick Input. Git
and Local selections then open a terminal prompt with the current saved
configuration as the default. On Windows, press Enter to keep the displayed
default or type a replacement; on Unix, the default is prefilled for editing.
Without saved state, Git defaults to `github.com/intel/rohd:main` or
`github.com/intel/rohd-schematic-viewer:main`, and Local defaults to
`~/max/rohd` or `~/true-release/rohd-schematic-viewer`. For Git, enter the
repository and ref together, separated by the final colon. GitHub shorthand is
normalized to an HTTPS URL. Hosted does not open a second prompt. The helper
persists the separate ROHD and schematic-viewer Git repositories, refs, and
local paths so configuring one dependency group does not reset another.

### Testing the schematic viewer from local Unpub

With Unpub running at `http://127.0.0.1:4000` and the viewer release uploaded,
add the following to the ignored `confapp/pubspec_overrides.yaml`. Merge it
into any existing `dependency_overrides` map, replacing any previous
`rohd_schematic_viewer` entry. Use the exact version uploaded for the rehearsal.

```yaml
dependency_overrides:
  rohd_schematic_viewer:
    hosted: http://127.0.0.1:4000
    version: 0.3.3
```

Leave `PUB_HOSTED_URL` unset so other hosted packages still resolve from
Pub.dev. If you use a proxy, ensure `127.0.0.1` bypasses it.

```shell
flutter pub get
dart confapp/tool/generate_confapp_assets.dart
cd build/confapp
flutter build web --release --no-pub --output=build/web-js
flutter build web --release --wasm --no-pub --output=build/web-wasm
```

In `build/confapp/pubspec.lock` (relative to the repository root), confirm
`rohd_schematic_viewer` has `source: hosted`, the loopback URL, and the
expected version. Both builds should include
`assets/packages/rohd_schematic_viewer/assets/js/elk.bundled.js` under their
output directories. No native Confapp build is needed. To return to the
default registry, remove only the viewer override or select
`configure-group schematic hosted`, then resolve and regenerate.

## Running Confapp

To run directly from the workspace:

```bash
flutter pub get
cd confapp
flutter run --no-pub -d web-server
```

Direct runs do not bundle ROHD source assets for cross-probing. For those
assets, use the generated standalone project:

```shell
dart pub get
cd confapp
flutter pub get
cd ..
dart confapp/tool/generate_confapp_assets.dart
cd build/confapp
flutter run --no-pub --profile -d web-server --web-hostname=0.0.0.0 --web-port=3000
```

Use **ROHD-HCL Confapp: Web Debug** for the current source configuration. If
port `8080` is in use, set `CONFAPP_WEB_PORT`; do not stop another developer's
server merely to reuse its port.

Use **ROHD-HCL Confapp: Web Release** to build and serve the supported
JavaScript release target. It uses the same port setting.

For static profile or release builds, pass `--source-maps` and deploy the
generated JavaScript and, for Wasm, WebAssembly source maps alongside the
application. Source navigation loads them on demand to translate optimized
stack traces.

Use **ROHD-HCL Confapp: Web Release WASM** to build and serve the experimental
WASM target on port `8081`. Set `CONFAPP_WASM_WEB_PORT` to override that port.

From a terminal on Windows, Linux, or macOS, use
`dart confapp/tool/confapp_web.dart` for debug, or pass `release` or `wasm` for
the corresponding release mode. Set `CONFAPP_FLUTTER_BIN` to use a specific
Flutter executable.

## Browser validation

Open the forwarded web-server URL in VS Code's integrated browser and enable
Flutter accessibility semantics before inspecting controls. Prefer
accessible-name and role locators over canvas coordinates. Use accessibility
snapshots for state and screenshots for visual layout.

Keep browser-independent behavior in normal VM tests. The JavaScript web build
is the integration gate:

```bash
cd build/confapp
flutter test --no-pub test/hcl/view/hcl_page_test.dart
flutter build web --debug --no-pub
```

To check netlist connectivity and source navigation, and audit canonical
netlist names and SV FLC positions across default configurators, use hosted
ROHD 0.7.5 or a compatible local checkout. The opt-in flag also works with
hosted dependencies:

```bash
flutter test --no-pub --dart-define=ROHD_LOCAL_NETLIST_TEST=true \
  test/hcl/view/screen/flc_trace_data_test.dart \
  test/hcl/view/screen/netlist_connectivity_test.dart
```

Confapp's browser implementation uses `dart:js_interop` and `package:web`.
JavaScript remains the supported target; the separately documented Wasm
launcher is experimental.

## Validation

From the repository root, run the focused tooling tests on any supported OS.
They exercise the Dart entry points with tool stand-ins, without installing
Flutter or Chrome:

```shell
dart pub get
dart analyze --fatal-infos confapp/tool
dart test --tags confapp-tooling test/environment
```

To run the application tests with an installed Flutter SDK:

```shell
dart confapp/tool/run_confapp_tests.dart
```
