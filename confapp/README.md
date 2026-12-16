# ROHD-HCL Configuration App

The Flutter configuration app exposes selected ROHD-HCL components through
editable configuration knobs and presents generated ROHD schematics, ROHD
source, SystemVerilog, and synthesized schematics.

The catalog includes bitwise, one-hot, and priority muxes; XOR and XNOR
popcounts; and variable or fixed rotations. The synchronizer is for control
signals, not arbitrary multi-bit data transfers. The ready/valid FIFO exposes
its same-cycle replacement option. Circular pointer increments must be less than
the configured slot count.

The **Memory** catalog also includes parallel associative memory, replacement
policies, inferred SRAM, and RTL cache controllers, a transaction adapter and a
resource scheduler. Cache entries are labeled **Experimental** because their
APIs may change without a version bump. The scheduler accepts a list of resource
capacities. The serialized cache uses inferred SRAM for data and parallel
flop-based tags; the single- and multiport caches use register-file data.
Behavioral-only models are not offered as schematic configurations. The
standalone inferred SRAM appears as a cell in a structural wrapper: the ROHD
schematic does not expand its hand-written SystemVerilog array.

For workspace setup, dependency sources, running the app, and browser
validation, see [DEVELOPER.md](DEVELOPER.md).

## Edit and share a configuration

Select a component, then toggle **YAML Configuration**, the last output icon
before the theme and toolbar controls. The **YAML** tab shows the component
name and its current `knobs` settings. **Apply & Generate** validates your
edits, fills the configuration knobs, and replaces the generated outputs,
including any enabled schematics. There is no need to click **Generate**
again. Omitted knobs keep their current values.

**Open YAML** applies a compatible `.yaml` or `.yml` file to the selected
component. If a file or edit is invalid, the editor shows the error and keeps
the current settings and generated outputs. **Save YAML** validates and saves
the editor text without applying it. The web app downloads the file; a
desktop build opens a save dialog.

The Markdown filename next to the configuration knobs links to the selected
component's guide or its family guide. The ROHD and generated-code editors use
the available output-pane width; drag the divider to give code more room. Only
lines longer than the viewport need horizontal scrolling.

## Preview inference hardware

Expand **Inference** to visualize selected attention, compute, layout,
movement, and storage components. Where **Boundary** is offered, `actions`
(the default) shows the direct control ports and `readyValid` shows the
handshaking wrapper. The [inference guide](../doc/components/inference.md#choose-action-cores-or-protocol-adapters)
explains when to use each in a design.

In the attention previews, use **Numeric Formats** to define a named width
and fractional precision; use **Arithmetic Roles** to assign those formats.
Several roles may share a format. Reassign them before removing a referenced
format. Defaults are small for interactive generation, not recommendations
for a trained model.

## Preview CSR hardware

The **CSR Example** shows a `CsrTop` or its `CsrBlock`. Both start with
read/write registers at addresses 0 and 1 with reset values 0 and 1. Edit
the list to set each register's address, access, reset, and frontdoor or
backdoor permissions. Clear a per-register **Width** to inherit **Register
Width**; explicit widths must be positive and no larger than the shared
width. The example uses one full-width field per register. For an application
with named fields, see [CSR definitions](../doc/components/csr.md#choose-a-register-boundary).

## Other preview controls

- The ready/valid fixed-latency preview wraps a delay line. To wrap a
  different compute core in a design, use
  [`ReadyValidFixedLatency`](../doc/components/ready_valid.md#fixed-latency-compute).
- In binary-math controls, matrix rows are comma-separated binary strings
  with output or state bit zero first. Polynomials, field constants,
  offsets, and seeds are hexadecimal; tap indices are zero-based decimals.
- For compression-tree multiplier, MAC, or dot-product delay tables,
  enter comma-separated nonnegative delays in input order. Use `x` for
  disconnected 4:2 `cout` paths. Leave custom tables off to use the
  built-in heuristics.

## Adding a component to Confapp

Adding a reusable library component and making it configurable are related but
separate steps. The component must first be implemented, exported, documented,
and tested in the root package. Then complete the following Confapp work.

### 1. Create a configurator

Add a `Configurator` implementation under
`lib/src/component_config/components/`. It supplies:

- the user-facing `name`;
- `category` and `subcategory` metadata for the component menu;
- a `Map<String, ConfigKnob<dynamic>>` describing editable settings; and
- `createModule()`, which constructs the configured ROHD module.

Follow an existing configurator for the relevant component family. Keep the
configurator's default settings buildable and useful for schematic generation.
For a dedicated Markdown guide, implement `ConfiguratorDocumentation` and
return its path relative to `doc/`, optionally with a section fragment.
Otherwise Confapp chooses a link from the component's category and family.

Integer parameters use an editable numeric stepper with inline validation. Most
counts, widths, and depths use `PositiveIntConfigKnob` (starting at 1). Use
`NonNegativeIntConfigKnob` only where zero is a meaningful hardware
configuration, such as an absent APB user channel, zero latency, or a zero-depth
shift register. Ordinary `IntConfigKnob` still supports signed values;
`minValue` can express stricter lower limits, such as radix or synchronizer
stages starting at 2. No application-wide maximum is imposed. Module-specific
relationships between parameters are still checked by the component.

Each control starts at the knob's configured default, accepts decimal and
hexadecimal (`0x...`) input, and disables decrement at the lower bound. Invalid
or out-of-range text shows an error and prevents generation without changing the
last valid knob value. Optional integer controls also use the stepper; clearing
one selects its inferred/default value (`null`). Their static values remain
signed unless the parameter declares a lower bound.

Saved JSON retains its existing value shape. Invalid integer strings and values
below a declared lower bound now report errors on loading or programmatic
assignment instead of silently retaining an older value.

### 2. Register it

Add an instance to
[`componentRegistry`](../lib/src/component_config/components/component_registry.dart).
The registry supplies the Confapp sidebar through
[`ComponentCubit`](lib/hcl/cubit/component_cubit.dart) and is also consumed by
[`gen/generate.dart`](../gen/generate.dart) for documentation netlists.
Netlist filenames normally use the module definition name; when that name
would exceed the filesystem's 255-byte filename limit, the generator uses the
configurator type instead. The module name inside the netlist is unchanged.

Confapp reads `Configurator.category` and `Configurator.subcategory` directly;
no Dart annotations, reflection, or generated registry are required. This is the
same classification approach as the `communication-components` branch. Only
registered configurators appear in the menu.

The compact sidebar shows expandable categories in taxonomy order, with
alphabetically sorted, expandable subcategory groups. Both levels start
collapsed and retain independent expansion state. Empty categories are hidden.
Component names are alphabetical within each group. Subcategory IDs such as
`floating-point` are displayed as `Floating Point`; the stable IDs and component
names used in saved configurations are unchanged. Collapsing a group does not
change the selection or discard its configuration.

### 3. Regenerate ROHD source mapping

`lib/hcl/module_source_assets.dart` is generated and not checked in. It is
created by
[`tool/generate_module_source_assets.dart`](tool/generate_module_source_assets.dart)
(invoked by `dart confapp/tool/generate_confapp_assets.dart`) by scanning all exported
concrete `Module` classes under `lib/`. You do not need to edit it by hand.
Run `dart confapp/tool/generate_module_source_assets.dart` from the repository
root before analyzing Confapp without the full asset generator. Confapp
activates ROHD source tracing before constructing a module and generates
FLC data separately from the schematic netlist. It supplies an explicit logical
package root and package map, avoiding filesystem discovery on web. FLC retains
`lib/src/` paths, which Confapp maps to bundled `rohd_src/` assets. The same
SystemVerilog service supplies the displayed text and its cross-probe line
positions.

Resolve dependencies and run the source asset generator from the repository
root after source changes:

```shell
dart pub get
cd confapp
flutter pub get
cd ..
dart confapp/tool/generate_confapp_assets.dart
```

It creates an ignored Confapp build project under `build/confapp`, with its own
generated source mirror and asset-directory list. It does not modify the
checked-in manifests.

Source cross-probing uses Dart locations directly in debug builds. For
optimized JavaScript and experimental Wasm builds, Confapp loads the compiler's
source map to translate stack frames to bundled ROHD sources. Build with
`--source-maps` and deploy `main.dart.js.map` and, for Wasm,
`main.dart.wasm.map` alongside their compiled files; otherwise generation
reports the missing map. Unmapped frames are not presented as Dart source.
Wasm stack translation currently supports Chromium-style stack frames.

### 4. Verify all generated views

Confapp builds the selected module and generates:

- native ROHD netlist JSON for `rohd_schematic_viewer`;
- generated SystemVerilog;
- a Yosys synthesized schematic when enabled; and
- source-navigation data from ROHD source tracing.

Exercise the default configurator values and representative knob values in the
running app. Confirm the ROHD Source view reaches the mapped asset and that
schematic generation does not rely on external signals crossing a module
boundary. Confirm schematic selections navigate to the matching source
locations.

### 5. Add regression coverage

The catalog omits deprecated components such as `ReadyValidFifo` and `Cam`;
their legacy configurators remain available to Dart callers. Their replacements
have behavioral differences documented in
[ready/valid](../doc/components/ready_valid.md) and
[memory](../doc/components/memory.md).

At minimum:

- add functional and nested-composition tests for the component in `test/`;
- update tests for changed configurator defaults or knobs; and
- run
  [`module_source_assets_test.dart`](test/hcl/module_source_assets_test.dart) to
  verify registry and bundled-source coverage.

Generate the Confapp project first, then run its tests from `build/confapp`.
The source workspace's bare `dart test` guard still requires Flutter tests.
The full Confapp test runner checks bundled assets on Flutter's default test
platform and runs browser interop and tracing tests in Chrome when available:

```shell
dart confapp/tool/run_confapp_tests.dart
```

Run this command from the repository root on Windows, Linux, or macOS. Chrome
is required in CI but optional locally. If `CHROME_EXECUTABLE` is set, it must
name a browser executable; an empty value is an error. Flutter's Chrome test
server does not serve the bundled assets needed by the asset tests. To run
individual tracing regressions:

```bash
cd build/confapp
flutter test --no-pub test/hcl/view/screen/flc_trace_data_test.dart test/hcl/view/hcl_page_test.dart
flutter test --no-pub --platform chrome test/hcl/view/screen/flc_trace_data_test.dart
```

## Widget Tree

```mermaid
flowchart TD;
    HCLAPP:material_widget-->HCLPage:register_cubit-->HCLView-->MainPage --> ComponentSideBar:Nav & SVGenerator:Content
```

----------------

Copyright (C) 2023-2026 Intel Corporation SPDX-License-Identifier: BSD-3-Clause
