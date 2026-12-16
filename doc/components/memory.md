# Memory

## Choose a memory

| Need | Start with |
| --- | --- |
| Several ports and combinational reads | [`RegisterFile`](#register-files) |
| Fixed read latency with an explicit response-valid signal | [`SynchronousRegisterFile` or an external memory binding](#synchronous-memories) |
| Concurrent ports with collisions or bank conflicts | [`TrueDualPortSynchronousMemory`](#synchronous-memories) or [`BankedSynchronousMemory`](#banked-memories) |
| An inferred single-port SRAM or a replaceable word array | [Array factories and `InferredSram`](#shared-array-factories-and-sram) |
| Share a raw memory port or buffer responses for a stalled sink | [Memory access composition](#memory-access-composition) |
| Look up a key rather than read by address | [Associative memory](associative_memory.md#choose-an-associative-component) |
| Substitute software storage for simulation | [Memory models](#memory-models) |

[`Memory<T>`](https://intel.github.io/rohd-hcl/rohd_hcl/Memory-class.html)
uses [`DataPortInterface<T>`](https://intel.github.io/rohd-hcl/rohd_hcl/DataPortInterface-class.html)
for each read or write port. Both ports receive `en` and `addr`. Write data
travels into the memory; read data travels out.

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

## Masks

A subclass of `DataPortInterface` is the
[`MaskedDataPortInterface`](https://intel.github.io/rohd-hcl/rohd_hcl/MaskedDataPortInterface-class.html),
which adds `mask` to the `control` group of signals. Each mask bit controls one
segment of packed `data`, with a default segment width of eight bits.
`MaskedDataPortInterface<T>.typed(schema, addrWidth)` preserves typed payloads
with byte-granular total widths.

## Register Files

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
unknown read enable or an enabled read with an unknown address yields all X,
and an unknown mask bit poisons its byte. Disabled reads still return zero.

Set `fourStatePolicy: RegisterFileFourStatePolicy.bitwise` to preserve stored
X/Z and keep bits on which ambiguous read or mask choices agree. A partially
unknown read address considers only compatible entries. In either mode,
masked-off bytes retain their state, and an unknown write enable or address
affects only compatible entries and bytes not masked off.

The `RegisterFile` can be initialized with data on reset using `resetValue`
following the conventions of `ResettableEntries`.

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

#### Simulation storage complexity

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

`MemoryStorageImage` records implicit baselines separately from `entries`;
`entries` and `SparseMemoryStorage.addresses` enumerate allocated overrides,
not every reset word. Use `getData` or the state adapter's `peek` to inspect
the effective value of an address. Snapshot/restore preserves the baseline,
explicit overrides, and symbolic uncertain writes.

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

For a byte-masked external macro, configure
`externalSynchronousRamFunctor(..., maskSegmentWidth: 8)`. Its generated
instance has a `write_mask` input and a `MASK_WIDTH` parameter equal to the
number of mask bits. Unmasked writes through this functor drive all mask bits
high; masked ports must use the configured segment width. The default, with no
`maskSegmentWidth`, retains the unmasked macro interface and rejects masked
requests. The macro must implement the declared read latency and collision
policy.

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

### Protected synchronous memory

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

It is a protocol-neutral core built on `SynchronousScanAssociativeMemory`. Each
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

## In-order Write Coalescing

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

### Memory backend benchmarks

The [memory backend benchmark report](../benchmarks/memory_backends.md)
compares RTL and model-backed implementations in Dart, Verilog, and
SystemC. It includes reproduction commands, measured process time and
memory, and the workloads used.

### Register-file model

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

Use [parallel associative memory](associative_memory.md#parallel-memory-example)
for indexed updates and enabled, combinational lookups by key.

## Legacy Cam

`Cam` and `TagInterface` are deprecated. See the
[migration example](associative_memory.md#migrating-deprecated-hcl-cam) for
`CaseAssociativeMemory`, which preserves legacy matching and precedence with
separate lookup and update ports.

### Typed Tags

Existing `TagInterface<T>.typed(idWidth, schema)` call sites drive the port's
cloned `tag`, not the supplied schema. Matching uses bit identity, not
numeric equality: floating-point signed zeros are different keys.

### Read-with-Invalidate Pattern

To remove just the matching index, drive a dedicated legacy write port's
`idx` and `tag` from the lookup, hold its `hit` low, and enable it only when
removal is requested and the lookup hits. For `CaseAssociativeMemory`, the
same pattern uses `index`, `key`, and `entryValid`. The lookup sees the entry
before the write edge; the edge clears its validity. Put the invalidation
port last if it must win against another write to that index.
