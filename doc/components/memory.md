# Memory

A memory stores words that are read and written by address, by order, or by
key. This guide introduces each topic in the order a design meets it and
links to a detailed guide where a topic needs one.

| Part | Covers |
| --- | --- |
| [Quick start](#quick-start) | Putting a memory in a design, simulating it and generating synthesizable RTL. |
| [Kinds of memory](#kinds-of-memory) | Register files, FIFOs and LIFOs, synchronous memories, associative memories and caches. |
| [Ports](#ports) | The port interfaces, typed payloads and write masks. |
| [Modeling](#modeling) | Software models for simulation; details in the [memory model reference](memory_models.md). |
| [Persistence](#persistence) | What survives reset, and saving and restoring contents; details in [memory persistence](memory_persistence.md). |
| [Backing store](#backing-store) | Choosing flops, a model or an SRAM for the same component. |
| [Mapping](#mapping) | Building a memory from smaller SRAM macros; details in [SRAM macros and mapping](sram_mapping.md). |
| [Components built on memories](#components-built-on-memories) | Sharing a port, allocating indices and windows over a memory. |

## Quick start

A design that needs an addressed memory does three things, and none of them
selects how the memory is built. The
[memory example](../../example/memory_example.dart) runs every step below.

### 1. Put a memory in your design

Create a port for each writer and reader, connect them to your logic, and
build the memory on them:

```dart
final write = DataPortInterface(32, 16);
final read = SynchronousReadDataPortInterface(32, 16);
// Drive write.en, write.addr, write.data, read.en and read.addr.
configuredSynchronousMemory(clk, reset, [write], [read],
    entryCount: 1 << 16, name: 'storage');
// Use read.data when read.valid is high, one cycle after an enabled read.
```

Use a `MaskedDataPortInterface` for a write that updates selected bytes, and
pass as many write and read ports as the design has. `readLatency` and
`readUnderWrite` change the read timing and what a read returns for a word
written in the same cycle. A reusable module can take an optional
`MemoryConfiguration` and pass it as `memoryConfiguration`, so that its
user can choose the memory's implementation.

### 2. Simulate

Build and simulate the design as usual. Each memory is a sparse model of the
whole memory, so a deep memory costs no more to elaborate or simulate than a
small one. The model also
[reports an access that breaks the memory's contract](#contract-enforcement),
such as one to an unused address, so that a design which simulates cleanly
does not fail when an implementation is chosen later.

To read, write, save or restore the contents without driving the ports,
find any memory in the design by its instance name:

```dart
final memories = MemoryService(design);
final storage = memories.memories['storage']!.contents;
final word = storage.peek(0xbeef);
storage.poke(0x0100, LogicValue.ofInt(0x1234, 32));
final saved = memories.snapshot(); // Every memory in the design.
memories.restore(saved);
```

### 3. Generate synthesizable RTL

Generate SystemVerilog from the same design when you need it:

```dart
final rtl = design.dumpSystemVerilog();
```

Each memory is emitted as an inferable array with the behavior that was
simulated, which ASIC synthesis builds from flops. Like flop storage, it
clears on reset. For an array without a storage reset, which a synthesis
flow is more likely to implement as a RAM, see
[inferred multi-port RTL](sram_mapping.md#inferred-multi-port-rtl).

To build the memories from SRAM macros instead, construct the same design
with an implementation in scope and generate through the service. The
design still simulates as sparse models, and the macros are elaborated only
to generate them:

```dart
final design = MemoryConfigurationScope.run(
    MemoryConfiguration(sramFunctor: sramMacro.depthTiled()),
    () => MyDesign(clk, reset));
await design.build();
final rtl = await MemoryService(design).generateSystemVerilog();
```

`sramMacro` describes a macro by its size and Verilog pins, and
`depthTiled` is one of the [mappings](#mapping) that build a larger memory
from it. [SRAM macros and mapping](sram_mapping.md) covers both.

### When you need more

| To | See |
| --- | --- |
| Generate the simulation models in SystemVerilog or SystemC, or arrays for a design that has SRAM macros | [Selecting an output view](#selecting-an-output-view) |
| Elaborate flops, or simulate the mapped macro structure itself | [Selecting a backing](#selecting-a-backing) |
| Know which accesses the model reports, and how it responds | [Contract enforcement](#contract-enforcement) |
| Describe macro pins, tile or bank a memory, or choose macros by cost | [SRAM macros and mapping](sram_mapping.md) |
| Save and restore contents, or exchange them with other simulators | [Persistence](#persistence) |
| Write a memory in one clock domain and read it in another | [A separate read clock](#a-separate-read-clock) |
| Read a word in the same cycle, without a read latency | [Register files](#register-files), which keep their flops unless a [model](#modeling) is selected |

## Choose a memory

| Need | Start with |
| --- | --- |
| Several ports and combinational reads | [`RegisterFile`](#register-files) |
| A deep memory with a fixed read latency, fast to simulate and synthesizable | [`configuredSynchronousMemory`](#quick-start) |
| That memory written on one clock and read on another | [`configuredSynchronousMemory` with a read clock](#a-separate-read-clock) |
| Ordered words between two clocks | [`AsyncFifo`](./async_fifo.md), in flops or [in an SRAM](./async_fifo.md#sram-backed-storage) |
| Concurrent ports with collisions or bank conflicts | [`TrueDualPortSynchronousMemory`](#synchronous-memories) or [`BankedSynchronousMemory`](#banked-memories) |
| An inferred single-port SRAM or a replaceable word array | [Array factories and `InferredSram`](#shared-array-factories-and-sram) |
| Share a raw memory port or buffer responses for a stalled sink | [Memory access composition](#memory-access-composition) |
| Words in arrival order instead of by address | [FIFOs and LIFOs](#fifos-and-lifos) |
| Look up a key rather than read by address | [Associative memory](associative_memory.md#choose-an-associative-component) |
| Keep recently used words of a larger store | [Caches](#caches) |
| Substitute software storage for simulation | [Modeling](#modeling) |
| Save, restore or preload contents | [Persistence](#persistence) |
| A memory deeper, wider or with more ports than its SRAM macros | [Mapping](#mapping) |

## Kinds of memory

### Register Files

[`RegisterFile`](https://intel.github.io/rohd-hcl/rohd_hcl/RegisterFile-class.html)
is flop-based storage with combinational reads and optional masks on writes.
Set the number of entries with `entryCount`.
For a read and write to the same address, `readFirst` (the default) returns the
stored value until the write edge. `writeFirst` forwards the value the winning
write port will store.

`RegisterFile<T>` stores entries in a `TypedLogicArray<T, LogicValue>` bank. For
scalar entries, the generated SystemVerilog uses one indexed packed array for
the bank rather than a separate storage signal for each entry. The bank's
`LogicValue` codec describes each complete entry's packed bits; an array-valued
payload retains its own dimensions, leaf types, and codec. Rank-zero array
payloads remain wrappers whose typed leaf is accessible via `.scalar`.
`rdData(index)` returns the typed module output.

Reset values and masked writes still operate on packed entry bits. Reset signals
are checked for width, not payload format, even when they have a declared
schema. For enum payloads (including enum fields), choose reset encodings
present in their mappings; an unmapped encoding is not a valid enum value.

With the default `RegisterFileFourStatePolicy.pessimistic`, writes, reset
values, and `setData` normalize stored Z to X. An
unknown read enable or an enabled read with an unknown address yields all X.
As in SystemVerilog, a write whose enable, address or mask has an X or Z bit,
or whose mask is all zero, leaves the register file unchanged; its model
reports the ignored write through `onInvalidWrite`. Disabled reads still return
zero. Reads and writes at a known address select their entry directly, so
simulation time does not grow with depth.

Set `fourStatePolicy: RegisterFileFourStatePolicy.bitwise` to preserve stored
X/Z and keep bits on which ambiguous read or mask choices agree. A partially
unknown read address considers only compatible entries, masked-off bytes retain
their state, and an unknown write enable, address or mask makes the bits it
could change X in every compatible entry. Bitwise register files compare
every entry on each access.

The `RegisterFile` can be initialized with data on reset using `resetValue`
following the conventions of `ResettableEntries`.

For testbench initialization without driving a clocked write port, use
`RegisterFile.setData(LogicValue address, LogicValue value)`. This helper
directly sets one entry and is intended for simulation setup, not synthesized
hardware.

[RegisterFile Schematic](https://intel.github.io/rohd-hcl/RegisterFile.html)

### FIFOs and LIFOs

A FIFO or LIFO stores words in arrival order instead of by address. Each
keeps its own pointers and occupancy and holds the words in a register file
or a synchronous memory, so its storage is selected like that of any other
memory; see [backing store](#backing-store).

| Need | Start with |
| --- | --- |
| A single-clock FIFO | [`Fifo`](./fifo.md) |
| A FIFO between clock domains | [`AsyncFifo`](./async_fifo.md) |
| Several queues that share one store | [Shared-storage queue](./shared_storage_queue.md) |
| Last-in, first-out | `ReadyValidLifo`, or `ReadyValidRamLifo` over a synchronous memory; see [elastic buffers](./ready_valid.md#elastic-buffers) and the `RamLifo` core among the [transport cores](./protocol_composition.md#transport-cores-and-their-shells) |

### Synchronous Memories

`SynchronousMemory` extends `Memory` with a positive, fixed `readLatency` and a
`valid` bit on every read response, carried by
`SynchronousReadDataPortInterface`. Clients can therefore bind the same port
contract to flops, a behavioral model, or an SRAM macro without knowing which.
`SynchronousRamReadUnderWrite` states the same-address read/write behavior an
implementation provides; a binding that cannot satisfy a requested policy is
rejected rather than silently substituted.

Build one with [`configuredSynchronousMemory`](#quick-start), which
simulates as a sparse model and chooses its implementation when output is
generated. `SynchronousRegisterFile` is the flop implementation itself, and
elaborates every word when it is constructed.

#### A separate read clock

Give a synchronous memory a read clock and reset to sample its read ports,
and return their responses, in a second clock domain. The write ports keep
`clk` and `reset`:

```dart
final mailbox = configuredSynchronousMemory(
  writeClk, writeReset, [write], [read],
  entryCount: 1024,
  readClk: readClk,
  readReset: readReset,
  name: 'mailbox',
);
```

The clocks need no relation, and the memory contains no synchronizer: the
two domains share only the stored words. Nothing orders a read and a write
of one word from different clocks, so the contract is:

- A read sampled while a write to its word is enabled is a collision, and
  its data is undefined. The collision policy is therefore
  `SynchronousRamReadUnderWrite.undefined`, which is the default when a
  read clock is given, and any other is refused. The client's protocol must
  keep reads away from a word while it is written, as the pointers of an
  [asynchronous FIFO](./async_fifo.md#sram-backed-storage) do, and must
  synchronize whatever it passes between the domains to do so.
- Read data and `valid` follow an enabled read by the read latency in
  read-clock cycles, and the read reset clears pending responses. The write
  reset clears the words of a memory that clears them.
- An [access promise](sram_mapping.md#access-promises-and-port-limits)
  limits the reads of a read-clock cycle and the writes of a write-clock
  cycle. A promise that relates reads to writes, such as a total number of
  accesses, is refused.

The model holds a design to this in simulation. A read sampled while a
write to its word is enabled returns X in the bits being written, at any
phase of the two clocks and not only when their edges coincide, because
unrelated clocks pass through every phase. Reads and writes are
[checked](#contract-enforcement) separately, each on its own clock. The
generated array returns the same X in simulation and samples its reads in
their own clocked block; flops and macros return whatever they hold.

| Implementation | With a read clock |
| --- | --- |
| The default memory, its inferable array and its model | Supported. |
| `MemoryBacking.flop` and `MemoryBacking.model` | Supported. |
| `externalSynchronousRamFunctor` with the wrapper interface | Supported with `separateClocks: true`, for a module with `write_clk` and `read_clk` ports; see [external macros](sram_mapping.md#external-macros). |
| `externalSynchronousRamFunctor` with `Sram1R1WPins` | Supported when the read and write clock pins have different names; see [native two-port macros](sram_mapping.md#native-two-port-macros). |
| `depthTiled`, `widthTiled`, `maskAdapted`, `outputRegistered`, `withAccessPromise` and the automatic mapper | Supported over an implementation that is. Masks are adapted in the write domain, and added output stages use the read clock. |
| Other macros and mappings, including banking, replication and multiple writes | Refused, with the reason. |

[Persistence](#persistence) and the [output views](#selecting-an-output-view)
are unchanged. In SystemC, the read-clock registers are generated as
structure around the storage model. A two-state design then reads unknown
data as zero, without the error that a one-clock model reports.

`MultiPortSynchronousMemory` and `TrueDualPortSynchronousMemory` default to
register backing. When both ports of a true dual-port memory write the same
address, `writeConflictPolicy` denies both by default or grants the configured
winner. A caller that needs the denied writes to complete must retry them
based on `writeGrants`. `SynchronousReadOnlyMemory` embeds its
initial words in RTL by default, keeps them in a simulation model with
`MemoryBacking.model`, or delegates them to an external wrapper named by
`externalDefinitionName`. `ExternalRegisterFile` and the
`external*Functor` factories declare an implementation boundary: generated RTL
instantiates the named module but does not define it.

#### Protected synchronous memory

`ProtectedSynchronousMemory` encodes logical words with a
`ProtectedMemoryLayout` before writing to its backing and decodes responses
after a read. Select the codec separately from the memory implementation.
For example, `hammingProtectionCodec` with `HammingType.secded` protects
each lane independently. The [ECC guide](ecc.md) describes the available
codes.

Use `DataPortInterface.typed` for logical writes and
`ProtectedSynchronousReadDataPortInterface.typed` for reads with correction
status. Data and status correspond to the same `valid` response. The
syndrome port must fit one lane's syndrome, and the count port must fit the
sum over all lanes. A word with any uncorrectable lane reports
`uncorrectable` instead of `corrected`, with a zero correction count. Its data
is not guaranteed correct. A codec without a status decoder drives status
fields low. Ordinary `SynchronousReadDataPortInterface` omits status.

For masked updates, choose the policy when building the layout:

| Policy | Write boundary |
| --- | --- |
| `none` | Replace a complete logical word through a normal write port. |
| `independentLanes` | For byte-masked write ports, each logical lane is eight bits and the encoded lane occupies a whole number of bytes. |
| `readModifyWrite` | Give each writer a ready/valid `ProtectedMemoryWriteRequest.typed` with one enable per logical lane. The controller accepts one request, issues one backing read, and commits one full encoded write before reopening `ready`. It requires one-cycle backing reads. |

The width-based ports and request constructor remain available as packed
bridges. Declared word schemas must agree across all ports, even if another
port is a packed bridge. Set `entryCount` to the number of logical words.
Reset prevents acceptance and cancels in-flight updates. The backing's
reset contract determines the stored contents after reset. The caller must
avoid concurrent read-modify-write updates to the same address across ports.

### Associative Memories

An associative memory is read by key instead of by address. The
[associative memory guide](associative_memory.md#choose-an-associative-component)
covers the lookup components.

Use [parallel associative memory](associative_memory.md#parallel-memory-example)
for indexed updates and enabled, combinational lookups by key.

#### Legacy Cam

`Cam` and `TagInterface` are deprecated. See the
[migration example](associative_memory.md#migrating-deprecated-hcl-cam) for
`CaseAssociativeMemory`, which preserves legacy matching and precedence with
separate lookup and update ports.

##### Typed Tags

Existing `TagInterface<T>.typed(idWidth, schema)` call sites drive the port's
cloned `tag`, not the supplied schema. Matching uses bit identity, not
numeric equality: floating-point signed zeros are different keys.

##### Read-with-Invalidate Pattern

To remove just the matching index, drive a dedicated legacy write port's
`idx` and `tag` from the lookup, hold its `hit` low, and enable it only when
removal is requested and the lookup hits. For `CaseAssociativeMemory`, the
same pattern uses `index`, `key`, and `entryValid`. The lookup sees the entry
before the write edge; the edge clears its validity. Put the invalidation
port last if it must win against another write to that index.

### Caches

A cache keeps part of a larger store and finds its entries by tag. The cache
components and their contracts are in the associative memory guide:
[cache organization](associative_memory.md#cache-organization-examples), the
[blocking read-through cache](associative_memory.md#blocking-read-through-cache),
the [nonblocking transactional cache](associative_memory.md#nonblocking-transactional-cache),
its [transaction contracts](associative_memory.md#transactional-cache-composition-contracts)
and the [behavioral cache](associative_memory.md#concurrent-behavioral-cache).
The components below hold cache state in memories or work beside a cache.

#### Cache Metadata Sidecars

`HeadMetadataCache<T>` holds compact per-entry metadata for single-cycle
arbitration while the payload lives in synchronous memory. The entry schema
comes from `writeEntry`; `HeadMetadataEntry` provides the usual validity, next
index, readiness, and response length, and `lookupEntry` returns the same type.
Storage is a one-write, one-read register file, so a lookup reads the value
stored before a same-cycle write. It is a flop `RegisterFile` by default;
`memoryConfiguration` or a flop or model `MemoryConfigurationScope` selects
another register-file implementation, such as a software model.

```dart
final entry = HeadMetadataEntry(indexWidth: 3, responseLengthWidth: 6);
final heads = HeadMetadataCache(
  clk: clk, reset: reset, lookupIndex: head, writeEnable: write,
  writeIndex: slot, writeEntry: entry, entryCount: 8);
// heads.lookupEntry.nextIndex, heads.lookupEntry.statusReady, ...
```

`SetAssociativeCacheSidecars<T>` owns set-associative tag, data and valid
sidecar state and its lookup and update timing; replacement selection and
refill policy stay with the caller. Each action is an offer (`update`,
`lookup`, `invalidate`, `invalidateAll`) with a request structure sized by the
`SetAssociativeCacheLayout`: `SetAssociativeCacheUpdate<T>`,
`SetAssociativeCacheLookup`, and `SetAssociativeCacheSlot`. The typed
`lookupResult` reports the hit, way, and payload; a request that does not match
the layout is rejected. A lookup finds an entry by its tag. To read an entry
by position, supply the optional `slotReadRequest`: `slotContents` then
reports the stored validity, tag, and payload of that slot, which a caller
that owns replacement or write-back needs to learn what a victim slot holds. Validity is always held in flops, so reset and
`invalidateAll` take effect on one edge. Tags and payloads use flops by
default; `memoryConfiguration` or a flop or model `MemoryConfigurationScope`
instead keeps them in one combinational-read register file per way, indexed by
set.

`SetAssociativeCacheSidecarModel<T>` is a transaction-level reference with the
same `lookup` result (the lowest matching valid way, or way zero with no payload
on a miss). Apply a clock edge's update before its invalidations, which win the
slot's validity. The
[sidecar miter tests](../../test/memory/cache/set_associative_cache_sidecar_model_miter_test.dart)
compare it with the RTL under random updates, lookups and invalidations.

#### In-order Write Coalescing

`InOrderWriteCoalescingBuffer` retains `ByteMaskedWriteRequest` entries in
first-allocation order. Addresses are normalized write-word addresses, not
byte addresses. An accepted write merges into the oldest matching entry
that is not already offered to the consumer. Its byte enables are unioned
with the retained enables; newly enabled bytes replace the old bytes.
An unmatched write allocates a tail entry.

Use the core when the parent schedules transfers:

```dart
final buffer = InOrderWriteCoalescingBuffer(
  clk: clk,
  reset: reset,
  enqueue: writeAction,
  enqueueData: writeRequest,
  drainEnable: drainEnable,
  capacity: 4,
);
// The parent samples buffer.head on each rising edge with buffer.headValid.
```

An enqueue transfers only when `canEnqueue` is high. A full buffer can
still accept a merge or reuse the slot released by a same-cycle drain.
There is no empty-buffer bypass. `addressMatchMask` describes physical slots,
not age order; `coalesceBlockedByHead` indicates an offer matched the
protected head, even if a later entry can be merged instead.

By default, the parent consumes every valid head on its offer edge. Supply
a runtime `consumeHead` to let the parent stall. A sampled stalled head
cannot be withdrawn or modified, even if `drainEnable` goes low. Disabling
draining stops only the next offer. Reset or optional destructive `flush`
blocks transfers and discards all pending writes, including a stalled head.

`ReadyValidInOrderWriteCoalescingBuffer` attaches the same core to typed
ready/valid ingress and irrevocable egress. It supplies `consumeHead` from
the egress policy and adds no buffering or cycles. Address matching and
same-cycle slot reuse are combinational in the admission path. Use a tagged
load/store component if the address and data must be updated on separate
cycles.

#### Paged KV-Cache Block Table

`KvCacheBlockTable` maps a `(sequenceId, logicalBlock)` key to a physical
cache block and reference count. Bindings are installed at caller-chosen entry
indices; a lookup returns the lowest matching entry and flags
`duplicateMatch` if more than one entry matched. Bulk invalidation by entry mask
or `invalidateAll` is sequenced by an `AssociativeInvalidator` and takes priority
over installs.

It is a protocol-neutral core built on `SynchronousScanAssociativeMemory`. Each
action is an offer accepted when the matching `can` output is high: `install`
with `canInstall`, `lookup` with `canLookup`, and `invalidate` with
`canInvalidate`. The lookup `result` and invalidation completion are held until
`consumeResult` and `consumeInvalidationCompletion`. Omit either control for a
[scheduled consumer](./protocol_composition.md#scheduled-and-retained-results),
which receives a one-cycle result and needs no retention.
`ReadyValidKvCacheBlockTable` is its ready/valid shell. `memoryConfiguration`, or the active
`MemoryConfigurationScope`, selects the scan core's synchronous key store.

## Ports

[`Memory<T>`](https://intel.github.io/rohd-hcl/rohd_hcl/Memory-class.html)
uses [`DataPortInterface<T>`](https://intel.github.io/rohd-hcl/rohd_hcl/DataPortInterface-class.html)
for each read or write port. Both ports receive `en` and `addr`. Write data
travels into the memory; read data travels out.

| Port | Adds | Used for |
| --- | --- | --- |
| `DataPortInterface<T>` | `en`, `addr` and `data` | Every read or write port. |
| `MaskedDataPortInterface<T>` | `mask` | A write that updates selected segments of a word. |
| `SynchronousReadDataPortInterface<T>` | `valid` | A read port of a synchronous memory. |
| `TrueDualPortMemoryPort<T>` | Read and write on one port | `TrueDualPortSynchronousMemory`. |

### Typed Payloads

`DataPortInterface<T>.typed(schema, addrWidth)` clones a payload schema without
connecting it to the supplied signal. Structures, enums, and `TypedLogicArray`
payloads retain their type through port registration and cloning:

```dart
final schema = TypedLogicArray<Logic, LogicValue>(
  [2, 3],
  ({String? name}) => Logic(name: name, width: 8),
);
final write = DataPortInterface.typed(schema, 4);
final read = DataPortInterface.typed(schema, 4);
final rf = RegisterFile(clk, reset, [write], [read], entryCount: 16);
write.data.at([1, 2]) <= sourceByte;
final resultByte = rf.rdData(0).at([1, 2]);
```

Drive the write port's `en`, `addr`, and payload, and the read port's `en` and
`addr`, as usual. Declared payload layouts, semantic formats, and array codecs
must match across ports, even when another port is a plain packed bridge. Plain
packed bridges remain supported.
Typed schema, storage, and snapshot clones must preserve their packed width,
declared payload type, and semantic format.
In-memory SRAM, memory-model, behavioral-cache, and behavioral associative
snapshots can only be restored when corresponding declared port schemas match,
including array value codecs.
When registering an interface with selected direction tags, payload
compatibility is checked only if the `data` group is selected.

The existing `DataPortInterface(dataWidth, addrWidth)` constructor still creates
plain `Logic` data ports. When a register file has an empty read or write list,
specify its payload type explicitly if Dart cannot infer it, for example
`RegisterFile<Logic>(clk, reset, [], [read])`.

### Masks

A subclass of `DataPortInterface` is the
[`MaskedDataPortInterface`](https://intel.github.io/rohd-hcl/rohd_hcl/MaskedDataPortInterface-class.html),
which adds `mask` to the `control` group of signals. Each mask bit controls one
segment of packed `data`, with a default segment width of eight bits.
`MaskedDataPortInterface<T>.typed(schema, addrWidth)` preserves typed payloads
with byte-granular total widths.

### Synchronous read ports

`SynchronousReadDataPortInterface` adds `valid`, which a synchronous memory
asserts together with the data of an enabled read, after its read latency. It
qualifies the data and is not a handshake: there is no `ready`, so a client
must be able to take every response it requests. See
[memory access composition](#memory-access-composition) for buffering and
limiting responses.

### Typed words

Synchronous memories store a declared word schema. Create ports with
`DataPortInterface.typed`, `MaskedDataPortInterface.typed`,
`SynchronousReadDataPortInterface.typed`, or `TrueDualPortMemoryPort.typed`;
storage and read data then keep that `LogicStructure` or array type. Word and
address widths come from the ports rather than separate width arguments. Every
port payload sharing one storage must have the same declared schema, checked
when the memory is constructed: two same-width structures with different
fields are rejected, while a plain `Logic` port is an intentional packed bridge
to the declared word.

```dart
final write = DataPortInterface<Pixel>.typed(Pixel(), addrWidth);
final read = SynchronousReadDataPortInterface<Pixel>.typed(Pixel(), addrWidth);
SynchronousRegisterFile<Pixel>(clk, reset, [write], [read], entryCount: 16);
// read.data is a Pixel.
```

The same rule applies to `MemoryWriteRequest.typed`,
`IndexedMemoryWriteBypass`, `ReadyValidMemoryPortArbiter`, `SetAssociativeCacheSidecars`,
`HeadMetadataCache`, `SynchronousParallelAssociativeMemory` keys,
`TappedDelayLine`, and the scan core's `AssociativeLookupRequest.typed` and
`AssociativeUpdateRequest.typed` keys.

## Modeling

A model keeps a memory's words in software instead of flops, so simulating a
deep memory does not elaborate or evaluate every word. A model has the ports
of the memory it replaces and is selected as a [backing](#backing-store), so
the component that uses the memory does not change. Models are
simulation-only. A synchronous memory simulates as a model
[by default](#quick-start) and still generates synthesizable RTL.

| To model | Use | Behaves as |
| --- | --- | --- |
| Any addressed memory | `MemoryModel` | Sparse storage that allocates words as they are written, with the same typed ports as the RTL memory. |
| A `RegisterFile` | `MemoryModel.registerFile` or `registerFileModelFunctor` | The register file: its reset values, combinational reads, collisions and disabled reads. |
| A synchronous memory | `synchronousMemoryModelFunctor` | Fixed read latency with `valid`, read-first, write-first or undefined collisions and masks; reset clears the words. An undefined collision, and a [separate read clock](#a-separate-read-clock), use a `SynchronousRamModel`. |
| An SRAM macro, or a memory mapped onto macros | The functor's `simulationModel` | The macro: its limits, latency and collisions, with words unknown until written. |

A model runs in Dart simulation, and the finite models also export
behavioral Verilog and SystemC. Where a model differs from RTL, such as for a
disabled read or a write with an unknown address, the difference is defined
for each model.

- The [memory model reference](memory_models.md) describes each model's
  reset, read and uncertain-write behavior, its typed payloads and its
  exports.
- [Simulating a mapped memory](sram_mapping.md#simulating-a-mapped-memory)
  covers models of SRAM macros.
- [Behavioral models](behavioral_models.md) covers substituting models in a
  hierarchy.
- The [memory backend benchmark report](../benchmarks/memory_backends.md)
  compares RTL and model-backed implementations in Dart, Verilog and SystemC,
  with reproduction commands and measured time and memory.

## Persistence

Persistence is what a memory keeps, and how its contents are saved and
restored without driving its ports.

- **Through reset.** Whether stored words survive reset is part of a memory's
  contract. Flop storage and the default models clear on reset. An SRAM keeps
  its words, and its model reads X for a word until it is written;
  `MemoryModelResetPolicy.retain` gives a `MemoryModel` the same behavior. A
  request can require cleared storage, and a resolved binding's `restrictions`
  state which applies.
- **Logical contents.** A synchronous memory provides a `contents` handle
  that reads, writes, saves and restores logical words, whether or not it
  has an SRAM implementation. `MemoryService.snapshot()` and `restore()` do
  so for every memory in a design by instance name.
- **Direct state access.** The models and `InferredSram` provide `peek` and
  `poke`, which read and write a word without a port access, a clock edge or
  its side effects. See
  [raw state access](behavioral_models.md#raw-state-access).
- **Snapshots.** `snapshot()` and `restore()` capture the stored words together
  with registered read outputs and reads still in flight, so a simulation can
  resume mid-operation. The same operations are available through
  `stateTransactions`, and a `StateSnapshotRegistry` coordinates a snapshot
  across the registered components of a design.
- **Portable images.** An inferred SRAM exchanges a versioned text image
  between Dart, generated Verilog and SystemC, including an execution image
  for replay.
- **Memory files.** `MemoryStorage` loads and writes `readmemh`-style files to
  preload or dump contents.

[Memory persistence](memory_persistence.md) describes the images, their
formats and when they may be taken.

## Backing Store

The same component can keep its words in flops, a software model or an SRAM.
A component asks for the memory it needs, and the selected backing either
provides that contract or is refused.

### Selecting a backing

A `MemoryConfiguration` selects a backing for one component, or for every
memory constructed in a `MemoryConfigurationScope`. An explicit component
argument wins over the scope.

| `MemoryBacking` | Simulates in Dart | Generates |
| --- | --- | --- |
| `automatic`, the default | A sparse model of the whole memory | Synthesizable RTL: the `sramFunctor` if one is configured, and otherwise an inferable array. |
| `flop` | Elaborated flops | Those flops. |
| `model` | The `sramFunctor`'s model, which keeps its tiling and banking, or otherwise a sparse model | The model, which is not synthesizable. |
| `sram` | The elaborated `sramFunctor`; an external macro has no simulation behavior | The macros. |

The default elaborates nothing that depends on a memory's depth. Choose
`flop` or `sram` to elaborate that structure when constructing the design,
and `model` with an `sramFunctor` to simulate the mapped structure itself.

The default memory is a `LogicalSynchronousMemory`. Without an
`sramFunctor` it has the contract of flop storage: read-first collisions,
and words that clear on reset. An enabled read at or above the entry count
returns X, because the generated array leaves it undefined. With an
`sramFunctor` it has that implementation's contract, and the implementation
accepts or refuses the request when the design is constructed. A request
with a write latency, several banks or a protected partial write elaborates
its implementation directly.

#### Contract enforcement

The default memory checks every cycle against the rules of its contract that
do not depend on the implementation, so that a design which simulates
cleanly does not fail when an implementation is chosen later:

| Rule | Reported when | Response |
| --- | --- | --- |
| Addresses are below the entry count | An enabled access is at or above it | The read returns X with `valid`; the write is dropped. |
| The [access promise](sram_mapping.md#access-promises-and-port-limits) | More reads, writes or accesses are enabled than promised, or two accesses address a bank the promise keeps apart | Every read of the cycle returns X with `valid`, and every write is dropped. |
| Writes address different words, when the implementation requires it | Two writes address one word in a cycle | Both writes are dropped; reads are served. |

Each violation is reported through a `MemoryAccessViolationReporter`: as a
severe log entry in a ROHD-VF test, or printed otherwise, and with `$error`
in generated SystemVerilog. Pass `onViolation` to
`logicalSynchronousMemoryFunctor` to receive them instead. The generated
array and model respond as the Dart model does; the checks are omitted from
the array when `SYNTHESIS` is defined. The SystemC model does not check
these rules.

An implementation states that writes must address different words with
`SynchronousMemoryCapabilities.distinctWriteAddresses`, and the binding's
`restrictions` list it. Flop storage accepts such writes: each write merges
with the word stored before the edge, so the last port's write replaces the
word, and the default model and its generated array do the same. An SRAM
implementation can respond differently to a violation than the table above;
simulate the `model` backing to see its response.

### Selecting an output view

A `MemoryService` controls what every `LogicalSynchronousMemory` in a built
design generates, without constructing the design again:

```dart
final memories = MemoryService(design, view: MemoryOutputView.model);
final simulatable = design.dumpSystemVerilog();
final systemC = memories.generateSystemC();
```

| `MemoryOutputView` | Each memory generates |
| --- | --- |
| `synthesizable`, the default | Its SRAM implementation, or an inferable array without one. |
| `inferred` | An inferable array, ignoring SRAM implementations. |
| `model` | Its simulation model, in SystemVerilog or SystemC. |

The most recently created service applies to all SystemVerilog generated
for its design, including `dumpSystemVerilog`, until another service is
created. Its `sramFunctor` supplies
an implementation to memories constructed without one, when that
implementation has the contract the memory simulates; the default memory
clears on reset, which an SRAM macro does not. `memories` lists each memory
by instance name and `toJson()` reports its geometry and implementation.

SRAM implementations are elaborated only by
`MemoryService.generateSystemVerilog()`. Generating a mapped memory any other
way throws, so that it is never emitted as an array by mistake. SystemC
output uses the models: ROHD's structural SystemC generation does not
translate a memory, and synthesizable SystemC memories are not available.

### Implementations

Select an implementation with a `SynchronousMemoryFunctor`:

| Functor | Implementation |
| --- | --- |
| `synchronousRegisterFileFunctor` | Synthesizable flop storage, elaborated one flop per bit. A collision returns the stored word, which also serves a request that leaves it undefined. |
| `logicalSynchronousMemoryFunctor(sramFunctor: ...)` | The default: a sparse model in simulation whose implementation is chosen at output. |
| `inferredSynchronousRamFunctor()` | An inferable array without storage reset; see [inferred multi-port RTL](sram_mapping.md#inferred-multi-port-rtl). |
| `synchronousMemoryModelFunctor` | Simulation-only sparse backing; see [synchronous memory software backing](memory_models.md#synchronous-memory-software-backing). |
| `externalSynchronousRamFunctor(...)` | Instantiates a named 1R1W RAM that the target flow supplies, with declared entry count, latency and collision limits. |
| `externalSinglePortRamFunctor(...)` | Instantiates a named single-port RAM, which serves one read or write per cycle; see [access promises](sram_mapping.md#access-promises-and-port-limits). |
| A mapping such as `macro.depthTiled()` | Builds the requested memory from a restricted functor; see [mapping a memory onto restricted macros](sram_mapping.md#mapping-a-memory-onto-restricted-macros). |

`MemoryConfiguration` and `resolveMemoryConfiguration` let a component choose a
functor from a requested geometry and an explicit or scoped
`MemoryConfigurationScope` policy. The
[scoped defaults](behavioral_models.md#explicit-selection-versus-scoped-defaults)
table lists how every memory component resolves its backing.

### Shared array factories and SRAM

`MemoryArrayFunctor<T>` is the common construction contract for typed addressed
arrays. It validates port geometry, read latency, masking, collision
requirements, and the maximum simultaneous accesses promised by the caller. The
same factory can be used by any compatible memory consumer; it does not itself
arbitrate requests.

`registerFileArray<T>()` and `registerFileModelArray<T>()` have matching
register-file semantics and combinational reads.
`synchronousRegisterFileArray<T>(readLatency: n)` provides a synthesizable
flop array with a positive fixed latency, read-first collisions and synchronous
clear. `inferredSramArray<T>()`, by contrast,
emits a synthesizable Verilog array intended for single-port SRAM inference; the
synthesis flow determines whether it maps to a particular physical macro. Its
single shared port permits at most one read or write per edge, has one-cycle
registered reads, holds the output when no read is performed, and does not clear
stored words on reset. Reset does clear the read output. Masked writes update
independently enabled segments; X/Z mask bits do not select their segments,
matching the generated Verilog `if`. Unknown and
out-of-range read addresses produce X; unknown and out-of-range write addresses
leave storage unchanged.

Inference defers the choice of *physical* implementation, not the logical
interface. The logical depth and word width come from the requested geometry
and ports; the current inferred array supports one shared read/write port.
For explicit banking or tiling onto named macros, see
[SRAM macros and mapping](sram_mapping.md). Those mapping functors currently
consume `SynchronousMemoryFunctor`, not `MemoryArrayFunctor`.

For example, a small controller can instantiate eight 16-bit SRAM words:

```dart
final write = DataPortInterface<Logic>(16, 3);
final read = DataPortInterface<Logic>(16, 3);
final sram = InferredSram<Logic>(
  clk, reset, [write], [read], entryCount: 8,
);
// Drive write.en/addr/data or read.en/addr, never both in one cycle.
// Consume read.data after the enabled read edge.
```

For a write of `0x1234` to address 2, assert the write enable and address/data
before an edge. On a later edge, deassert write enable and assert the read
enable with address 2; the registered read output then holds `0x1234` until
another enabled read or reset. Unpacked payloads retain their external shape
and use a packed bridge at the inferred array cell.

For generalized synchronous memories,
`multiPortSynchronousMemoryModelFunctor` selects simulation-only sparse word
storage while retaining the portable multi-port module's arbitration, masks,
read latency, and supported collision policies. Similarly,
`trueDualPortMemoryModelFunctor` selects sparse backing for the portable true
dual-port interface. Both retain their structural control and read pipelines;
their built-in model backing connects the actual addressed ports instead of
elaborating signals, writes, or read cases for every entry. They are not
synthesizable replacements. The default implementations continue
to use flops; `memoryConfiguration` or a model-backed scope selects the model
storage too. `SynchronousReadOnlyMemory` takes the same `memoryConfiguration`;
`MemoryBacking.model` selects its software backing. It keeps the synthesizable ROM's
read pipeline and holds the words in a register-file `MemoryModel` with the
same initial and reset contents, so reset never changes them. Unspecified words
read as zero. The model is simulation-only.

Model-backed storage can supply behavioral Verilog or SystemC in a larger
simulation. See [behavioral hierarchy export](behavioral_models.md#the-behavioral-model-capability)
for model selection and port compatibility.

## Mapping

A memory in a design can be deeper or wider than the SRAM macros that will
implement it, or have more ports. A mapping builds the requested memory from
several macros and preserves the contract the component asked for, or
refuses to be built:

| The memory | Mapping |
| --- | --- |
| Is deeper than a macro | Depth tiling: contiguous tiles selected by the high address bits. |
| Is wider than a macro | Width tiling: bit slices that share the address. |
| Has more ports than a macro | Banking, when the client keeps simultaneous accesses in different banks; otherwise copies for read ports and a live value table for write ports. |
| Needs a mask the macro lacks | Mask adaptation. |
| Needs a registered read path | Output stages, counted in the read latency. |

Each mapping is a functor that wraps another, so mappings chain and the
result is used like any other backing. An `AutomaticMemoryMapper` can choose
the macro and the mappings for each request by cost. A client's promise about
its accesses decides whether a memory with fewer ports can serve it, and a
mapped memory and its model behave identically.
[SRAM macros and mapping](sram_mapping.md) covers the macros, each mapping,
access promises and simulation.

### Banked memories

`BankedSynchronousMemory` composes a flat memory from banks selected by the
low or high address bits. Unlike a mapping, it arbitrates requests that
compete for a bank and exposes the result as `admissionGrants`, so a caller
can retain a denied request and retry it. See
[banked memories](sram_mapping.md#banked-memories) for its mappings, admission
policies and port sharing.

## Components built on memories

### Memory Access Composition

`SubwordAccess` steers packed little-endian data between a naturally aligned
subword and a power-of-two memory beat. Supply the low byte address bits,
`sizeLog2` (0 for a byte, 1 for two bytes, etc.), and `signedLoad`.
`byteEnable` and `writeData` connect to the mask and data of a
`MaskedDataPortInterface`; `loadData` extracts and extends the selected bytes
of `word`. The lowest-addressed byte occupies bits 7:0. For a known misaligned
offset or unsupported size, `aligned` is low and `byteEnable` is zero.
Other outputs are only meaningful for valid accesses. There is no clock,
storage, address-range check, trap handling, or split transaction. A caller
with delayed reads must provide the responding request's offset and size
alongside the returned word.

A raw synchronous-memory read response has `valid` and `data` but no `ready`,
so a client must not issue a read whose response it cannot hold. These
components make that contract explicit and composable:

- `OutstandingRequestLimiter` admits a request only while fewer than
  `maximumOutstanding` responses are pending. A returning response frees
  capacity for a same-cycle replacement. It is built on the protocol-neutral
  `InFlightWindowCore`, which counts explicit issue and retirement actions.
- `MemoryReadResponseBuffer` and `SingleEntryMemoryReadResponseBuffer` turn raw responses into an
  irrevocable ready/valid stream. `SingleEntryMemoryReadResponseBuffer` has one entry;
  `MemoryReadResponseBuffer` has a configurable `depth`. Their `responseReady` reports
  whether a response can be accepted in the **current** cycle, not whether
  space has been reserved for a future response. Before issuing a read, the
  controller must account for both buffered responses and reads still in
  flight, reserving a slot until the response is consumed. For example, with
  depth one, two reads issued while the buffer is initially empty can return
  on successive cycles and overflow if the consumer stalls. `MemoryPortArbiter`
  implements per-client response reservation.
- `ReadResponseTracker<T>` keeps typed request metadata in issue order and
  pairs it with each response. Size `maximumOutstanding` to the request
  limiter's bound. Reset clears retained metadata, not the memory's response
  path. A response with no pending metadata raises `unexpectedResponse`
  outside reset. Reset the memory as well, or drain old responses before
  issuing new reads; the tracker cannot distinguish old and new replies.
- `MemoryPortArbiter` shares one 1R1W port among clients. Each client reserves
  a slot in its own response buffer before its read is issued, so one stalled
  client cannot overflow the shared response path. Writes arbitrate
  independently and can proceed while reads are outstanding. Clients offer
  reads and writes with explicit `readOffers` and `writeOffers`, observe
  `readAccepted` and `writeAccepted`, and retire each held response with
  `consumeResponses`. `ReadyValidMemoryPortArbiter` is its ready/valid shell.
  A client whose `consumeResponses` entry is fixed true, or every client when
  the list is omitted, is scheduled: it takes each response in the cycle the
  memory returns it, and the arbiter generates no response buffer or
  reservation for it. See
  [scheduled and retained results](./protocol_composition.md#scheduled-and-retained-results).
- `IndexedMemoryWriteBypass` forwards a pending write that matches a read
  address, choosing among several matches by `matchSelection` (highest index
  by default), and otherwise passes the backing response through.

### Index Allocation

`IndexAllocator` is the action contract of a free-index allocator core. A
client offers `allocate` to take `allocatedIndex` while `canAllocate` is high,
and offers `release` with a `releaseIndex`; the core reports
`allocateAccepted`, `canRelease`, and `releaseAccepted`, with an
`availableCount` and an `exhausted` flag. Allocation order, initialization
latency, and same-cycle release-to-reuse are properties of each
implementation. Use a core directly when allocation is driven by a scheduler,
or attach it to another protocol.

`MemoryIndexAllocator` keeps a linked free list in synchronous memory with its
head and tail in flops; it prefetches the next head after each allocation and
initializes one entry per reset cycle. `FreeIndexQueue` reuses indices in FIFO
order from a memory ring. Its `prefetchDepth` pipelines reads, so a depth
greater than the memory read latency sustains one allocation per cycle; its
backing must be read-first. Both select their backing through
`MemoryConfiguration`.

`ReadyValidMemoryIndexAllocator` and `ReadyValidFreeIndexQueue` are their
ready/valid shells. They implement `ReadyValidIndexAllocator`: an irrevocable
`allocation` stream of free indices and a `release` stream of `TagRelease`
events.

`IndexAllocatorModel` is a transaction-level reference for both: it queues free
indices in FIFO order, applies an accepted allocation before a same-edge
release, and reports invalid and double releases, which the RTL does not
check. It omits initialization and prefetch latency. The
[allocator miter tests](../../test/memory/allocation/index_allocator_model_miter_test.dart)
check every accepted allocation, `availableCount`, and `exhausted` against it.

### Sequential Windows

`TappedDelayLine` exposes selected delays of a shift register: delay zero is the
current input and delay `n` is the value from `n` enabled edges earlier.
`SlidingWindow` exposes every delay from newest to oldest. Delay zero is live
even while enable is low, so sample all taps on enabled cycles when they must
share one cadence. `CircularWindowPayloadMemory` maps wrapping ring indices onto
a banked payload store and leaves head, tail, retirement and recovery policy to
the caller. Its ring index width is the ports' address width.
