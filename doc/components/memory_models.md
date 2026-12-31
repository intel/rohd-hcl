# Memory Model Reference

This reference details the software memory models introduced in the
[memory guide](memory.md#modeling). For exporting models and substituting
them in a hierarchy, see [behavioral models](behavioral_models.md).

## Memory Models

`MemoryModel` is simulation-only. It uses the same addressed port types as RTL
memories, but defaults to sparse software storage that allocates words as they
are written. Use the [register-file model](#register-file-model) when a test
needs the RTL register file's reset, collision, and disabled-read behavior.

`MemoryModel<T>` preserves the same typed payload interfaces as `Memory<T>`:

```dart
final write = DataPortInterface<FloatingPoint32>.typed(FloatingPoint32(), 8);
final read = DataPortInterface<FloatingPoint32>.typed(FloatingPoint32(), 8);
final model = MemoryModel(clk, reset, [write], [read], readLatency: 2);
final FloatingPoint32 result = model.reads.single.data;
```

Structures (including nested fixed-point fields), enums, and typed arrays retain
their schemas and value codecs. Behavioral readback drives raw leaf bits rather
than passing a `LogicValue` to a domain-specific `put` method. Storage remains
word-addressed `LogicValue` data: NaNs, signed zeros, wide values, and X are not
decoded, rounded, or canonicalized. The supplied sparse storage converts Z to X
when writing state; the generic value codec can still preserve Z on signals and
in serialized values. Normal signal constraints still apply; for example, enum
wires normalize invalid encodings to X.

The general sparse model returns X for disabled reads, unknown read enables,
and enabled reads at an unknown address. A register-file model instead
returns zero for disabled reads.

Reset clears stored words and applies register-file reset values by default.
Set `resetPolicy: MemoryModelResetPolicy.retain` to preserve the stored words
without changing the model's existing reset timing or read/control behavior.
This is useful for ROM contents or memories whose storage is not reset with the
surrounding logic.

By default, an uncertain-address write to `SparseMemoryStorage` marks
potentially affected bits unknown, while calling `invalidWrite()` directly
clears storage. An explicit `MemoryStorageInvalidWritePolicy` applies to both
paths: `setAffectedBitsToX` marks only potentially affected bits unknown,
`clearAll` clears stored contents, and `ignore` reports the invalid write
without changing storage. A default `MemoryModel` accepts
`invalidWritePolicy`; if custom storage is supplied, configure the same policy
on that storage.

## Register-file model

To model a specific `RegisterFile`, use its matching configuration:

```dart
final model = MemoryModel<Logic>.registerFile(
  clk, reset, [write], [read], entryCount: 16,
);
```

This mode uses synchronous reset, combinational reads, zero for disabled or
out-of-range reads, and the RTL's same-word write priority. Each masked write
uses the pre-edge word for its unmasked bytes, so the last enabled port wins the
entire word. Reset values default to zero; `resetValue` selects a uniform static baseline
without constructing a depth-sized list, and `resetValueSignal` selects a
common sampled runtime baseline. `resetValueSignals` can override
individual static entries with runtime `Logic` inputs. Optional
`initialValues` give power-on contents before the first reset, in Dart and in
both native exports; without them, unwritten words read as X in the default
mode or Z in bitwise mode. The
`registerFileModelFunctor` also accepts dynamic scalar, list, and map reset
values. Dynamic reset inputs are supported by both native exports. This mode uses
the built-in sparse storage and rejects custom storage and masked reads.

The default `MemoryModel` remains a general sparse memory, not a claim of
equivalence to `RegisterFile`: in particular, its reset clears stored entries,
disabled reads produce X, and sequential same-word masked writes can merge. The
register-file configuration is checked against generated `RegisterFile`
SystemVerilog and its SystemC export with the same two-state inputs, including
reset, disabled and out-of-range reads, simultaneous writes, and masks.
Four-state transactions are additionally compared with ROHD's RTL simulation.
Use the same `fourStatePolicy` on the model and the flop implementation.
Behavioral Verilog and SystemC follow that policy, too. Snapshots can only be
restored to a model using the same policy.
For the default invalid-write policy, known write enables and addresses use
hash-backed updates; uncertain write selection records symbolic four-state
effects without enumerating the configured entries. Disabled writes do not
require a valid address.

`generateModelSystemVerilog(model, moduleName)` supports the finite
register-file configuration, including ordered masked writes, static or
dynamic reset values, and read-first/write-first behavior. It uses
constructor-provided `initialValues`, not the live instance's contents.
Inputs must settle before clock edges. The general unbounded `MemoryModel`
does not advertise behavioral Verilog.

## Synchronous memory software backing

`synchronousMemoryModelFunctor` selects a finite sparse software backing for
the synchronous-memory port contract. It provides read-first and write-first
policies, byte masks, and independent data and valid pipelines. Reset clears
stored words and all pipeline stages on the sampling edge. Disabled or
out-of-range reads return zero; invalid controls propagate X. Unknown write
addresses affect all words, matching ROHD's equality behavior. Before reset,
unwritten words are Z. Images include the default word and in-flight pipelines.
In an enclosing design, `dumpSystemVerilog` emits this model's behavioral
Verilog as the leaf definition; `generateModelSystemVerilog(model,
moduleName)` produces the same simulation-only four-state implementation
standalone. It uses a behavioral word array rather than constructing flop RTL.

A request that leaves a collision undefined, or has a
[separate read clock](memory.md#a-separate-read-clock), is instead built as
a `SynchronousRamModel`, which returns X for the bits of a collision.

The finite model also exports four-state or two-state SystemC. Apply inputs and
settle delta cycles before a clock edge: native scheduling does not reproduce
all ROHD same-timestamp input/clock races. ROHD's current derived-clock
sequential scheduling can expose same-edge writes and propagate through
multiple pipeline stages in one tick; the Dart model follows that ROHD
behavior, while Verilog and SystemC implement the ordinary edge-based contract.

## Uncertain writes

A register-file model with the default pessimistic four-state policy ignores a
write whose enable, address or mask is unknown, as SystemVerilog does, and
reports it through `onInvalidWrite`. The rest of this section describes the
other models.

For generic sparse models, an unknown write enable at a known address makes the
selected bits X. An uncertain address affects only compatible words and enabled
or uncertain mask bytes, including words not yet allocated. Later definite
writes can restore affected words. Multiple write ports are processed in port
order. An `onInvalidWrite` callback reports uncertain writes; by default it logs
a warning to the active ROHD-VF test, or prints one if no test is active. An
uncertain write is a four-state simulation event, not inherently an exception:
the model continues with X in the affected state. A custom callback replaces the
default and may throw if the testbench considers the event an error.
Alternatively, an ROHD-VF test can configure its warning failure level. A
throwing callback does not guarantee storage rollback.

The warning means that the write address or a write control (enable or byte
mask) contains X/Z bits, so the model cannot determine the write precisely.
It is not a Dart exception, but may indicate a testbench initialization problem.
Assert reset before the first clock edge when write controls are driven by
uninitialized flops; consecutive, back-to-back writes are legal and do not by
themselves cause this warning. In tests that deliberately exercise uncertainty,
capture the default warning with `expect(action, prints(...))`, or supply an
`onInvalidWrite` callback and assert its invocation count and the resulting
storage contents. Normal-access tests should assert that the callback is never
invoked, rather than silently discarding warnings.

## SystemC export

`MemoryModel.generateSystemC` exports a behavioral model with four-state or
two-state ports using compatible sparse storage. It supports multiple ports,
masks, uncertain writes, dynamic reset values, latency-aligned synchronous
read-valid outputs, and execution snapshots. Structures and arrays, including
unpacked arrays, are exported as packed bits. Enum leaves retain their legal
encoding and X/Z behavior. Custom signal semantics and undriven read-valid
outputs are rejected explicitly.

An explicitly supplied default `SparseMemoryStorage` is portable.
`PortableSparseMemoryStorage` also provides a portable constant missing-read
value, for example:

```dart
final storage = PortableSparseMemoryStorage(
  addrWidth: 8,
  dataWidth: 32,
  missingReadValue: LogicValue.ofInt(0, 32),
);
final model = MemoryModel<Logic>(clk, reset, writes, reads, storage: storage);
```

Arbitrary callbacks, address mappings, and other custom storage implementations
cannot be translated automatically. Export uses the declared initial state,
not the live storage contents; transfer live state explicitly. Two-state
boundaries report unknown outputs; `zeroUntilReset`
permits zero only before reset. In particular, general
sparse-memory disabled and unpopulated reads can produce unknown outputs even
after reset with default storage. The behavioral hierarchy exporter can
substitute compatible memory-model leaves. SystemC snapshots omit external
signals and scheduled
delta-cycle events; take and restore them after delta cycles settle and
coordinate external peers.

For a model that can be exported as a SystemC software model, and for how
software models differ from RTL in simulation, see [Behavioral
Models](./behavioral_models.md).

## Simulation storage complexity

Dart, behavioral Verilog, and SystemC addressed models use hash-backed sparse
overrides. A normal known-address read or write does not search the configured
depth. Uniform
reset clears the overrides and installs an implicit default word; it does not
populate every address. A common dynamic reset word is sampled once, while
independently driven per-entry reset inputs must each be sampled. Static
nonuniform reset or ROM contents are retained as an indexed baseline rather
than copied into the overrides on each reset.

Associative matching walks currently stored entries, not empty locations
through the configured depth. Miss-status, reference-counted, and bounded-probe
software tables use hash indexes for exact-key matching.
An explicitly requested full-depth match vector, dense logical image, or
memory-file dump can still require depth-sized output work; a sparse lookup
does not change that public result shape.

Behavioral Verilog uses growable hash tables built from Icarus-compatible
dynamic arrays. Capacity grows with stored entries rather than configured
depth; clearing storage releases the arrays and installs a default word,
without reset epochs. Portable snapshots sort stored addresses only when
requested. The ordinary synthesizable SRAM template still describes a hardware
array; sparse allocation applies to the simulation-only behavioral export.

Addressed models retain uncertain writes as symbolic address regions instead
of enumerating every possible destination. Resolving these effects depends on
the recorded write history and intersecting regions, not configured depth.
Simultaneous masked writes retain their pre-edge word and port-priority
semantics across backends.
