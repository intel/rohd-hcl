# Payload Schemas and Typed Boundaries

A payload schema describes more than its bit width: it can include named
structure fields, enum mappings, array dimensions and packed/unpacked layout,
array value codecs, and semantic format metadata. Components that retain or
route typed payloads preserve this information across their ports and storage.

Use the same typed payload at each stage of a stream, queue, or memory path.
If you intend to change the layout or numeric format, put the conversion at
that boundary rather than relying on equal widths.

## Compatibility

For an unchanged payload connection, equal widths are required. If both
endpoints declare a schema, their recursive layouts and formats must match.
For example, equal-width fixed-point values with different signedness are not
interchangeable. A plain packed `Logic` endpoint is an intentional bit-level
bridge to an equal-width typed endpoint; it does not convert formats.

Compatibility through a packed bridge is not transitive. If a mux or storage
location can select among several declared payloads, compare those payloads
pairwise, even when the output is packed. Conversely, independently routed
outputs may each bridge from a packed input to different declared schemas when
the component does not mix their payloads.
Ready/valid buffers and directional attachments also accept compatible typed
payloads whose field names change with their parent names.

Semantic types can implement ROHD's `PayloadShapeMetadata` with a stable,
domain-specific identifier that is equal exactly for compatible formats. Typed
clones must preserve their recursive type, layout, and metadata. A concrete
`Const` is not a driveable port; use a `Logic` type parameter for a widened
constant when a component must create a driveable scalar port.

## Component implementation

HCL component implementations compare payloads with ROHD's
`sameRohdPayloadShape` and `rohdPayloadsCompatible`, and share the remaining
helpers in
[`payload_shape.dart`](../../lib/src/interfaces/payload_shape.dart). That is
an internal implementation library, not a public application import. The
checks run during construction and add no checking hardware. Reject
incompatible declared shapes rather than silently reinterpreting them.

### Naming generated modules

The requested RTL definition name is a label, not a schema identity. Include
the hardware choices a reader needs: for example, case count and data width
for a mux, depth and width for a FIFO, or exponent and mantissa widths for
arithmetic that interprets those fields. For opaque payloads, use the packed
width rather than field names, enum mappings, format metadata, or a hash.
Keep exact schema checks independent of this label.

Name internal signals and child instances by their role **within** the
module (`read_accepted`, `stage_0`), without the enclosing instance name.
Keep public port names and explicit caller overrides intact. When emitted
ports, parameters, and logic match, ROHD can reuse the same definition;
when they differ, ROHD can number unreserved names. Do not rely on the
particular numeric suffix in scripts or testbenches.

### Packed port compatibility

Use ROHD's `Module.dumpSystemVerilog()` after building the top module. A
`LogicArray` or `TypedLogicArray` port can emit several packed dimensions.
Yosys 0.33's `read_verilog -sv` rejects that syntax; a frontend such as
[Yosys `read_slang`](https://github.com/povik/sv-elab#users) can accept it.
An unsupported declaration does not by itself make the design unsynthesizable.

ROHD 0.7.7 does not have a global option to flatten packed arrays at export.
If you must target a restricted frontend, use a plain `Logic` vector at
each affected boundary where you control the port shape, and explicitly
pack or unpack the typed value with the specified field and lane order.
Check child modules as well as the top and select a compatible frontend if
a reused component emits multidimensional declarations internally.
Changing `numUnpackedDimensions` changes the port layout; it is not a
flattening option.

### Choosing a compatibility check

| Requirement | Check |
| --- | --- |
| Connect two payloads, allowing an equal-width packed bridge | `rohdPayloadsCompatible([target, source])` |
| Check all payloads sharing storage or selection | `rohdPayloadsCompatible(payloads)` |
| Compare declared shapes without allowing a packed bridge | `sameRohdPayloadShape(first, second)` |
| Compare an operation result with a valid parent-renamed typed clone | `sameRohdPayloadShape(first, second, allowRenamedClones: true)` |
| Allow either a packed bridge or a valid parent-renamed typed clone | `rohdPayloadsCompatible([target, source], allowRenamedClones: true)` |
| Compare corresponding lists of declared schemas | `samePayloadSchemas` (HCL) |

`rohdPayloadsCompatible` checks every pair, including pairs of declared
schemas separated by a packed bridge. Set `allowRenamedClones: true` only
when the component permits parent-renamed typed clones; this mode also ignores
generated constant names. The strict comparison can independently ignore
constant names with `ignoreConstantNames: true`. Renamed-clone checks do not
permit unrelated field or semantic format changes.

### Registering outputs and cloning schemas

Register inputs with `addTypedInput` and use the registered local input as the
schema for any output that must retain its payload. Within an HCL module
constructor, for example:

```dart
_writeData = addTypedInput<LogicType>('writeData', writeData);
readData = addTypedPayloadOutput<LogicType>(this, 'readData', _writeData);
```

This is the pattern used by [`Fifo`](../../lib/src/flow_control/storage/fifo.dart).
`addTypedPayloadOutput` delegates to ROHD's `addTypedOutput`, then validates
the registered output's width and declared clone shape against the supplied
schema. By default it clones that schema. If a custom `generator` is needed
to produce a driveable representation, its registered output must still
match the schema. A malformed clone or generator fails during construction,
with a `RohdHclException` when the width or shape changed. ROHD's
`addTypedOutput(..., schema:)` makes the same check and reports a
`PortTypeException`; HCL keeps its helper so that its components report the
exception they always have.

Use ROHD's `addTypedOutput` with an appropriate generator when an output has
an independently defined schema rather than a requirement to match another
payload. For example, a floating-point adder registers its result against the
result schema and separately creates a status output; see
[`FloatingPointAdder`](../../lib/src/arithmetic/floating_point/floating_point_adder.dart).
`addTypedOutput` alone does not compare the generated output with a separate
source schema.

Use `cloneTypedPayload` with the registered local payload for retained state
or detached schema copies; it checks clone width, type and declared shape.
`cloneInterfacePayload` additionally converts a scalar `Const` widened to
`Logic` into a driveable scalar port. These are ROHD's `cloneTyped` and
`cloneInterfacePort`, kept as helpers for the same reason: a clone that
changes width is reported as a `RohdHclException`. A typed output or clone of
a constant-containing structure still needs a suitable driveable
representation.

For custom interface registration, `connectTypedPayloadPorts` shares typed
port registration and connection after the caller has checked compatibility
and determined the selected port group and direction. Existing ready/valid
interface registration already handles typed ports and packed bridges.

Test incompatible same-width formats and intentional packed bridges, as well
as malformed clones or custom output generators. Where applicable, cover
pairwise selection, nested schemas and array codecs, constants, parent-renamed
clones, and module hierarchy or generated RTL.

Typed operators do not uniformly check semantic metadata. Validate payloads
before invoking an operator that can select or combine them.
For example, `condFlop` compares declared data, reset, and output formats
directly even when one of them is a packed bridge. Single-entry buffer
configuration likewise checks its input, output, and retained payload together.

The generic `PriorityMux`, `AssociativeMatcher`, `AssociativeMatchSelector`,
`ParallelAssociativeMemory`, `SpiMain`, and `SpiSub` have dedicated public
imports. If importing the main barrel as well, hide the conflicting name:

```dart
import 'package:rohd_hcl/rohd_hcl.dart' hide PriorityMux;
import 'package:rohd_hcl/bit_operations/selection/priority_mux.dart';
```

The generic `SynchronousAssociativeLookupPortInterface` uses the same import
pattern; see [Associative Memory](associative_memory.md#choosing-an-implementation).
