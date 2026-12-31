# How to Build a Great Component in ROHD

Since ROHD is an extension of the Dart programming language, please follow all
Dart programming and documentation conventions.

The `Module` class is the base class used in ROHD to build components. Its
constructor connects the component to the signals passed by its caller.

Since ROHD is written in Dart, you should use the Dart best practices, such as
camel-case variable naming, commenting patterns for all public APIs, and take
advantage of dart format and dart analyze tools.

## Port Construction and Connection

A `Module` constructor takes `Logic` arguments and parameters to generate a
hardware component. The `Logic` arguments are actually the external signals
being connected to by the `Module`, and so internal copies must be constructed
and connected to these arguments by the constructor and only then can other
logic signals be connected to these copies. If you do not do this, a trace error
will occur, but that only happens when this module is instantiated in another --
it will not show up while testing which just instantiates the module in a test
environment.  See [Modules](https://intel.github.io/rohd-website/docs/modules/)
for more detail.

A key pattern used in ROHD-HCL is to have the constructor take only input
signals as arguments and generate the output signal widths based on these
signals and other parameters.

### Wiring Patterns

Use `package:rohd/rohd.dart` when writing RTL directly in Dart or wiring
logic around a library component.

| Intent | Pattern |
| --- | --- |
| Read a port inside a module | Use the local signal returned by `addInput('word', word, width: word.width)`, not the constructor argument. For a declared payload, use `addTypedInput`. |
| Send a result out of a module | Drive a registered `addOutput(...)` or `addTypedOutput(...)`. A public Dart field alone does not make an internal signal an output port. |
| Wire an expression or update state | Use `destination <= expression` for a connection. Inside `Combinational` or `Sequential`, use `destination < expression` in the conditional list. Use ROHD `If` and `a.eq(b)` for hardware conditions; a Dart `if` runs while constructing the circuit. |
| Slice and pack a bus | `word.getRange(lo, hi)` excludes `hi`; `[high, low].concat()` puts the first item in the high bits. Set port and constant widths explicitly. |
| Select a packed scalar | Use `mux<Logic>(select, onTrue, onFalse)`. A runtime mux must have a driveable result: with two `Const` arms and no result type context, inference can choose `Mux<Const>`. For a typed result, keep its declared type and use compatible branch schemas. |

## Port Types

Choose port types according to the component's contract. A `Logic` carries its
width, so derive input widths from the signals; a separate parameter may still
be appropriate for output geometry or storage capacity. Use `addInput` and
`addOutput` for scalar ports.

`LogicStructure` groups named fields, as in `FloatingPoint` and `FixedPoint`.
Use generic `LogicType extends Logic` ports and `addTypedInput` when the
component should preserve the caller's payload type. For an output that must
match an existing payload, HCL components use `addTypedPayloadOutput` to
register the output and check its width and declared shape against that
schema. Use `addTypedOutput` with an appropriate generator for an independent
output schema, such as a status structure; it does not by itself check the
output against a separate source schema. `TypedLogicArray<T, V>` additionally
preserves array dimensions, leaf types, and its value codec. See the typed
examples in [FIFO](./components/fifo.md),
[serialization](./components/serialization.md), and
[memory](./components/memory.md), and the [payload schema guide](./components/payload_schemas.md#component-implementation)
for helper usage and examples.

Do not assume equal bit width means compatible typed payloads. Validate the
declared structure, array shape and codec, enum mapping, and any domain-specific
format metadata as appropriate for the component. Use the existing payload shape
helpers where they apply, compare shared or selected schemas pairwise, and
document additional constraints. These internal helpers are for HCL component
implementation, not public application imports. For scalar constants passed
into generic constructors, explicitly select `Logic` when a mutable port is
required, for example `Fifo<Logic>`.

Signals with semantic formats beyond their layout can implement ROHD's
`PayloadShapeMetadata`. Its identifier must be stable, domain-specific, and
equal for compatible semantic formats. Include metadata for any subclass that
changes the format. ROHD validates it on typed clones and input/inout ports;
HCL shape checks and generated identities also use it, including when such
signals are nested in structures or typed arrays.

An `Interface` describes related signals and their directions; a `PairInterface`
describes producer and consumer roles. Register cloned interfaces with ROHD's
`addInterfacePorts` or `addPairInterfacePorts`, and use the registered internal
interface in the module. Pass `uniquify` at connection or registration time when
names need to be adjusted; the deprecated `PairInterface.modify` callback is not
preserved. See [standard interfaces](./components/standard_interfaces.md) and
[ready/valid interfaces](./components/ready_valid.md).

## Static and Runtime Parameters

Use ordinary Dart values for elaboration-time choices such as a depth or
implementation strategy. When an option supports either a fixed value or a
runtime signal, use `StaticOrRuntimeParameter` for a boolean or
`StaticOrRuntimeControl<T>` for another static value type. Resolve the control
inside the module so a runtime signal becomes an internal port, while a static
value becomes a constant. Validate widths and unsupported values explicitly. See
[static or runtime controls](./static_or_runtime_parameters.md) for construction
and child-module patterns.

## Typed Operations

Transporting a typed payload does not imply that every arithmetic or comparison
operation should treat it as packed bits. Preserve the domain's operations when
that is the component contract, and explicitly use `.packed` when bit-vector
semantics are required. Document signedness, rounding, overflow, unknown-value
behavior, and output format where relevant. Examples include [typed
extrema](./components/extrema.md#typed-comparisons), [typed
sorting](./components/sort.md#typed-payloads), and [typed prefix
networks](./components/parallel_prefix_operations.md#typed-prefix-networks).

## Logic Internals

Signal logic is constructed in a ROHD component by assignment and simple logic
operations like and (`&`) and or (`|`) as well as multiplexing (`mux`) and
flopping (`flop`).  See
[operations](https://intel.github.io/rohd-website/docs/logic-math-compare/) for
more detail.

 More complex logic can be constructed using
 [`Sequential`](https://intel.github.io/rohd-website/docs/sequentials/) and
 [`Combinational`](https://intel.github.io/rohd-website/docs/conditionals/)
 blocks similar to SystemVerilog `always` blocks.  There is also a
 [`FiniteStateMachine`](https://intel.github.io/rohd-website/docs/fsm/)
 construct for state machines and a
 [`Pipeline`](https://intel.github.io/rohd-website/docs/pipelines/) construct
 for assisting with pipelined logic.

 Try to minimize the addition of new internal signals, by just reusing the
 signals created by the ports or by subcomponents.  Use `.named` to create clean
 SystemVerilog names. Use module-local roles for these names and for child
 instances; see [naming generated modules](./components/payload_schemas.md#naming-generated-modules).

### Debug

 If you want to expose internal signals onto the interface of a `Module` for
 debug, a simple method is to declare them as a field in the class (Use
`@protected` in case this is exposed, so it doesn't become part of the API).
This
 signal will be available in tests as module.field.

## Unit Testing

Unit tests validate a component and provide usage examples. Place Dart tests
under `test/` in the matching component family, with names ending in
`_test.dart`. For example:

```dart
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() async {
    await Simulator.reset();
  });

  test('ripple adder adds two values', () async {
    final a = Logic(width: 8);
    final b = Logic(width: 8);
    final adder = RippleCarryAdder(a, b);
    await adder.build();
    a.put(5);
    b.put(6);
    expect(adder.sum.value.toInt(), 11);
  });
}
```

Sequential tests additionally need a clock, a running simulator, and an explicit
end to the simulation. Prefer `waitCycles` and `inject` when driving clocked
stimulus. Test both functional behavior and generated RTL when timing or
four-state behavior matters.

For a parameterized test matrix, construct one DUT for each unique elaboration
configuration, then drive all of that configuration's value vectors through the
same DUT. Do not instantiate every configuration while registering tests in a
loop: use a lazy factory inside each test callback so unexecuted configurations
do not consume simulator memory. Construct separate DUTs only when a parameter
changes the generated hardware.

When testing a combinational path, and you `inject` inputs after a positive
clock edge, if you sample at the next clock edge, you will miss the
combinational value.  Instead, use the output `previousValue` at the next clock
edge, or sample the output at `nextNegEdge` to look at the value midway through
the clock cycle.

While creating unit tests, you can just run the tests for your component instead
of running the entire suite of ROHD-HCL tests.  The entire regression suite
takes quite a long time and is only necessary if you make changes to some core
functionality.

### Early Elaboration and Nested Modules

Before filling in a large datapath, check the enclosing module:

1. Write down each connection's producer, consumer, width or declared schema,
   and clock/reset. For streaming ports, also check who drives each handshake
   signal and which edge consumes the item.
2. Construct the real top and call `await top.build()` in a focused test,
   using the actual child instances and port types. `dart analyze` checks
   Dart types; it does not execute constructors or elaborate the hardware
   hierarchy.
3. Check that a known value reaches the real output. For an irrevocable
   stream, reset it, hold the sink stalled, and verify the same valid payload
   until it transfers. If a project supplies a smoke test, use it rather than
   writing another runner. Export RTL from the built instance after the
   assertions pass. See the [contributor test workflow](../CONTRIBUTING.md)
   for focused runs and simulation caching.

This standalone test checks a constant mux through a child output port. Save
it as `test/rohd_wiring_test.dart` in a package with `rohd` and `test`, then
run `dart test -r compact test/rohd_wiring_test.dart`.

```dart
import 'package:rohd/rohd.dart';
import 'package:test/test.dart';

class _SelectStatus extends Module {
  Logic get status => output('status');

  _SelectStatus(Logic enable) {
    final localEnable = addInput('enable', enable);
    final selected =
        mux<Logic>(localEnable, Const(2, width: 2), Const(0, width: 2));
    addOutput('status', width: 2) <= selected;
  }
}

class _Top extends Module {
  _Top(Logic enable) {
    final localEnable = addInput('enable', enable);
    final child = _SelectStatus(localEnable);
    addOutput('status', width: 2) <= child.status;
  }
}

void main() {
  tearDown(Simulator.reset);

  test('constant selection reaches the parent output', () async {
    final enable = Logic();
    final top = _Top(enable);
    await top.build();
    enable.put(0);
    expect(top.output('status').value.toInt(), 0);
    enable.put(1);
    expect(top.output('status').value.toInt(), 2);
  });
}
```

## ROHD-HCL Component Integration

After implementing a component, place it in the matching
`lib/src/<category>/<subcategory>/` directory (see the source layout in
[README.md](./README.md)) and export it from that subcategory's barrel. The
category barrels are already exported by `lib/rohd_hcl.dart`. Add focused tests
under `test/<category>/`, including a nested-parent build test for every
composable module. When a category has more than about six direct test files,
split tests into subdirectories matching the source subcategories under
`lib/src/`.

For a component that must accept and emit different transport protocols, keep
the hardware core protocol-neutral. Define typed action/payload requests and
bindings with `HardwareCoreFunctor`, then add one typed directional attachment
per boundary. Each attachment owns its protocol handshake or accounting and maps
it to the core actions; it also publishes `DirectionalAttachmentCapabilities` so
composition behavior is explicit. Do not introduce a universal protocol
interface or duplicate a core for each protocol pair. Synchronous and
ready/valid attachments use the FIFO core; other protocols can use the same
[core-and-attachment pattern](./components/protocol_composition.md).

Every documented, synthesizable public `Module` should have a `Configurator`
under `lib/src/component_config/components/` and an entry in
`lib/src/component_config/components/component_registry.dart`. Update an
existing configurator whenever its component gains a user-selectable elaboration
parameter. Expose compile-time choices as `ConfigKnob`s and runtime-selectable
controls as generated named `Logic` inputs. Pure `LogicStructure`/`Interface`
APIs, callback-only implementation primitives, and simulation-only models do not
require configurators. The registry drives both the configuration app and
documentation netlist generation. Override each configurator's `category` and
`subcategory` to match the source directory.

Complete the Confapp source-asset, generated-view, and regression-test work
described in [the Confapp README](../confapp/README.md). Application setup and
dependency-source selection are documented in
[confapp/DEVELOPER.md](../confapp/DEVELOPER.md).

## Component Validation

Run focused validation while iterating:

```bash
dart format lib test
dart analyze --fatal-infos
dart test test/path/to/component_test.dart
```

Before submitting a component change, run the applicable broader test suite and
verify that the component builds when instantiated beneath a parent module.
