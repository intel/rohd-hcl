# Memory

ROHD-HCL provides a generic `abstract`
[`Memory`](https://intel.github.io/rohd-hcl/rohd_hcl/Memory-class.html) class
which accepts a dynamic number of `writePorts` and `readPorts`, where each port
is of type
[`DataPortInterface`](https://intel.github.io/rohd-hcl/rohd_hcl/DataPortInterface-class.html).
A `DataPortInterface` is a simple interface with `en` and `addr` as `control`
signals and `data` signal(s).  In a write interface, all signals are in the same
direction.  In a read interface, the `control` signals are in the opposite
direction of the `data` signal(s).

## Typed Payloads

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

`ReadResponseTracker<T>` preserves issued metadata through its typed
input, storage, and response output. It retains request order and supports
same-cycle retirement and replacement when full.

## Masks

A subclass of `DataPortInterface` is the
[`MaskedDataPortInterface`](https://intel.github.io/rohd-hcl/rohd_hcl/MaskedDataPortInterface-class.html),
which adds `mask` to the `control` group of signals. The `mask` signal is a
byte-enable signal, where each bit of `mask` controls one byte of packed `data`.
`MaskedDataPortInterface<T>.typed(schema, addrWidth)` preserves typed payloads
with byte-granular total widths.

## Register Files

A subclass of `Memory` is the
[`RegisterFile`](https://intel.github.io/rohd-hcl/rohd_hcl/RegisterFile-class.html),
which inherits the same flexible interface from `Memory`.  It has a configurable
number of entries via `entryCount` (formerly `numEntries`).

The `RegisterFile` accepts masks on writes, but not on reads.

Currently, `RegisterFile` only generates flop-based memory (no latches).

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

The default `RegisterFileFourStatePolicy.pessimistic` retains the 0.3.5
contract: writes, reset values, and `setData` normalize stored Z to X. An
unknown read enable or an enabled read with an unknown address yields all X,
and an unknown mask bit poisons its byte. Disabled reads still return zero.

Set `fourStatePolicy: RegisterFileFourStatePolicy.bitwise` to preserve stored
X/Z and keep bits on which ambiguous read or mask choices agree. A partially
unknown read address considers only compatible entries. In either mode,
masked-off bytes retain their state, and an unknown write enable or address
affects only compatible entries and bytes not masked off.

Packed and mixed packed/unpacked payloads are checked with Icarus, with
additional Verilator coverage for unpacked payloads. SystemC checks cover both
plain and unpacked typed register files and FIFOs, including depth-three wrap,
full replacement, and empty bypass. Explicit clock vectors are honored by the
SystemC comparison harness rather than replaced by an automatic clock.

The read path is combinational, so data is provided immediately according to the
control signals.

The `RegisterFile` can be initialized with data on reset using `resetValue`
following the conventions of `ResettableEntries`.

Values entering register-file state, including reset and testbench writes, have
Z bits converted to X. Unknown write enables and address bits make only
potentially selected entries unknown; an unknown byte mask affects only its
byte. A disabled mask byte remains unchanged. Reads with an unknown enable or an
enabled read with an unknown address return X. Disabled reads return zero.

For testbench initialization without driving a clocked write port, use
`RegisterFile.setData(LogicValue address, LogicValue value)`. This helper
directly sets one entry and is intended for simulation setup, not synthesized
hardware.

For testbench initialization without driving a clocked write port, use
`RegisterFile.setData(LogicValue address, LogicValue value)`. This helper
directly sets one entry and is intended for simulation setup, not synthesized
hardware.

[RegisterFile Schematic](https://intel.github.io/rohd-hcl/RegisterFile.html)

## Shared array factories and SRAM

`MemoryArrayFunctor<T>` is the common construction contract for typed addressed
arrays. It validates port geometry, read latency, masking, collision
requirements, and the maximum simultaneous accesses promised by the caller. The
same factory can be used by any compatible memory consumer; it does not itself
arbitrate requests.

The supplied factories are `registerFileArray<T>()`,
`registerFileModelArray<T>()`, and `inferredSramArray<T>()`. The first two
have matching register-file semantics and combinational reads. The SRAM factory
emits a synthesizable Verilog array intended for single-port SRAM inference; the
synthesis flow determines whether it maps to a particular physical macro. Its
single shared port permits at most one read or write per edge, has one-cycle
registered reads, holds the output when no read is performed, and does not clear
stored words on reset. Reset does clear the read output. Masked writes are not
supported; an adapter can perform a read-modify-write if needed. Unknown and
out-of-range read addresses produce X; unknown and out-of-range write addresses
leave storage unchanged.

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
another enabled read or reset. `DataPortInterface` names the address signal
`addr`. In the configurator, this SRAM is shown as a cell in a small structural
wrapper: its hand-written Verilog array is not expanded into ROHD logic in the
ROHD schematic. The generated SystemVerilog contains the SRAM definition; actual
macro inference depends on the synthesis flow. Typed payloads with unpacked
dimensions retain their external shape and use a packed bridge to the inferred
array cell.

For generalized synchronous memories,
`multiPortSynchronousMemoryModelFunctor` selects simulation-only sparse word
storage while retaining the portable multi-port module's arbitration, masks,
read latency, and supported collision policies. Similarly,
`trueDualPortMemoryModelFunctor` selects sparse backing for the portable true
dual-port interface. Both retain their structural control and read pipelines;
they are not synthesizable replacements. The default implementations continue
to use flops; `memoryConfiguration` or a model-backed scope selects the model
storage too. `SynchronousReadOnlyMemory` takes the same `memoryConfiguration`;
`MemoryBacking.model` selects its software backing. It keeps the synthesizable ROM's
read pipeline and holds the words in a register-file `MemoryModel` with the
same initial and reset contents, so reset never changes them. Unspecified words
read as zero. The model is simulation-only.

Designs containing a finite register-file or synchronous `MemoryModel` generate
its behavioral Verilog as that leaf's module definition, so `dumpSystemVerilog`
of a model-backed multi-port, true dual-port, banked, or read-only memory
simulates in a Verilog simulator. `generateModelSystemCHierarchy` with a
selector for `MemoryModel` leaves exports the same designs to SystemC. These
generated designs remain simulation-only.

`InferredSram` provides `peek`, `poke`, `snapshot`, `restore`, and
`stateTransactions` for simulation. Its execution image includes the stored
words and registered read output. The same array provides standalone behavioral
SystemC with four-state or two-state ports and snapshots. Restore after signals
and delta cycles settle; external signals and scheduled events are not part of
the image. Dart, generated Verilog, and behavioral SystemC are compared on the
same cycle-by-cycle stimuli, including X/Z and replay. The [behavioral hierarchy
exporter](./behavioral_models.md#the-behavioral-model-capability) can explicitly
substitute the SRAM in an otherwise structural, two-state SystemC hierarchy. A
serialized cache with inferred SRAM data and flop-based tags is tested across
Dart, Verilog, and this SystemC hierarchy.

### Portable inferred SRAM execution state

`InferredSram.portableSnapshot()` returns a versioned text image; pass that
text to `restorePortableSnapshot()` to restore it. A four-state generated
SystemC model, or a two-state model using the `error` unknown-output policy,
exposes `portable_snapshot()` and
`restore_portable_snapshot(text)`. A standalone simulation-only SystemVerilog
model is available through `generateModelSystemVerilog(sram, 'Sram')`;
its testbench can call `dut.save_state(path)` and `dut.load_state(path)`.
The Verilog tasks use files; Dart and SystemC callers choose their own file IO.
Choosing this export does not change the normal synthesizable SRAM behavior.

The `RHCL_SRAM_V1` format is whitespace-separated: a header containing address
width, data width, depth, and explicit-entry count, then the registered output
bits, then one binary address and data word per explicit entry. Values preserve
X; output bits may also contain Z. Unwritten addresses remain distinct from
explicitly stored X words. Stored words cannot contain Z because the SRAM
normalizes writes. Images are validated before restoration and include the
registered read output, but not external signals or simulator events. Call the
operations between clock edges after pending updates and delta cycles settle;
restore external inputs separately before resuming.

This format is specific to the inferred SRAM protocol, not a general image
format for other memories. Its legacy methods do not include reset-policy
history and are not exposed by two-state SystemC with `zeroUntilReset`.
With the `error` policy, reset history does not affect output handling;
unknown outputs are still reported as errors.

For reset-policy replay, Dart `portableExecutionImage()` and
`restorePortableExecutionImage(text)`, SystemC `portable_execution_image()`
and `restore_portable_execution_image(text)`, and behavioral Verilog
`save_execution(path)` and `load_execution(path)` exchange an execution image
across all port policies. It consists of `RHCL_SRAM_EXEC_V1`, the known clock
phase and sampled-reset flag, followed by the complete `RHCL_SRAM_V1` image.
The receiving clock must match; invalid images are rejected before restoration.
Native Dart snapshots also preserve sampled-reset history. Legacy image restore
retains the receiver's reset history instead of inventing it.

Execution image operations require a settled boundary, between Dart ticks or
while SystemC is paused. External inputs, clock drivers and scheduled events
are not captured; callers must coordinate them and avoid concurrent signal or
clock updates. Restoring signals is not atomic to external observers.
Cross-backend timing equivalence assumes settled inputs and ordinary known clock
edges; same-timestamp races and invalid-clock scheduling are not portable.

## Synchronous Memories

`SynchronousMemory` extends `Memory` with a positive, fixed `readLatency` and a
`valid` bit on every read response, carried by
`SynchronousReadDataPortInterface`. Clients can therefore bind the same port
contract to flops, a behavioral model, or an SRAM macro without knowing which.
`SynchronousRamReadUnderWrite` states the same-address read/write behavior an
implementation provides; a binding that cannot satisfy a requested policy is
rejected rather than silently substituted.

Select an implementation with a `SynchronousMemoryFunctor`:

| Functor | Implementation |
| --- | --- |
| `synchronousRegisterFileFunctor` | Synthesizable flop storage, read-first. Suitable for small memories and portable simulation. |
| `synchronousMemoryModelFunctor` | Simulation-only sparse backing; see [synchronous memory software backing](#synchronous-memory-software-backing). |
| `externalSynchronousRamFunctor(...)` | Instantiates a named 1R1W RAM that the target flow supplies, with declared entry count, latency and collision limits. |

`MemoryConfiguration` and `resolveMemoryConfiguration` let a component choose a
functor from a requested geometry and an explicit or scoped
`MemoryConfigurationScope` policy. The
[scoped defaults](behavioral_models.md#explicit-selection-versus-scoped-defaults)
table lists how every memory component resolves its backing.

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

`MultiPortSynchronousMemory` and `TrueDualPortSynchronousMemory` are portable
register-backed memories with several independent read and write ports. The
true dual-port memory reports concurrent same-address writes through
`writeGrants` instead of dropping one. `SynchronousReadOnlyMemory` embeds its
initial words in RTL by default, keeps them in a simulation model with
`MemoryBacking.model`, or delegates them to an external wrapper named by
`externalDefinitionName`. `ExternalRegisterFile` and the
`external*Functor` factories declare an implementation boundary: generated RTL
instantiates the named module but does not define it.

### Banked memories

`BankedSynchronousMemory` composes a flat memory from independently addressed
banks that share read latency and read-under-write behavior.
`MemoryBankAdmission` grants at most one request per bank each cycle under a
`SynchronousMemoryBankConflictPolicy`: `disallow` grants only conflict-free
requests, `lowestPortWins` grants the lowest-numbered port per bank, and
`stall` grants nothing while any conflict exists. The memory exposes these as
`admissionGrants`; a caller retains a denied request and retries it later.

`BankAddressMapper` provides the address split used by both: the bank is the
address modulo the bank count and the row is the quotient. Power-of-two counts
use low address bits and a shift; other counts use constant modulo and
division. Its optional `entryCount` produces an `inRange` flag. The coordinates match
`SynchronousMemoryBankTopology` for either `SynchronousMemoryBankMapping`, so a
software model and the hardware agree. Use the mapper directly when a design
needs the same banking outside these components.

```dart
final mapper = BankAddressMapper(address, bankCount: 3, entryCount: 9);
// mapper.bank, mapper.row, and mapper.inRange
```

## Memory Access Composition

A raw synchronous-memory read response has `valid` and `data` but no `ready`,
so a client must not issue a read whose response it cannot hold. These
components make that contract explicit and composable:

- `OutstandingRequestLimiter` admits a request only while fewer than
  `maximumOutstanding` responses are pending. A returning response frees
  capacity for a same-cycle replacement. It is built on the protocol-neutral
  `InFlightWindowCore`, which counts explicit issue and retirement actions.
- `MemoryFrontBuffer` and `ReadResponseBuffer` turn raw responses into an
  irrevocable ready/valid stream. Issue a read only while their `responseReady`
  is high; the buffer then retains each response until it is accepted.
- `ReadResponseTracker<T>` keeps typed request metadata in issue order and
  pairs it with each response. Its `maximumOutstanding` must match the
  limiter. Reset cancels pending requests and suppresses their later responses.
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

## Index Allocation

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

## Sequential Windows

`TappedDelayLine` exposes selected delays of a shift register: delay zero is the
current input and delay `n` is the value from `n` enabled edges earlier.
`SlidingWindow` exposes every delay from newest to oldest. Delay zero is live
even while enable is low, so sample all taps on enabled cycles when they must
share one cadence. `CircularWindowPayloadMemory` maps wrapping ring indices onto
a banked payload store and leaves head, tail, retirement and recovery policy to
the caller. Its ring index width is the ports' address width.

## Cache Metadata Sidecars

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
the layout is rejected. Validity is always held in flops, so reset and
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

## Paged KV-Cache Block Table

`KvCacheBlockTable` maps a `(sequenceId, logicalBlock)` key to a physical
cache block and reference count. Bindings are installed at caller-chosen entry
indices; a lookup returns the lowest matching entry and flags
`duplicateMatch` if more than one entry matched. Bulk invalidation by entry mask
or `invalidateAll` is sequenced by an `AssociativeInvalidator` and takes priority
over installs.

It is a protocol-neutral core built on `SramScanAssociativeMemory`. Each
action is an offer accepted when the matching `can` output is high: `install`
with `canInstall`, `lookup` with `canLookup`, and `invalidate` with
`canInvalidate`. The lookup `result` and invalidation completion are held until
`consumeResult` and `consumeInvalidationCompletion`. Omit either control for a
[scheduled consumer](./protocol_composition.md#scheduled-and-retained-results),
which receives a one-cycle result and needs no retention.
`ReadyValidKvCacheBlockTable` is its ready/valid shell. `memoryConfiguration`, or the active
`MemoryConfigurationScope`, selects the scan core's synchronous key store.

## First-In First-Out (FIFO) Buffers

Please see [`Fifo`](./fifo.md)

## Memory Models

There are two different things called a "memory model" in ROHD-HCL:

- **Synthesizable RTL memories** (`Memory`, `RegisterFile`, `Cam`, `Fifo`)
  produce hardware. Their behavior is what the generated SystemVerilog does.
- **Simulation models** are non-synthesizable software that stands in for a
  memory or register block during simulation or verification.

`MemoryModel` is the second kind. It has the same port interface as a `Memory`,
but is backed by a software `SparseMemoryStorage` instead of generated flops.
This is useful for testing systems that have large memories, because only
populated addresses use storage.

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

Read latencies, synchronous/asynchronous reset options, disabled reads, byte
masks, and simultaneous-write priority remain configurable as before. Disabled
`MemoryModel` reads return X, unlike disabled register-file reads. An unknown
read enable or an enabled read with an unknown address returns X. This remains a
simulation-only model, not a new synthesizable memory backend.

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

### Synchronous memory software backing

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

The finite model also exports four-state or two-state SystemC. Apply inputs and
settle delta cycles before a clock edge: native scheduling does not reproduce
all ROHD same-timestamp input/clock races. ROHD's current derived-clock
sequential scheduling can expose same-edge writes and propagate through
multiple pipeline stages in one tick; the Dart model follows that ROHD
behavior, while Verilog and SystemC implement the ordinary edge-based contract.

For a reproducible 32-bit, one-read/one-masked-write workload, run each
backing in a separate process:

```sh
dart compile exe tool/synchronous_memory_benchmark.dart -o .dart_tool/sync_memory_benchmark
.dart_tool/sync_memory_benchmark --depth=512 --cycles=1000
.dart_tool/sync_memory_benchmark --depth=512 --cycles=1000 --software
```

In one AOT run on a shared Linux host, the flop and software backings took
12.77 s and 0.118 s respectively at depth 128, and 41.08 s and 0.042 s at
depth 512. Peak process RSS was 52.1 MiB and 11.3 MiB at depth 128, and
84.9 MiB and 11.1 MiB at depth 512. Each pair produced matching checked
responses. These single-run figures include the benchmark process and are not
a guarantee for other workloads or hosts.

### Memory backend benchmarks

`tool/memory_benchmark.dart` compares RTL and model-backed memories for the
register file, synchronous memory, SRAM, FIFO, asynchronous FIFO, parallel
associative memory, cache and CSR families, in ROHD and native Verilog and SystemC simulation. Each run uses
the same checked protocol for both implementations and records wall time and
peak process memory for a matched empty-process baseline. For example:

```sh
dart run tool/memory_benchmark.dart --families=register_file,csr --sizes=16,64 \
  --cycles=2000 --output=/tmp/memory_benchmark
```

Results depend on the host and workload; compare runs from the same machine.
Recorded results are in the [memory backend benchmark report](../benchmarks/memory_backends.md).

### Register-file model

To model a specific `RegisterFile`, use its matching configuration:

```dart
final model = MemoryModel<Logic>.registerFile(
  clk, reset, [write], [read], entryCount: 16,
  resetValues: List.filled(16, LogicValue.ofInt(0, 32)),
);
```

This mode uses synchronous reset, combinational reads, zero for disabled or
out-of-range reads, and the RTL's same-word write priority. Each masked write
uses the pre-edge word for its unmasked bytes, so the last enabled port wins the
entire word. Reset values default to zero; `resetValueSignals` can override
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
direct indexed updates; uncertain write selection uses the per-entry
four-state path. Disabled writes do not require a valid address.

`generateModelSystemVerilog(model, moduleName)` also supports this finite
register-file configuration, including ordered masked writes, static/dynamic
reset values, read-first/write-first behavior, and packed typed payloads. Its
initial state is uninitialized; exporting does not copy an existing instance's
contents. Inputs must settle before clock edges. General unbounded
`MemoryModel` configurations do not advertise behavioral Verilog.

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
cannot be translated automatically and remain explicitly unsupported. The
generated model starts with empty storage; transfer any initial contents
explicitly. Two-state boundaries report unknown outputs; `zeroUntilReset`
permits zero only before reset. In particular, general
sparse-memory disabled and unpopulated reads can produce unknown outputs even
after reset with default storage. The behavioral hierarchy exporter can
substitute compatible memory-model leaves. SystemC snapshots omit external
signals and scheduled
delta-cycle events; take and restore them after delta cycles settle and
coordinate external peers.

`MemoryStorageState` exposes the contents of a `MemoryStorage` through word
addresses, so tests can `peek`, `poke`, `snapshot`, and `load` state without
driving ports. It bypasses alignment and invalid-transaction callbacks, so it is
not a timing-accurate RAM model. Snapshots use `MemoryStorageImage`, containing
explicit `entries` and symbolic uncertain-address writes. Entry addresses are
`BigInt`; use `MemoryStorageImage.wide` to construct images with wide addresses
and `peekBigInt`/`pokeBigInt` for raw access. The original integer methods and
image constructor remain available. An unallocated word remains absent from
`peek`; architectural reads apply matching symbolic writes to the storage's
invalid-read value. Restore the complete image rather than just its entries.

An uncertain address can represent a very large number of locations, so
`SparseMemoryStorage` records it symbolically rather than enumerating words.
Custom address alignment requires an `unknownAddressMatcher` and a stable
`unknownAddressMappingId` to describe which physical words an uncertain logical
address can reach. Images with symbolic writes can only be restored to storage
with the same mapping ID. Unsupported custom storage or missing matching
capabilities throw rather than silently discarding uncertainty.

`MemoryModel.snapshot()` captures that storage image together with the current
read outputs and all outstanding fixed-latency reads. `restore()` replaces the
model state and cancels later pending read completions before reinstating the
saved ones. The same operations are available through `stateTransactions`.
Images require matching port shapes, timing, reset configuration, and storage
geometry. Clock and input signals, external consumers, and custom storage
callback behavior are not captured; coordinate them when restoring.

`MemoryStorage` also reads and writes Verilog-compliant memory files:
`loadMemString` loads a `readmemh`-style string, and `dumpMemString` writes one.
The older `loadMemHex` is deprecated in favor of `loadMemString`.

For a model that can be exported as a SystemC software model, and for how
software models differ from RTL in simulation, see [Behavioral
Models](./behavioral_models.md).

## Parallel Associative Memory

`ParallelAssociativeMemory` provides indexed updates and combinational lookups
with typed-key support. See the [associative memory
guide](associative_memory.md) for ports, supported contracts, implementation
selection, matcher/selector building blocks, and important differences from the
deprecated `Cam`.

## Legacy Cam

A content-addressable memory or `Cam` is provided which allows for associative
lookup using a `tag` that produces an index to help with building specialized
forms of caches where the actual data is stored in a separate register file. The
index is to be separately used as a linear address in another component (like a
`RegisterFile`) to find the associated data.  In this case the `tag` is matched
during a read and the position in memory is returned, which is the index. For
the fill ports, the user can simply write a new tag at a given index location.
This means the `Cam` is a fine-grained component for use in building associative
look of positions of objects in another memory.

Both write and lookup ports use the `TagInterface`, which provides a consistent
interface for CAM operations:

- For **writes**: `en` enables the write, `idx` specifies the destination
  address, `tag` is the data to write, and `hit` sets/clears the valid bit for
  the entry (hit=1 marks entry valid, hit=0 marks entry invalid).
- For **lookups**: `tag` is the query, `idx` returns the matching index, and
  `hit` indicates whether a valid match was found. Only entries with their valid
  bit set will match.

Each CAM entry has a valid bit that must be set for the entry to participate in
lookups. This allows distinguishing between "entry contains tag 0x00" and "entry
is empty/invalid".

### Typed Tags

`TagInterface<T>` and `Cam<T>` preserve the tag's type through interface clones,
module ports, and typed-array storage. The width-based `TagInterface(idWidth,
tagWidth)` constructor remains available for ordinary `Logic` tags. Supply a
schema to the typed constructor:

```dart
final writePort = TagInterface<CacheTag>.typed(idWidth, CacheTag());
final lookupPort = TagInterface<CacheTag>.typed(idWidth, CacheTag());
final cam = Cam<CacheTag>(clk, reset, [writePort], [lookupPort],
    numEntries: 8, enableValidTracking: true);
writePort.tag.key <= requestedKey;
lookupPort.tag.context <= requestedContext;
```

The schema is cloned, not connected to the interface; drive the returned
interface's tag fields. Structures, enums, floating/fixed-point signals, and
typed arrays retain their layouts, mappings, dimensions, and value codecs. All
CAM ports must declare matching recursive tag layouts, and each index port must
be wide enough to address every entry.

Matching remains **bit identity**, not numeric equality. Floating-point signed
zeros are distinct tags; a NaN matches its own encoding without quieting or
canonicalizing its payload. Packing is restricted to the existing case-match
boundary, including the valid bit; tag transport and storage remain typed.
Existing case-statement four-state behavior is unchanged.

Lookups remain combinational and are not gated by the lookup interface's `en`.
The lowest-index valid duplicate wins; on simultaneous writes to one entry, the
last enabled write port wins for both tag and validity. Reset clears all tags
and valid bits. Optional occupancy tracking and the read-with-invalidate pattern
below are unchanged.

### Read-with-Invalidate Pattern

A read-with-invalidate operation can be implemented by using a dedicated write
port wired to the lookup port's outputs:

- Wire `invalidatePort.idx <= lookupPort.idx` to target the found entry
- Wire `invalidatePort.tag <= lookupPort.tag` to match the lookup
- Set `invalidatePort.hit = 0` (always invalidate, never validate)
- Set `invalidatePort.en = lookupPort.hit` (only invalidate if found)

This pattern allows atomic "find and remove" operations where the lookup returns
the matching index while simultaneously invalidating that entry.

An example use is:

```dart
      const tagWidth = 8;
      const numEntries = 4;
      const idWidth = 2;

      final clk = SimpleClockGenerator(10).clk;
      final reset = Logic();

      final writePort = TagInterface(idWidth, tagWidth);
      final invalidatePort = TagInterface(idWidth, tagWidth);
      final lookupPort = TagInterface(idWidth, tagWidth);

      final cam = Cam(
        clk,
        reset,
        [writePort, invalidatePort],
        [lookupPort],
        numEntries: numEntries,
      );

      // Wire invalidatePort to use lookupPort's combinational output
      invalidatePort.idx <= lookupPort.idx;
      invalidatePort.tag <= lookupPort.tag;
      invalidatePort.hit.inject(0);  // Always clear valid bit

      // Write tag 0x99 to index position 1 (hit=1 marks it valid)
      writePort.en.inject(1);
      writePort.hit.inject(1);
      writePort.idx.inject(1);
      writePort.tag.inject(0x99);
      await clk.nextPosedge;

      // Lookup tag 0x99 without invalidate
      lookupPort.tag.inject(0x99);
      invalidatePort.en.inject(0);
      await clk.nextPosedge;
      // We found our matching tag at index 1 where we stored it!
      expect(lookupPort.idx.value.toInt(), equals(1),
          reason: 'Should return index 1');

      // Lookup and invalidate: enable invalidatePort when hit
      invalidatePort.en.inject(1);  // Invalidate on hit
      await clk.nextPosedge;
      // Entry is now invalidated - subsequent lookup will miss
```
