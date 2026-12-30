# Behavioral Models

Choose RTL for synthesis, a port-compatible model to simulate an assembled
design without its full storage logic, or a software reference to predict
transactions independently of the RTL.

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
`FifoModelVerilog`, or `AsyncFifoModelSystemC`. Use the model flavor for the
simulator you are targeting. For compatibility names, see the
[deprecation plan](../../DEPRECATION_PLAN.md#model-naming).

## Using memory models

A synchronous memory needs no selection: by default it
[simulates as a model and generates synthesizable RTL](memory.md#quick-start).
For other components, choose a model at construction time when a simulation
needs the component's memory behavior without elaborating all of its storage
as flops, and keep the normal RTL configuration for synthesis. A software
model replaces that instance's storage or implementation; it is not
automatically a reference model synchronized with a separately constructed
RTL instance.

### Select the right construction interface

| Need | Selection | Usage and restrictions |
| --- | --- | --- |
| A general sparse, port-connected memory | `MemoryModel` | [Memory-model usage](memory_models.md#memory-models); this mode is not automatically equivalent to a finite register file |
| Register-file timing and collision semantics | `MemoryModel.registerFile` or `registerFileModelFunctor` | [Register-file model](memory_models.md#register-file-model), including masks, reset values, disabled reads, and native exports |
| Fixed-latency synchronous memory | `MemoryConfiguration(backing: MemoryBacking.model)` or `synchronousMemoryModelFunctor` through the consumer's supported selection interface | [Synchronous memory software backing](memory_models.md#synchronous-memory-software-backing); capabilities must satisfy the requested geometry, latency and collision policy |
| Generalized multi-port or true-dual-port storage | `memoryConfiguration`, `multiPortSynchronousMemoryModelFunctor`, or `trueDualPortMemoryModelFunctor` | [Substitution boundaries](#current-substitution-boundaries); grant and pipeline logic remain part of the component |
| FIFO payload storage | `memoryConfiguration` or `storageImplementation: registerFileModelFunctor` | [Synchronous FIFO](fifo.md#software-backed-storage) and [asynchronous FIFO](async_fifo.md#software-backed-storage); do not specify both overrides. A synchronous FIFO also models its control unless `behavioralControl: false` |
| Multi-channel shared-storage queue control and storage | `memoryConfiguration` with `MemoryBacking.model`, or a model-backed `MemoryConfigurationScope` | [Shared-storage queue model](shared_storage_queue.md#behavioral-model); simulation-only, same ports and cycle timing |
| Write-back cache control and storage | `memoryConfiguration` with `MemoryBacking.model`, or a model-backed `MemoryConfigurationScope` | [Write-back cache model](associative_memory.md#write-back-cache-model); simulation-only, same ports and cycle behavior. `behavioralControl: false` keeps the hardware control around model storage |
| Fully associative cache with invalidation | `memoryConfiguration`, which also selects software tree pseudo-LRU unless `replacement` is given | [Invalidating associative cache](associative_memory.md#fully-associative-with-invalidation-no-eviction-handshake); valid-bit and allocation control remain RTL |
| Read-only memory, head metadata cache, cache sidecars, KV-cache block table, allocators | `memoryConfiguration` | [Memory guide](memory.md); control logic remains RTL |
| CSR block or top | `CsrBlockBinding` or `CsrTop` with `CsrImplementationConfiguration.model` | [CSR block example](csr.md#using-a-csr-block-in-simulation) and [top-level example](csr.md#using-a-csr-top-in-simulation); preserve any backdoors required by surrounding hardware |
| Parallel associative memory | `parallelAssociativeMemoryModelFunctor` | [Port-compatible associative model](associative_memory.md#port-compatible-associative-behavioral-model); this is not a drop-in model of the legacy CAM interface |
| A concurrent transactional cache model | `CacheModel` | [Cache model usage](associative_memory.md#concurrent-behavioral-cache); this does not use serialized-controller timing |
| Reproduce the timing of a supported serialized cache | `CacheModel.serialized` | [Serialized timing](associative_memory.md#serialized-timing), including backing-store read latency and response backpressure |
| State inside an existing tagged component | Its optional `storageImplementation` argument | [Model-backed control state](#model-backed-control-state); lifecycle, retained offers, and selection logic remain with the component |

### Explicit selection versus scoped defaults

`MemoryConfigurationScope.run(configuration, body)` sets a Dart-zone default
while constructing a hierarchy. Every HCL memory, cache, allocator and CSR
binding resolves its backing the same way: an explicit component argument
wins, otherwise the scope applies.

| Storage | Components | Model-backed scope selects |
| --- | --- | --- |
| Synchronous (read latency of at least one) | `BankedSynchronousMemory`, `CircularWindowPayloadMemory`, `ReadyValidMemoryPortArbiter`, `ReadyValidMemoryIndexAllocator`, `ReadyValidFreeIndexQueue`, `SynchronousScanAssociativeMemory`, `KvCacheBlockTable` | `synchronousMemoryModelFunctor`, or the `simulationModel` of a configured `sramFunctor` |
| Combinational-read register file | `Fifo`, `AsyncFifo`, `FifoCoreFunctor`, `MultiPortSynchronousMemory`, `TrueDualPortSynchronousMemory`, `HeadMetadataCache`, `SetAssociativeCacheSidecars` tags and payloads, `SerializedCache` metadata | `registerFileModelFunctor` |
| Cache data | `Cache` and its presets, `MultiPortCache`, when `dataStorage` and `dataMemory` are omitted | `CacheDataStorage.model` |
| Read-only words | `SynchronousReadOnlyMemory` | A register-file `MemoryModel` |
| Associative | `parallelAssociativeMemoryFunctor`, `synchronousParallelAssociativeMemoryFunctor` | Their behavioral memories, when the request is within the behavioral capabilities |
| Exact-case and invalidate-by-key associative | `CaseAssociativeMemory`, `AssociativeInvalidateMemory` | Their built-in Dart models; an SRAM scope is rejected |
| Shared-storage queue | `SharedStorageQueue` | `SharedStorageQueueModel`, or model register files under structural control with `behavioralControl: false` |
| Write-back cache | `WriteBackCache`, `ReadyValidWriteBackCache` | `WriteBackCacheModel` for the core, or model register files under structural control with `behavioralControl: false` |
| CSR | `CsrTop`, `CsrBlockBinding` | Software with every hardware register connected, unless a `CsrImplementationScope` is active |

Under the default automatic scope, synchronous storage is a
`LogicalSynchronousMemory`, which simulates as a model and chooses its
implementation at output; a flop scope elaborates
`synchronousRegisterFileFunctor` instead. Combinational-read storage keeps
each component's built-in flops under the default automatic scope and under
an SRAM scope, because a synchronous SRAM cannot provide combinational
reads; a flop scope selects `flopRegisterFileFunctor`. An `AsyncFifo` is the
exception under an SRAM scope: it reads its payload ahead, and so uses an
SRAM that has a [separate read clock](async_fifo.md#sram-backed-storage). A read-only memory uses an external wrapper only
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

To check a replacement in your design, drive the same transactions through the
RTL and model and compare responses on their specified cycles. The
[replaceability tests](../../test/memory/model_replaceability_miter_test.dart)
show how to reuse vectors across Dart, Icarus, and a two-state SystemC
hierarchy; compare unknown values separately on four-state boundaries.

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
| Basic synchronous memory | RTL or `synchronousMemoryModelFunctor` | Sparse `MemoryModel` supports SystemC export | Finite sparse words, synchronous data/valid pipelines, reset and read-first or write-first collisions; see the clock-scheduling caveat in the [memory guide](memory_models.md#synchronous-memory-software-backing) |
| Default synchronous memory | `LogicalSynchronousMemory`, whose output view a `MemoryService` selects | `MemoryService(design, view: MemoryOutputView.model).generateSystemC()` selects every one as a behavioral leaf | The resolved contract of flop storage or of the configured SRAM functor; see [selecting an output view](memory.md#selecting-an-output-view) |
| Synchronous RAM with a declared contract | An external macro or mapping, or its `simulationModel` | Select each `SynchronousRamModel` as a behavioral leaf, or its sparse `MemoryModel` storage | Same limits, latency, collisions and storage reset as the mapped memory. The standalone four-state model reproduces X values; a two-state leaf reports unknown valid data as an error. See [simulating a mapped memory](sram_mapping.md#simulating-a-mapped-memory) |
| Generalized multi-port synchronous memory | RTL or `multiPortSynchronousMemoryModelFunctor` | Select its `MemoryModel` storage leaf | Sparse word storage with the portable arbitration and read pipeline |
| True dual-port synchronous memory | RTL or `trueDualPortMemoryModelFunctor` | Select its `MemoryModel` storage leaf | Sparse word storage with the portable grant and read pipeline |
| Read-only memory, head metadata cache, cache sidecars, KV-cache block table, allocators | RTL or `memoryConfiguration` | Select their `MemoryModel` storage leaves | Control logic remains structural RTL |
| Restorable index allocators | RTL or `readyValidMultiIndexPoolModelFunctor` / `readyValidBankedIndexPoolModelFunctor` | Not a whole-module behavioral export | Software-backed ownership; irrevocable offer state and allocation logic remain flops and combinational RTL |
| Synchronous `Fifo` | RTL, model-backed payload, or behavioral control and storage | Select the payload leaf for structural control, or select the `Fifo` itself for a supported whole-FIFO model | [FIFO storage and export](fifo.md#software-backed-storage) |
| `AsyncFifo` | RTL or model-backed payload, with structural pointers and synchronizers | Standalone FIFO model uses four-state ports | [Async FIFO model and replay](async_fifo.md#software-backed-storage) |
| `CaseAssociativeMemory`, `AssociativeInvalidateMemory` | RTL or `memoryConfiguration` with `MemoryBacking.model` | Select model-backed instances as behavioral leaves | Their models also export behavioral Verilog |
| `SharedStorageQueue` | RTL, or `behavioralControl` (the default under a model backing) | Select a behavioral-control queue as a leaf, or its `MemoryModel` storage leaves with `behavioralControl: false` | Base queue only; the model also exports behavioral Verilog |
| `WriteBackCache` | RTL, or `behavioralControl` (the default under a model backing) | Select a behavioral-control core as a leaf, or its `MemoryModel` storage leaves with `behavioralControl: false` | Addresses of at most 64 bits; the model also exports behavioral Verilog |
| Replacement policies | `RoundRobinReplacement`, `TreePseudoLruReplacement`, or `CacheReplacement.model` | Select `ReplacementPolicyModel` instances as behavioral leaves | The model also exports behavioral Verilog |
| Cache controllers | RTL controllers, with selected behavioral components | Supported behavioral leaves can be substituted in a generated structural hierarchy | A complete behavioral replacement is not available for every controller |
| `CacheModel` | Concurrent timing, or `CacheModel.serialized` with the cycle timing of `SerializedCache` | Standalone four-state SystemC, or a two-state hierarchy leaf through `generateTwoStateSystemCAdapter` | Built-in round-robin policy/backing store and plain `Logic` payloads; also exports behavioral Verilog and whole-cache execution streams |

Hierarchy substitution uses two-state SystemC ports. Four-state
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

Behavioral Verilog is a separate capability: use
`generateModelSystemVerilog(candidate, moduleName)`. It returns `null`
when no Verilog model is advertised; SystemC support alone does not imply
Verilog support. A model may advertise Verilog independently through
`ComponentModelVerilogProvider`. CSR models, finite register-file/synchronous
`MemoryModel` configurations, `ParallelAssociativeMemoryModel`, the synchronous
associative model, `CacheModel`, `ReplacementPolicyModel`, the cache scheduler
model, model-backed `CaseAssociativeMemory`, `AssociativeInvalidateMemory`,
`SharedStorageQueue` and `WriteBackCache`, and behavioral-control FIFOs
support standalone behavioral Verilog. Each also emits that Verilog as its module definition
inside a generated design, so the design simulates in a Verilog simulator.
General unbounded `MemoryModel` configurations do not advertise
Verilog. See the [memory guide](memory_models.md#synchronous-memory-software-backing)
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

## Composing Software Models

Build a component's model from the models of the blocks that its hardware is
built from, and add only the state that the component itself owns. The model
then stays accurate as those blocks change, and it becomes a part for the
model of the next larger design.

| Hardware | Software model | Built from |
| --- | --- | --- |
| `Fifo` without bypass | `FifoSoftwareModel` | |
| `MaskRoundRobinArbiter` | `MaskRoundRobinArbiterModel` | |
| `SetAssociativeCacheSidecars` | `SetAssociativeCacheSidecarModel` | |
| `SharedStorageQueue` | `SharedStorageQueueModel` | The FIFO and arbiter models, and one tracking model per channel |
| `WriteBackCache` | `WriteBackCacheModel` | The sidecar model, plus the cache's changed flags, way pointers, held offers, and miss in flight |

The first three hold state and apply one operation at a time; their owner
decides what happens on each cycle. The last two are complete components and
implement `ClockedSoftwareModel`:

- Inputs are `LogicValue` fields that the owner assigns. `evaluate()`
  recomputes the outputs that depend on current inputs, `clockEdge()`
  applies one rising edge, and `invalidate()` makes the state unknown.
- An edge first decides what happens from the state before the edge, and
  then applies it to every part, as flops do.
- State is unknown until reset, and an unknown control makes it unknown
  again. An input that the hardware ignores does not.
- The model does not depend on the simulator, so a test or a larger model
  can step it directly.

To offer a model in place of a module's hardware, construct it instead of the
logic under a model backing and pass it to `runClockedSoftwareModel` with the
module's clock, the inputs that affect outputs between edges, and callbacks
that load the inputs and drive the outputs. Implement `ComponentModelProvider`
and `ComponentModelVerilogProvider` for the generated forms, and compare all
of them with the hardware as the
[contribution guide](../../CONTRIBUTING.md#component-design-and-ownership)
requires. `WriteBackCache` and `SharedStorageQueue` are examples.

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

### Synchronous memory implementations

The synchronous-memory matrix builds a memory every way a
`MemoryConfiguration` can, and replays one stimulus on every backend each
implementation supports. The reference is the Dart simulation of the
whole-memory model, which is what a design simulates by default. It runs for
two memories, each with masked writes and a read latency of two:

- 16 words of 16 bits on two write and two read ports, mapped with mask
  adaptation, depth tiling, read replication, multi-write storage and an
  output register.
- Six words of 20 bits with nibble masks on one write and one read port,
  mapped onto 4 x 8 macros that divide neither dimension: two depth tiles of
  three width slices, with a short last tile and a padded last slice.

| Implementation | Dart | Generated SystemVerilog (Icarus Verilog) | SystemC |
| --- | --- | --- | --- |
| Whole-memory model (the default) | Reference | Inferable array; model | Model |
| Flops | Yes | Yes | Structural |
| Sparse model | Yes | Yes | Model leaf |
| Mapped flop macros, elaborated | Yes | Yes | Structural |
| Whole-memory model with a mapping | Yes | Mapping elaborated at output; inferable array; model | Model |
| Model of the mapping | Yes | Yes | Model leaves |
| Mapped SRAM macros, elaborated | No Dart behavior | Yes, with stand-in macros | Not applicable |
| Inferred RAM | Yes | Yes | Model leaf |

The mapping rows run for flop-backed stand-ins and for external 1R1W
macros. Two further groups repeat the mapping rows of the first memory for
a client that promises accesses to distinct banks, which selects banking,
and for one that promises at most two accesses, on a native two-port macro.
Each row also checks that it elaborated the structure it names.

The stimulus resets, writes every word, and then drives random accesses, so
it stays within the contract every implementation shares: before a word is
written, flop storage reads zero and an SRAM reads unknown data. Ports
address different words in one cycle and stay below the entry count.
Reset during operation and unknown inputs are compared in the tests of each
model, not in this matrix. Accesses that break the contract are checked in
`logical_synchronous_memory_test.dart`, where the whole-memory model, its
generated array and its generated model report and respond alike. The SRAM
macros are stand-ins, not technology models.

```sh
dart test test/memory/storage/synchronous_memory_implementation_miter_test.dart
```

#### Two clocks

A second matrix repeats the comparison for a memory with a
[separate read clock](memory.md#a-separate-read-clock): six words of 20
bits with nibble masks and a read latency of two, without an SRAM and
mapped by the automatic mapper onto 4 x 8 macros with separate clock pins.
The reference is again the whole-memory model.

| Implementation | Dart | Generated SystemVerilog (Icarus Verilog) | SystemC |
| --- | --- | --- | --- |
| Whole-memory model (the default) | Reference | Inferable array; model | Structure around the storage model |
| Flops | Known data | Known data | Structural |
| Sparse model | Yes | Yes | Model leaf |
| Whole-memory model with a mapping | Reference | Macros at output, known data; inferable array; model | Structure around the storage model |
| Model of the mapping | Yes | Yes | Model leaves |
| Mapped two-clock SRAM macros, elaborated | No Dart behavior | Known data, with stand-in macros | Not applicable |
| Inferred RAM | Yes | Yes | Not run |
| Model of each further mapping | Yes | Not run | Not run |
| Further mapped macros, elaborated | No Dart behavior | Known data, with stand-in macros | Not applicable |

The further mappings are of the same memory onto macros with the wrapper
interface (`write_clk` and `read_clk`), onto macros whose mask segments are
finer than the client's, and onto macros without a mask. The last two need
mask adaptation.

Each row runs with a read clock slower than the write clock, with one
faster, and with equal clocks in opposite phase. The first two have edges
that coincide. Each clock's inputs change as it falls, and no clock rises
in a step that changes an input, so a simulator that applies a step at once
sees what Dart simulation does. Reads collide with writes: the models and
the generated array return X in the written bits and are compared exactly,
while flops and macros return a stored value, so their rows compare the
data the reference knows. SystemC is two-state and compares that data too.

```sh
dart test test/memory/storage/two_clock_synchronous_memory_test.dart
```

`async_fifo_synchronous_storage_test.dart` runs the same rows and clocks
for an [asynchronous FIFO with synchronous storage](async_fifo.md#sram-backed-storage).
There every row is compared exactly, and every word read is known: the FIFO
never reads a word while it is written.
