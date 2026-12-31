# Contributing to the ROHD Hardware Component Library

Thank you for considering contributing to the ROHD Hardware Component Library
(ROHD-HCL)! Contributions from the community are vital to making this a
successful project.

Anyone interested in participating in ROHD-HCL is more than welcome to help!

Check out the [component list](./doc/README.md) to see what's already
implemented and where there's more work to do.

## Code of Conduct

ROHD-HCL adopts the [Contributor
Covenant](https://www.contributor-covenant.org/) v2.1 for the code of conduct.
Read the [ROHD-HCL Code of Conduct](CODE_OF_CONDUCT.md).

## Getting Help

### Chat on Discord

[Discord](https://discord.com/) is a free online instant messaging app which you
can use directly in your web browser or install to your device. Feel free to
join to look around at the conversations and have a real-time discussion with
the ROHD community. This a great place to ask questions, get help, engage with
the rest of the community, and discuss new ideas.

Join the Discord server here: <https://discord.com/invite/jubxF84yGw>

### GitHub Discussions

GitHub Discussions is a place where you can find announcements, ask questions,
share ideas, show new things you're working on, or just discuss in general with
the community! If you have a question or need some help, this is a great place
to go.

You can access the discussions area here:
<https://github.com/intel/rohd-hcl/discussions>

### GitHub Issues

If something doesn't seem right, you're stuck, there's a critical
feature/enhancement missing, you find a bug, etc. then filing an issue on the
GitHub repository is a great option. Please try to provide as much detail as
possible. Complete, stand-alone reproduction instructions are extremely helpful
for bugs!

You can file an issue here:
<https://github.com/intel/rohd-hcl/issues/new/choose>

### Stack Overflow

[Stack Overflow](https://stackoverflow.com/) is a great tool to ask questions
and get answers from the community. Use the `rohd` and/or `rohd-hcl` tag when
asking your question so that others in the community who subscribe to that tag
can find and answer your question more quickly!

### Meetings in the ROHD Forum

The [ROHD Forum](https://intel.github.io/rohd-website/forum/rohd-forum/) is a
periodic virtual meeting for developers and users of ROHD that anyone can join.
Feel free to join the call!

## Getting Started

### Requirements

You must have [Dart](https://dart.dev/get-dart) installed to develop and test
the root `rohd_hcl` package. [Flutter](https://docs.flutter.dev/get-started/install)
is only required when developing, analyzing, or testing the `confapp`
configuration app or `doc/schematic_viewer`.

Icarus Verilog, Verilator and SystemC provide additional native test coverage.
Their checks are optional locally and skip when the toolchains are unavailable.
On Ubuntu, install the native dependencies for full coverage with:

```shell
sudo apt-get update
sudo apt-get install -y iverilog verilator g++ libsystemc-dev ccache
```

On macOS, the native tools can be installed with Homebrew:

```shell
brew install icarus-verilog verilator systemc ccache coreutils
```

The Xcode Command Line Tools are needed for native compilation. HCL's test
helpers discover Homebrew SystemC and provide a temporary macOS vector
bridge for ROHD releases that cannot discover its dynamic library.

Icarus checks skip when `iverilog` or `vvp` is missing, or when
`ROHD_SKIP_IVERILOG=1` is set. Compile-only checks need only `iverilog`.
HCL handles this independently of the ROHD version. Tests combining Dart and
Icarus checks still run their Dart assertions, although they may be reported
as skipped. Setting `ROHD_REQUIRE_IVERILOG=1` or `CI=true` makes missing or
disabled Icarus a failure. The native memory benchmark timeout test requires
POSIX process accounting and GNU `timeout`. It skips on native Windows and
locally when GNU `timeout` is unavailable. Homebrew's `gtimeout` is detected
automatically, including when a non-GNU `timeout` is on `PATH`.

CI and the development-container setup install these dependencies. Set
`ROHD_REQUIRE_IVERILOG=1`, `ROHD_REQUIRE_VERILATOR=1`, and
`ROHD_REQUIRE_SYSTEMC=1` to require the native backends, as CI does. A failure
compiling or running a generated design with an available tool is still a test
failure.
Optional-tool skip reasons are quiet during successful runs and are included
in diagnostics if the same test later fails. The root test launcher shares
its executable and default SystemC harness probes across test isolates.
Compilation and checks inside upstream ROHD simulators still run normally;
for example, ROHD's Verilator comparison runs its own `--version` check.
Known harmless Icarus constant select diagnostics are likewise retained when
ROHD emits them; newer ROHD
versions suppress them before HCL receives them.
The Icarus vector helpers probe enum casts and packed-to-enum register
assignments, and use packed SystemVerilog when the compiler rejects either.
When both are supported, they check the default enum-bearing SystemVerilog.

Compiling for the native backends is most of what their tests cost, so use
the helpers that share that work rather than calling the tools directly.
`checkVerilatorVector` in `test/environment/verilator_test_utils.dart` builds the model
without C++ optimization and, when `ccache` is installed, reuses compiled
objects: Verilator's runtime is the same for every design and is most of
building a small one. A test that compiles its own SystemC harness passes
`systemCHeaderArguments` from `test/environment/systemc_test_utils.dart` to the compiler,
before the source file. On Linux this uses a `<systemc>` header precompiled
once under `tmp_test/systemc_pch`; on macOS it selects Homebrew paths. The
[two- and four-state native miter helpers](test/memory/backend_miter_utils.dart)
replay vectors from a table instead of generating C++ statements for every
vector. For large packed Icarus traces, [use table-driven replay](lib/src/test/icarus_test_utils.dart)
with exact X/Z comparisons and independently optional drives and checks.
Run a tool's `main` in the test rather than starting `dart run`,
which compiles the tool again each time.
For compile-only native tests, check tool availability before constructing or
building the design. Keep Dart assertions outside that guard in tests that
also check simulation or generated RTL without the native tool.

A component stays connected to the signals it was built on. When a loop, or
the tests of a group, build one component after another on the same input
signals, driving those signals simulates every component built so far. Give
each component its own inputs: create them inside the loop, or in `setUp`.
Include clocks, resets, enables and interface side inputs in that isolation,
not just payload data. For sequential configuration sweeps, prefer a separate
test per configuration with fresh signals and simulator teardown; old circuits
can otherwise keep running on a shared clock even when their data is unchanged.
Keep deliberate side-by-side equivalence checks that assert every variant.

When only the operands change, build the test circuit once per configuration.
Reuse reference calculations across cases where the reference is unchanged,
and construct detailed diagnostics only on failure. When combinational variants
need identical vectors, a test wrapper can check each variant's outputs in one
native invocation per input shape.

For configurator catalog tests that emit both standalone and nested RTL, build
the child through its wrapper once, then synthesize the child and wrapper as
separate roots. ROHD cannot nest a child that has already been built standalone.
Keep configuration variants and public `generateSV()` API checks covered. For
round-trip matrices with one case per configurator, obtain the restoration
registry once per test, not once per lookup; do not share mutable configurators
between tests or independent variants.

Cache behavioral-SystemC hierarchy checks use a three-minute per-test
compilation budget, matching the existing CSR checks, rather than the default
30 seconds. Native compiler contention can exceed the default even when
simulation is fast. These checks report native generation, compilation, and
execution phases on failure; this does not change the global test timeout.

The **General** workflow runs the full root suite in both **Run Host Checks**
and **Run Devcontainer Tests** on Linux. It also runs the `confapp-tooling`,
`root-test-runner`, and `local-checks` tests on macOS and Windows. The
**Run Checks** gate succeeds only after these jobs pass and still gates
deployment.

The **Native Backends** workflow reports separate **SystemC Checks** and
**Verilator Checks** on pull requests, pushes to `main`, and manual runs.
It selects test files using the SystemC availability guards, an import of the
shared backend comparison helpers (`test/memory/backend_miter_utils.dart`), or
the Verilator warning-check helper, and runs them with two concurrent suites to limit native
compiler contention. These checks supplement, rather than replace, the full
root suite in the General workflow and the main-branch coverage workflow.
`dart tool/run_tests.dart` accepts test-runner arguments for focused runs.
It requires the native backends in CI; locally, set
`ROHD_REQUIRE_IVERILOG=1`, `ROHD_REQUIRE_VERILATOR=1`, and
`ROHD_REQUIRE_SYSTEMC=1` to require them. When SystemC is required, the
launcher runs its cache preflight serially before starting the tests.

Environment, repository-tooling, and test-runner policy tests live in
`test/environment/`, with benchmark tests in its `benchmarks/` subdirectory.
The VM-only `package:rohd_hcl/rohd_hcl_test.dart` temporarily provides a
deprecated `SimCompare` shim until ROHD provides equivalent Icarus support.
It preserves vector comparison calls and provides `SimCompare.canRunIcarus`
for tests that invoke Icarus directly. Other simulator helpers live under
`test/environment/`. The Icarus and native-backend policy tests run nested test processes and use a
two-minute per-test timeout to allow for CI contention.
Their small standalone fixtures are compiled to kernel once in `setUpAll`
with `compileTestFixture`, then run with `runTestFixture` in a fresh process
for every environment case. Assertions remain enabled, and fixture kernels
are removed after the group. Real-test integration cases still use
`runTestSubprocess` so their normal runner configuration and selection apply.

When investigating a slow test, use CI log timestamps to find candidate files.
The expanded reporter can display the oldest active test as other tests
finish; time between progress lines is not an individual test's duration.
Re-run selected files with `--name`, `--concurrency=1`, and `--reporter=json`
to compare their `testStart` and `testDone` timestamps without running the
full suite.
To capture timings while keeping successful output quiet, use
`dart test --reporter failures-only --file-reporter json:test-timings.json`.
Separate synthetic `loading ...` events and setup/teardown hooks from test
bodies, and confirm hotspots serially before comparing changes. Concurrent
durations include contention; overlapping test durations are not suite wall
time. Keep existing exhaustive inputs and seeded vectors while first removing
repeated compilation, construction, or reference calculations.

Local native SystemC skips use a concise availability message rather than
printing the compiler probe output. `ROHD_REQUIRE_SYSTEMC=1` turns an
unavailable toolchain into a failure with the full probe diagnostic.

On Linux, ROHD caches a precompiled SystemC header in `tmp_test/pch`. If SystemC is
first used by concurrent test isolates, they can race while building this
shared cache, corrupting it and causing native compiler errors. When SystemC
is required, the Dart test launcher used by CI and coverage prepares the
cache serially before starting parallel tests. This preflight checks generated
behavior and, on Linux, verifies that the precompiled header was created.
macOS uses the native headers instead of this cache. For local parallel runs
with a cold cache and SystemC optional, prepare it first:

```shell
dart run test:test tool/gh_actions/prepare_systemc_test.dart --concurrency=1
```

If SystemC is upgraded or replaced, linker errors mentioning a different
`sc_api_version` can indicate a stale cache. When no tests are running, remove
`tmp_test/pch/systemc.h.gch` and rerun the tests; ROHD rebuilds the header using
the installed SystemC version.

### Setup Recommendations

#### On your own system

[Visual Studio Code (VSCode)](https://code.visualstudio.com/) is a great IDE for
development. You can find installation instructions for VSCode here:
<https://visualstudio.microsoft.com/#vscode-section>

The Dart extension extends VSCode with support for the Dart programming language
and provides tools for effectively editing, refactoring and running. Check out
the detailed information: <https://dartcode.org/>

If you're developing on a remote host, VSCode has a Remote SSH extension that
can help: <https://code.visualstudio.com/docs/remote/ssh>

If you're on Microsoft Windows, you may want to consider developing with Ubuntu
WSL for a Linux environment: <https://learn.microsoft.com/windows/wsl/install>

#### In GitHub Codespaces

[GitHub Codespaces](https://github.com/features/codespaces) are a great feature
provided by GitHub allowing you to get into a development environment based on a
pre-configured container very quickly! You can use them for a limited number of
hours per month for free. ROHD-HCL has set up GitHub Codespaces so that you can
immediately start running examples and developing.

The below button will allow you to create a GitHub Codespace with ROHD-HCL
already cloned and ready to roll:

[![Open in GitHub
Codespaces](https://github.com/codespaces/badge.svg)](https://github.com/codespaces/new?hide_repo_select=true&ref=main&repo=621521356)

To run the component Configurator, especially useful for visualizing the RTL
output of your component using different parameters:

```shell
dart pub get
cd confapp
flutter pub get
cd ..
dart confapp/tool/generate_confapp_assets.dart
cd build/confapp
flutter run --no-pub --profile -d web-server --web-hostname=0.0.0.0 --web-port=3000
```

### Cloning and Running the Tests

Once requirements are installed, you can clone and run the test suite:

```shell
git clone https://github.com/intel/rohd-hcl.git
cd rohd-hcl
dart pub get
dart tool/run_tests.dart
```

The launcher accepts the same arguments as `dart test`. It checks optional
tools once for the run and discards the results afterward. Tests launched
without it (including from an IDE), or in a subprocess with a different tool
environment, probe lazily once per suite instead.

Use `dart tool/run_checks.dart` to run dependency resolution, formatting,
analysis, documentation, tests, and the stray waveform check from the root.
It runs natively on Windows, Linux, and macOS.

For a native simulation edit loop, run the focused test file with
`dart test -r compact path/to/test.dart`. The reporter controls progress
output, not compilation caching. In a cold HCL checkout, this small test
warms the library imports:

```shell
dart pub get
dart test -r compact test/arithmetic/addition/adder_test.dart --plain-name singleton
```

In an application package, use a small test in that package that imports
`package:rohd/rohd.dart` and `package:rohd_hcl/rohd_hcl.dart`. `dart pub get`
resolves dependencies; the test invocation populates the incremental
compilation cache under `.dart_tool/test/`. Keep that cache while editing
and rerunning tests in the same package. A plain hello-world test does not
warm the hardware library imports.

Run generators and RTL export through `dart test` as well. `dart run` and
`dart compile` recompile the whole program on every invocation and do not
use that cache.

When a warmed run is unexpectedly slow, separate test loading, module build,
simulation steps, and RTL export. Use the existing test adapter if one is
provided. If a test also needs RTL, export the already-built module after
the assertions pass rather than starting a separate Dart program.

The optional `test/environment/netlist_yosys_components_test.dart` compares selected
combinational components' ROHD JSON and SystemVerilog using Yosys. It requires
a local ROHD checkout with `omitRohdMetadata` and
`tool/yosys_netlist_miter.dart`, plus `yosys` on `PATH` (or `ROHD_YOSYS` set to
its executable). The test skips when the local ROHD support or Yosys is absent;
when ROHD support is present, an explicitly configured but invalid `ROHD_YOSYS`
fails. These are two-state combinational checks, and their techmaps are
specific to the tested configurations, not general models for every design.

The root `rohd_hcl` package resolves independently with `dart pub get` and does
not require Flutter. `confapp/pubspec.yaml` declares a local `dependency_overrides`
entry pointing `rohd_hcl` to `..`, so Confapp resolves against the local
checkout with `(cd confapp && flutter pub get)`. Pub excludes Confapp and any
local `pubspec_overrides.yaml` from the published `rohd_hcl` package.
Confapp's asset generator creates an ignored project in `build/confapp` with
its bundled source assets, leaving the root manifest and ordinary root tests
independent of the generated assets.

The app includes the root `analysis_options.yaml`, keeping both packages on the same
analyzer policy while retaining app-specific generated-file exclusions. Open
`rohd-hcl-multipackage.code-workspace` in VS Code to load both packages as
top-level folders.

See [confapp/DEVELOPER.md](confapp/DEVELOPER.md) for the local checkout
assumptions, dependency-source selection, and generated override workflow.

To validate both packages:

```shell
dart pub get
dart analyze --fatal-infos
dart tool/run_tests.dart
cd confapp
flutter pub get
cd ..
dart confapp/tool/analyze_confapp.dart
dart confapp/tool/run_confapp_tests.dart
```

Run the root suite with `dart tool/run_tests.dart`; use `flutter test` from the
generated Confapp project for Flutter widget tests. The packages use different
test runtimes and should not be combined in a single Flutter test run.

The Confapp runner checks bundled assets on Flutter's default test platform and
runs browser interop and tracing tests in Chrome. Flutter's Chrome test server
does not serve the bundled assets required by the asset tests. Chrome or Chromium
is optional locally and required in CI; set `CHROME_EXECUTABLE` to select a
specific browser executable. An invalid explicit setting is an error.
CI uses the same Dart runner on Linux as local runs on Windows and macOS.

The coverage workflow runs the root test suite with Dart line coverage and
publishes a badge for `main` after successful collection. With `lcov` installed,
produce a local HTML report and badge using:

```shell
tool/generate_coverage.sh --generate-svg
```

## How to Contribute

### Reporting Vulnerabilities

Please report any vulnerabilities according to the information provided in the
[SECURITY.md](SECURITY.md) file.

### Reporting Bugs

Please report any bugs you find as a GitHub issue. Please try to provide as much
detail as possible. Complete, stand-alone reproduction instructions are
extremely helpful for bugs!

Some helpful information you can include:

* Output of `dart --version`
* Your dependencies from `pubspec.yaml`
* The version of ROHD and ROHD-HCL you're using
* Command you ran and output
* Reproduction code and steps

### Suggesting Enhancements

If you have an idea for a feature or enhancement that would make ROHD better,
feel free to submit a GitHub issue! Discussion on the ticket about pros & cons,
strategy, etc. is encouraged.

### Discussing Issues

If you have an opinion or helpful information on any open issue, feel free to
comment! Even if you don't have the time to implement a change, providing
valuable input is great too!

### Fix or implement an Issue

Take a look around the issues on the repo and see if there's any you'd like to
take ownership of. For your first contributions, look for issues tagged with
`good first issue`, which are intended to be easier to get started with. Feel
free to ask for help or guidance!

### Pull Requests

If you have a change that you have implemented and would like to contribute, you
can open a pull request. Please try to make sure you have implemented tests
covering the changes, if applicable. Smaller, simpler pull requests are easier
to review.

Be sure to run the test suite (`dart test`) before asking for your code to be
merged. You may also locally generate API documentation (`dart doc`) to make
sure it looks right and doesn't have any errors. You should use the dart
formatter on all code (`dart format .`), and may prefer to have it automatically
format on every file save. If you are using VSCode with the Dart extension, then
consider using the recommended settings:
<https://dartcode.org/docs/recommended-settings/>

**Tests must pass, documentation must generate, and the formatter must be run on
every pull request or the automated GitHub Actions flow will fail.**

Maintainers of the project and other community members will provide feedback and
help iterate as necessary until the contribution is ready to be merged.

Please include the SPDX tag near the top of any new files you create:

```dart
// SPDX-License-Identifier: BSD-3-Clause
```

Here is an example of a recommended file header template:

```dart
// Copyright (C) 2021-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// example.dart
// A very basic example of a counter module.
//
// 2021 September 17
// Author: Max Korbel <max.korbel@intel.com>
```

### Component design and ownership

Organize components by their public responsibility and dependency contract,
not by the branch or PR that introduced them. Start with the
[component guide and index](doc/README.md) and reuse, extend, or compose an
existing component when it already supplies the needed behavior.

* Keep synthesizable hardware, simulation-only models, and verification
  helpers clearly identified. Components should be reusable and configurable
  where useful, with tests and documentation for timing and restrictions.
* Keep domain algorithms and state in their functional category. Separate
  protocol-neutral cores from transport handshakes, buffering, and accounting;
  see [protocol composition](doc/components/protocol_composition.md).
* ROHD owns fundamental signal/value operations, simulation, and backend
  generation. HCL owns configurable components and their behavioral models;
  ROHD-VF owns reusable verification infrastructure.
* Name memory configuration consistently: `entryCount` for addressable
  entries (`depth` only for FIFOs, shift registers and other queues),
  `addrWidth` and `dataWidth` for widths, `...Ports` for port lists such as
  `writePorts`, `readPorts`, `updatePorts` and `lookupPorts`, and
  `memoryConfiguration` for flop, model or SRAM selection through
  `MemoryConfigurationScope`; see the
  [deprecation plan](DEPRECATION_PLAN.md#memory-configuration-names).
* A memory model that replaces RTL needs a four-way miter: use
  `checkBackendMiter` in `test/memory/backend_miter_utils.dart` to compare it
  with the RTL in Dart, Icarus and a two-state SystemC hierarchy, as in
  `test/memory/model_replaceability_miter_test.dart`.
* Build a component's software model from the models of the blocks that its
  hardware uses, and run it with `runClockedSoftwareModel`; see
  [composing software models](doc/components/behavioral_models.md#composing-software-models).
* Preserve existing arithmetic and interface behavior when adopting upstream
  primitives. Define width, signedness, X/Z, reset, and compatibility semantics
  and test relevant reference and generated-RTL behavior. Moving an HCL
  operation upstream requires a compatibility review and migration plan.

#### Adding a New Component

Check existing components and open issues first. The
[component authoring guide](doc/Component.md) covers construction, testing,
and integration requirements.

You can generate a schematic netlist from a module while developing it; a
`Configurator` is not required. Create a small runner such as
`tool/generate_my_component_netlist.dart`:

```dart
import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

Future<void> main() async {
  final module = MyComponent(/* constructor arguments */);
  await module.build();

  final output = File('build/my_component.rohd.json');
  output.parent.createSync(recursive: true);
  await output.writeAsString(module.generateNetlist());
}
```

Replace `MyComponent` and its arguments with the module you want to inspect,
then run:

```shell
dart run tool/generate_my_component_netlist.dart
```

This writes a native ROHD netlist to `build/my_component.rohd.json`. The
standalone [ROHD schematic viewer](doc/schematic_viewer/README.md) loads a
netlist through its `json` query parameter.

To add the component to the library, follow the steps below, referencing other
components as examples.

1. Create the dart code for constructing the module in the matching
   `lib/src/<category>/<subcategory>/` directory (see the source layout in
   [doc/README.md](doc/README.md)) and export it from that subcategory's barrel.
1. Create unit tests in `test/<category>/`, matching the component's
   `lib/src/<category>/` family. When a category grows beyond roughly six direct
   test files, split them into `test/<category>/<subcategory>/` directories
   matching the source subcategories.
1. To expose the component in the configuration app and include it in the
   registry-wide netlist generation:
   1. Create a new config in `lib/src/component_config/components`, overriding
      `category` and `subcategory` to match the source directory.
   1. Update the component registry in
      `lib/src/component_config/components/component_registry.dart`.
   1. Add the module's source path to
      `confapp/lib/hcl/module_source_assets.dart` and run
      `dart confapp/tool/generate_confapp_assets.dart`.
1. Add or update the permanent topic documentation under `doc/components/` and
   link it from [doc/README.md](doc/README.md). Update the root README when
   introducing a new category.
1. Add user-visible changes and compatibility notes to the Unreleased section
   of [CHANGELOG.md](CHANGELOG.md).
1. Track planned deprecations and removals, including their replacements
   and migration prerequisites, in [DEPRECATION_PLAN.md](DEPRECATION_PLAN.md).
   Deprecate APIs only when their replacement and migration guidance are
   available.

After registering a `Configurator`, run `dart run gen/generate.dart` to generate
native ROHD netlists for the registered components in `build/*.rohd.json`.
The configuration app also offers a synthesized schematic by running Yosys in
a web worker. For equivalent command-line conversion, install Yosys for your
platform. On Linux x86-64, the devcontainer setup can install OSS CAD Suite
with `tool/gh_actions/install_opencadsuite.sh`. Then run
`tool/converters/verilog_json.sh <module.sv>`.

The `confapp/` directory contains the source code for the Flutter configuration
app, if you would like to run that locally.

### Creating a New Package

Not every new contribution has to go directly into the ROHD or ROHD-HCL
frameworks! If you have an idea for a reusable piece of hardware, tooling,
verification collateral, or anything else that helps the ROHD ecosystem but is
somewhat standalone, you can make your own package that depends on ROHD.
Building an ecosystem of reusable components is important to the success of
ROHD. Reach out if you want some help or guidance deciding if or how you should
create a new package.

## Style

Like ROHD, ROHD-HCL follows the official Dart recommended style guides and
lints. The analyzer will help ensure that your code is written consistently with
the rest of ROHD.

Here are some links to help guide you on style as recommended by Dart:

* Effective Dart: <https://dart.dev/guides/language/effective-dart>
* Style: <https://dart.dev/guides/language/effective-dart/style>
* Documentation: <https://dart.dev/guides/language/effective-dart/documentation>
* Usage: <https://dart.dev/guides/language/effective-dart/usage>
* Design: <https://dart.dev/guides/language/effective-dart/design>

We recommend following these same guidelines for any of your own packages you
may create for the ecosystem, as well.
