# Associative Memory

An associative memory searches keys by content and returns the index of a
matching entry. ROHD-HCL separates the lookup/update contract, storage, and
matching/selection building blocks. Import the APIs from
`package:rohd_hcl/rohd_hcl.dart`.

## Choose an associative component

| Need | Start with |
| --- | --- |
| Combinational key lookup and indexed updates | [Parallel memory example](#parallel-memory-example) with the [typed import](#choosing-an-implementation) |
| Fixed-latency lookup, an external macro, or a sequential synchronous scan | [Other associative implementations](#other-associative-implementations) |
| Search keys you already store elsewhere | [Matcher and selector](#matching-and-selection-without-storage) |
| Preserve legacy CAM semantics | [`CaseAssociativeMemory`](#migrating-deprecated-hcl-cam); use [`AssociativeInvalidateMemory`](#atcb-invalidate-by-key-cam) for ATCB all-match invalidation |
| Put a cache between a ready/valid client and a slower ready/valid store, for reads and writes | [`ReadyValidWriteBackCache`](#write-back-cache) |
| Let a cached hit complete while earlier misses wait on a tagged backing interface | [`NonblockingCache`](#nonblocking-transactional-cache) |
| Store payloads in a cache as well as tags, and handle misses and evictions yourself | [Cache presets](#cache-organization-examples) or [transactional cache contracts](#transactional-cache-composition-contracts) |
| Cache an immutable table or instruction stream over an ordered backing read port | [Blocking read-through cache](#blocking-read-through-cache) |
| Choose a victim without storing keys or payloads | [Replacement policies](#replacement-policies) |
| Substitute a simulation model | [Port-compatible model](#port-compatible-associative-behavioral-model) or [clock-stepped reference](#clock-stepped-software-reference), depending on the interface |

## Blocking read-through cache

`ReadThroughCache<T>` composes `Cache<T>` with one tracked miss. Use it when
one line fits in one response and the backing store accepts a read enable
without a handshake but returns data with a later `valid` pulse. It adds no
ports or timing changes to the existing lookup/fill or transactional caches.

```dart
final reader = SynchronousReadDataPortInterface<Logic>(12, 8);
final table = reader.clone();
final cache = ReadThroughCache(clk: clk, reset: reset, client: reader,
    backing: table, setCount: 4);
// Drive reader.addr with a coefficient index and reader.en to request it.
// Connect table to the backing store. Sample reader.data on reader.valid.
```

| Event | Edge/response contract |
| --- | --- |
| Client request | Accepted on `client.en && requestReady`. Both ports use line indices, not byte addresses. Widths and payload schemas must match. |
| Hit | Respond one cycle after acceptance; consecutive hits can transfer on consecutive edges. No backing read. |
| Miss | Issue exactly one backing read on the acceptance edge. Block all new requests through the refill edge. The backing store must return one response at least one cycle later. |
| Refill | Install under the saved miss address and present the line to the client in the backing-valid cycle. Evictions are clean and discarded. |
| Response | No response-ready signal. The client must be able to consume each accepted request's eventual response. An unsolicited return or rejected fill signals `protocolError` and is not forwarded as a refill. |
| Reset | Synchronous reset invalidates all sets and forgets the miss. Reset the backing peer as well, or drain old responses before reuse. |
| Optional `invalidate` | Blocks new admission and clears all resident lines at the edge without resetting the backing peer. Earlier requests still return exactly once. An outstanding miss returning on or after invalidation is forwarded but not installed, so a client discarding earlier work must still drain the response. |

`setCount` is a power of two; `waysPerSet` defaults to one. A word-addressed
instruction port and a coefficient-table reader use the same contract. The
caller owns byte alignment, redirects, and any cancellation of its own work.
Do not use this interface for mutable or coherent data, multi-beat fills,
hit-under-miss, or a backing interface that can refuse a request.

## Write-back cache

`ReadyValidWriteBackCache<T, C>` sits between a client and a slower store that
both use ready/valid. It answers reads of cached words and every write
itself, fetches a missing word from the store, and writes changed words back.
Use it for mutable data in front of a store that takes several cycles per
operation. For an immutable table behind a pulse-driven read port, use the
[blocking read-through cache](#blocking-read-through-cache). For a tagged
backing interface with several reads outstanding, use
[`NonblockingCache`](#nonblocking-transactional-cache).

```dart
final requests = ValidThenReadyInterface(WriteBackCacheRequest(
    addrWidth: 8, dataSchema: Logic(width: 16),
    contextSchema: Logic(width: 5)));
final responses = IrrevocableReadyValidInterface(WriteBackCacheResponse(
    dataSchema: Logic(width: 16), contextSchema: Logic(width: 5)));
final storeRequests = IrrevocableReadyValidInterface(
    WriteBackCacheStoreRequest(addrWidth: 8, dataSchema: Logic(width: 16)));
final storeResponses = ReadyAndValidInterface(Logic(width: 16));
final cache = ReadyValidWriteBackCache(
    clk: clk, reset: reset,
    requests: requests, responses: responses,
    storeRequests: storeRequests, storeResponses: storeResponses,
    setCount: 16);
```

| Event | Contract |
| --- | --- |
| Request | Carries `write`, `address`, `data`, and a `context` that returns with the response. One request can transfer per cycle. `requests.ready` depends on the offered request, so the provider must offer without waiting for `ready`. |
| Read of a cached word, or any write | The response is offered in the cycle after the request transfers, with no store traffic. A write stores its word in the cache and marks it changed; its response data is zero. |
| Read of a word that is not cached | One store read is issued once the store is free. The response carries the returned word, which is then cached. |
| Store | One operation at a time: `write`, `address`, and `data`, held until taken. The store answers every operation, read or write, with exactly one response, no earlier than the cycle after it takes the request. The cache waits for it before issuing the next, so the store sees each word's reads and writes in order. |
| Write-back | A changed word is written to the store before another word replaces it. `writeBack` selects when the rest are written: `whenStoreFree` (the default) whenever the store is free, or `whenQuiet` only in cycles with no offered request and no outstanding read miss, so repeated writes of one word reach the store once. |
| `idle` | High once every accepted request has been answered and the store holds every accepted write. |
| Response order | With `hitUnderMiss` (the default), requests for other words are accepted while a read miss is outstanding, so responses can leave in a different order from their requests: match them by `context`. With `hitUnderMiss: false`, a read miss blocks new requests and responses keep request order. Either way only one read miss is outstanding, and a request for the word being read waits for it. |
| Reset | Synchronous. It empties the cache and drops outstanding work; reset the store with it or let the store finish first. |

Responses and store requests are registered and held unchanged until they
transfer. Requests behave as if applied to one memory in the order they are
accepted: a read returns the word written by the latest earlier write.

`setCount` is a power of two smaller than the address space, and `waysPerSet`
defaults to one for a direct-mapped cache. Replacement within a set is round
robin. Tags and words are held by
[`SetAssociativeCacheSidecars`](memory.md#caches) in flops;
`memoryConfiguration` selects register files instead. In generic synthesis a
cache of 16-bit words with an 8-bit address and a 5-bit context takes about
640 cells with 4 words, 1,000 with 8, and 1,700 with 16.

The cache serves one request stream. To share it among clients, arbitrate
their requests with `ReadyValidRoundRobinMux`, carry the client's index in
`context`, and route each response with `ReadyValidDemux`. `WriteBackCache`
is the protocol-neutral core: it takes each offer and service action as a
separate input, for a parent that schedules transfers itself or attaches
another transport.

The [tests](../../test/memory/cache/write_back_cache_test.dart) check every
response against a memory that applies requests in acceptance order, with the
client and store channels stalled independently, and replay the same pin-level
trace against generated RTL.

### Write-back cache model

With a model backing, the core simulates as a `WriteBackCacheModel` in place
of its hardware, with the same ports and the same values on every cycle. Use
it to compare designs in the ROHD simulator, and build without it for the
hardware. Select it for one cache with `memoryConfiguration`, or for every
supported component of a design with a
[`MemoryConfigurationScope`](behavioral_models.md#explicit-selection-versus-scoped-defaults):

```dart
final cache = ReadyValidWriteBackCache(
    clk: clk, reset: reset,
    requests: requests, responses: responses,
    storeRequests: storeRequests, storeResponses: storeResponses,
    setCount: 16,
    memoryConfiguration:
        const MemoryConfiguration(backing: MemoryBacking.model));
```

| Backing | The core simulates as | Generated SystemVerilog |
| --- | --- | --- |
| Default, flop, or SRAM | Hardware | Synthesizable RTL |
| Model | `WriteBackCacheModel` | The model's behavioral Verilog, for simulation only |
| Model, with `behavioralControl: false` | Hardware control around model register files for tags and words | RTL control around behavioral storage |

In one measurement, a randomized workload of 20,000 requests through a
16-word cache took 61 seconds of ROHD simulation as hardware, 30 seconds with
only the storage modeled, and 2.5 seconds as the model. All three runs
issued the same numbers of store reads and writes.

`WriteBackCacheModel` is a plain Dart object that needs no simulator: assign
its inputs, call `evaluate()` and read its outputs, then call `clockEdge()`.
It is [composed](behavioral_models.md#composing-software-models) the way
the hardware is. Its `lines` are a `SetAssociativeCacheSidecarModel`, the
model of the `SetAssociativeCacheSidecars` that hold the hardware's tags and
words, and the cache model adds only the cache's own registers. A model of a
larger design can own a `WriteBackCacheModel` in the same way. In a built
design, `cache.core.model` is the running model; `model.lines` and
`model.isDirty` show what is cached and what the store has yet to receive.

State is unknown until an edge samples reset high. After that, an unknown
control makes the outputs that depend on it unknown, and at a clock edge makes
all state unknown until the next reset. The controls are reset, the request
and store response offers, the kind and address of an offered request, and a
service input while its offer is held. Payloads are stored and returned as
given, and inputs that the hardware ignores, such as a request's payload
while nothing is offered, may be unknown.

The model supports addresses of at most 64 bits. It also has a SystemC form,
which
[`generateModelSystemCHierarchy`](behavioral_models.md#the-behavioral-model-capability)
can select for the core. The
[model tests](../../test/memory/cache/write_back_cache_model_miter_test.dart)
replay traces recorded from the hardware against the model in the ROHD
simulator, its behavioral Verilog in Icarus, and its SystemC form, and compare
the three on unknown inputs.

## RTL and Behavioral Implementations

Use RTL variants when the result must be synthesizable. Supported behavioral
variants can emit simulation-only Verilog or SystemC with the same ports.
Replacing tag storage or a replacement policy leaves the cache controller
structural. See [behavioral hierarchy export](behavioral_models.md#the-behavioral-model-capability)
for how to select compatible models.

### Migrating deprecated HCL `Cam`

`CaseAssociativeMemory` replaces deprecated HCL `Cam` when exact legacy
behavior matters, with flop RTL and a scope-selectable Dart model. It uses
role-specific associative ports rather than deprecated `TagInterface`:

```dart
final update = TypedAssociativeUpdatePortInterface(
  Logic(width: 8), indexWidth: 4);
final lookup = TypedAssociativeLookupPortInterface(
  Logic(width: 8), indexWidth: 4);
final cam = CaseAssociativeMemory(
  clk, reset, [update], [lookup],
  entryCount: 16, enableValidTracking: true,
);
// Old write en/idx/tag/hit -> update.en/index/key/entryValid.
// Old lookup tag/idx/hit -> lookup.key/index/hit.
// As with Cam, lookup.en is ignored; the lookup is always combinational.
```

Use the same typed key schema on every port. Reset synchronously clears keys
and validity; writes update validity explicitly, with the highest numbered
update port winning a collision. Duplicate matches select the lowest index.
The exact `case` comparison matches X and Z key bits exactly; stored Z bits
are normalized to X. Unknown update selections and reset follow `Cam`'s
ROHD four-state behavior. As in `Cam`, generated SystemVerilog `if` and clock
edge handling can differ from ROHD when reset or clock is X/Z. Optional
`validCount`, `full`, and `empty` match `Cam`'s
count-based calculation. Match-vector output is not supported.

The existing `ParallelAssociativeMemory` and its model are suitable for many
known-value uses, but are **not** exact replacements: their lookup enable is
effective, their bitwise four-state matcher propagates uncertainty rather than
case-matching X/Z, and their full/empty reductions can differ when validity is
unknown. Select lowest-index matching and highest-port-wins updates when
migrating known-value designs to those components.

Flop RTL is the default. Select the model with `memoryConfiguration` or a
model-backed `MemoryConfigurationScope`; `Cam` itself does not use the scope.
SRAM does not meet the zero-cycle lookup contract. The model exports behavioral
Verilog and SystemC; four-state exports preserve the Dart model's exact X/Z
matching (after normalizing stored Z to X). Use two-state SystemC for known
inputs.

### ATCB invalidate-by-key CAM

`AssociativeInvalidateMemory` provides the ATCB `CamInvalidate` behavior:

```dart
final write = DataPortInterface<Logic>(8, 4);
final lookup =
    AssociativeInvalidateLookupPort(indexWidth: 4, keyWidth: 8);
final cam = AssociativeInvalidateMemory(
  clk, reset, [write], [lookup],
  entryCount: 16,
  enableValidTracking: true,
);
// Drive write.en, write.addr, write.data, lookup.key, lookup.invalidate.
// Consume lookup.hit, lookup.index, cam.validCount, cam.full, cam.empty.
```

Lookups are combinational and select the lowest matching index. On a rising
edge, synchronous reset clears all entries; otherwise each asserted invalidate
clears **all** valid entries matching its key in the pre-edge state. This wins
over writes to those entries. To match ATCB exactly, any write port targeting an
entry writes the **first write port's data**, even when that first port is not
enabled or selects another entry. This is not a conventional multi-write
arbitration policy.

As with `CaseAssociativeMemory`, select the model with `memoryConfiguration`
or a model-backed `MemoryConfigurationScope`. The zero-cycle lookup cannot
use synchronous SRAM.

Functional lookup deliberately uses ROHD's default `Case` semantics: an X/Z
query or an unknown encountered entry pessimistically produces X. Generated
RTL uses ordinary `case`, which compares X/Z exactly, so four-state RTL
simulation can differ from ROHD. The behavioral Verilog and four-state
SystemC exports instead preserve the Dart model's semantics.

## Cache Organization Examples

The cache-specific APIs in these examples, including their ports and replacement
factories, are `@experimental`: they may change or be removed without a version
bump as controller behavior evolves. The separate associative,
replacement-policy and memory-storage building blocks are not marked
experimental as part of this cache boundary. See [API
Maturity](behavioral_models.md#api-maturity).

### Which building block?

| Small use case | RTL component | What the surrounding design still does |
| --- | --- | --- |
| Recognize a small set of outstanding IDs | `ParallelAssociativeMemory` | Allocate indices and keep any payload separately |
| Keep a few blocks with one lookup and one fill | `Cache` | Fetch misses and handle eviction handshakes |
| Track keyed entries that are dropped or recycled without stalling | `InvalidatingAssociativeCache` | Decide when to remove entries; observe `fillEvicts` if replacing a live entry matters |
| Share a cache between two requesters | `MultiPortCache` | Retry unaccepted fills and consume buffered evictions |
| Access a one-cycle SRAM with transactions | `SerializedCache` | Service misses and consume responses and evictions |
| Serve a slow word store through a cache, including writes | [`ReadyValidWriteBackCache`](#write-back-cache) | Arbitrate clients and route each response by its context |
| Let a hit complete before an older backing read | [`NonblockingCache`](#nonblocking-transactional-cache) | Return tagged refills and consume responses and writeback events |
| Coalesce misses and retain out-of-order backing reads | [`CacheMissRefillTable`](#tagged-backing-reads-and-refills) | Probe resident tags, retain each client request for replay, and install the returned line |
| Arbitrate tag and data resources | `FixedPriorityCacheScheduler` | Supply resource availability and track multi-cycle reservations |
| Track request tokens across a transport boundary | `CacheTransactionAdapter` | Connect an actual core and handle backing-store traffic |
| Choose a victim for a custom structure | `RoundRobinReplacement` or `TreePseudoLruReplacement` | Own validity, eligibility, and victim data |

Each example has four entries and starts empty. For simplicity, the numbers
below are block addresses, not byte addresses. Each alternative uses its own
caller-owned ports and one-bit clock and reset signals:

```dart
final clk = Logic();
final reset = Logic();
final lookup = CacheLookupPort<Logic>(
  addrWidth: 8, dataSchema: Logic(width: 32));
final fill = CacheFillPort<Logic>(
  addrWidth: 8, dataSchema: Logic(width: 32));
```

For structured data, use the same payload schema for the lookup and fill ports.
Cache module ports preserve that structure for fill, lookup and eviction data.

### Direct-mapped: four sets, one entry per set

The set is `block % 4`. Each block has exactly one possible entry:

- Fill block 5: it goes into set 1.
- Fill block 9: it also maps to set 1, so it replaces block 5.

No replacement policy is needed to choose a way: there is only one.

```dart
final cache = Cache<Logic>.directMapped(
  clk: clk, reset: reset,
  lookup: lookup, fill: fill,
  entryCount: 4,
);
```

### Set-associative: two sets, two entries per set

The set is `block % 2`. Each block can use either entry (way) in its set:

- Fill blocks 5 and 9: both map to set 1 and can coexist in its two ways.
- Fill block 13: it also maps to set 1, so a replacement policy chooses either
  block 5 or block 9 for eviction.

```dart
final cache = Cache<Logic>.setAssociative(
  clk: clk, reset: reset,
  lookup: lookup, fill: fill,
  setCount: 2, waysPerSet: 2,
  replacement: CacheReplacement.treePseudoLru,
);
```

### Fully associative: one set, four entries

Every block can use any entry:

- Fill blocks 5, 9, 13, and 17: all four can coexist.
- Fill block 21: all entries are occupied, so a replacement policy chooses one
  of the four blocks for eviction.

```dart
final cache = Cache<Logic>.fullyAssociative(
  clk: clk, reset: reset,
  lookup: lookup, fill: fill,
  entryCount: 4,
);
```

### Fully associative with invalidation: no eviction handshake

`InvalidatingAssociativeCache` is a fully associative alternative for lookup
tables and outstanding-request trackers. It replaces entries silently instead
of offering evictions, and it removes entries by key:

- A lookup with `lookupInvalidate` removes its matching entry at the next
  edge, for example when a response retires a pending request.
- A fill with `fillValid` low removes a matching entry; with it high, the fill
  updates a matching entry or allocates one.
- Allocation uses invalid entries first, including one being removed by the
  same cycle's lookup, before asking the replacement policy for a victim.
  `fillEvicts` reports when a live entry is replaced, and `fillIndex` reports
  the entry written or removed.
- If a fill writes the entry that the lookup removes, the fill wins.

```dart
final tracker = InvalidatingAssociativeCache(
  clk: clk, reset: reset,
  lookupEnable: responseValid, lookupKey: responseId,
  lookupInvalidate: responseAccepted,
  fillEnable: missForwarded, fillValid: missForwarded,
  fillKey: requestId, fillData: requestAddress,
  ways: 8,
);
```

Tags use `AssociativeInvalidateMemory` and data a combinational-read register
file, so a model-backed `memoryConfiguration` or `MemoryConfigurationScope`
simulates both in Dart. Unless `replacement` is given, model backing also
selects the software tree pseudo-LRU, and other backings select the RTL one.
The model-backed form is simulation-only.

### Using the cache

These are alternatives, not three caches sharing one set of ports.
`lookup.valid` requests a combinational lookup; when `lookup.ready` is high,
`lookup.hit` and `lookup.data` give the result. A miss or unaccepted lookup
returns zero data. One lookup and one fill may proceed together if the fill does
not require eviction. A fill requiring eviction blocks lookups, including when
eviction is immediately accepted.

With the default data register file, an unknown lookup hit produces X data.
A custom data backing can preserve known bits where the hit and miss paths
agree, as in a four-state Verilog mux.

On a simultaneous lookup and fill of the same block, the default
`readDuringFill: CacheReadDuringFill.oldData` returns the old state before the
edge. Use `CacheReadDuringFill.forward` to return the accepted fill data
instead. The new state is visible after the edge in either mode.

A fill transfers on a rising edge when `fill.valid` and `fill.ready` are high.
Keep `fill.valid`, `fill.address`, and `fill.data` stable until that edge. When
an existing valid entry must be replaced, `fill.evictionValid` asserts with its
old `fill.evictionAddress` and `fill.evictionData`. The fill waits until
`fill.evictionReady` is high; during the stall the eviction remains stable.
External logic is responsible for handling any backing-store write. Filling an
already present block updates its data without an eviction. The cache does not
track dirty bits, fetch misses, or write backing storage. Synchronous reset
suppresses transfers and clears validity and replacement state; it cancels a
pending eviction, so the fill producer must also discard its pending request on
reset.

The set count must be a power of two and fit in the block address. Round robin
supports any positive way count; tree pseudo-LRU requires a power of two.
Invalid ways are preferred. Hits and fill hits update tree pseudo-LRU; round
robin advances on new allocations. The default data storage is a synthesizable
`RegisterFile`. Set `dataStorage: CacheDataStorage.model` to use a
simulation-only, zero-latency `MemoryModel` instead. A typed `fill.data` retains
its type on the lookup and eviction outputs. The lookup and fill ports must have
matching address widths and payload shapes. Both ports are `PairInterface`s: the
caller is the provider and the cache is the consumer. They support cloning and
role-based module registration, including typed payloads. Cache modules register
individual interface fields using `addInterfacePorts` and their direction tags.
The fill port's eviction signals describe the cache's existing fill/eviction
handshake; grouping them in a pair interface does not make the eviction an
independently buffered ready/valid channel.

The shared memory policy can also select the cache's combinational data array:
`dataMemory: const MemoryConfiguration(backing: MemoryBacking.model)
.selectRegisterFileArray<T>()`. This selects only the data array, not tags or
replacement state. A synchronous SRAM is incompatible with this cache's
combinational data reads; use a cache designed for synchronous data instead.

For a tiny block buffer, reset a two-way, one-set `Cache`, then offer a fill for
address 5 and data `0x12`. After `fill.valid && fill.ready` transfers on an
edge, an enabled lookup of address 5 reports a hit and `0x12`. Filling a third
distinct block into the full set offers a victim: keep the fill stable until
`evictionReady` allows the eviction and fill to transfer. A lookup miss does not
automatically fetch the block.

To supply a different replacement policy, pass a `CacheReplacement` with a
stable, distinct `identity` and a `build` callback matching
`CacheReplacementBuilder`. The cache calls it once per set with that set's
validity, eligibility, access, and allocation ports. The factory must return a
`ReplacementPolicy` for the supplied entry count and connect the given ports.

`CacheReplacement.model(...)` supplies a `ReplacementPolicyModel` with
the same access, allocation, and deferred-commit ports for round robin or tree
pseudo-LRU. The model preserves cycle and port ordering and supports snapshots.
State starts unknown; synchronous reset clears it. With an unknown reset,
bits survive only where the reset and next-state values agree. For native
simulation and unknown-output policy, see
[behavioral hierarchy export](behavioral_models.md#the-behavioral-model-capability).

For a pipelined controller, `ReplacementReservations` provides a persistent,
caller-owned reservation mask. A controller reserves a selected way, excludes
the mask from later eligibility, and releases it after commit or cancellation.
Releases precede reserves on the same edge; invalid operations are reported. The
bank tracks occupied ways, not transaction ownership, so the controller must
prevent one transaction from releasing another's reservation. The built-in
policies also accept `ReplacementCommitInterface` ports to update policy state
using a previously reserved index. Accesses are processed first, then deferred
commits, then current allocations, each in port order. Custom `CacheReplacement`
factories can provide `buildWithCommits` when they support this interface. The
existing blocking cache presets still commit using their current allocation
ports.

An optional `dataMemory` `MemoryArrayFunctor<T>` selects data storage
independently of tag storage. Its capabilities describe fixed read latency, port
limits, separate read/write and combined simultaneous access limits, collision
semantics, masked writes, and whether it is synthesizable, external, or
simulation-only. Construction checks the requested geometry, payload shape,
concurrency, and latency, and verifies the returned module's ports and latency.
The builder is responsible for implementing the advertised capacity and
semantics. These raw memory ports do not provide arbitration or backpressure;
the caller must enforce the declared limits. The present cache presets
conservatively require their connected reads and write to be simultaneously
available and require zero-latency reads. They reject a factory that cannot meet
those requirements; the factory does not by itself make a latency-bearing SRAM
usable by them. When `dataMemory` is supplied it takes precedence over
`dataStorage`.

The default tag storage is `parallelAssociativeMemoryFunctor`. A custom
`tagMemory` functor must support two zero-latency lookups, a zero-latency
indexed update, synchronous validity reset, a validity mask, and a combinational
indexed side read. Incompatible implementations are rejected when the cache is
constructed. See the associative contract below for the remaining selection and
collision requirements.

For example, select the tag and replacement implementations independently when
constructing a cache; the cache controller and caller-owned ports do not change:

```dart
final cache = Cache<Logic>.fullyAssociative(
  clk: clk, reset: reset, lookup: lookup, fill: fill, entryCount: 4,
  tagMemory: useBehavioral
      ? parallelAssociativeMemoryModelFunctor
      : parallelAssociativeMemoryFunctor,
  replacement: useBehavioral
      ? CacheReplacement.model(ReplacementPolicyModelKind.roundRobin)
      : CacheReplacement.roundRobin,
);
```

In ROHD, the behavioral choices execute as port-compatible Dart modules. For
SystemC, build the enclosing `parent` module containing this cache, then
explicitly select those behavioral instances:

```dart
final hierarchy = generateModelSystemCHierarchy(
  parent,
  select: (module) =>
      module is ParallelAssociativeMemoryModel ||
      module is ReplacementPolicyModel,
  unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
);
// Include hierarchy.source and instantiate hierarchy.topClassName in SystemC.
```

Select only instances that already provide a model. The same exporter can
also substitute an `InferredSram` data array without replacing the controller.

Unknown address or control bits can produce unknown responses and state;
uncertain set selection only affects sets compatible with known address bits. Z
bits written to cached data or keys are stored as X.

### Multiple lookup and fill ports

`MultiPortCache` composes multiple lookup and fill ports. For example, a
two-set, two-way cache with two ports of each kind can be constructed as:

```dart
final lookups = List.generate(2, (_) =>
    CacheLookupPort<Logic>(addrWidth: 8, dataSchema: Logic(width: 32)));
final fills = List.generate(2, (_) =>
    CacheFillPort<Logic>(addrWidth: 8, dataSchema: Logic(width: 32)));
final cache = MultiPortCache<Logic>(
  clk: clk, reset: reset, lookupPorts: lookups, fillPorts: fills,
  setCount: 2, waysPerSet: 2,
  readDuringFill: CacheReadDuringFill.forward,
  evictionConcurrency: CacheEvictionConcurrency.parallel,
);
```

Drive each lookup's `valid` and `address`, and consume `ready`, `hit`, and
`data`. Drive each fill's `valid`, `address`, `data`, and `evictionReady`, and
consume `ready`, `evictionValid`, `evictionAddress`, and `evictionData`. Every
port must have the same address width and declared payload layout. Keep a
request stable until its valid/ready handshake on a rising edge.

All lookups can proceed concurrently. By default, each set accepts at most one
fill per cycle, including updates to existing entries; lower-numbered fill ports
win same-set conflicts and the others must wait. Fills to different sets can
transfer together. Set `maxFillsPerSet: 2` in the example to permit two same-set
fills to distinct ways in one cycle. The limit must be positive and no greater
than the number of fill ports. Same-block requests still give priority to the
lowest-numbered valid port; the others must retry. Selection is in port order
and counts selected requests, even if a selected request cannot obtain a way.
Ways hit by selected fills are excluded from allocations in that cycle, so
available grants can be fewer than the configured maximum.

The default `oldData` lookup mode reports the pre-edge state; `forward` supplies
an accepted same-block fill on that cycle, including a fill that will need
eviction.

Unlike `Cache`, `MultiPortCache` accepts a fill requiring eviction into an
internal buffer before its eviction is accepted. At that fill handshake, the
victim is reserved; the entry is overwritten only when its eviction response
transfers. With the default one-fill-per-set scheduler, replacement state
advances at acceptance. With `maxFillsPerSet > 1`, eviction-requiring fills
defer their replacement update until their eviction handshake; other accepted
fills update replacement state at acceptance. During any pending eviction, all
new lookups and fills are blocked. `parallel` presents all buffered evictions on
their respective fill ports, each held until accepted. `oneAtATime` instead
presents the lowest-numbered pending eviction and waits for its handshake before
presenting another. Reset suppresses transfers and cancels all buffered fills
and responses. External logic handles backing-store writes.

The default scheduler requires one tag lookup per lookup port plus one fill
probe per set, one indexed update, a validity mask, and one indexed side read.
The multi-fill scheduler instead instantiates one fill probe, indexed update,
and indexed side read per fill port in each set. It also requires a replacement
factory with `buildWithCommits` and enough zero-latency data-array ports for
every lookup and victim read and every fill write. Custom functors must
advertise these capabilities even when `maxFillsPerSet` is smaller than the
total fill-port count. Current data backends are only the zero-latency
flop-based `RegisterFile` and simulation-only behavioral model. The latter is
not a physical SRAM model; latency-bearing or physically port-limited SRAM
requires a separate storage contract and scheduling and is not supported by this
cache yet.

## Transactional Cache Composition Contracts

The following contracts and reference implementations are separate from `Cache`
and `MultiPortCache`: those existing blocking presets retain their same-cycle
lookup and fill/eviction behavior.

### Resource scheduling

`CacheSchedulerPorts` describes candidates competing for a vector of resources.
A resource can represent a tag port, a bank read or write port, an MSHR slot, a
response-buffer slot, or another controller-defined unit. The controller drives
the available units and each candidate's `valid` and demand vector. It also
supplies a conflict bit vector for every candidate. A pair conflicts if either
corresponding bit is set; self-conflict bits are ignored. The scheduler drives
each candidate's `grant` and the `invalidInputs` output.

On the sampling edge, `valid && grant` transfers the whole decision: every
resource in the demand vector is allocated together, never partially. Granted
demand sums must not exceed the corresponding available units, and conflicting
candidates must not both be granted. A grant implies valid. Each availability
and enabled demand must be at most that resource's declared capacity. If a
definitely invalid value occurs, `invalidInputs` asserts and all grants are
suppressed; reset also suppresses grants. Unknown controls or resource values
may propagate X and must not be interpreted as a known transfer. A caller is
responsible for connecting all port signals.

`CacheSchedulerBuilder` is the construction boundary for an implementation. It
does not promise fairness, work conservation, a priority rule, or a specific
combinational path. The implementation must document these properties and any
additional restrictions. A controller can encode bank conflicts and same-block
hazards as resources or conflicts; a custom scheduler can enforce additional
constraints. Each grant accounts for **that cycle** only. The controller
separately owns in-flight transactions, future-stage credits, victim
reservations, and release/cancellation. In particular, a grant does not by
itself reserve an entry over multiple cycles.

`FixedPriorityCacheScheduler` is a stateless, greedy implementation: it visits
candidates in ascending port order and grants each feasible request. It can
starve lower-priority candidates. For example:

```dart
final scheduling = CacheSchedulerPorts(requestCount: 2, capacities: [1, 2]);
final scheduler = FixedPriorityCacheScheduler(
  clk: clk, reset: reset, ports: scheduling,
);
// Connect available, request valid/demand, and conflict inputs, then consume
// the grant and invalidInputs outputs.
```

For example, with availability `[1, 2]`, no conflicts, and two valid requests
each demanding `[1, 1]`, request 0 is granted and request 1 waits because the
first resource is exhausted. If request 1 instead needs `[0, 1]`, both can be
granted on the same edge. These grants do not reserve next-cycle resources.

`FixedPriorityCacheSchedulerModel` is a stateless Dart implementation of
the same interface and priority rule. It has no internal state to snapshot and
cannot be synthesized as RTL. It provides a SystemC behavioral definition
with either four-state or two-state ports, and a standalone simulation-only
SystemVerilog definition via `generateModelSystemVerilog`. Both use the
same scheduler geometry as the Dart implementation. Tests compare all three
against RTL, including invalid inputs, asymmetric conflicts, reset, and X/Z
inputs. Wide SystemC exports check both directions of the conflict in a loop
instead of emitting a distinct statement for every pair. These checks cover
the scheduler itself, not an entire cache controller.

`CacheSchedulerPorts` is a `PairInterface` containing one request subinterface
per candidate; the controller is the provider and the scheduler is the consumer.
Its resource geometry is retained by `clone()`.

### Transaction ports and operations

`CacheTransactionPort<T, M, C, R>` groups three irrevocable ready/valid
channels: requests into the core, responses out, and eviction events out. `T` is
block data, `M` is metadata stored with each block, `C` is request context, and
`R` is implementation-specific result or error detail. All retain their declared
typed payload shapes. Request, response, and eviction schemas use the same
token; context is returned unchanged. Block addresses are block addresses, not
byte addresses. The port is a `PairInterface` with request, response, and
eviction subinterfaces and a `tokenConflict` sideband. The caller is the
provider; the response and eviction subinterfaces have reversed roles.

```dart
final port = CacheTransactionPort<Logic, Logic, Logic, Logic>(
  addrWidth: 32, tokenWidth: 4,
  dataSchema: Logic(width: 128), writeMaskWidth: 16,
  lineMetadataSchema: Logic(width: 2), // e.g. dirty and valid protocol state
  contextSchema: Logic(width: 8),
  resultSchema: Logic(width: 4),
);
```

The producer holds valid and payload stable until the rising edge with both
valid and ready. Every accepted request owns its token on that port until its
response transfers, unless reset cancels it. The caller must not reuse a token
while it is owned; token namespaces are separate across ports. The core asserts
`tokenConflict` and does not accept an offered request whose token is still
owned. Ownership lasts through the response-transfer edge, so that token can be
accepted again no earlier than the following cycle. Every accepted request
produces exactly one response unless reset cancels it. An implementation may
accept other requests before completing earlier ones. It must not accept a
request unless it can eventually retain its response and all non-backpressurable
intermediate results. Evictions and responses are independently backpressured;
an offered event remains stable while stalled.

Built-in operation encodings are the `.code` values:

| Operation | Effect | Completion status |
| --- | --- | --- |
| `lookup` | Read a block and its stored metadata without changing them. | `hit` or `miss` |
| `fill` | Install the complete supplied block and metadata. Updating the same block is not an eviction. | `completed` |
| `update` | If present, update selected data units and replace its metadata; do not allocate on miss. | `hit` or `miss` |
| `invalidate` | Remove the matching entry, if present. | `hit` or `miss` |

An unsuccessful operation returns `error`, with detail interpreted according to
the implementation's `R` contract. A failed built-in operation does not change
the cache state, though an already accepted external event cannot be undone.
Unsupported operations and unsupported masks must not be silently treated as
success. For `lookup`, `update`, and `invalidate`, a `hit` response contains the
pre-operation block data and metadata; otherwise these fields are zero and must
not be used as a block. The `result` payload is implementation-specific. A fill
supplies a complete block; its write mask is ignored. For an update, mask bit
zero controls the least-significant data unit; all units have `data.width /
writeMask.width` bits. A set bit replaces its unit and a clear bit preserves it.
An all-zero mask may still update metadata. Cores advertise whether non-all-ones
masks are supported.

Before removing a valid victim for a fill, the core emits an eviction event with
its old address, data, and metadata. The event transfers before that entry is
overwritten or the request's response is offered. A successful invalidation
similarly emits an event when `reportsInvalidations` is advertised; otherwise
the caller must not depend on receiving one. Event acceptance transfers
responsibility to the consumer, not necessarily durable backing-store
completion. An adapter requiring durable completion must delay its
acknowledgement or track the external write separately. Reset cannot undo a side
effect already accepted by another component.

`CacheTransactionCore` exposes its ports and `CacheTransactionCapabilities`.
Capabilities specify supported operations, total outstanding capacity, per-port
response ordering, same-block ordering across acceptance edges, and the
tie-break for same-block requests accepted on one edge. Different ports have no
implied cross-port response order. An `implementationDefined` ordering requires
the core to document its actual rule; it is not permission to silently change
the rule per transaction. An adapter must reject a core whose guarantees cannot
implement its protocol.

The built-in operations are intentionally small. Implementations and adapters
can agree on additional numeric operation codes, using a wider `operationWidth`,
the typed context for extension-specific inputs, and the typed result for
outputs. They can likewise use a wider `evictionCauseWidth` for agreed event
causes. `extensionOperations` advertises additional codes; `validatePort`
rejects a port unable to encode them. Extension semantics, including atomicity
and event behavior, must be specified by the implementation and adapter; merely
declaring a code does not implement coherence, atomics, miss coalescing, bulk
invalidation, or cancellation. The base interface offers no per-request
cancellation operation. Reset cancels in-flight requests and suppresses
transfers while asserted; external components must also discard or distinguish
stale responses from before reset.

### SRAM and transaction ownership

A pipelined core can compose the existing `AssociativeMemoryFunctor`,
`MemoryArrayFunctor`, replacement policy, reservation bank, scheduler ports, and
transaction channels. `CacheTransactionCoreBuilder` supplies a construction
boundary with caller-owned ports and a typed, implementation-specific options
object. A particular SRAM core must define and validate its own options for
geometry, tag/data/metadata factories, scheduler, pipeline capacity, and buffer
depths; these contracts do not silently pick an SRAM or promise a universal
preset. The returned binding contains both its RTL module and its core
interface.

The core—not the raw memory array—tracks request tokens, associates
fixed-latency read results with their requests, handles bank/port restrictions,
and reserves enough response/event storage before issuing a read whose result
cannot stall. It must keep a victim reserved until the corresponding data and
metadata are captured and the eviction transfers. It must publish a new valid
tag only when its data and metadata are available, and prevent a concurrent
lookup from observing a torn entry. Read/write collision and forwarding behavior
must satisfy the advertised same-block ordering, or the operation must be
stalled. Reset must also invalidate or drain stale pipeline results before they
can be associated with new tokens.

`SerializedCache` is a simple reference implementation with one outstanding
operation globally and lowest-port-first request arbitration. It supports fixed
read latencies including zero, all four built-in operations, masked updates, and
invalidation events. The default tags are parallel flops; custom tags must meet
its zero-latency lookup, validity-mask and indexed-side-read requirements.
Metadata uses registers, and replacement must support deferred commits. A fill
or invalidation that removes a valid entry waits for its eviction event to
transfer before changing that entry. It does not pipeline multiple operations.
For example, with the transaction `port` declared above:

```dart
final core = SerializedCache<Logic, Logic, Logic, Logic>(
  clk: clk, reset: reset, ports: [port],
  setCount: 16, waysPerSet: 4, dataMemory: inferredSramArray<Logic>(),
);
```

For a small SRAM-backed block buffer, send a `fill` for address 5 with a fresh
token, wait for its `completed` response to transfer, then issue a `lookup` with
another available token. A hit returns the installed data and metadata. If a
later fill displaces a valid line, accept its eviction event before the fill can
finish. The controller handles one operation at a time.

Supply `backing` to connect a block-addressed backing store through
`CacheBackingPorts<T, M>`: a read and a write `DataPortInterface` carrying a
`CacheBackingLine<T, M>` (block data and line metadata), with a fixed
`readLatency` that may be zero. The cache then writes each evicted block and
its metadata to the backing store when the eviction event transfers, and also
advertises the `CacheBackingOperation` extensions with the same meanings as in
the [concurrent behavioral cache](#concurrent-behavioral-cache). A
`readThrough` or `writeAllocate` miss allocates a way like a fill, transfers any
victim's eviction, then fetches the block. The miss response carries the
fetched block and metadata. The cache holds the read enable and address for
the whole fetch, so the backing store must keep accepting reads while it is
stalled:

```dart
final backing = CacheBackingPorts<Logic, Logic>(
  addrWidth: 32, dataSchema: Logic(width: 64),
  lineMetadataSchema: Logic(width: 2), readLatency: 2,
);
// Connect backing.read and backing.write to memory indexed by block address.
final cached = SerializedCache<Logic, Logic, Logic, Logic>(
  clk: clk, reset: reset, ports: [port], setCount: 16, waysPerSet: 4,
  dataMemory: inferredSramArray<Logic>(), backing: backing,
);
```

The factory supplies one data array per set with a fixed read latency
and one read and one write port. The core guarantees at most one enabled data
access per set per cycle. More generally, callers can pass
`maxConcurrentAccesses` to `MemoryArrayFunctor.call` when their scheduler
enforces a tighter combined read/write limit than the sum of the separate
maxima; without it the sum is required. The functor validates capabilities, but
does not enforce runtime scheduling. Existing blocking cache presets still
reject latency-bearing or insufficiently ported arrays. The contracts do not
assume that tags and data have the same backing, latency, or banking.
`inferredSramArray` is a shared one-cycle, single-port array factory rather than
a cache-specific SRAM. The serialized controller never enables a read and write
to the same set on one cycle. Tags remain in the independently supplied
associative memory, which defaults to parallel flops. `metadataMemory` can
select a separate shared array factory, but it must have combinational reads;
its default is a flop-backed register file. A synchronous SRAM cannot be used
for this metadata path without changing the controller pipeline.
The controller retains the declared request type in its pipeline state. Read
data and metadata intermediates, masked updates, and storage normalization
operate on packed bits.

The serialized RTL controller can be exercised with both a behavioral data array
and `CacheReplacement.model(...)`; the controller itself remains RTL. Its
outputs are compared each cycle against the flop-array and RTL-policy
configuration for data latencies one through three. To model the controller
itself, use [`CacheModel.serialized`](#serialized-timing) for its supported
round-robin and backing-store configuration. The concurrent model has a
separate timing contract.

### Tagged backing reads and refills

`CacheRefillPorts<T, M>` is a variable-latency, block-addressed alternative
to the **read** side of `CacheBackingPorts`. Its two irrevocable channels are
independent. Each accepted request carries a block address and a miss tag.
The backing peer returns exactly one `CacheBackingLine<T, M>` and that tag,
in any order, no earlier than the cycle after request transfer. The producer
holds valid and payload until transfer on each channel. These are whole-line
successful reads, not a byte, burst, writeback, or error-response protocol.
The miss tag is private to this interface, not the client's transaction token.

```dart
final reads = CacheRefillPorts(
  addrWidth: 32, tagWidth: 2,
  dataSchema: Logic(width: 128), lineMetadataSchema: Logic(width: 2),
);
final misses = CacheMissRefillTable(
  clk: clk, reset: reset, backing: reads, capacity: 4, maximumMerges: 3,
  acquire: missOffer, blockAddress: missAddress,
  acceptRefill: enableReturns, selectedTag: replayTag, release: replayTaken,
);
```

1. Retain the client operation, token, and context for replay **only** on
   `acquired`, indexed by `acquiredTag`. A new block reserves one slot and
   registers a backing read. A same-block acquire increments the reference
   count without issuing another read, even while the first read is stalled.
   At the merge limit, or with no available slot for a new block, retry the
   offer. A stalled issue register also blocks new distinct allocations.
2. The table can accept a refill for any issued, uncompleted tag when
   `acceptRefill` is high. No ordering FIFO is needed: the tag selects the
   reserved line slot. An unsolicited, duplicate, or out-of-range refill
   asserts `unexpectedRefill` and does not transfer or modify storage.
3. Use `completedTags` to schedule installation or replay. `selectedValid`
   and `selectedLine` are a combinational query, **not** an irrevocable
   output channel; hold `selectedTag` fixed when the consumer stalls.
   `release` takes one completed reference. Release has priority over a
   simultaneous acquire; the final release asserts `reclaimed`, and a later
   acquire can reuse the tag. A refill cannot be consumed on its arrival edge.

Synchronous reset cancels outstanding reads and clears all ownership. Reset
the backing peer together with the table, or drain old traffic before reuse:
a late pre-reset return cannot be distinguished from a new use of the same
tag. Neither reset nor tag release retracts an accepted external side effect.

The line store can use `MemoryConfiguration(backing: MemoryBacking.model)`;
the miss controller and its timing stay unchanged. The
[refill test](../../test/memory/cache/cache_miss_refill_table_test.dart)
checks the same pin-level trace in Dart, generated Verilog, and two-state
SystemC, including return stalls and overtaking. This is a cache **building
block**: it does not itself implement resident lookup, same-line replay order,
response-token lifetime, or eviction transfer before victim overwrite.

### Nonblocking transactional cache

`NonblockingCache<T, M, C, R>` connects a single `CacheTransactionPort`
(`operationWidth: 3` or greater) to tagged backing reads. It implements
lookup, fill, masked update, invalidate, read-through and write-allocate.
For example, with the typed `port` and `reads` described above:

```dart
final cache = NonblockingCache(
  clk: clk, reset: reset, port: port, backing: reads,
  setCount: 16, waysPerSet: 4, missCapacity: 4, maximumMerges: 3,
);
```

The default resident data store is one-cycle inferred SRAM. For small arrays,
pass `dataMemory: registerFileArray<Logic>()` to read flops combinationally
in the tag-probe cycle. An isolated lookup hit then takes three cycles instead
of four: the data wait disappears, but the client response is still registered.
For pipelined flops, use `synchronousRegisterFileArray<Logic>(readLatency: n)`
with a positive latency. A custom
`MemoryArrayFunctor<Logic>` can bind a target macro. Each set needs one
unmasked packed write port and one read port, but the scheduler enables at
most one access per set per clock, so a shared physical port suffices.
The factory declares the fixed `dataReadLatency`; it is not
the total client response latency. Tags still use combinational matching,
and line metadata stays on the separate combinational-read path.

The resident engine uses round-robin replacement within each set. It
processes one operation at a time, but a
backing miss leaves the engine after its probe. Two different blocks can
have outstanding reads even if they map to the same set. A resident hit
can return on the client port while either read is stalled. Responses may
overtake: correlate them by client token, **not** by arrival position.
`tokenConflict` rejects a live token through its response-transfer edge.
The advertised outstanding bound is `missCapacity * maximumMerges + 1`,
including staged client work. It is not a guarantee of admission on every
cycle: finite per-line capacity and the single ingress stage can cause
head-of-line blocking.

A read-through or write-allocate for a pending line can join its FIFO of
waiters. Other operation types for that line wait. Completed groups take
priority over new resident probes (lowest completed tag first). Once a
group starts, its waiters drain in acceptance order without an intervening
victim selection by another group. The first waiter gets `miss` with the
original fetched data and metadata; later waiters get `hit` with the
pre-operation line, including changes by preceding masked writes. A
backpressured client response or eviction can stall the resident engine;
other already-issued refills can still land in their reserved slots.
`acceptRefill`, when provided, can independently pause the backing returns.

The transaction eviction channel **is the writeback handshake**. Connect
it to a consumer that assumes responsibility for the full old address,
data, and metadata on transfer, including ordering against later reads. A
stalled event holds the victim unchanged. There are no separate durability
acknowledgements, bus errors, partial backing beats, or coherence messages.
Reset drops queued work and invalidates the resident cache; as for the
refill table, cancel old backing responses before reusing tags.

With `MemoryConfiguration(backing: MemoryBacking.model)` (explicit or
scoped), the resident engine is `CacheModel.serialized`, not the concurrent
transaction-level model. It uses the selected data factory's read latency
without instantiating the physical array. Only resident operations reach
it: external reads still cross the tagged backing interface. The replay FIFOs and refill line
storage also use their model backings. This preserves the scheduler and
external handshakes for cycle-level comparison, rather than treating a
fast backing lookup as a zero-cycle cache miss.

The [integration tests](../../test/memory/cache/nonblocking_cache_test.dart)
use a seeded scoreboard to check returned blocks, merged writes, and
evictions with independently stalled channels. They reset during a stalled
eviction and during replay. At zero-, one-, and two-cycle data latencies, the
checked RTL trace is replayed against generated RTL and the Dart, Verilog,
and two-state SystemC model configurations.

### Concurrent behavioral cache

Measured RTL/model runtime and process-memory comparisons, including parallel
associative memory and the concurrent cache, are available in the
[memory backend benchmark report](../benchmarks/memory_backends.md).

The default `CacheModel<T, M, C, R>` implements `CacheTransactionCore` with
concurrent timing for simulation, not the cycle timing of `SerializedCache`.
Supported configurations export behavioral Verilog and SystemC.
It accepts caller-owned typed transaction ports and has configurable set
and way counts, total outstanding capacity, operation latency, and maximum
operations begun per cycle. Several ports can transfer on the same edge. When
capacity is limited, lower-numbered ports win; tokens remain owned until their
response transfers. Responses are ordered on each port. Operations in the same
set take effect in acceptance order, while independent sets can proceed even
when an eviction is stalled. Each port can present one eviction at a time;
responses and evictions remain stable under backpressure.

The default replacement policy is round robin with invalid-way preference.
Supply a `CacheModelReplacement` to model another policy. Its `select`
method must not change policy state; `access` and `allocate` are called when the
corresponding operation takes effect. Use independent replacement state for each
cache. This concurrent model still uses its callback-based replacement
interface; it has not yet been migrated to the shared replacement-port protocol.

The core preserves the four built-in operations' existing meanings. It also
advertises two extension encodings, requiring `operationWidth` of at least three
bits:

- `CacheBackingOperation.readThrough` (4) returns a cached block on a hit; on
  a miss it fetches and installs the backing block. The response is `hit` or
  `miss` according to the original lookup, and **both** carry the block data and
  metadata.
- `CacheBackingOperation.writeAllocate` (5) performs a masked update,
  fetching and installing the backing block on a miss. Its `hit` or `miss`
  response carries the pre-update block and metadata. The request's metadata
  replaces the line metadata, including when its mask is zero.

`CacheModelBackingStore` holds block data and opaque metadata; unwritten
addresses read as unknown. Initialize it explicitly where known values are
needed. Each replacement or invalidation still emits an eviction event, and the
model writes the complete evicted block and metadata to the backing store when
that event transfers, before changing the cache entry. It does this for every
eviction, without interpreting a dirty bit. With concurrent timing, fetches and
writebacks are immediate behavioral operations, not a model of backing-store
latency, errors, coherence or an external bus. Generated Verilog and SystemC
models start with the backing contents present when the cache was constructed.

#### Serialized timing

`CacheModel.serialized` reproduces the cycle timing of a `SerializedCache`
with a `backing` store and round-robin replacement: the same request
acceptance, token conflicts, data-array read latency (`dataReadLatency`),
eviction handshake, backing fetch latency (`backingReadLatency`) and response
cycles. Response and eviction payloads are defined while their valid is high.
It exports behavioral Verilog and four-state or two-state SystemC with the same
timing, and generated SystemVerilog for an enclosing design uses that
behavioral Verilog. Snapshots, `stateTransactions`, and portable JSON and
stream execution images are supported as with concurrent timing; images also
carry the controller registers, so a transaction in progress continues in
Dart, Verilog (`save_execution`/`load_execution`) or SystemC
(`portable_execution_image`/`restore_portable_execution_image`).

```dart
final model = CacheModel<Logic, Logic, Logic, Logic>.serialized(
  clk: clk, reset: reset, ports: [port], setCount: 16, waysPerSet: 4,
  backingStore: backingStore, dataReadLatency: 1, backingReadLatency: 2,
);
```

The [cache miter tests](../../test/memory/cache/cache_model_miter_test.dart)
compare it with `SerializedCache` cycle for cycle in Dart, Icarus Verilog and a
generated SystemC hierarchy.

#### Snapshots and native replay

The backing store implements `MemoryStateAccess`: `peek` distinguishes an absent
block from stored X, and `poke` replaces its data while preserving existing
metadata (or initializing metadata to X for a new block). Its detached
`snapshot` includes data and metadata. `load` validates the complete image
before overlaying or replacing the sparse state.

The cache provides raw `peek` and `poke` for resident blocks; `poke` requires no
outstanding transactions and rejects inserting into a full set. Its full
`snapshot` and `restore` include resident lines, backing storage, replacement
state, outstanding requests, their timing and responses, and eviction-offer
order. The same operations are exposed through `stateTransactions`. These images
do not capture external channel peers or reverse already transferred effects: a
caller restoring in-flight state must coordinate the rest of the simulation. The
default round-robin policy supports snapshots. A custom policy must implement
`SnapshotableCacheModelReplacement`; custom backing-store subclasses are
not yet supported by full cache snapshots. Unsupported configurations report
that capability explicitly.

For plain `Logic` payloads with the built-in round-robin policy and backing
store, `portableExecutionImage` and `restorePortableExecutionImage` exchange
versioned `RHCL_CACHE_EXEC_V2` JSON images between compatible Dart instances;
restore also accepts legacy V1 images. Cache cycle values larger than
JavaScript's safe integer range are encoded as decimal strings to preserve
their exact value. JSON remains the default. Select
`format: CacheExecutionImageFormat.stream` for `RHCL_CACHE_EXEC_V2`, the
whitespace-delimited format shared with generated Verilog and SystemC models;
Dart restore accepts either format.
These include resident lines, sparse backing data, replacement state, cycle,
outstanding transactions, responses and eviction-offer order. Calls require a
settled simulator tick boundary and matching known clock phase. External
channel peers, clocks and scheduled events are not captured and must be
coordinated by the caller. Structured payloads and custom policies or backing
stores are not supported by these formats.

The same supported configurations advertise both backend capabilities through
`ComponentModelProvider`. The exporters use an immutable elaborated description,
not the cache's live state. Initialize the exported model with an execution
image when its state should match an existing simulation:

```dart
final verilog = generateModelSystemVerilog(core, 'CacheModel')!;
final systemc = generateModelSystemC(core, 'CacheModel')!;
final image = core.portableExecutionImage(
  format: CacheExecutionImageFormat.stream,
);
```

Generated Verilog exposes `save_execution(path)` and `load_execution(path)`;
generated SystemC exposes `portable_execution_image()` and
`restore_portable_execution_image(text)`. They read and write V2 streams,
including stalled evictions, ordered responses, pending operations, and sparse
backing blocks. Imports validate the complete image before applying state.
The backend tests compare continued transactions and images across
Dart, Icarus Verilog and compiled SystemC, including SystemC-to-Verilog and
Verilog-to-SystemC replay. Wide addresses and four-state data are preserved;
stored Z bits normalize to X as in Dart.

Two-state SystemC export wraps the four-state model with
`generateTwoStateSystemCAdapter`, so the cache can be a leaf of a two-state
generated hierarchy. An idle response or eviction payload is a don't-care and
is driven as zero; an unknown bit in a valid payload is reported as an error.
Unsupported custom policies, backing stores or structured payloads
do not advertise backend capabilities. All backends require settled boundaries
and matching known clock phase; pause SystemC after its delta activity settles,
and call Verilog image tasks outside clock/input changes. External signals,
channel peers and scheduled events remain the caller's responsibility. Inactive
payload outputs are not execution state and must only be interpreted when valid.
Cycle and eligibility counters use nonnegative signed 64-bit values; overflow
reports an error rather than wrapping.

```dart
final backing = CacheModelBackingStore(
  addrWidth: 32, dataWidth: 128, metadataWidth: 2,
);
final core = CacheModel<Logic, Logic, Logic, Logic>(
  clk: clk, reset: reset, ports: [port],
  setCount: 16, waysPerSet: 4, maxOutstanding: 8,
  operationsPerCycle: 2, operationLatency: 1, backingStore: backing,
);
```

Reset cancels pending transactions and invalidates cache entries and replacement
state, but retains the backing store. It does **not** flush modified lines, so
callers must arrange any required flush before reset. Data and metadata retain
four-state bits, with stored Z normalized to X; an unknown update-mask bit
preserves a bit when both alternatives agree. Unknown reset or sampled handshake
controls, and unknown operation, address, or token at request acceptance, raise
`StateError` rather than silently choosing a transaction. The model does not
itself enforce coherence between multiple caches sharing a backing store.

### Protocol adapters

`CacheProtocolAdapter<Q, S, T, M, C, R>` exposes external request and response
channels and one transactional cache port. `Q` and `S` are protocol-specific;
the adapter consumes `Q`, supplies `S`, and drives/consumes the cache port. It
owns token allocation, request-to-response association, miss handling,
backing-store traffic, and any required reordering or protocol state. Multiple
cache ports or extra protocol channels can be exposed by a concrete adapter;
they are not implied by this minimal boundary. `CacheProtocolAdapterBuilder`
provides a corresponding typed construction boundary with
implementation-specific options, and returns both the RTL module and adapter
interface.

An adapter must check its peer's capabilities, channel dependency contracts, and
payload schemas before composition. It must hold outgoing requests and responses
stable when required, update its tracking state only on the relevant handshake,
and avoid reusing a token before the corresponding completion. If the external
protocol can return stale work after reset, the adapter must drain it or use an
epoch/other disambiguation before reusing identifiers.

`CacheTransactionAdapter` provides protocol-neutral transport for one cache port
using the same typed payloads on its external channels. It stages one request
and tracks up to `maxOutstanding` distinct tokens, including the staged request.
It forwards matched responses and evictions and exposes `duplicateRequest`,
`invalidResponse`, and `invalidEviction` diagnostics. Unmatched responses and
events are held rather than forwarded. The staged request retains its declared
payload structure, including array and enum fields. Matching is against
accepted external requests, so it assumes a compliant core never responds or
emits an event before
accepting the corresponding staged request. For example, using the `port` and
`core` above:

```dart
final requests = IrrevocableReadyValidInterface(port.requests.data.clone());
final responses = IrrevocableReadyValidInterface(port.responses.data.clone());
final evictions = IrrevocableReadyValidInterface(port.evictions.data.clone());
final adapter = CacheTransactionAdapter(
  clk: clk, reset: reset, requests: requests, responses: responses,
  evictions: evictions, cache: port, maxOutstanding: 2,
);
```

Connect the external request, response, and eviction channels to their
producer/consumers. This adapter does not implement a bus protocol, service
misses, issue backing-store traffic, or enforce durability. Use a separate
core such as `NonblockingCache` for miss handling. For
example, a frontend can submit token 1 and hold its request stable until
accepted. The adapter stages the request and prevents another request using
token 1 until the matching response transfers. Configure `maxOutstanding` for
the frontend's capacity, but respect the connected core's advertised capacity
too; the adapter does not increase the serialized core's capacity.

## Choosing an Implementation

`ParallelAssociativeMemory` is synthesizable flop-based storage with parallel
comparison of all valid entries. It is intended for small, highly ported
structures. Its indexed updates commit on the clock edge; enabled lookups are
combinational and observe the updated state after that edge.

The generic `ParallelAssociativeMemory<KeyType>` matches keys through typed
matcher ports and returns typed indexed side-read keys, using the memory's
`keySchema`: the first port declaring `KeyType`. Stored keys remain packed bits
so that reset and unknown updates are representable for every schema. Its
definition name need not encode the key schema. The main barrel retains the
deprecated packed form under the same name; `parallelAssociativeMemoryFunctor`
continues to build that form for its synthesizable binding. Import the generic
class with:

```dart
import 'package:rohd_hcl/rohd_hcl.dart' hide ParallelAssociativeMemory;
import 'package:rohd_hcl/memory/associative/parallel_associative_memory.dart';
```

`AssociativeMemory<KeyType>` and `SynchronousAssociativeMemory<KeyType>` take
the key schema as a type parameter, as `Memory<LogicType>` takes its word type.
A plain `AssociativeMemory` is an `AssociativeMemory<Logic>`, so existing
implementations and references are unchanged.

The abstract `AssociativeMemory` boundary describes fixed-timing raw ports: each
enabled lookup port accepts a request every cycle. A positive-latency
implementation uses `SynchronousAssociativeLookupPortInterface`, whose `valid`
marks the response cycle. That interface is a contract for other
implementations, not a pipelined mode of `ParallelAssociativeMemory`.
Use `SynchronousAssociativeLookupPortInterface<T>(schema, indexWidth: ...)`
to retain a typed key across this boundary. The published constructor taking
`keyWidth` remains available from the main barrel for packed keys but is
deprecated. Import the generic interface with:

```dart
import 'package:rohd_hcl/rohd_hcl.dart'
    hide SynchronousAssociativeLookupPortInterface;
import 'package:rohd_hcl/memory/associative/synchronous_associative_lookup_port_interface.dart';
```

### Other associative implementations

These implementations resolve the same `AssociativeMemoryFunctor` contract or
build a scheduled associative memory from a synchronous key store:

| Implementation | Use |
| --- | --- |
| `synchronousParallelAssociativeMemoryFunctor` | Parallel flop storage with a fixed positive lookup latency through `SynchronousAssociativeLookupPortInterface`. Lookup-after-update registers the request so that updates on that edge are visible; each lookup port still accepts one request per cycle. |
| `externalAssociativeMemoryFunctor`, `parallelSramAssociativeMemoryFunctor`, `hashedProbedAssociativeMemoryFunctor` | `ExternalAssociativeMemory` instantiates a macro supplied by the target flow, with explicit timing and a declared parallel or bounded hashed/probed search contract. |
| `synchronousAssociativeMemoryModelFunctor` | `SynchronousAssociativeMemoryModel`, a simulation-only module with the `SynchronousAssociativeLookupPortInterface` ports of the synchronous parallel memory, backed by the generic `AssociativeModel`. It exports SystemC and behavioral Verilog under its own port names, can be selected as a SystemC hierarchy leaf, and is compared with the RTL, Icarus Verilog and SystemC in the [associative miter tests](../../test/memory/associative/synchronous_associative_memory_model_miter_test.dart). |
| `SynchronousScanAssociativeMemory` | A deterministic full scan of a synchronous 1R1W key store; see below. |

### Bounded hash-table CAM reference

Use `HashTableCamModel` to model exact-key insertion into a table with a
bounded probe window. This is different from the indexed updates and parallel
lookup of `AssociativeModel`. `HashTableCamModel` starts at the unsigned key
modulo `entryCount` and tries at most `maximumProbeCount` consecutive slots,
wrapping at the end of the table. Keys are fixed-width, fully known
`LogicValue`s; an X/Z bit or a mismatched width is an error.

Insertion returns the new slot or the existing slot for a duplicate key.
When the window is full, it reports `probeLimitReached` without evicting
anything, even if a slot is free elsewhere. Lookup returns the slot index
or `null` on a miss. Removing a key frees its slot without moving other keys;
later lookups continue through that vacancy. Reset invalidates all slots.
This reference models placement and collision outcomes in Dart, not a
cycle-accurate or port-compatible substitute for an external CAM macro.

### Scheduled scan and invalidation cores

`SynchronousScanAssociativeMemory` stores keys in a `SynchronousMemoryFunctor`
backing selected explicitly or through `MemoryConfiguration`, and keeps entry
validity in flops so reset invalidates every entry without clearing the array.
A lookup scans entries in ascending order and returns a held
`AssociativeLookupResponse` after
`ScheduledAssociativeMemoryContract.maximumResponseLatency` cycles. Only one
lookup is outstanding, and an indexed `AssociativeUpdateRequest` has priority
over a simultaneous lookup.

`AssociativeInvalidator` turns an `AssociativeInvalidationRequest` entry mask
(or `invalidateAll`) into ascending indexed invalidations, then holds a
completion. An empty request completes without an update.

Both are protocol-neutral action cores. Each action is an offer accepted while
its `can` output is high (`canUpdate`, `canLookup`, `canLoad`), and the matching
`…Accepted` output reports acceptance. Held outputs remain stable until their
consume input. `KvCacheBlockTable` composes both cores directly.

Each consume input (`consumeResponse`, `advance`, `consumeCompletion`) is a
`StaticOrRuntimeParameter`. Give it a runtime action to have the output held
until that action. Omit it for a scheduled consumer: the output is then
presented for one cycle, and the core generates neither the input nor the
retention, so the scan memory has no separate response register. See
[scheduled and retained results](./protocol_composition.md#scheduled-and-retained-results).

`ReadyValidSynchronousScanAssociativeMemory` and `ReadyValidAssociativeInvalidator`
are their ready/valid shells. The invalidator's update stream feeds an
associative memory's update port; see
[memory cores and their shells](protocol_composition.md#memory-cores-and-their-shells).

## Port-Compatible Associative Behavioral Model

`ParallelAssociativeMemoryModel` is a port-compatible simulation
implementation of `ParallelAssociativeMemory`, selected with
`parallelAssociativeMemoryModelFunctor`. It supports combinational lookup,
validity tracking, multiple indexed side reads and edge-sampled multiport
updates with either RTL priority. It uses shared sparse storage and starts
unknown until synchronous reset. An unknown reset on a rising edge sets all
entries unknown in both RTL and this model. Invalid clock transitions poison
state in ROHD RTL, Dart, behavioral Verilog, and four-state SystemC. Synthesized
Verilog edge sensitivity differs (for example, `1` to `X` does not trigger a
positive edge).
Use known clock transitions for cross-backend equivalence. Native execution
snapshots and `stateTransactions` capture stored keys, validity, and reset
history; restore at a settled simulation boundary and coordinate external
signals separately.

The [behavioral exporters](behavioral_models.md#the-behavioral-model-capability)
can use this model as a hierarchy leaf or emit it standalone. The model replaces
only tag storage, not cache control. Settle inputs before clock edges;
same-timestamp races are not portable.

The parallel model also supports portable **storage images**, distinct from
execution snapshots:

- Dart: `portableStorageImage()` and `restorePortableStorageImage(text)`.
- SystemC: `portable_storage_image()` and `restore_portable_storage_image(text)`.
- Behavioral Verilog: hierarchical `save_storage(path)` and `load_storage(path)`
  simulation tasks.

The text format starts with `RHCL_ASSOC_STORAGE_V1 <key-width> <entry-count>`,
then one `<valid> <key>` line per index, in ascending order. Values are
exact-width binary `0`, `1`, or `x`; stored `Z` is normalized to `X`. Readers
accept uppercase `X` and validate the entire image and geometry before replacing
storage. Storage images can move between models with matching key width and
entry count, but replay also requires compatible lookup/update policies.

Storage images contain neither execution state nor SystemC's two-state
reset-policy bookkeeping. Restoring unknown storage into a two-state SystemC
model may therefore report unknown outputs according to its existing boundary
policy.

Portable **execution images** include the storage image, clock phase, and
whether reset has been sampled, including the bookkeeping used by SystemC's
`zeroUntilReset` policy:

- Dart: `portableExecutionImage()` and `restorePortableExecutionImage(text)`.
- SystemC: `portable_execution_image()` and
  `restore_portable_execution_image(text)`.
- Behavioral Verilog: `save_execution(path)` and `load_execution(path)`.

The header contains a versioned identity encoding the complete port geometry,
validity tracking, match selection, and collision policy, followed by the
known clock phase and reset-history bit. The header is followed by the storage
image above. The receiving model must have the same identity and current clock
phase; malformed or incompatible images are rejected before state is changed.
If a native Dart snapshot from a different associative model did not include
parallel reset history, a sampled reset is required before portable execution
export.

Take and restore either image at a settled boundary without concurrent signal
updates or clock edges. Dart calls must be between simulator ticks, and SystemC
execution-image calls require a paused simulator. Future events need not be
drained, but the caller must coordinate external inputs, clocks, scheduled
events, and listeners; these images do not capture them and restoration is not
atomic to signal observers. The parallel model has no internal pending lookup
or update pipeline. The images do not contain cache controller or FIFO state.

Keys and port indices may be wider than 64 bits. Use a width-preserving
`LogicValue` (for example, `LogicValue.ofBigInt`) for wide keys. Entry indices
refer to the finite configured entry count; high index bits are checked before
an index is converted to a host integer. Directed regressions exercise wide keys
and indices, collisions, duplicate selection, invalid high-bit aliases, unknown
bits, and snapshot replay.

## Clock-Stepped Software Reference

`AssociativeModel` is a standalone software reference model, not an
`AssociativeMemory` module or a drop-in ROHD port implementation. Construct it
with an `AssociativeMemoryRequest` and call `step` once per modeled clock edge,
passing one lookup and update per configured port. A null request represents a
disabled port. Zero-latency requests complete on that call; positive latencies
count subsequent calls. Lookup-before/after-update policy refers to updates
*committing* on the same step. Returned lists contain either the completion for
each lookup port or null.

The model supports exact and masked four-state key matching, multiple
lookup/update ports, index-priority selection, update collision policies,
duplicate-key policy, and configurable lookup and update latency. A
context-qualified request requires an explicit pure, stateless
`AssociativeModelMatcher`. Undefined lookup/update behavior is rejected. Keys
and validity preserve X and normalize stored Z to X. The software API uses
integer update indices and null/enabled requests; it does not model uncertain
enable or index signals. Under the disallow-duplicates policy, any potentially
duplicate unknown keys are conservatively rejected. Exact and masked comparisons
return a definite mismatch if any compared bit is known to differ, even when
other bits are unknown. This matches Verilog logical equality and is shared by
the RTL matcher and Dart and SystemC models.

`entry`, `peek`, `poke`, `writeEntry`, `snapshot`, and `load` provide raw
indexed state access. Raw writes and loads require pending updates to drain.
`snapshotExecution`, `restoreExecution`, and `stateTransactions` also capture
pending lookups, pending updates, and the step counter. Reset clears entries and
cancels pending operations when clear-validity reset is configured. External
clients and their state are not part of an execution image.

`generateSystemC` exports a clock-stepped SystemC module, discoverable through
`generateModelSystemC`. It samples all requests on rising clock edges,
including zero-latency lookups; it is **not** a combinational replacement for
`ParallelAssociativeMemory`. Its ports have the names in the model description:
four-state scalar ports use `sc_logic`, and key, index, mask, and match-vector
ports use `sc_lv`, including one-bit vectors. Two-state ports use `bool`,
`sc_uint`, or `sc_biguint`. An output `valid` qualifies each sampled
lookup result. The generated `snapshot()`/`restore()` methods include pending
work, outputs, and clock-edge bookkeeping; external signals and events must be
coordinated separately.

`generateModelSystemVerilog` emits an equivalent clock-stepped behavioral
SystemVerilog module with the same port names; unknown enables, invalid indices
and duplicate violations stop simulation with `$fatal`.

The SystemC exporter supports exact or masked matching, synchronous or
asynchronous reset, duplicate-key enforcement, and four-state or two-state
ports. Under duplicate disallow, pending updates are checked before accepting
new work, including potentially equal unknown keys. Unknown enables and invalid
indices are reported as SystemC errors. Two-state outputs report unknown values
according to the selected unknown-output policy. Context-qualified custom
matchers are explicitly rejected rather than silently substituted. For a
whole-cache SystemC model, use the [concurrent behavioral cache](#concurrent-behavioral-cache).

## Ports and Typed Keys

- An `AssociativeUpdatePortInterface` supplies `en`, `index`, `key`, and
  `entryValid`. An enabled update writes the key and validity at the chosen
  index; setting `entryValid` low invalidates that entry.
- An `AssociativeLookupPortInterface` supplies `en` and `key`, and receives
  `hit` and `index`. The index is zero on a miss. An optional `matchVector` has
  one bit per entry.
- `TypedAssociativeUpdatePortInterface<T>` and
  `TypedAssociativeLookupPortInterface<T>` retain a key schema through clones
  and module ports. The corresponding positive-latency lookup is
  `SynchronousAssociativeLookupPortInterface<T>` from its direct import above.
  Drive the port's cloned key, not the schema object.

The old `keyWidth:` update and lookup constructors are deprecated. Pass
`Logic(width: keyWidth)` to the corresponding typed constructor to keep a
packed key. The base interface types remain supported. For packed callbacks,
replace `AssociativeKeyComparator` with `TypedAssociativeKeyComparator<Logic>`
and `AssociativeMatchPreference` with `TypedAssociativeMatchPreference<Logic>`.

All ports must have matching key and index widths; the index must represent
every entry, and at least one lookup port is required. Declared structured
layouts and enum mappings must be compatible, including typed-array dimensions
and codecs. The parallel implementation compares packed key bits, not
domain-specific numeric values.
When registering individual interface groups, key compatibility is checked
only when the group containing `key` is selected.

## Parallel Memory Example

This example permits duplicate keys, chooses the lowest matching index, returns
all matches, and makes the highest-numbered update port win if multiple ports
update the same entry. Use the [generic `ParallelAssociativeMemory` import](#choosing-an-implementation).

```dart
final update =
    TypedAssociativeUpdatePortInterface(Logic(width: 8), indexWidth: 2);
final lookup = TypedAssociativeLookupPortInterface(
    Logic(width: 8), indexWidth: 2, matchEntryCount: 4);

final memory = ParallelAssociativeMemory<Logic>(
  clk: clk,
  reset: reset,
  updatePorts: [update],
  lookupPorts: [lookup],
  entryCount: 4,
  enableValidTracking: true,
  contract: const AssociativeMemoryContract(
    lookupLatency: 0,
    updateLatency: 0,
    duplicateKeyPolicy: AssociativeDuplicateKeyPolicy.allow,
    matchSelection: AssociativeMatchSelection.lowestIndex,
    resultShape: AssociativeResultShape.matchVectorAndSelectedIndex,
    lookupUpdatePolicy: AssociativeLookupUpdatePolicy.lookupAfterUpdate,
    updateCollisionPolicy: AssociativeUpdateCollisionPolicy.highestPortWins,
    resetBehavior: AssociativeMemoryResetBehavior.clearValidity,
    implementationKind: AssociativeMemoryImplementationKind.synthesizable,
  ),
);
```

Drive the update and lookup inputs on these caller-owned ports. For example, to
store a key, assert `update.en` and `update.entryValid` with `update.index` and
`update.key` before the sampling edge. Assert `lookup.en` and drive `lookup.key`
to search. When lookup is disabled, `hit`, `index`, and the match vector are
zero. `memory.validCount`, `memory.full`, and `memory.empty` are available only
when `enableValidTracking` is true.

For structured keys, replace the packed schemas with
`TypedAssociativeUpdatePortInterface<YourKey>(schema, indexWidth: 2)` and
`TypedAssociativeLookupPortInterface<YourKey>(schema, indexWidth: 2,
matchEntryCount: 4)`. Both ports clone the schema; wire or drive their `key`
fields. If requesting a match vector, every lookup port must have
`matchEntryCount` equal to `entryCount`.

### Supported Contract

The parallel implementation requires zero lookup and update latency, duplicate
keys allowed, lookup-after-update, synchronous reset that clears validity, and a
synthesizable implementation kind. It supports lowest- or highest-index match
selection, either result shape, and lowest- or highest-port-wins collision
resolution. It does not enforce key uniqueness, reject colliding updates
dynamically, or provide an asynchronous reset. Incompatible contracts are
rejected during construction.

Its default matcher uses four-state logical equality. Unknown key bits can
therefore make a match result unknown; this is not case equality. Z bits
entering stored keys or validity are converted to X. An uncertain update affects
only entries compatible with the known index bits.

## Selecting an Implementation

`AssociativeMemoryRequest` describes the desired shape and semantics.
`AssociativeMemoryCapabilities` declares what an implementation supports,
including timing, selection, update precedence, reset, and optional state
operations. `AssociativeMemoryFunctor.resolve(request)` validates a request
against those capabilities and returns an `AssociativeMemoryBinding` with the
effective contract. Inspect that contract before composing any timing or
adaptation logic, then call `binding.instantiate(...)` once with matching ports.

`parallelAssociativeMemoryFunctor` is the supplied parallel-flop functor. Its
callable form resolves and instantiates an exact request; it rejects a resolved
timing or semantic difference rather than silently adapting it. Set
`requiresValidityMask: true` when invoking the functor to request the
`AssociativeValidityMaskProvider` output. The parallel implementation also
enables its valid-count, full, and empty outputs when this mask is requested.

For indexed inspection, supply an `AssociativeIndexedSideReadRequest` to either
the parallel constructor or the functor's callable form. When resolving a
binding separately, set `requiresIndexedSideRead` on the request and pass a
matching side-read request to `instantiate`. The resulting memory implements
`AssociativeIndexedSideReadProvider`; its `sideReadResponse` contains the packed
key and stored validity. The read is combinational and observes the old state
before an update edge and the new state after it. An out-of-range index returns
zero key and invalid; an index containing X or Z returns X for both fields.
Stored keys retain their packed representation even when invalid. For multiple
independently indexed reads, set `indexedSideReadCount` and pass matching
`sideReadRequests`. A custom functor binds one or more such requests through its
optional `buildMultipleSideReads` callback. Its original `build` callback
retains its existing signature. The older `requiresIndexedSideRead`
capability-only request can still be resolved and instantiated without passing a
side-read port; in that case the implementation and caller are responsible for
arranging the read themselves. A single bound side read requires an
`AssociativeIndexedSideReadProvider`; multiple bound side reads require an
`AssociativeMultiIndexedSideReadProvider`. The builder must connect each
supplied index to its corresponding response.

For a typed key, call `memory.typedSideReadResponse(lookup.key)` or
`memory.typedSideReadResponses(lookup.key)` before building the surrounding
module. These return connected `TypedAssociativeIndexedSideReadResponse` views
whose `key` retains the supplied type. The schema must be compatible with every
declared lookup and update key, including compatible parent-renamed clones;
an explicitly packed `Logic` can be used as a bridge. An empty set of reads
gives `null` or an empty list, respectively;
a memory without a side-read provider throws `StateError`. The existing
providers retain their packed responses for compatibility, but
`AssociativeIndexedSideReadResponse` is deprecated.

## Replacement Policies

Replacement is separate from associative storage. When `enableValidTracking` is
true, `ParallelAssociativeMemory.validMask` exposes one validity bit per entry.
Connect it to a `RoundRobinReplacement` or `TreePseudoLruReplacement`, together
with an eligibility mask. Both prefer invalid eligible entries before evicting
valid ones. Round robin supports any positive entry count; tree pseudo-LRU
supports one entry or a power of two and approximates, rather than exactly
tracks, least-recent use.

For a four-entry allocation table, keep validity and eligibility in the
controller and ask the policy for a candidate:

```dart
final allocation = ReplacementAllocationInterface(4);
final policy = RoundRobinReplacement(
  clk: clk, reset: reset,
  validMask: validMask, eligibleMask: eligibleMask,
  accesses: [], allocations: [allocation], entryCount: 4,
);
// Drive allocation.en and allocation.commit; consume allocation.valid,
// allocation.index and allocation.evict.
```

For example, if entry 0 is invalid and eligible, an enabled allocation can
select it without eviction. Commit on the accepting edge after reserving the
selected entry; if it is valid, first handle the old entry's data.

Each `ReplacementAccessInterface` reports an accessed index. Each
`ReplacementAllocationInterface` requests a candidate with `en` and receives
`valid`, `index`, and `evict`. The caller asserts `commit` only when the
allocation and any required eviction can actually be accepted. A valid selection
without a commit does not update replacement state. `invalidAccess` reports an
enabled out-of-range access, and `invalidCommit` reports a commit without a
valid selection.

Access ports are processed in order, followed by deferred commits and then
allocation ports in order. Earlier valid selections reserve their entries from
later allocation ports in the same cycle, even without a commit; only committed
allocations update policy state. The caller must commit the selected index on
the sampling edge. Selection is combinational and is not held stable across
cycles if accesses, validity, eligibility, or other commits change; a stalling
cache must reserve or revalidate its victim. Reset is synchronous. The RTL
policies do not expose policy-state snapshot and restore; the behavioral policy
supports them as described above.

The indexed side read exposes the stored key and validity, not associated
payload data. An eviction controller must also retrieve that data before
committing its replacement.

### Tree pseudo-LRU in software

`TreePseudoLru` is the integer form of the same recursive tree. A node covering
entries `[start, end)` splits at the midpoint, with children `2 * node + 1`
and `2 * node + 2`. `touch(state, index)` walks one root-to-leaf path, setting
each node's bit when the index is in its left half. `select(state, candidates)`
descends the same path, testing each half of the candidate mask for any
candidate: a set bit prefers the right half when it has one, and a clear bit
prefers the left half when it has one. Both take time proportional to the tree
depth and produce the same state and selections as `TreePseudoLruReplacement`.

`ReplacementPolicyModel` uses this formulation, and an equivalent integer form
of round robin, whenever its state and inputs are known and entries fit in a
native integer mask (63 bits on the VM, 31 on the web). Unknown values, or
larger policies, use four-state evaluation with the same results.

## Matching and Selection Without Storage

`AssociativeMatcher<T>` compares a query with a list of keys under a valid
mask, returning `matchVector`, `hit`, and `multipleMatches`. Its default
comparator uses logical equality; a custom comparator must return one bit per
entry. The flat `AssociativeMatcher` is deprecated.
`AssociativeMatchSelector<T>` selects a match, exposing `valid`,
`selectedIndex`, and `selectedOneHot`. It retains the selection value type for
the default lower-value comparison and custom preference callbacks. All values
must have the same declared payload shape. Both typed components accept
constant-containing structures with driveable clones, even when widened to
`Logic`. A custom comparison should use a
distinct `selectionName` to distinguish its generated module definition and
return one bit. It is evaluated for every entry, including before a match has
been found. Initially the selected index and value bits are zero, except enum
leaves without a zero encoding use their lowest encoding. Equal preferences
under the default lower-value comparison retain the earlier matching entry.
The deprecated `AssociativeMatchSelector` retains flattened value ports and,
without selection values, selects the lowest matching index by default.

```dart
import 'package:rohd_hcl/rohd_hcl.dart'
    hide AssociativeMatcher, AssociativeMatchSelector;
import 'package:rohd_hcl/memory/associative/associative_matcher.dart';
import 'package:rohd_hcl/memory/associative/associative_match_selector.dart';

final matcher = AssociativeMatcher(
    query: query, storedKeys: keys, validMask: validMask);
final selector = AssociativeMatchSelector(
    matchVector: matcher.matchVector, selectionValues: priorities);
final selected = selector.selectedIndex;
```

For lowest-index selection, supply a constant priority equal to each entry's
index, with one value per entry and a common width.

These are combinational building blocks: neither owns key storage nor performs
clocked updates. Give custom comparison and selection functions distinct
`comparisonName` and `selectionName` values when their generated logic differs,
so module definition identities remain distinct.

## Migrating From Legacy CAM

Use [the `CaseAssociativeMemory` migration example](#migrating-deprecated-hcl-cam)
to preserve legacy matching and precedence. Choose `ParallelAssociativeMemory`
only if you want its enable-gated lookup and logical equality. For an existing
`TagInterface` call site, see the [legacy port notes](memory.md#legacy-cam).
