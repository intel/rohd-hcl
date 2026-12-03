# Behavioral Models

For measured runtime, compilation cost and whole-process memory comparisons
across representative memory families, see the
[memory backend benchmarks](../benchmarks/memory_backends.md).

A component in ROHD-HCL can exist in several forms. Each form answers a
different question, so it is worth separating them before using any of them.

| Form | What it is | Synthesizable | Typical use |
| --- | --- | --- | --- |
| **ROHD RTL** | A `Module` built from `Logic`, flops, and operations | Yes (SystemVerilog via `dumpSystemVerilog`) | The hardware that ships |
| **ROHD behavioral module** | A simulation-only `Module` implementing a supported component's ports in Dart | No | Substitute a behavioral implementation inside a ROHD hierarchy |
| **Software reference** | A plain Dart object holding state, with no hardware ports | No | Testbench reference and state inspection |
| **SystemVerilog behavioral model** | A generated simulation-only Verilog implementation of a supported boundary | No | Run a supported model in a Verilog simulator |
| **SystemC behavioral model** | A generated C++ implementation of a supported behavioral boundary | No | Substitute a selected leaf in a generated SystemC hierarchy, or bind it in a testbench |

RTL and port-compatible behavioral modules are alternative implementations of
the same component boundary where the relevant model is available. The
behavioral implementation runs in place in simulation; a software reference can
also be used independently to predict and inspect behavior. Models do not
replace RTL verification; they are checked against it.

## Model naming

Behavioral implementations use `<Component>Model` for the ROHD/Dart model,
`<Component>ModelVerilog` for a Verilog adapter, and
`<Component>ModelSystemC` for a SystemC model. For example, use `CacheModel`,
`FifoModelVerilog`, or `AsyncFifoModelSystemC`. “Model” identifies the
behavioral implementation; the suffix identifies its backend. Released names
remain available as deprecated aliases and forwarding imports during migration;
unreleased names and paths use the canonical naming directly.
The released provider, selection and export names also have deprecated
compatibility aliases; see the [deprecation plan](../../DEPRECATION_PLAN.md#model-naming).
The preferred `model` constants are aliases for the released CSR and cache
enum values, so enum lookup by name still accepts `software` and `behavioral`,
respectively. Deprecated factories retain their released configuration
identities; the replacement factories use the new spelling.

## Using memory models

Choose a model at construction time when a simulation needs the component's
memory behavior without elaborating all of its storage as flops. Keep the
normal RTL configuration for synthesis. A software model replaces that
instance's storage or implementation; it is not automatically a reference
model synchronized with a separately constructed RTL instance.

### Select the right construction interface

| Need | Selection | Usage and restrictions |
| --- | --- | --- |
| A general sparse, port-connected memory | `MemoryModel` | [Memory-model usage](memory.md#memory-models); this mode is not automatically equivalent to a finite register file |
| Register-file timing and collision semantics | `MemoryModel.registerFile` or `registerFileModelFunctor` | [Register-file model](memory.md#register-file-model), including masks, reset values, disabled reads, and native exports |
| Fixed-latency synchronous memory | `MemoryConfiguration(backing: MemoryBacking.model)` or `synchronousMemoryModelFunctor` through the consumer's supported selection interface | [Synchronous memory software backing](memory.md#synchronous-memory-software-backing); capabilities must satisfy the requested geometry, latency and collision policy |
| Generalized multi-port or true-dual-port storage | `memoryConfiguration`, `multiPortSynchronousMemoryModelFunctor`, or `trueDualPortMemoryModelFunctor` | [Substitution boundaries](#current-substitution-boundaries); grant and pipeline logic remain part of the component |
| FIFO payload storage | `memoryConfiguration` or `storageImplementation: registerFileModelFunctor` | [Synchronous FIFO](fifo.md#software-backed-storage) and [asynchronous FIFO](async_fifo.md#software-backed-storage); do not specify both overrides. A synchronous FIFO also models its control unless `behavioralControl: false` |
| Multi-channel shared-storage queue control and storage | `memoryConfiguration` with `MemoryBacking.model`, or a model-backed `MemoryConfigurationScope` | [Shared-storage queue model](shared_storage_queue.md#behavioral-model); simulation-only, same ports and cycle timing |
| Fully associative cache with invalidation | `memoryConfiguration`, which also selects software tree pseudo-LRU unless `replacement` is given | [Invalidating associative cache](associative_memory.md#fully-associative-with-invalidation-no-eviction-handshake); valid-bit and allocation control remain RTL |
| Read-only memory, head metadata cache, cache sidecars, KV-cache block table, allocators | `memoryConfiguration` | [Memory guide](memory.md); control logic remains RTL |
| CSR block or top | `CsrBlockBinding` or `CsrTop` with `CsrImplementationConfiguration.model` | [CSR block example](csr.md#using-a-csr-block-in-simulation) and [top-level example](csr.md#using-a-csr-top-in-simulation); preserve any backdoors required by surrounding hardware |
| Parallel associative memory | `parallelAssociativeMemoryModelFunctor` | [Port-compatible associative model](associative_memory.md#port-compatible-associative-behavioral-model); this is not a drop-in model of the legacy CAM interface |
| A concurrent transactional cache model | `CacheModel` | [Cache model usage](associative_memory.md#concurrent-behavioral-cache); do not assume cycle equivalence with a serialized cache controller |
| State inside an existing tagged component | Its optional `storageImplementation` argument | [Model-backed control state](#model-backed-control-state); lifecycle, retained offers, and selection logic remain with the component |

### Explicit selection versus scoped defaults

`MemoryConfigurationScope.run(configuration, body)` sets a Dart-zone default
while constructing a hierarchy. Every HCL memory, cache, allocator and CSR
binding resolves its backing the same way: an explicit component argument
wins, otherwise the scope applies.

| Storage | Components | Model-backed scope selects |
| --- | --- | --- |
| Synchronous (read latency of at least one) | `BankedSynchronousMemory`, `CircularWindowPayloadMemory`, `ReadyValidMemoryPortArbiter`, `ReadyValidMemoryIndexAllocator`, `ReadyValidFreeIndexQueue`, `SramScanAssociativeMemory`, `KvCacheBlockTable` | `synchronousMemoryModelFunctor` |
| Combinational-read register file | `Fifo`, `AsyncFifo`, `FifoCoreFunctor`, `MultiPortSynchronousMemory`, `TrueDualPortSynchronousMemory`, `HeadMetadataCache`, `SetAssociativeCacheSidecars` tags and payloads, `SerializedCache` metadata | `registerFileModelFunctor` |
| Cache data | `Cache` and its presets, `MultiPortCache`, when `dataStorage` and `dataMemory` are omitted | `CacheDataStorage.model` |
| Read-only words | `SynchronousReadOnlyMemory` | A register-file `MemoryModel` |
| Associative | `parallelAssociativeMemoryFunctor`, `synchronousParallelAssociativeMemoryFunctor` | Their behavioral memories, when the request is within the behavioral capabilities |
| Exact-case and invalidate-by-key associative | `CaseAssociativeMemory`, `AssociativeInvalidateMemory` | Their built-in Dart models; an SRAM scope is rejected |
| Shared-storage queue | `SharedStorageQueue` | `SharedStorageQueueModel`, or model register files under structural control with `behavioralControl: false` |
| CSR | `CsrTop`, `CsrBlockBinding` | Software with every hardware register connected, unless a `CsrImplementationScope` is active |

Combinational-read storage keeps each component's built-in flops under the
default automatic scope and under an SRAM scope, because a synchronous SRAM
cannot provide combinational reads; a flop scope selects
`flopRegisterFileFunctor`. A read-only memory uses an external wrapper only
when given `externalDefinitionName`. Direct `CsrBlock` construction remains RTL.
Unsupported timing or conflicting configuration/functor choices are rejected,
not silently converted into a different memory contract.

### Run, inspect, and export

1. Construct and build the selected component with the same ports and timing
   requirements as the hardware it models.
2. Initialize and reset it according to its own contract, then drive normal
   transactions. Sparse allocation alone does not define what an unwritten
   location returns.
3. Use the component's raw-state or snapshot API for inspection and replay.
   Observe its settling and quiescence requirements; memory contents alone do
   not capture surrounding control, clocks, or pending simulator events.
4. For native simulation, select an advertised behavioral Verilog/SystemC
   export or a supported SystemC hierarchy substitution. A model with
   behavioral Verilog emits it as its module definition, so generated
   SystemVerilog of an enclosing design simulates the model; that output is
   simulation-only, not synthesizable.

Every memory model with an RTL counterpart is checked by a four-way miter:
the model and the RTL are simulated in Dart, in Icarus, and as leaves of a
two-state SystemC hierarchy against the same recorded RTL vectors. The shared
harness is `checkBackendMiter` in `test/memory/backend_miter_utils.dart`; see
[model_replaceability_miter_test.dart](../../test/memory/model_replaceability_miter_test.dart)
for examples.

The [executable behavioral-model example](../../example/behavioral_model_example.dart)
demonstrates CSR construction/export and sparse-memory state access. The
[FIFO model tests](../../test/flow_control/storage/fifo_model_backing_test.dart)
and [synchronous-memory comparison tests](../../test/memory/storage/synchronous_memory_model_miter_test.dart)
show clocked transactions and replay against the supported contracts.
For performance comparisons, use the
[benchmark instructions and recorded measurements](../benchmarks/memory_backends.md);
sparse payload storage does not eliminate the surrounding hardware logic.

## Model-Backed Control State

Where their constructors expose `storageImplementation`, existing tagged
components can select `registerFileModelFunctor` for index ownership,
completion/metadata/lifecycle/scoreboard tables, rename and checkpoint banks,
order windows, and scheduling state. Omit the override to retain their normal
construction.

Only the selected storage changes: control logic, retained allocator offers,
occupancy, ordering, and selection remain part of the component. For parallel
next-state banks, the built-in model retains raw X/Z values like the direct
flops it replaces. This is not a whole-component behavioral SystemC/Verilog
export. See the substitution boundaries below and each constructor's storage
contract before selecting a model.

## API Maturity

| API boundary | Maturity and scope |
| --- | --- |
| CSR and parallel associative memory | Not experimental; use their documented implementation choices, configurations and limitations |
| General associative, replacement-policy and memory-storage building blocks | Not marked experimental as part of the cache API; support is governed by each building block's contract |
| Cache-specific APIs | `@experimental`: controllers, lookup/fill and transaction ports and contracts, adapters, schedulers, cache replacement factories, and behavioral cache and backing-store APIs may change or be removed without a version bump |
| Legacy `Cam` | Deprecated; its behavior differs from parallel associative memory |

`@experimental` describes API stability, not whether an existing mode is tested.
Conversely, an unmarked API is not a promise that every configuration or backend
is supported or equivalent. Analyzer feedback for experimental APIs depends on
the tooling; consult this documentation as well as annotations. The
[associative-memory guide](associative_memory.md) describes the supported
parallel contract and cache mode boundaries.

## Current Substitution Boundaries

| Component | ROHD implementation choice | SystemC hierarchy | Scope |
| --- | --- | --- | --- |
| `CsrTop` | RTL or software configuration | Select software `CsrTop` instances as behavioral leaves | Frontdoor and selected hardware backdoors; preserve the required backdoors when configuring software |
| `CsrBlockBinding` | Constructs an RTL `CsrBlock` or software `CsrBlockModel` | The software block exposes a behavioral model; selected ports are validated by the hierarchy exporter | Block-relative frontdoor and selected hardware backdoors; separately constructed instances have independent state |
| `ParallelAssociativeMemory` | RTL or `parallelAssociativeMemoryModelFunctor` | Select `ParallelAssociativeMemoryModel` instances as behavioral leaves | Exact-match parallel memory with the supported timing, reset and priority contract |
| Synchronous parallel associative memory | RTL or `synchronousAssociativeMemoryModelFunctor` | Select `SynchronousAssociativeMemoryModel` instances as behavioral leaves | Generic `AssociativeModel` with fixed positive lookup latency; also exports behavioral Verilog |
| Basic synchronous memory | RTL or `synchronousMemoryModelFunctor` | Sparse `MemoryModel` supports SystemC export | Finite sparse words, synchronous data/valid pipelines, reset and read-first or write-first collisions; see the clock-scheduling caveat in the [memory guide](memory.md#synchronous-memory-software-backing) |
| Generalized multi-port synchronous memory | RTL or `multiPortSynchronousMemoryModelFunctor` | Select its `MemoryModel` storage leaf | Sparse word storage with the portable arbitration and read pipeline |
| True dual-port synchronous memory | RTL or `trueDualPortMemoryModelFunctor` | Select its `MemoryModel` storage leaf | Sparse word storage with the portable grant and read pipeline |
| Read-only memory, head metadata cache, cache sidecars, KV-cache block table, allocators | RTL or `memoryConfiguration` | Select their `MemoryModel` storage leaves | Control logic remains structural RTL |
| Restorable index allocators | RTL or `readyValidMultiIndexPoolModelFunctor` / `readyValidBankedIndexPoolModelFunctor` | Not a whole-module behavioral export | Software-backed ownership; irrevocable offer state and allocation logic remain flops and combinational RTL |
| Legacy `Cam` | RTL | No port-compatible behavioral replacement for the legacy interface | Deprecated; see [migration differences](associative_memory.md#migrating-from-legacy-cam) |
| `CaseAssociativeMemory`, `AssociativeInvalidateMemory` | RTL or `memoryConfiguration` with `MemoryBacking.model` | Select model-backed instances as behavioral leaves | Their models also export behavioral Verilog |
| `SharedStorageQueue` | RTL, or `behavioralControl` (the default under a model backing) | Select a behavioral-control queue as a leaf, or its `MemoryModel` storage leaves with `behavioralControl: false` | Base queue only; the model also exports behavioral Verilog |
| Replacement policies | `RoundRobinReplacement`, `TreePseudoLruReplacement`, or `CacheReplacement.model` | Select `ReplacementPolicyModel` instances as behavioral leaves | The model also exports behavioral Verilog |
| Cache controllers | RTL controllers, with selected behavioral components | Supported behavioral leaves can be substituted in a generated structural hierarchy | A complete behavioral replacement is not available for every controller |
| `CacheModel` | Concurrent timing, or `CacheModel.serialized` with the cycle timing of `SerializedCache` | Standalone four-state SystemC, or a two-state hierarchy leaf through `generateTwoStateSystemCAdapter` | Built-in round-robin policy/backing store and plain `Logic` payloads; also exports behavioral Verilog and whole-cache execution streams |

Hierarchy substitution currently uses two-state SystemC ports. Four-state
behavior and known limitations, including invalid clock and asynchronous CSR
reset transitions, are described in the
[CSR](csr.md#whole-top-software-implementation) and
[associative-memory](associative_memory.md#port-compatible-associative-behavioral-model)
documentation. The standalone clock-stepped associative software reference is a
different interface and is not a replacement for the parallel module.

## The Behavioral Model Capability

A component that can produce a model implements the opt-in
`ComponentModelProvider` interface. Its `componentModel` getter returns either
a `ComponentModel` or `null`:

- A software instance returns the portable model for its architecture.
- An RTL instance normally returns `null`, unless it also supplies a matching
  portable behavioral implementation, as `InferredSram` does.

Export code should use `generateModelSystemC(candidate, className, options:
...)` rather than checking concrete types. The function returns `null` for
unrelated objects and RTL instances without a provider. A supported model that
fails to export throws, rather than producing silently incomplete output.

Existing components do not need to implement this capability to keep their
current behavior. Exporters also discover implementations of the released
`BehavioralModelProvider` interface during migration.

Behavioral Verilog is a separate capability: use
`generateModelSystemVerilog(candidate, moduleName)`. It returns `null`
when no Verilog model is advertised; SystemC support alone does not imply
Verilog support. A model may advertise Verilog independently through
`ComponentModelVerilogProvider`. CSR models, finite register-file/synchronous
`MemoryModel` configurations, `ParallelAssociativeMemoryModel`, the synchronous
associative model, `CacheModel`, `ReplacementPolicyModel`, the cache scheduler
model, model-backed `CaseAssociativeMemory`, `AssociativeInvalidateMemory`
and `SharedStorageQueue`, and behavioral-control FIFOs support standalone
behavioral Verilog. Each also emits that Verilog as its module definition
inside a generated design, so the design simulates in a Verilog simulator.
General unbounded `MemoryModel` configurations do not advertise
Verilog. See the [memory guide](memory.md#synchronous-memory-software-backing)
for native clock-scheduling limits and the [FIFO guide](fifo.md#software-backed-storage)
for the synchronous FIFO adapter and its image and control limitations.

For a structural hierarchy, `generateModelSystemCHierarchy` explicitly
selects modules to replace with their portable implementations. It validates
their input and output names and widths and uses ROHD's normal SystemC
generation for the rest. The result contains `source` and the uniquified
`topClassName`. Selected modules without a model and unsupported unselected
modules cause errors; they are not replaced with stubs. The selector is
evaluated at most once per visited module. Descendants of selected modules are
not generated or selected separately.

```dart
final hierarchy = generateModelSystemCHierarchy(
  top,
  select: (module) => module is InferredSram,
  unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
);
```

This hierarchy uses ROHD's **two-state** SystemC ports; selecting
`zeroUntilReset` suppresses unknown output values only until reset, not
afterwards. Selecting a model is an explicit choice: matching port geometry does
not prove behavioral or cycle equivalence. The standard ROHD
`SimCompare.checkSystemCVector` does not use this exporter automatically.

## Shared Storage and Family Behavior

The built-in Dart models reuse `SparseMemoryStorage` for stored bits:
`MemoryModel` uses it by default, while the CSR, associative, and behavioral
cache models use it internally for register values, indexed keys/validity,
resident lines, and backing blocks. Records with multiple fields are packed into
storage words; CSR registers retain their individual logical widths. This shares
four-state value storage and Z-to-X normalization without making the models'
interfaces or state images interchangeable.

The outer models still define their own behavior: CSR field side effects,
associative matching and collision policies, cache replacement and transaction
ordering, and RAM address and mask handling. In particular, symbolic
uncertain-address writes and caller-supplied storage callbacks are RAM storage
features; sharing the built-in storage engine does not add those behaviors to
other models. The generated RAM, CSR, and associative SystemC models also share
a sparse four-state storage implementation, with family-specific logic for
timing and access.

`CacheModel`, the concurrent transactional cache model, exports standalone
behavioral Verilog and four-state SystemC for its built-in round-robin/backing
configuration with plain `Logic` payloads. Its V2 whole-cache execution streams
support Dart/Verilog/SystemC replay with in-flight requests and backpressure.
The default Dart image API retains its V1 JSON format; explicitly select
`CacheExecutionImageFormat.stream` for cross-backend exchange. See
[Concurrent behavioral cache](associative_memory.md#concurrent-behavioral-cache)
for image APIs, boundary requirements and restrictions. This is separate from
generating a structural cache hierarchy: supported behavioral leaves may still
be substituted while the cache controller and other supported logic are
generated by ROHD.

`InferredSram` is an inferable RTL memory with a port-compatible SystemC
behavioral implementation. Its ROHD simulation uses `SparseMemoryStorage`; its
SystemC model uses the shared SystemC sparse storage. Both implement the SRAM's
one-cycle registered read and synchronous reset of the read output; reset does
not clear stored words. The SystemC hierarchy exporter can select it as a
behavioral leaf independently of the cache controller.

Each model exposes a `ComponentModelDescription` with its `kind`, `inputPorts`,
and `outputPorts`. Port widths are validated through `MemoryPortGeometry`, which
requires positive widths.

## Using a Software Model in Simulation

The CSR example below builds a software top, then uses raw state access. It is
adapted from
[`example/behavioral_model_example.dart`](../../example/behavioral_model_example.dart):

```dart
final top = CsrTop(
  config: exampleCsrConfig(),
  clk: Logic(name: 'clk'),
  reset: Logic(name: 'reset'),
  frontRead: DataPortInterface(16, 8),
  frontWrite: DataPortInterface(16, 8),
  implementationConfiguration: CsrImplementationConfiguration.model,
);
await top.build();

final state = top.model!;
final command = state.addressOf('control', 'command');

state.pokeBigInt(command, LogicValue.ofInt(0xbeef, 16));
print(state.peekBigInt(command));  // 16'hbeef
```

A software top does not construct RTL blocks: `dumpSystemVerilog` throws
`UnsupportedError`. Its standalone behavioral Verilog export is explicitly
simulation-only. Use the default RTL configuration for synthesizable output.

CSR software models also exchange portable raw-storage and execution images
between Dart, behavioral SystemC, and behavioral Verilog. The images and their
settled-boundary requirements are described in
[CSR portable software state](csr.md#portable-software-state).

Run the full example with:

```sh
dart run example/behavioral_model_example.dart
```

## Raw State Access

`MemoryStateAccess<Image>` is an optional contract for reading and writing a
model's state directly, outside the architectural interface:

- `peek(address)` returns the value. For sparse storage (`MemoryStorageState`),
  it returns `null` for an unpopulated entry, which is distinct from a stored X.
- `poke(address, value)` writes without architectural side effects. Field write
  permissions and write side effects are not applied.
- `peekBigInt(address)` and `pokeBigInt(address, value)` accept arbitrary-width
  logical addresses; the `int` methods remain available for existing callers.
- `snapshot()` returns an immutable image.
- `load(image, {replace = false})` applies an image. Loads validate the whole
  image before mutating anything. With `replace: true`, omitted entries are
  reset: CSR registers return to their reset values, and omitted sparse entries
  are cleared.

CSR implements this with `Map<BigInt, LogicValue>` images keyed by logical
register address (absolute for tops, relative for block bindings).
`MemoryStorageState` adapts existing `MemoryStorage` (used by
`MemoryModel`), keyed by word address. Its `MemoryStorageImage` uses `BigInt`
entry keys and contains explicit entries and symbolic uncertain-address writes;
restoring only the entries would lose information. Its raw access bypasses
alignment and invalid-transaction callbacks, so it is a state tool, not a RAM
timing model. For a complete timed `MemoryModel` image, use the model's
`snapshot`, `restore`, or `stateTransactions`; those include pending read
completions and read outputs in addition to the storage image. The generated
SystemC RAM provides its own `snapshot()` and `restore()` images including
storage, sampled inputs, outputs, and pending reads. Coordinate external signals
and simulator events when restoring; those events, including the model's
delta-cycle notifications, are not part of the image. Take and restore images
after the relevant delta cycles have settled. `AssociativeModel`
provides raw entry images and separate execution snapshots with pending lookups
and updates. Its currently supported SystemC configuration and clock-stepped
boundary are described in [Associative
Memory](./associative_memory.md#clock-stepped-software-reference). For CSR execution
state, `snapshotExecution`, `restoreExecution`, and `stateTransactions`
additionally capture sampled inputs and pending simulator-edge bookkeeping. They
must be called between simulator ticks; images can only be restored to the
originating model. External signals and scheduled events are not included and
must be coordinated by the caller. `CacheModelBackingStore` also implements
this contract with an image containing data and opaque metadata. The cache
itself exposes a separate full-state image and `stateTransactions`, including
in-flight transactions and replacement state; see [Concurrent behavioral
cache](./associative_memory.md#concurrent-behavioral-cache). `InferredSram`
similarly offers raw `peek`/`poke` and a complete execution image through
`snapshot`, `restore`, and `stateTransactions`.

These APIs do not imply that every model is interchangeable with every RTL
configuration. The parallel associative RTL has a matching port-level behavioral
model; the separate clock-stepped associative software model does not expose
that four-state port protocol. `CacheModel.serialized` matches
`SerializedCache` cycle for cycle in Dart, Verilog and SystemC. The concurrent
behavioral cache is not cycle-equivalent to it, but with round-robin
replacement the
[cache miter tests](../../test/memory/cache/cache_model_miter_test.dart)
check that both produce the same per-port ordered responses and evictions under
random workloads and backpressure. This covers the four built-in operations
and, with a preloaded `SerializedCache` backing store, read-through,
write-allocate and eviction writeback; a final read-through of every touched
block compares the backing contents. Its standalone backends cover only the
documented concurrent-cache configuration, not arbitrary RTL controllers.
Memory-model
SystemC export supports runtime register-file reset inputs, enum and unpacked
payloads, and explicitly portable sparse storage. Custom signal semantics and
arbitrary storage callbacks or address mappings remain unsupported.

## Serializing Values

`MemoryValueCodec.encode` and `MemoryValueCodec.decode` round-trip a
`LogicValue` as `{width, bits}`. X and Z are preserved, and widths are not
limited to native integers. Malformed or truncated input throws
`FormatException`; bits are never silently dropped.

## SystemC Options

`SystemCModelOptions` controls the execution boundary of a generated model. It
does not depend on the storage family:

- `portType`: `SystemCModelPortType.fourState` (default) or `twoState`.
- `unknownOutputs`: `SystemCUnknownOutputPolicy.error` (default) or
  `zeroUntilReset`.

With two-state ports, unknown outputs are reported as errors by default,
including before reset. `zeroUntilReset` is an explicit integration choice; the
example uses it for a CSR header:

```dart
final header = top.generateModelSystemC(
  className: 'DeviceCsrs',
  options: const SystemCModelOptions(
    portType: SystemCModelPortType.twoState,
    unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
  ),
);
```

## CSR as the First Case

CSR is the first family to use this capability, and its design is documented in
[Control/Status Registers](./csr.md), especially [Portable memory-model
foundation](./csr.md#portable-memory-model-foundation).

Other memory families use the same capability interface, raw-state contract,
value codec, and SystemC options with their own descriptions and conformance
tests. CSR register semantics and field write side effects do not apply to them
automatically. `MemoryModel` and `InferredSram` provide portable behavioral
implementations; see [Memory](./memory.md) for their supported ports, storage,
and SystemC boundaries.

Backing selection and simulator export are separate choices: a protocol may
select flops, compatible SRAM, or a software backing, while its supported
execution backends depend on the selected implementation. For example, FIFO
uses the shared `MemoryConfiguration` for flop or Dart-model payload storage,
but retains its own pointer and control logic. Cache data arrays can use the
same policy; tags and replacement remain separately selected. See
[FIFO](./fifo.md#software-backed-storage) and
[cache](./associative_memory.md#using-the-cache).
`InferredSram` already emits an inferable Verilog array and supplies a Dart
simulation model and SystemC export. It also provides a standalone behavioral
SystemVerilog export with snapshot tasks. Discover this optional capability with
`generateModelSystemVerilog(candidate, moduleName)`; `null` means that
the candidate does not advertise it. Verilog and SystemC capabilities are
independent; general unbounded `MemoryModel` configurations, for example, have
no behavioral Verilog. See
[Memory](./memory.md#portable-inferred-sram-execution-state) for the SRAM
state format and its limitations. The parallel associative behavioral model
also offers Verilog export and shared Dart/Verilog/SystemC storage and
execution images; see [associative memory](./associative_memory.md#port-compatible-associative-behavioral-model).

## Verification Matrix

The CSR matrix test covers every form of one register map, in both synchronous
and asynchronous reset modes:

| Leg | Compared against |
| --- | --- |
| Dart software model | ROHD RTL golden trace |
| SystemVerilog RTL (Icarus Verilog) | ROHD RTL golden trace |
| Behavioral SystemVerilog (Icarus Verilog) | ROHD RTL golden trace |
| SystemC RTL | ROHD RTL golden trace, two-state prefix |
| SystemC software, four-state | ROHD RTL golden trace |
| SystemC software, two-state | ROHD RTL golden trace, prefix |

The fixture is a single `ctl` register with `readWrite`, `writeOnly`,
`writeOnesClear`, and `readWriteLegal` (legal values `0` and `1`) fields, plus a
read-only register, a 1-bit scalar port, and a 32-bit register. Each test has a
bounded timeout. Legs that need `iverilog` or `g++` are skipped when those tools
are not on `PATH`.

```sh
dart test test/memory/csr/csr_matrix_test.dart
```

Memory families can reuse this structure: one fixture, one golden RTL trace, and
one leg per form, kept short enough to run in the default suite.
