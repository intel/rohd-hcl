## Unreleased

- Raised the minimum supported ROHD version to 0.7.8.
- Added an inferable multi-port synchronous SRAM backing with a sparse model and explicit reporting of same-address write collisions. Native 2RW macros can use the same mapping API and a generated wrapper that adapts Verilog pin names and polarity and supplies logical read validity.
- Added Dart logical contents access for flat and depth/width-tiled synchronous RAM models. Snapshot and restore preserve sparse four-state contents across different tilings without including the read pipeline.
- Added three more mapping functors: `replicated` serves any number of read ports from copies of a memory, `multiWritten` serves any number of write ports from one copy per port and a live value table, and `maskAdapted` serves masked writes on a macro whose mask segments are finer or that has no mask. A request now states its `maskSegmentWidths` and capabilities their required `maskSegmentWidth`, so a mask mismatch is refused when the request is resolved.
- Added `AutomaticMemoryMapper`, which chooses among `MemoryMacroOption`s the implementation and mappings that serve each request at the lowest cost. A technology supplies each option's `instanceCost`; the default is the number of stored bits. Its `functor` can be the `sramFunctor` of a `MemoryConfiguration`, and `plan(request)` reports the choice. See [choosing a mapping automatically](doc/components/sram_mapping.md#choosing-a-mapping-automatically).
- Added access promises and port limits to the synchronous-memory contract. A request carries a `SynchronousMemoryAccess` (`exclusive`, `atMost`, `distinctBanks`), capabilities declare `maximumConcurrentReads`, `maximumConcurrentWrites` and `maximumConcurrentAccesses`, and a request that could exceed them is refused with the reason. `externalSinglePortRamFunctor` binds a single-port macro, `banked` builds a memory with more ports than its banks, and `withAccessPromise` states a promise for a client that does not. A memory that relies on a promise drops a violating write, returns X for a violating read and reports the violation, identically in the mapped memory and its model. See [access promises and port limits](doc/components/sram_mapping.md#access-promises-and-port-limits).
- `BankedSynchronousMemory` gains `SynchronousMemoryBankMapping.highAddressBits` for contiguous banks, `independentReadWritePorts` so that a read and a write to one bank do not compete, and `outputStages` after the read-data selection. Each bank now receives a row address no wider than its depth, a configured backing is checked against one bank instead of the whole memory, and ports share a bank's port when the backing accepts only one of a kind. `BankAddressMapper`, `MemoryBankAdmission` and `SynchronousMemoryBankTopology` support the new mapping; the topology also reports bank depths and row address width, and admission accepts conflict groups. `BankedMemoryLayout` exposes the same mapping as `MemoryBankingPolicy.highAddressBits`.
- A synchronous-memory implementation serves one bank unless its capabilities declare otherwise, so a flat implementation now refuses a request for several banks instead of ignoring it. Declare `maximumBankCount` for an implementation that banks internally.
- `MemoryAccessViolationReporter` and `SynchronousRamModel` export SystemC. The RAM model's four-state SystemC matches Dart and generated Verilog with unknown enables, addresses, masks, data and reset; a SystemC hierarchy selects the reporter as a behavioral leaf.
- Added mapping functors on `SynchronousMemoryFunctor` that build a requested memory from a restricted one while preserving the client's contract: `depthTiled` (contiguous tiles selected by high address bits, with narrowed tile addresses and a short last tile), `widthTiled` (bit slices with divided masks), `outputRegistered` (response stages counted in the advertised latency) and `accessChecked` (error and X for an access at or above the entry count). A request the restricted functor cannot honor is refused with its reason. See [mapping a memory onto restricted macros](doc/components/sram_mapping.md#mapping-a-memory-onto-restricted-macros).
- Every `SynchronousMemoryFunctor` has a `simulationModel` with the same limits and contract, and `MemoryConfiguration(backing: MemoryBacking.model, sramFunctor: ...)` now selects it instead of the unrestricted sparse model, so a model-backed design accepts and refuses the same requests as its SRAM binding. A model backing without an `sramFunctor` is unchanged. Custom functors can supply their own `simulationModel`.
- Added `SynchronousRamModel`, a simulation model of a RAM contract: `undefined` and `noChange` collisions, bits that read X until written with words kept through reset, and X for reads of unused addresses. Dart simulation, generated Verilog and its four-state SystemC model agree, including X values; a two-state SystemC hierarchy can use the model as a behavioral leaf. Added `MemoryAccessViolationReporter` for reporting accesses that break a restriction.
- `SynchronousMemoryBinding.restrictions` and `describe()` list the rules a client must respect; an implementation and its model report the same list.
- Added `ApbAddressDecoder` for one APB4 requester and disjoint byte-address windows, with wait-state forwarding and error completion on a decode miss.

### RTL generation

- Fixed tensor untiler SystemVerilog generation to avoid packed-array slice assignments that Verilator 5.020 reports as a combinational loop.
- Register-file write cases explicitly retain storage for disabled or out-of-range writes, eliminating Verilator `CASEINCOMPLETE` warnings in register files and composed FIFOs without changing write behavior.
- Generated module names now favor hardware configuration and payload widths over encoded schemas. For example, `ReadyValidRegister_W32` can be reused across differently named stages. Payload compatibility checks and public port names are unchanged; see [naming generated modules](doc/components/payload_schemas.md#naming-generated-modules).
- For tensor RTL names, use `InferenceTensorTile.definitionLayoutLabel`. The deprecated `tensorTileStreamShapeIdentity` retains its previous output for callers that need to recognize legacy names.
- Fixed SystemVerilog reset assignments for enum-containing registers in `condFlop`, clock-controlled signals and staged cache requests.
- Components no longer put their instance name into internal signal names or child instance names, so identically configured instances with different names share one generated definition. For example, `RegisterFile`'s internal `rf_read_0_value` is now `read_0_value`, and a child formerly named `<name>_core` is now `core`. Waveform scripts and hierarchical references that use the old names need updating.

### Error control

- Added grouped parity, Hsiao SECDED, CRC, BCH, Reed-Solomon, LDPC, and protected synchronous memory. See the [error-control guide](doc/components/ecc.md) and [protected-memory guide](doc/components/memory.md#protected-synchronous-memory).
- ECC receivers and ready/valid adapters preserve declared payloads and expose status through module ports. Typed lane arrays, storage LDPC soft reads, and protected-memory ports and requests are supported alongside packed inputs.
- LDPC decoder functors preserve typed soft-sample arrays and decoded-message schemas with `buildTyped`; packed callers remain supported. Array dimensions must match the code and sample width, not just the total bit count.
- Protocol-neutral typed BCH and LDPC engines have plain names and support scheduled or retained results; their `ReadyValid` shells attach transport separately, and LDPC engine functors preserve typed sample and message schemas. See [codec engines and transport](doc/components/ecc.md#engines-and-transport).
- Reduced BCH and Reed-Solomon combinational depth by using balanced parity, syndrome, and root evaluation logic; code formats and cycle timing are unchanged.
- Reduce exhaustive Hamming test assertion overhead without changing wired circuits, seeds or error patterns, and skip setup for five more Icarus-only LDPC cases when the tool is unavailable.

### Memory and storage

- A `RegisterFile` and its model with the default pessimistic four-state policy now ignore a write whose enable, address or mask is unknown, or whose mask is all zero, as SystemVerilog does, instead of making every entry it could select X; the model reports the ignored write through `onInvalidWrite`. A known write address selects its entry directly, so flop-backed register files no longer compare the address against every entry. The bitwise policy keeps the previous behavior.
- A flop-backed `RegisterFile` with the default pessimistic four-state policy selects each read entry with one case on the address instead of comparing the address against every entry, since a read at an unknown address returns X; reads, writes and four-state results are unchanged, and simulation of designs with deep register files is much faster. The bitwise policy, which keeps the bits on which candidate entries agree, still compares every entry.
- Stored-value and address matching in memories, caches and associative lookups compares whole words with one reduction instead of one comparison per bit, so simulation evaluates far fewer gates; four-state results are unchanged.
- A synchronous memory resolved through a default `MemoryConfiguration` is now a `LogicalSynchronousMemory`: it simulates as a sparse model of the whole memory, and its implementation is chosen when output is generated. `dumpSystemVerilog` emits a synthesizable inferable array in place of elaborated flops, and a configured `sramFunctor` is elaborated only by `MemoryService.generateSystemVerilog()`. A `MemoryService` selects the `MemoryOutputView` (`synthesizable`, `inferred` or `model`) for every memory in a built design, generates model-based SystemC, and snapshots and restores all contents by instance name. Select `MemoryBacking.flop` or `MemoryBacking.sram` to elaborate the implementation at construction as before. An enabled read of an unused address of the default memory now returns X instead of zero. Build one with the new `configuredSynchronousMemory`; the [quick start](doc/components/memory.md#quick-start) and the [memory example](example/memory_example.dart) show the steps.
- The default memory enforces its contract in simulation. A `SynchronousRamAccessChecker` reports an enabled access to an unused address, an access that breaks the request's `SynchronousMemoryAccess` promise, and simultaneous writes to one word when the implementation declares the new `SynchronousMemoryCapabilities.distinctWriteAddresses`; violating writes are dropped and the reads of a cycle that breaks a promise return X. The inferred RAM, the native two-port macro and `multiWritten` declare that capability, and a binding's `restrictions` list it. `SynchronousRamModel` accepts the same rules. See [contract enforcement](doc/components/memory.md#contract-enforcement).
- Synchronous memories can be read on a separate clock. `configuredSynchronousMemory`, `SynchronousMemoryFunctor.call` and `SynchronousMemoryBinding.instantiate` take `readClk` and `readReset`, and a `SynchronousMemoryRequest` states `separateReadClock`. The clocks need no relation, so the collision policy must be `SynchronousRamReadUnderWrite.undefined` and an access promise cannot relate reads to writes. `SynchronousRamModel`, the default memory with its inferable array and model, `SynchronousRegisterFile`, the sparse model backing, and a 1R1W macro support it, with `separateClocks: true` for the wrapper interface (`write_clk` and `read_clk` ports) or `Sram1R1WPins` that name separate clock pins, as do `depthTiled`, `widthTiled`, `maskAdapted`, `outputRegistered`, `withAccessPromise` and the automatic mapper over them; other implementations refuse the request through `SynchronousMemoryCapabilities.supportsSeparateReadClock`. In simulation a read sampled while a write to its word is enabled returns X in the written bits, and reads and writes are checked on their own clocks. See [a separate read clock](doc/components/memory.md#a-separate-read-clock).
- `AsyncFifo` and `ReadyValidAsyncFifo` can hold their payload in a two-clock synchronous memory, such as SRAM macros, instead of flops: configure an SRAM with separate read and write clocks in the `MemoryConfigurationScope`, name one in `memoryConfiguration`, or give a `storageReadLatency`. The interface is unchanged; words reach `readData` `storageReadLatency + 1` read-clock cycles later and a slot is freed when its word is taken. A FIFO keeps its flops and timing with no SRAM in scope, or one that has a single clock or cannot hold the payload. It warns when more than 20,000 payload bits stay in flops because the SRAM in scope cannot hold them. See [SRAM-backed storage](doc/components/async_fifo.md#sram-backed-storage).
- `synchronousRegisterFileFunctor`, `inferredSynchronousRamFunctor` and `synchronousMemoryModelFunctor` now also accept a request that leaves a read/write collision `undefined`. Flops return the stored word; the models return X in the written bits.
- `RegisterFileModelConfiguration` and `MemoryModel.registerFile` take a uniform power-on `initialValue` without a per-entry list.
- Added an inferable multi-port synchronous SRAM backing that simulates as a sparse model, with explicit reporting of same-address write collisions. Native 2RW macros can use the same mapping API and a generated wrapper that adapts Verilog pin names and polarity and supplies logical read validity.
- Added mapping functors on `SynchronousMemoryFunctor` that build a requested memory from a restricted one while preserving the client's contract: `depthTiled` (contiguous tiles selected by high address bits, with narrowed tile addresses and a short last tile), `widthTiled` (bit slices with divided masks), `outputRegistered` (response stages counted in the advertised latency) and `accessChecked` (error and X for an access at or above the entry count). A request the restricted functor cannot honor is refused with its reason. See [mapping a memory onto restricted macros](doc/components/sram_mapping.md#mapping-a-memory-onto-restricted-macros).
- Added three more mapping functors: `replicated` serves any number of read ports from copies of a memory, `multiWritten` serves any number of write ports from one copy per port and a live value table, and `maskAdapted` serves masked writes on a macro whose mask segments are finer or that has no mask. A request now states its `maskSegmentWidths` and capabilities their required `maskSegmentWidth`, so a mask mismatch is refused when the request is resolved.
- Added `AutomaticMemoryMapper`, which chooses among `MemoryMacroOption`s the implementation and mappings that serve each request at the lowest cost. A technology supplies each option's `instanceCost`; the default is the number of stored bits. Its `functor` can be the `sramFunctor` of a `MemoryConfiguration`, and `plan(request)` reports the choice. See [choosing a mapping automatically](doc/components/sram_mapping.md#choosing-a-mapping-automatically).
- Added access promises and port limits to the synchronous-memory contract. A request carries a `SynchronousMemoryAccess` (`exclusive`, `atMost`, `distinctBanks`), capabilities declare `maximumConcurrentReads`, `maximumConcurrentWrites` and `maximumConcurrentAccesses`, and a request that could exceed them is refused with the reason. `externalSinglePortRamFunctor` binds a single-port macro, `banked` builds a memory with more ports than its banks, and `withAccessPromise` states a promise for a client that does not. A memory that relies on a promise drops a violating write, returns X for a violating read and reports the violation, identically in the mapped memory and its model. See [access promises and port limits](doc/components/sram_mapping.md#access-promises-and-port-limits).
- `BankedSynchronousMemory` gains `SynchronousMemoryBankMapping.highAddressBits` for contiguous banks, `independentReadWritePorts` so that a read and a write to one bank do not compete, and `outputStages` after the read-data selection. Each bank now receives a row address no wider than its depth, a configured backing is checked against one bank instead of the whole memory, and ports share a bank's port when the backing accepts only one of a kind. `BankAddressMapper`, `MemoryBankAdmission` and `SynchronousMemoryBankTopology` support the new mapping; the topology also reports bank depths and row address width, and admission accepts conflict groups. `BankedMemoryLayout` exposes the same mapping as `MemoryBankingPolicy.highAddressBits`.
- A synchronous-memory implementation serves one bank unless its capabilities declare otherwise, so a flat implementation now refuses a request for several banks instead of ignoring it. Declare `maximumBankCount` for an implementation that banks internally.
- `SynchronousMemoryBinding.restrictions` and `describe()` list the rules a client must respect; an implementation and its model report the same list.
- Every `SynchronousMemoryFunctor` has a `simulationModel` with the same limits and contract, and `MemoryConfiguration(backing: MemoryBacking.model, sramFunctor: ...)` now selects it instead of the unrestricted sparse model, so a model-backed design accepts and refuses the same requests as its SRAM binding. A model backing without an `sramFunctor` is unchanged. Custom functors can supply their own `simulationModel`.
- Added `SynchronousRamModel`, a simulation model of a RAM contract: `undefined` and `noChange` collisions, bits that read X until written with words kept through reset, and X for reads of unused addresses. Dart simulation, generated Verilog and its four-state SystemC model agree, including X values; a two-state SystemC hierarchy can use the model as a behavioral leaf. Added `MemoryAccessViolationReporter` for reporting accesses that break a restriction.
- `MemoryAccessViolationReporter` and `SynchronousRamModel` export SystemC. The RAM model's four-state SystemC matches Dart and generated Verilog with unknown enables, addresses, masks, data and reset; a SystemC hierarchy selects the reporter as a behavioral leaf.
- Added Dart logical contents access for flat and depth/width-tiled synchronous RAM models. Snapshot and restore preserve sparse four-state contents across different tilings without including the read pipeline.
- Added segmented masked writes to inferred SRAM arrays and optional masked external 1R1W SRAM bindings.
- Model-backed multi-port and true dual-port memories now connect actual addressed ports instead of elaborating a bank per entry. Dart, behavioral Verilog, and SystemC models use hash-backed sparse overrides and implicit reset baselines; behavioral Verilog uses growable Icarus-compatible dynamic arrays rather than depth-sized storage or reset epochs. Uncertain addressed writes retain symbolic regions instead of enumerating possible destinations. Sparse associative matching visits stored items rather than configured depth, and exact-key software tables use hash indexes. Masks, collision policies, read pipelines, and four-state behavior are preserved; see [simulation storage complexity](doc/components/memory_models.md#simulation-storage-complexity).
- Added experimental `ReadThroughCache` for one tracked read miss at a time; its optional whole-cache `invalidate` preserves outstanding response accounting without reinstalling old data. See [blocking read-through cache](doc/components/associative_memory.md#blocking-read-through-cache).
- Added `SubwordAccess` for combinational little-endian byte masks, store alignment, and signed or unsigned extraction from memory beats. See [memory access composition](doc/components/memory.md#memory-access-composition).
- Clarified uncertain-write warnings to explain unknown X/Z address or control bits and initialization checks; memory tests now assert expected diagnostics and avoid pre-reset writes from uninitialized control flops.
- Memory configuration names are consistent: `entryCount` for addressable entries, `addrWidth` for address widths, `...Ports` for port lists, and `memoryConfiguration` for backing selection. Released `numEntries`, `addressWidth`, `updates`/`lookups` and `MultiPortCache` `lookups`/`fills` names are deprecated forwards; see the [deprecation plan](DEPRECATION_PLAN.md#memory-configuration-names). `SharedStorageQueue` selects its model through `memoryConfiguration` instead of a separate implementation enum and scope.
- Restored the standard `if`-based asynchronous CSR reset synthesis template while preserving X/Z reset poisoning, write priority, and synchronous reset behavior.
- Added synchronous-read contracts with explicit response validity, a flop-backed `SynchronousRegisterFile`, and banked, multi-port, true dual-port, read-only and external memories. Implementations are selected through `SynchronousMemoryFunctor`, `MemoryConfiguration`, or a scoped `MemoryConfigurationScope`; see the [memory guide](doc/components/memory.md#synchronous-memories).
- Every memory, cache, allocator and CSR binding resolves its backing the same way: an explicit `memoryConfiguration` (or implementation functor) wins, otherwise the active `MemoryConfigurationScope` selects flops, a software model, or an external SRAM. Combinational-read storage, such as FIFO payloads and register files, keeps its built-in flops under an SRAM scope. `SynchronousReadOnlyMemory` uses an external wrapper when given `externalDefinitionName`. See [scoped defaults](doc/components/behavioral_models.md#explicit-selection-versus-scoped-defaults).
- Synchronous memories, memory write requests, the write bypass, the port arbiter, cache sidecars, head metadata caches, tapped delay lines, scan-core keys and synchronous parallel associative keys preserve a declared word schema; create typed ports with the `.typed` constructors. Word and address widths come from the ports or schemas rather than separate arguments, and payloads that share storage or selection are checked pairwise at construction: same-width structures with different fields are rejected and a plain `Logic` port is a packed bridge. See [typed words](doc/components/memory.md#typed-words).
- Added `BankAddressMapper` for flat-address bank and row coordinates, matching `SynchronousMemoryBankTopology`. `MemoryBankAdmission` and `BankedSynchronousMemory` share it, so an out-of-range address in a non-power-of-two banked memory maps to its arithmetic bank and row instead of to bank zero, row zero.
- Added memory access composition for raw responses that cannot be backpressured: `OutstandingRequestLimiter` on the protocol-neutral `InFlightWindowCore`, `MemoryReadResponseBuffer`, `SingleEntryMemoryReadResponseBuffer`, `ReadResponseTracker<T>`, `ReadyValidMemoryPortArbiter`, and `IndexedMemoryWriteBypass`.
- Added `InOrderWriteCoalescingBuffer` and its `ReadyValidInOrderWriteCoalescingBuffer` shell for typed byte-masked writes. The core retains first-allocation order and uses the existing masked-write merger; the shell holds a stalled head even if `drainEnable` is withdrawn. See [in-order write coalescing](doc/components/memory.md#in-order-write-coalescing).
- Added the `IndexAllocator` action contract with `TagRelease` events, a memory-backed linked `MemoryIndexAllocator`, and a pipelined `FreeIndexQueue`. `ReadyValidMemoryIndexAllocator` and `ReadyValidFreeIndexQueue` are their ready/valid shells and implement `ReadyValidIndexAllocator`; `ReadyValidMemoryPortArbiter` likewise wraps `MemoryPortArbiter`.
- Added `TappedDelayLine`, `SlidingWindow`, `CircularWindowPayloadMemory`, `HeadMetadataCache`, and `SetAssociativeCacheSidecars`. `HeadMetadataCache` stores a caller-defined entry (by default a `HeadMetadataEntry`) in a configurable register file; `SetAssociativeCacheSidecars` takes update, lookup and invalidate offers with layout-sized request structures, returns a typed `lookupResult`, and can keep tags and payloads in configurable register files while validity stays in flops.
- `AssociativeMemory` and `SynchronousAssociativeMemory` take a key schema type parameter, defaulting to `Logic`, and expose `keySchema`. A generic `ParallelAssociativeMemory<KeyType>` is available from `package:rohd_hcl/memory/associative/parallel_associative_memory.dart`; it matches through typed matcher ports and returns typed side-read keys. The barrel `ParallelAssociativeMemory` is deprecated and remains the synthesizable implementation built by the released functor.
- Added the fixed-latency `synchronousParallelAssociativeMemoryFunctor` and external associative-memory macro bindings.
- Added protocol-neutral action cores: `SynchronousScanAssociativeMemory` for a deterministic scan of a synchronous key store, `AssociativeInvalidator` for ordered bulk invalidation, and `KvCacheBlockTable` for a paged KV-cache logical-to-physical block table, with the ready/valid shells `ReadyValidSynchronousScanAssociativeMemory`, `ReadyValidAssociativeInvalidator`, and `ReadyValidKvCacheBlockTable`. See [scheduled scan and invalidation cores](doc/components/associative_memory.md#scheduled-scan-and-invalidation-cores) and the [KV-cache block table](doc/components/memory.md#paged-kv-cache-block-table).
- A memory core keeps the plain name and its shell is named for its protocol, so every ready/valid shell is `ReadyValidX` over a core `X`. The shells attach each boundary with `ReadyValidIngressAttachmentPolicy` or `ReadyValidEgressAttachmentPolicy`, which take `coreGatesAccept` and `coreGatesTransfer` for a core that qualifies its own action. See [memory cores and their shells](doc/components/protocol_composition.md#memory-cores-and-their-shells).
- The action that consumes a memory core's result is a `StaticOrRuntimeParameter`: `consumeResponses` of `MemoryPortArbiter`, `consumeResponse` of `SynchronousScanAssociativeMemory`, `advance` and `consumeCompletion` of `AssociativeInvalidator`, and `consumeResult` and `consumeInvalidationCompletion` of `KvCacheBlockTable`. A runtime action holds the result until it is taken, as before. Omitting the control, or fixing it true, generates the core for a scheduled consumer with no such input and no retention: the arbiter builds no response buffer or reservation for that client, and the scan memory no response register. An attachment policy supplies the control through `transferControl`, and the affected Confapp configurators offer it as `Retain Results`. See [scheduled and retained results](doc/components/protocol_composition.md#scheduled-and-retained-results).
- `ProtectedPartialWritePolicy` is a memory contract so that synchronous memories can state their protected partial-write behavior.

### Caches

- Added experimental `ReadyValidWriteBackCache` and its protocol-neutral core `WriteBackCache`: a set-associative write-back cache of words between a ready/valid client and a slower ready/valid store. Cached reads and all writes are answered in the following cycle, a missing word is read from the store, changed words are written back on replacement and in the background, hits can be served during a read miss, and `idle` reports when the store holds every accepted write. See [write-back cache](doc/components/associative_memory.md#write-back-cache).
- Added `WriteBackCacheModel`, a cycle-equivalent software model of `WriteBackCache` built from `SetAssociativeCacheSidecarModel`. A model backing selects it in place of the hardware, with behavioral Verilog and SystemC forms; `behavioralControl: false` keeps the hardware control around model storage. See the [write-back cache model](doc/components/associative_memory.md#write-back-cache-model).
- Added `ClockedSoftwareModel` and `runClockedSoftwareModel`, the contract and simulator adapter that `SharedStorageQueueModel` and `WriteBackCacheModel` share. See [composing software models](doc/components/behavioral_models.md#composing-software-models).
- `SetAssociativeCacheSidecars` accepts an optional `slotReadRequest` and reports that slot's validity, tag and payload on `slotContents`, so a caller that owns replacement can read a victim by position. `SetAssociativeCacheSidecarModel.read` models it. No port is added when it is omitted.
- Added `NonblockingCache` with hit-under-miss service, tagged refills, ordered per-line replay, masked write allocation, and backpressured eviction events. The default resident data array is one-cycle inferred SRAM; `registerFileArray` reads small flop arrays in the tag-probe cycle and `synchronousRegisterFileArray` provides pipelined flops. RTL and models honor the selected latency. See [the nonblocking transactional cache](doc/components/associative_memory.md#nonblocking-transactional-cache).
- Added `CacheRefillPorts` and `CacheMissRefillTable` for coalesced, tagged backing reads with out-of-order returns and model-backed refill storage. See [tagged backing reads and refills](doc/components/associative_memory.md#tagged-backing-reads-and-refills).
- `CacheModel` now keeps cycle counters in `BigInt` and uses versioned JSON V2 images for exact signed-64-bit cycle values across Dart and JavaScript; V1 images remain readable.
- `SerializedCache` accepts an optional `backing` store through `CacheBackingPorts` and `CacheBackingLine`. With it, every accepted eviction writes back, and the cache implements the `CacheBackingOperation` read-through and write-allocate extensions. See [the serialized cache](doc/components/associative_memory.md#transactional-cache-composition-contracts).
- `CacheModel` exports behavioral Verilog and four-state or two-state SystemC, with portable execution images shared by Dart, Verilog and SystemC. Generated models start with the backing contents present when the cache was constructed, generated SystemVerilog for an enclosing design uses the behavioral Verilog as the cache's definition, and the cache can be a leaf of a two-state generated SystemC hierarchy.
- Added `CacheModel.serialized`, which reproduces the cycle timing of `SerializedCache` with a backing store, including data-array and backing read latencies, in Dart, behavioral Verilog and SystemC, with snapshots and execution images that continue a transaction in progress across backends. It is compared with the RTL cycle for cycle. See [serialized timing](doc/components/associative_memory.md#serialized-timing).
- The concurrent `CacheModel` is compared with `SerializedCache` at the transaction level: random multi-port workloads with backpressure must produce the same per-port ordered responses and evictions, including read-through, write-allocate, and resident and backing contents.

### Behavioral models

- Aligned four-state memory models across Dart, behavioral SystemVerilog, and behavioral SystemC: uncertain write addresses leave rows ruled out by known bits unchanged, and associative invalidation treats a known tag mismatch as a definite non-match even when other bits are X or Z.
- Sparse associative invalidation preserves implicit rows outside the set selected by a partially unknown write address, without scanning the full address space.
- Fixed behavioral memory, associative-memory and serialized-cache Verilog compatibility with Icarus 11.
- Added `HashTableCamModel` as a Dart reference for bounded linear probing, with stable slot indices and explicit insertion failure without eviction.
- Every memory model with behavioral Verilog emits it as its module definition, so generated SystemVerilog of an enclosing design simulates the model; this includes model-backed `CsrTop`, CSR blocks, `ParallelAssociativeMemoryModel` and the scheduler model, which previously threw. Added behavioral Verilog for `ReplacementPolicyModel`, and behavioral Verilog and SystemC for model-backed `CaseAssociativeMemory`, `AssociativeInvalidateMemory` and `SharedStorageQueue`. The FIFO SystemC model gains two-state ports, and the two-state SystemC adapter waits for the first reset edge to settle before reporting unknown outputs. Four-way miters compare each model with its RTL in Dart, Icarus and SystemC.
- Model discovery, export and implementation-selection APIs now use consistent model terminology. The released CSR and cache enum strings, deprecated factory identities, and model instance defaults are retained for existing consumers.
- Extended `MemoryModel` with latency-aligned synchronous read validity, configurable clear-or-retain reset behavior, configurable invalid-write handling, a finite synchronous configuration (`synchronousMemoryModelFunctor`), behavioral Verilog for finite register-file and synchronous configurations, two-state SystemC ports, dynamic reset values, optional power-on `initialValues` for register files, and portable sparse storage and execution images.
- `SparseMemoryStorage` retains its defaults: uncertain-address writes mark affected bits unknown, while `invalidWrite()` clears storage. An explicit `setAffectedBitsToX`, `clearAll`, or `ignore` policy applies to both paths.
- Fixed a register-file `MemoryModel` inside a generated design producing a module whose read outputs were undriven; it now emits its behavioral Verilog as the module definition.
- Added implementation-independent `CsrBlockBinding` and `CsrBlockModel` with frontdoor and selected hardware backdoors, behavioral Verilog for CSR models, and portable CSR state.
- Added behavioral Verilog, SystemC and image support for the parallel associative memory. Added the simulation-only `synchronousAssociativeMemoryModelFunctor`, whose `SynchronousAssociativeMemoryModel` is backed by the generic `AssociativeModel`; that model also exports behavioral Verilog.
- Added opt-in model-backed payload storage for `Fifo`, `AsyncFifo`, and `FifoCoreFunctor`, with behavioral Verilog and SystemC exports and execution snapshot and replay. The built-in FIFO models preserve X/Z payloads across backends; default flop-backed storage and control are unchanged. See [FIFO software-backed storage](doc/components/fifo.md#software-backed-storage).
- Model-backed multi-port, true dual-port, banked and read-only memories, head metadata caches, cache sidecars, the KV-cache block table, the index allocators and the associative memories are cross-validated against their RTL forms in Dart, Icarus and a SystemC hierarchy.
- Added the transaction-level `IndexAllocatorModel`, which reuses indices in FIFO order, and `SetAssociativeCacheSidecarModel`, with `lookup`; both are compared with their RTL under random workloads.
- Added `generateTwoStateSystemCAdapter`, which wraps a four-state SystemC model with two-state ports, treating idle ready/valid payloads as don't-cares.
- Register files retain the 0.3.5 defaults for stored Z and ambiguous reads and masks. Set `fourStatePolicy: RegisterFileFourStatePolicy.bitwise` on the RTL and model to preserve raw X/Z and merge ambiguous choices bit by bit; behavioral Verilog and SystemC use the same policy.
- Parallel next-state banks retain raw X/Z with the built-in register-file model, matching the direct flop implementation.
- Added `tool/memory_benchmark.dart` and `tool/synchronous_memory_benchmark.dart` for RTL-versus-model runtime and memory comparisons, with a [recorded benchmark report](doc/benchmarks/memory_backends.md).

### Ready/valid and credit transport

- Fixed `ReadyValidBufferedResponseRetirement` stalling when an early reply matched the order queue's invalid payload. `TaggedCompletionBuffer` and its ready/valid shell accept an optional `selectEnable` to suppress new offers without dropping a stalled beat.
- Fixed `ReadyValidFramedResourceOwner` retracting irrevocable stalled beats on cancellation; the shell now retains cancellation until the offered beat transfers, without changing the action core's cancellation behavior.
- `ReadyValidVirtualChannelRouter` attaches the framed action core directly at its revocable internal boundary, preserving destructive cancellation without dequeuing blocked input beats.
- Fixed `ReadyValidTagTranslator` changing a stalled compact tag when a lower tag returns and losing cancellations during unrelated or non-final responses.
- `ReadyValidAtomicCommitBoundary` now exposes ready-then-valid output contracts and rejects valid-dependent commit and effect consumers; ingress storage and registered egress compositions remain supported.
- `ReadyValidMetadataAdapter` optionally filters input payloads with a named predicate, consuming nonmatches even when the downstream is stalled.
- Deprecated `TensorTileMulticastCore` in favor of the protocol-neutral `TensorTileMulticast`; both names have the same runtime type and RTL. The formerly internal ready/valid shell is now `ReadyValidTensorTileMulticast`; see the [deprecation plan](DEPRECATION_PLAN.md#tensor-tile-multicast-naming).
- Added `CreditCarrySaveMultiplier` with typed operand pairs and separate operand-buffer and downstream-product credits; operand credits return on dispatch.
- Extracted protocol-neutral action cores from ready/valid components: `CountedQueue`, `StorageQueue`, `QueueBank`, `RamLifo`, `FramedResourceOwner`, `RecoveryBarrier`, and `TokenBucket`. A parent drives each core's one-bit actions and reads its conditions and offers; `ReadyValidCountedQueue`, `ReadyValidStorageQueue`, `ReadyValidQueueBank`, `ReadyValidRamLifo`, `ReadyValidFramedResourceOwner`, `ReadyValidRecoveryBarrier`, and `ReadyValidTokenBucket` are shells over them with unchanged ports, definition names and timing. See [cores and their shells](doc/components/protocol_composition.md#transport-cores-and-their-shells).
- Added `CreditIngressAttachmentPolicy` and `CreditEgressAttachmentPolicy` beside the ready/valid attachments, so a core can be attached to a credited boundary; the guide shows the `StorageQueue` core under credit attachments.
- Added credit transport: `CreditInterface` and `MultiPoolCreditInterface` with a `CreditContract` for provisioned capacity and same-cycle policy, `CreditCounter`, `CountedCreditCounter`, `ModuloCreditTracker`, `CreditReturnCoalescer`, `MultiPoolCreditAdmissionController`, and `CreditFifo` on the existing FIFO core. See the [credit guide](doc/components/credit.md).
- Added credit and ready/valid conversion: `ReadyValidToCreditAdapter`, `CreditToReadyValidAdapter`, the multi-pool and shared-pool adapters, `ReadyValidCreditGate`, `ReadyValidMultiPoolCreditGate`, and `RoundRobinSharedPoolAdapter`; a custom grant generator requires a stable `grantGeneratorName`.
- Added credited and mixed-protocol routing on `PolicyMuxCore` and `SelectiveForkCore`: `CreditPolicyMux`, `CreditRoundRobinMux`, `CreditSelectiveFork`, and their ready/valid-to-credit and credit-to-ready/valid forms. A selective fork returns upstream capacity only after every selected destination completes.
- Added credit clock-domain crossings: `CreditAsyncFifoBridge`, `MultiPoolCreditAsyncFifoBridge`, `SharedPoolCreditAsyncFifoBridge`, and `GrayCumulativeCreditCdc`.
- Added ready/valid routing: `ReadyValidPolicyMux`, `ReadyValidPriorityMux`, `ReadyValidRoundRobinMux`, `ReadyValidFrameLockingRoundRobinMux`, `ReadyValidDemux`, `ReadyValidBroadcastFork`, `ReadyValidSelectiveFork`, `ReadyValidJoin`, `ReadyValidSwitch`, `ReadyValidFrameSwitch`, and `ReadyValidCrossbar`, with `BipartiteArbiter`, `GroupedBipartiteArbiter`, `IterativeBipartiteArbiter`, and `OrderedBipartiteCapacityArbiter`.
- Added ready/valid buffering and storage: `ReadyValidSkidBuffer`, `ReadyValidRegisterSlice`, `ReadyValidAsyncFifo`, `ReadyValidSynchronousPrefetchedCountedQueue`, `ReadyValidThermometerPopFifo`, `CompactedLaneRetentionBuffer`, `Lifo`, and `ReadyValidLifo`.
- Added ready/valid adaptation and control: `ReadyValidMetadataAdapter` and `ReadyValidBufferedMetadataAdapter` (each requires a stable `transformName`), ready-only and valid-only adapters, `ValidOnlyDelay`, `ReadyValidOutstandingWindow` and `ReadyValidQuiesceGate` on `InFlightWindowCore`, `ReadyValidOrderedChannelGate`, and `RecoveryParticipantBoundary`. See [quiescing and recovery](doc/components/ready_valid.md#quiescing-and-recovery).
- Added `ReadyValidCarrySaveMultiplier`, a ready/valid shell over the carry-save multiplier.
- Added the `MaskedLanes` and `CompactedLanes` payloads beside `Frame` and `CountedFrame`, and the `TransactionStartPredicate` and `TransactionCompletionPredicate` types.
- Fixed `ReadyValidRamLifo` accepting a push after a pop's refill read had returned but before the new top was loaded, which made later pops return a stale entry.
- Ready/valid and credit components validate declared payload schemas across the endpoints that share storage or selection; a plain `Logic` endpoint remains a packed bridge.

### Dataflow and tagged flow

- Added a [dataflow pipeline guide](doc/components/dataflow.md) and worked examples for wrapping fixed-latency compute, sizing credited links, and retiring out-of-order replies.
- Added `ReadyValidTaggedJoin` to reserve and match typed operands from independently reordered branches. The [tagged flow guide](doc/components/tagged_flow.md#joining-independently-reordered-branches) covers reservation and cancellation and links to a runnable example of retirement within each client.
- Added a [runnable tag saturation example](doc/components/tagged_flow.md#example-progress-under-tag-saturation) comparing direct feedback with a one-slot buffer that allows completed work to release its tag before the next iteration launches.
- Added dataflow layout components: `PackedLanePacker` and `PackedLaneUnpacker` for typed lane arrays, `StaticPermutation`, `SelectablePermutation`, `TypedSelectablePermutation`, `BlockInterleaver`, and the combinational `LaneCompactor`. See the [layout and framing guide](doc/components/layout.md).
- Added scheduled dataflow engines whose parent drives explicit actions: `ScheduledPermutationEngine`, `ScheduledLaneCompactor`, `ScheduledCountedLaneWindow`, `ScheduledFramedLaneAligner`, `ScheduledFrameUnpacker`, `ScheduledTypedFramePacker`, `ScheduledFragmenterEngine`, and `ScheduledReassemblerEngine`, with the ready/valid shells `ReadyValidBlockInterleaver`, `ReadyValidLaneCompactor`, `ReadyValidFramedLaneCompactor`, `ReadyValidCountedLaneWindow`, `ReadyValidFramedOffsetCountedLaneAligner`, `ReadyValidFramePacker`, `ReadyValidFrameUnpacker`, `ReadyValidTypedFramePacker`, `ReadyValidFragmenter`, and `ReadyValidReassembler`. Each shell attaches its boundaries with the ready/valid attachment policies; fragment and reassembly generators require a stable `generatorName`.
- Added `ScheduledSerializerCore` and `ScheduledDeserializerCore` with their functors, and the shells `ReadyValidSerializer`, `ReadyValidDeserializer`, `CreditSerializer`, `CreditDeserializer`, `ReadyValidToCreditSerializer`, `ReadyValidToCreditDeserializer`, `CreditToReadyValidSerializer`, and `CreditToReadyValidDeserializer`. A credited frame input returns its credit when the frame's last element transfers. See [serialization](doc/components/serialization.md).
- Isolate serializer timing configurations with fresh inputs and clocks so later cases do not also simulate earlier circuits, preserving both input-flop variants and timing checks.
- Added `MinimumAndSecondMinimum`.
- Fixed-amount rotations are now built from `StaticPermutation` wiring, retaining modulo wrap and released definition names. The rotate extensions also accept a `StaticOrRuntimeControl<int>` amount.
- Added tagged-flow components for operations that are in flight together; see the [tagged flow guide](doc/components/tagged_flow.md). Allocation: `ReadyValidIndexPool`, `ReadyValidMultiIndexPool`, `ReadyValidPrefetchedIndexPool`, `ReadyValidBankedIndexPool`, `ReadyValidTagAllocator`, `ReadyValidLaneTagAllocator`, `ReadyValidMultiResourceAllocationBoundary`, `MultiPoolLaneAllocationPlan`, and `ReadyValidTagTranslator`. Completion and retirement: `ReadyValidTaggedCompletionBuffer`, `ReadyValidMultiTaggedCompletionTable`, `ReadyValidRetirementSelector`, `ReadyValidMultiRetirementSelector`, `ReadyValidOrderWindowRetirementAdapter`, `ReadyValidGroupedCompletionTracker`, `ReadyValidCompletionIdentityValidator`, `ReadyValidAtomicCommitBoundary`, `PreciseCommitEffectGate`, `PreciseStoreCommitBoundary`, `ReadyValidResponseRetirementGate`, and `ReadyValidBufferedResponseRetirement`.
- Added tagged ordering and scheduling: `ReadyValidRewindableOrderWindow`, `AtomicDispatchCoordinator`, `ReadyValidIssueQueue`, `ReadyValidMultiIssueQueue`, `DependencyTracker`, `ProducerDependencyMatrix`, `AgeMatrixTracker`, `MultiAgeMatrixTracker`, `AgeMatrixSelector`, `WrappingAgeSelector`, `WrappingAgeMask`, `ResourceClassifier`, `ResourceSelectionEncoder`, `ReadyValidResourceClassifier`, `ReadyValidResourceTracker`, and `ReadyValidCompressedRetirementSelector`.
- Added tagged memory ordering: `ReadyValidConservativeLoadStoreQueue`, `ReadyValidExternallyAllocatedLoadStoreState`, `LoadStoreQueuePolicy`, `ReadyValidLoadStoreIssueBoundary`, `MemoryAddressMatcher`, `StoreForwardSelector`, `ByteMaskedStoreForwarder`, `OlderStoreMaskTracker`, `MemoryViolationDetector`, `StoreSetPredictor`, `ReadyValidTaggedReplayBuffer`, and the `OutOfOrderMemoryTransportBoundary`, `OutOfOrderMemoryRecoveryEpochGuard`, and `OutOfOrderMemoryReplayReferenceRelease` refill components.
- Added tagged recovery and state: `RenameMap`, `RenameCheckpointBank`, `ReadyValidRenameUndoLog`, `SpeculationTagManager`, `ReadyValidRecoverySequencer`, `ReadyValidRecoveryContextLatch`, `PhasedRecoveryCoordinator`, `RecoveryParticipantAcknowledgmentBoundary`, `IndexedRecoveryEventDecorator`, `TagGenerationTracker`, `MultiTagGenerationTracker`, `GenerationTaggedReferenceValidator`, the generational observation bridges, `TaggedLifecycleTracker`, `ReadyValidMultiLifecycleTracker`, `ReadyValidMultiMetadataTable`, `Scoreboard`, `ReadyValidMultiScoreboard`, and `ReadyValidPhysicalRegisterState`.
- Added protocol-neutral action cores beneath the tagged ready/valid shells, so a scheduled parent or another protocol can drive the same mechanism: `MultiIndexPool`, `PrefetchedIndexPool`, `BankedIndexPool`, `SharedMultiQueueCore`, `TaggedCompletionBuffer`, `GroupedCompletionTracker`, `RetirementSelector`, `MultiRetirementSelector`, `RewindableOrderWindow`, `MultiIssueQueue`, `TaggedReplayBuffer`, `ConservativeLoadStoreQueue`, `ExternallyAllocatedLoadStoreState`, `RenameUndoLog`, `MultiMetadataTable`, `MultiScoreboard`, and `PhysicalRegisterState`. A core takes an action only while its condition is high, and a consumer that takes every result can omit the consuming action of `TaggedCompletionBuffer`, `SharedMultiQueueCore`, and `PhysicalRegisterState` to generate no retention. See [cores and shells](doc/components/tagged_flow.md#cores-and-shells) and [tagging over a transport](doc/components/protocol_composition.md#tagging-over-a-transport).
- `ReadyValidTaggedCompletionBuffer` holds a stalled completion until it transfers; a cancellation of that tag waits for the transfer and then purges the remaining beats, so neither its output `valid` nor its cancellation `ready` depends on the consumer's `ready`.
- Added shared-capacity queues `ReadyValidSharedMultiQueue`, `ReadyValidCachedHeadSharedMultiQueue`, and `ReadyValidSynchronousCachedHeadSharedMultiQueue` behind `SharedMultiQueueFunctor` and `ParallelHeadSharedMultiQueueFunctor`, with `SharedMultiQueueModel`, and `ReadyValidFifoIdTracker` for duplicate-aware ID presence over a thermometer-pop FIFO.
- Added direct-indexed tagged state: `CombinationalTaggedStateTable`, `TaggedStateTable` on a replaceable synchronous memory, `CombinationalMissStatusTable`, `MissStatusTable`, `MissStatusTableController`, and `ReferenceCountedAssociativeTable`, with their software models and logical state images.
- Tagged index pools, completion, metadata, lifecycle and scoreboard tables, rename and checkpoint banks, the order window, and scheduling state accept an optional `storageImplementation`; selecting `registerFileModelFunctor` moves only that storage into a simulation model. See [model-backed control state](doc/components/behavioral_models.md#model-backed-control-state).
- Grouped completion updates without live groups leave state unchanged, prefix retirement zero-pads inactive lanes and holds detached offers until reset, and the physical-register shell exports its registered busy bitmap.
- Fixed load/store state for asymmetric tag widths and late mutations at release. The conservative queue protects a stalled issue and prevents updates or commits to the old occupant from mutating a same-edge replacement.
- Shared multi-queue variants and the atomic commit boundary block new admissions during flush; index-pool withdrawal affects retained offers without preventing capture of fresh offers that stall.
- `ReadyValidRegisterSlice` backpressures new inputs during flush. Opt in to the same behavior on `ReadyValidQueue` with `blockIngressOnFlush: true`; its default flush-edge transfers are unchanged. An already presented output can still transfer before remaining entries are discarded.
- Prefetched bank identities distinguish release-buffer depths. Custom issue selectors, resource classifiers, store predicates, physical-state callbacks, and atomic commit effects or replay keys require distinct policy identities where they affect generated hardware.
- Ready/valid and credit serializers and deserializers validate every routed payload, including unpacked output lanes. Tagged forwarding, associative lookups, and physical-register writeback and wakeup paths reject incompatible equal-width schemas while preserving intentional packed bridges.

### Confapp

- Added catalog examples and source links for LIFO, associative memory, ready/valid buffering and routing, and the multi-pool credit gate. The flow-control examples are grouped under storage, ready-valid, and credit; the round-robin configurator exposes advancement and retention policies, and the sidebar preserves BCH and LDPC capitalization.
- Added Confapp configurators for the banked, true dual-port and read-only memories, `BankAddressMapper`, the access and allocation components and the scan, invalidation and KV-cache components (each with an action-core or ready/valid `Boundary` choice), and the tapped delay line. `ConfiguratorBoundary` generalizes `InferenceConfiguratorBoundary`, which is now an alias.
- Added Confapp configurators for the storage queue, queue bank, counted queue, RAM-backed stack, framed resource owner, recovery barrier, and token bucket, each with a `Boundary` choice between the action core and its ready/valid shell.
- Added Confapp configurators for 32 dataflow layout, tagged-flow, associative matching, tagged-state, and miss-status components, grouped under the `layout`, `tagged-allocation`, `tagged-completion`, `tagged-memory`, `tagged-recovery`, `tagged-scheduling`, `tagged-state`, `associative`, and `miss-status` subcategories, with bundled source navigation.
- The CSR Example configurator supports a variable register list with per-register addresses, widths, access rules, reset values, and frontdoor/backdoor permissions. Unset widths display the inherited frontdoor width, and explicit widths must be positive.
- The unreleased associative-memory configurator choice is now `synchronousScan`; saved pre-release configurations using `AssociativeMemoryArchitecture.sramScan` must update that serialized value.
- Improved configurator component documentation links and bundled source assets.
- Decoupled `confapp` from the root Pub workspace so standalone `dart pub get` and `dart test` work at the repository root without Flutter; `confapp/pubspec.yaml` now overrides `rohd_hcl` to `..` and resolves independently with `flutter pub get`.
- Generate the Confapp module source map locally instead of tracking it in Git.
- Confapp dependency configuration, asset generation, web launching, and testing use shared Dart entry points under `confapp/tool/` on Windows, Linux, and macOS. The old Bash entry points are removed; the web launcher still accepts `debug`, `release`, or `wasm`.
- Reuse configurator test circuits for standalone and nested RTL generation and avoid repeated registry construction, retaining the existing configuration and synthesis checks.
- Restored the optional YAML configuration tab after the output format icons. Apply & Generate and Open YAML validate settings, refresh the knobs, and regenerate the enabled outputs. Save YAML validates the draft without applying it.
- The configuration panel links to the selected component's Markdown guide or its family guide. Code viewers use the available output-pane width and scroll horizontally only for longer lines.

### Build and CI

- Made Icarus, Verilator and SystemC optional for local tests while requiring them in CI.
- The shared Dart root test launcher replaces the Bash runner, caches native-tool probes with quiet optional skips, and prepares SystemC before running tests when it is required.
- Added macOS Homebrew SystemC support for native HCL tests, including a temporary vector bridge for ROHD 0.7.6.
- Local repository checks and Confapp source analysis now use the same Dart commands on Windows, Linux, and macOS.
- Moved benchmark tools to `tool/benchmarks/` and grouped environment tests and native simulator helpers under `test/environment/`.
- CI checks Confapp tooling on Linux, macOS, and Windows. Confapp browser tests remain optional when Chrome is unavailable locally and required in CI.

### Tests

- Added a synchronous-memory implementation matrix that replays one stimulus against flops, the sparse and whole-memory models, mapped and lazily generated macros, their models and the inferred RAM, in Dart, Icarus and SystemC, for a multi-port memory and for one whose depth and width its macros do not divide. See the [verification matrix](doc/components/behavioral_models.md#synchronous-memory-implementations).
- Separated the attention example's Dart/RTL test from optional Icarus compilation, allowed longer RTL-generation time under suite load, and quieted expected AMBA BFM diagnostics in tests.
- Skip expensive compile-only inference, storage LDPC, miss-status and scan-associative setup when Icarus is unavailable; reuse compiled policy-test fixtures while retaining fresh-process isolation, assertions and all environment cases.
- Fixed the CSR matrix's Yosys availability check so the suite loads when the optional synthesis tool is absent, while reporting broken tool installations as errors.
- Added a deprecated `SimCompare` test shim temporarily while awaiting equivalent ROHD Icarus support.
- Arithmetic sweeps reuse circuits and reference results without reducing coverage. Partial-product evaluation reads the live rows without adding hardware on each call.
- Batched runtime narrowing checks in Icarus and removed a redundant Dart launch from the memory benchmark test while retaining the same configurations and native backends.
- Wide cache scheduler SystemC models compile a loop over conflicting grants rather than generating a statement for each request pair, preserving priority and X/Z handling.
- Replay the exhaustive explicit-J comparison and packed memory miters from Icarus stimulus tables, and reuse the low-overhead Verilator build path for unpacked lanes.

### AMBA and ready/valid verification

- Implemented AXI5 credited AR/AW/W/R/B BFMs over shared `CreditFlowControl` views and VF accounting, with independent resource planes, shared-credit selection, per-beat packet metadata, reset reprovisioning, and credit-aware monitors and trackers.
- Added an opt-in AXI5 transaction checker for ordinary ready-based and credited bursts, covering response dependencies before acceptance, burst geometry and byte strobes, response codes, `LAST`, resource-plane ordering, and `IDUNQ`.
- AXI5 read BFMs preserve per-beat responses and reassemble interleaved bursts by read ID. R and B BFMs retain the full two-bit busy level while preserving the original Boolean API.
- Added an opt-in AXI5 channel checker for reset and stalled offers, `PENDING` lead time, resource-plane selection, and credit timing, reusing ROHD-VF checkers. AXI5 channel drivers now hold `VALID` low through the reset-release edge.
- Added `checkAxi5PinConfiguration` for opt-in static validation of ordinary AXI5 and AXI5-Lite pin widths, directions, transport options, and cross-channel properties without changing legacy interface defaults.
- Credited AXI5 channels use one plane by default (`CRDT` without `RP`); R and B require one plane, and shared credits require multiple AR, AW, or W planes. Ready/valid remains the default transport, and existing packet constructors remain available.
- The AXI5 AR/AW/W/R/B/AC/CR drivers retain `toggleLinkUtilization()` as a deprecated forward to `linkUtilizationEnabled`; see the [deprecation plan](DEPRECATION_PLAN.md#axi5-bfm).
- Added direct AXI5 and AXI5-Lite endpoint compatibility checks and a two-sided scoreboard checking beat preservation across transparent paths, including per-ID response and per-plane request order. See [AXI5 validation](doc/components/amba/axi.md#comparing-both-sides-of-an-axi5-path).
- AXI5 packet capture and replay preserve full-width addresses, USER values, and write strobes as `BigInt`. Existing integer constructors remain available; deprecated integer getters reject values they cannot represent.
- Added APB2–APB5 named constructors with revision-specific pins and directions, preserving the legacy constructor. APB BFMs handle fixed-length and whole-word links, and complete packets on the accepting clock edge.
- Added opt-in APB5 odd byte-parity check pins, synthesizable `ApbParityGenerator` and `ApbParityChecker` over grouped parity, automatic BFM and hardware-completer generation, and sampled compliance diagnostics with fault-injection and generated-RTL tests. Existing APB and grouped-parity defaults are unchanged; see [APB5 parity](doc/components/amba/apb.md#apb5-parity).
- Strengthened the AXI4 and AXI4-Lite read/write checkers to count accepted transfers, allow W before AW, and detect premature responses, stalled payload changes, invalid framing, and AXI4 burst and byte-lane violations. AXI4 and AXI5 share burst address arithmetic.
- Added sampled AXI4-Stream and AXI5-Stream checks for stalls, reset, byte qualifiers, and wake-up, plus opt-in continuous-packet rules. Stream BFMs complete on accepted beats, preserve AXI4 interleaved frames, and honor the configured AXI5 `TUSER` width.
- Extended ACE4 verification to track early snoop data through CR, enforce CD framing and same-cache-line response ordering when configured, and optionally check for undrained snoops and acknowledgements.
- Added opt-in LTI checks for link state, per-VC credit epochs, response association, and completion tags. LTI management BFMs keep control pins low at reset release. Verified the existing 64-bit MSI Stream profile under backpressure.
- Documented how ROHD-VF agents and checkers exercise HCL ready/valid contracts, with a worked [quiesce and recovery example](doc/components/ready_valid.md#example-drain-a-command-pipeline-before-reconfiguring).

### Interconnect

- Added `ApbAddressDecoder` for one APB4 requester and disjoint byte-address windows, with wait-state forwarding and error completion on a decode miss.
- Extracted protocol-neutral `Crossbar` and `Switch` cores beneath the existing ready/valid shells. Their matches, payloads, and transfer actions support independent transport attachments without adding latency; the switch now reports invalid destinations for single-output configurations. See [lightweight action fabrics](doc/components/interconnect.md#lightweight-action-fabrics).
- Added the typed `RequestResponseFabric` and `ReadyValidRequestResponseFabric` for single-beat address routing, independent tagged replies, and local decode errors. See the [non-coherent fabric guide](doc/components/interconnect.md#non-coherent-requestresponse-fabric).
- Added `RequestResponseRouter` and its `ReadyValidRequestResponseRouter` shell for sharing an ordered target, retaining each request owner until the final response beat transfers.
- Added `ReadyValidVirtualOutputQueueSwitch` with shared queue capacity per input and irrevocable outputs; arbitration uses output slice capacity so a stalled destination does not prevent progress to other outputs. See the [interconnect guide](doc/components/interconnect.md).
- Extracted `VirtualOutputQueueSwitch` and `CachedHeadSharedMultiQueueCore` action-driven cores; existing ready/valid switches retain custom and synchronous queue functors through an adapter. See [VOQ action cores](doc/components/interconnect.md#voq-action-core-and-storage).
- Added `ReadyValidCountedSpeedupSwitch` for routing ordered prefixes of counted lanes, with a [banked synchronous example](example/counted_speedup_switch_example.dart) and diagnostics for out-of-range destinations.
- Added `ReadyValidVirtualChannelRouter` with private or shared input queues and slot-based credit returns; local cancellation prevents stale pipeline tokens from reappearing after epoch wrap.
- Added `ReadyValidRecoverableVirtualChannelRouter` and a terminal recovery core and shell for typed, hop-by-hop packet abort. Ordered fences, buffered abort resolution, and ordinary slot returns allow safe VC reuse without resetting credits. See [recoverable virtual-channel links](doc/components/ready_valid.md#recoverable-virtual-channel-links).
- Added typed X-then-Y mesh routing with `DimensionOrderedRouteComputer`, a scheduled `MeshRouter` core with registered input and output slots, and a `ReadyValidMeshRouter` shell with independent ingress and egress attachments. See [XY mesh routers](doc/components/ready_valid.md#xy-mesh-routers).
- Expanded NoC building blocks with YX/turn-pruning support on `DimensionOrderedRouteComputer`, `MeshRouteCandidateComputer` (XY, YX, West-First, North-Last, Odd-Even, minimal adaptive), `LookaheadRouteComputer`, `RingRouteComputer` (with dateline detection), `TableRouteComputer`, configurable `MeshRouter` knobs, protocol-neutral `VirtualChannelRouter` core with iSLIP and output-VC class masking, `MeshNetwork` and `RingNetwork` (with optional bubble flow control) topology generators, `NocPacketizer`/`NocDepacketizer` and `FlitWidthDownsizer`/`FlitWidthUpsizer` built on `ScheduledSerializerCore`/`ScheduledDeserializerCore`, and `AxiStreamMeshIngressBridge`/`AxiStreamMeshEgressBridge`. See [Network-on-Chip building blocks](doc/components/interconnect.md#network-on-chip-building-blocks).

### Compatibility

- Grouped AMBA, SPI, and population-count exports through their family barrels while preserving existing public types and direct import paths.
- Standardized behavioral implementations as `<Component>Model`, `<Component>ModelVerilog`, or `<Component>ModelSystemC`; released names and import paths remain deprecated aliases and forwarding shims. CSR models expose `.model` with deprecated `.softwareModel` getters. See [model naming](doc/components/behavioral_models.md#model-naming) and `DEPRECATION_PLAN.md`.
- Under a model-backed `MemoryConfigurationScope`, released defaults now select behavioral forms: `parallelAssociativeMemoryFunctor` and `synchronousParallelAssociativeMemoryFunctor` build their behavioral memories (`AssociativeMemoryFunctor.modelImplementation`), `Cache` and `MultiPortCache` use behavioral data storage when `dataStorage` is omitted (the parameter is now nullable), and `CsrImplementationScope.current` selects software CSRs with RTL-compatible ports unless a `CsrImplementationScope` is active. Without such a scope, behavior is unchanged.
- `BehavioralCacheOperation` is deprecated in favor of `CacheBackingOperation`, which `SerializedCache` shares; the alias remains. See `DEPRECATION_PLAN.md`.
- The five internal payload comparison helpers deprecated in 0.3.5 remain as forwarding shims. Use ROHD's `sameRohdPayloadShape` and `rohdPayloadsCompatible` in new code, as listed in `DEPRECATION_PLAN.md`.

## 0.3.5

### Dependencies

- Require ROHD 0.7.6.

### Typed payload compatibility

- HCL's payload comparisons call ROHD's `sameRohdPayloadShape` and `rohdPayloadsCompatible` directly, including their new `allowRenamedClones` option. The five internal HCL comparison helpers they replace are deprecated and only forward to them; see `DEPRECATION_PLAN.md` for each replacement. Checks, results, and reported exceptions are unchanged.

### Fixes

- `SignMagnitudeDualAdder` now has its own definition name, `SignMagnitudeDualAdder_W<n>`. It shared `SignMagnitudeAdder_W<n>` with the two differently configured `SignMagnitudeAdder`s inside it, so the generated SystemVerilog gave that name to a component adder and renamed the top `SignMagnitudeAdder_W<n>_0`: instantiating the generated module by its definition name selected a component adder that needs its larger operand first.
- `FloatingPointAdderDualPath` now rejects an exponent narrower than three bits, and `FloatingPointAdderSinglePath` one narrower than two, with a message naming the limit, instead of failing inside the constructor with an index or width error.
- Removed from `FixedToFloat` a check for E4M3 that built an `UnimplementedError` without throwing it, and the statement in its documentation that E4M3 is not supported; it is, and is tested.

### Tests

- Arithmetic tests that built one component after another on shared input signals, in a loop or across the tests of a group, now give each component its own inputs. Driving a shared input simulated every component built so far, which made sweeps quadratically slow; nothing that is checked has changed.
- The six tests that each compiled a small combinational component for Verilator are one compilation in `derived_quantities_verilator_test.dart`; the components' own tests keep the comparison of ROHD with Icarus Verilog.
- Verilator checks in tests go through `checkVerilatorVector` in `test/environment/verilator_test_utils.dart`, which compiles the model without C++ optimization and reuses compiled objects through `ccache` when it is installed; CI, the development container, and the Codespaces setup now install it. Verilator's runtime was being compiled again for every test, which was most of each build.
- Tests that compile their own SystemC harness share one precompiled `<systemc>` header, built on first use under `tmp_test/systemc_pch`, through `systemCHeaderArguments` in `test/environment/systemc_test_utils.dart`.
- The CSR benchmark test runs the benchmark in the test process instead of compiling it with `dart run` for each case, which had brought it to the default 30-second timeout on a loaded machine.
- The reduction-tree tests use the shortest sequences that reach their cases instead of 290 and 1,024 elements: every radix of a 65-element sequence (one more than a power of 2, 4 and 8), four radix-4 levels in two pipeline stages, and a 128-element mux tree with two pipeline stages where 1,024 elements gave three.
- The SystemC harnesses of the cache scheduler's four-state arbitration test and of the replacement-policy miter apply their vectors from a table in a loop instead of a statement for every bit of every vector.
- The compression-tree variant of the fixed-point attention test uses two keys and one value lane, checked against `evaluateFixedPointAttention`; the native variant keeps three keys and two lanes.

## 0.3.4

### Inference

- Added bounded, row-streamed, and scratchpad-backed fixed-point attention, plus grouped-query tile distribution, online softmax, and RMS normalization.
- Added fixed-point approximations, mixed-precision dot products, group scaling, vector reductions, and runtime numeric narrowing.
- Added strided tensor addressing and typed DMA, configurable typed scratchpads, and byte-masked and accumulating tensor banks.
- Separated attention, strided traversal, and banked-storage action cores from ready/valid attachment shells; DMA and scratchpad-backed attention use the action cores directly inside their memory-protocol adapters.
- Empty online-softmax normalization does not report overflow or inexact flags from an unused reciprocal lookup.
- Added typed, action-driven tensor tiling and untiling with separate ingress/egress ready/valid attachment shells, static and systolic transpose, and selective multicast, plus pooling-window traversal with optional runtime splits.
- Added a runnable [attention engine example](example/attention_engine_example.dart) that simulates a query and emits SystemVerilog. See the [inference guide](doc/components/inference.md).
- Added 25 inference configurator entries covering compute, attention, normalization, tensor layout and distribution, traversal, DMA, and storage, with typed tensor schemas, action-core/ready-valid choices, and bundled source navigation.
- Attention configurators support named shared numeric-format definitions with adjustable counts, explicit arithmetic-role assignments, compact labeled editors, safe removal, and restoration of earlier independent-format configurations.
- Inference RTL definition names prefer readable parameters and schema fields; SHA-256 is reserved for complex schemas exceeding the 80-character name limit when the digest shortens them, preserving full schema checks and source navigation.
- GroupScaleApply accepts a packed scalar for a single shared scale group; RmsNorm uses this direct boundary to avoid duplicate-driver netlist validation errors from an unnecessary singleton scale array, without changing its arithmetic or existing array-scaling APIs.
- Narrowed attention, online-softmax, and RMS configurator preview formats to reduce lookup tables and generated RTL while preserving editable precision, saved configurations, and reusable hardware defaults.

### Dataflow and flow control

- OneHotMux preserves typed case and result payloads, with unchanged bitwise OR selection and X/Z behavior.
- Added protocol-neutral selective fan-out and policy-mux cores, configurable policy arbitration, scheduled serialization engines, and ready/valid packetization.

### CI

- Added separately named SystemC and Verilator checks alongside the full-suite CI, including inference attention arithmetic, scheduled tensor conversion, and nested typed scratchpad coverage with portable SRAM leaves for SystemC; backend test files run with required native toolchains and limited suite concurrency.
- Scoped the existing three-minute native compilation allowance to cache behavioral-SystemC hierarchy checks and added failure-phase diagnostics, preventing false 30-second failures under compiler contention without changing global test timeouts.
- Prepare ROHD's shared SystemC precompiled header serially before parallel CI and coverage tests to prevent concurrent cold-cache initialization from corrupting native compilation.

## 0.3.3

- Confapp preserves hierarchical signal paths when cross-probing and avoids resolving a known module's signals in another module.
- Avoid generating unused input-latch enable logic in unflopped serializers.

### Deprecations

- Deprecated the packed constructors of `AssociativeUpdatePortInterface` and `AssociativeLookupPortInterface` in favor of their `Typed` counterparts, and the flat `AssociativeKeyComparator` and `AssociativeMatchPreference` typedefs in favor of their generic `Typed` counterparts. Use `Logic` as the payload type for packed keys or values; see the [migration guide](doc/components/associative_memory.md#ports-and-typed-keys).

### New components and APIs

- Added a generic `AssociativeMatchSelector<T>` for typed selection values and preference callbacks; the flat `AssociativeMatchSelector` remains available but is deprecated.
- Added typed associative indexed side-read response views for RTL, behavioral, and compatible custom providers. The existing packed response remains available but is deprecated.
- Added a generic `SynchronousAssociativeLookupPortInterface<T>` for fixed-latency memories through a separate public import. The published packed-key constructor remains available through the main barrel but is deprecated.
- Added generic `SpiMain<TIn, TOut>` and `SpiSub<TIn, TOut>` with independently typed transmit and receive payloads. The original flat `SpiMain` and `SpiSub` remain available but are deprecated.
- Added an opt-in ACE4 signal layout with independently configured channel widths, snoop and acknowledgement support, and shared signal-level BFM checks; the legacy layout remains the default.
- Added an opt-in serializer timing mode that bypasses the first element while capturing the rest, making flopped-input output timing match unflopped timing (addressing [intel/rohd-hcl#149](https://github.com/intel/rohd-hcl/issues/149)) without changing the default.
- Extended `StaticOrRuntimeControl` with typed runtime input resolution and reused it for resettable entries while preserving reset input shapes and existing behavior.

- Added an opt-in 4:2 compressor path for column-compression trees, multipliers, multiply-accumulates, and dot products, including delay-driven selection and a configurator toggle. The existing tree remains the default.
- Added configurable per-input, per-output delay estimates for 2:1, 3:2, and 4:2 compression trees and their multiplier, MAC, and dot-product users. Defaults preserve the existing tree heuristics; custom 4:2 estimates can be derived from two 3:2 stages. Custom-configured trees retain output column positions for irregular row shifts.
- Added `Accumulator` for unsigned, increment-only accumulation with optional saturation, enable, clear, and restart controls.
- Added `NumericNarrowing` for signed or unsigned rounding and narrowing, with wrap or saturation and overflow, underflow, and inexact reporting.
- Added `IterativeDividerEngine` for direct start/busy/done control and `ReadyValidIterativeDivider` for ready/valid commands and retained results. Added `ValidOnlyCarrySaveMultiplier`, a fixed-latency wrapper around `CarrySaveMultiplier`, along with the public `ValidOnlyInterface` and `PipelineTimingContract` types.
- Added protocol-neutral `FixedLatencyTracker` and `ReadyValidFixedLatency` for in-order, continuously advancing fixed-latency cores, with initiation-interval scheduling, reserved result buffering, backpressure, and optional request IDs (addressing [intel/rohd-hcl#146](https://github.com/intel/rohd-hcl/issues/146)).
- Added binary-field arithmetic and combinational constant multiplication, inversion, and polynomial evaluation. Added binary matrix and polynomial utilities, linear and affine transforms, serial and parallel LFSRs, a zero-based tap-list `Lfsr` API, signature analysis, and configurable PRBS generation and checking. The PRBS checker requires seed and enable alignment; it does not acquire phase. The LFSRs and tap-list API address [intel/rohd-hcl#8](https://github.com/intel/rohd-hcl/issues/8). The recurrence and signature primitives provide groundwork for [intel/rohd-hcl#46](https://github.com/intel/rohd-hcl/issues/46), but are not a configurable CRC generator and checker.
- Added field-typed constructors and outputs for finite-field modules; their bit-vector constructors and result views remain available but are deprecated.
- Added `AssociativeMatcher<T>` for typed query ports and comparators; the flat `AssociativeMatcher` remains available but is deprecated.
- Added `PriorityMux<T>` for structured case and result ports; the flat-port `PriorityMux` remains available but is deprecated.
- The generic `PriorityMux`, `AssociativeMatcher`, `AssociativeMatchSelector`, `SpiMain`, `SpiSub`, and `SynchronousAssociativeLookupPortInterface` have family-scoped public import paths; hide their legacy names from the main barrel when using them. A future breaking release can replace the legacy barrel exports; see the [payload schema guide](doc/components/payload_schemas.md).
- Added `FloatingPointClassifier` and `FloatingPointComparator`. Explicit-J inputs require opt-in `alignExplicitJBit`; the comparator requires matching formats and applies subnormal-as-zero after alignment. The classifier reports subnormals independently of that arithmetic setting.
- Added opt-in explicit-J alignment to `FloatingPointConverter` for unnormalized inputs and noncanonical zeros. The default conversion path is unchanged. Aligned explicit-J sources require at least two exponent bits and IEEE infinity and signaling-NaN encodings; an explicit-J destination also requires IEEE special values and at least one fraction bit.
- Added configurable inclusive `ParallelPrefixScan` for AND, OR, and XOR in either bit direction. `GrayToBinaryConverter` can optionally use a selected prefix topology; its default linear implementation is unchanged.
- Added `FirstMatchPrefix` and `SparseToDense` for first-match lane selection and boolean indexed scatter. Scatter ORs duplicate indices and ignores out-of-range indices.
- Added one-hot/binary conversion extensions for `Logic` and `LogicValue`, addressing [intel/rohd-hcl#19](https://github.com/intel/rohd-hcl/issues/19).
- Added strict-majority hardware for `Logic`, including four-state handling, and reused its three-input implementation for compressor carries (addressing [intel/rohd-hcl#86](https://github.com/intel/rohd-hcl/issues/86)). The existing boolean `LogicValue.majority()` retains its invalid-input behavior.
- Added binary/thermometer converters and `ClockDivider`, which produces a periodic clock enable rather than a divided clock. Clarified `Synchronizer` restrictions for reset, pulses, multi-bit crossings, and physical CDC implementation.
- Added Confapp configurators and source views for the new compute, binary-math, recurrence, and fixed-latency components. Added controls for custom compressor delays, 4:2 compression, serializer alignment, explicit-J conversion, and Gray-code topology. The generic ready/valid fixed-latency configurator demonstrates a delay core.
- Fixed Confapp source cross-probing in optimized JavaScript and experimental Wasm builds by mapping stack frames back to bundled Dart sources and retaining generated SystemVerilog positions.

### Typed payload compatibility

- Typed payload checks use ROHD's recursive shape and semantic metadata contract, including GF field descriptors, fixed-point signedness, floating-point format flags, and CSR register and field configuration. Equal-width packed `Logic` bridges remain supported; components sharing or selecting payloads validate declared schemas pairwise. These checks run during construction and add no checking hardware; see the [payload schema guide](doc/components/payload_schemas.md).
- Typed interface, transport, arithmetic, selection, serialization, clock-control, protection, memory, associative, and cache paths reject clones that change payload width, declared type, or semantic format, including nested type erasure. Typed output registration also checks the registered schema.
- Ready/valid buffers, queues, and attachments; extrema, bitonic sort, priority muxes, and associative selection; runtime controls, prefix networks, and fixed-latency results; and typed swaps and resets accept compatible parent-renamed clones without weakening format checks.
- Typed operations and ports retain compatible structured constants widened to `Logic`, including in selection, reduction, storage, serialization, SPI, clocking, protection, and ready/valid paths. Ready/valid and valid-only consumers and the ready-then-valid adapter also accept scalar constants widened to `Logic`.
- Serializers reject incompatible selected slices; deserializers reject mixed leaf formats and incompatible array value codecs. Memory-array factories accept packed bridges while checking every declared port schema.
- Shift-register and toggle-gate resets validate declared formats, and conditional flops compare data, reset, and output formats even through packed bridges. Memory and associative interface registration checks payloads only when their port group is selected.
- In-memory SRAM, memory-model, behavioral-cache, and behavioral associative snapshots require matching port schemas and array codecs when restored.

### Fixes

- Fixed divider nontermination for some power-of-two operand widths and signed divisions by the most negative divisor, and added exhaustive 1- through 4-bit tests. The typed divider FSM was already added to main; the remaining optimizations in [intel/rohd-hcl#139](https://github.com/intel/rohd-hcl/issues/139) are proposed in [intel/rohd-hcl#287](https://github.com/intel/rohd-hcl/pull/287), which remains open and requires rebasing and validation.
- Fixed pipelined compression-tree MAC clock, reset, and enable port registration.
- Fixed AXI4 subordinate memory transactions and monitors to capture address, data, strobes, and responses at the handshake edge. Write responses wait for both address and data, and queued write bursts are retained while earlier responses are delayed.
- Fixed inferred SRAM SystemVerilog for typed payloads containing unpacked arrays, retaining typed boundary ports while bridging to the packed SRAM cell. Behavioral SystemC substitution now excludes descendants of selected modules.
- Fixed typed associative selection for enum payloads whose mappings omit zero, including nested enums.
- Fixed `RadixEncode` cloning to retain its requested name and field layout for typed module ports.
- Floating-point sort utilities reject incompatible operand formats; adders retain mixed J-bit and subnormal-mode support without reinterpreting sorted fields.
- Fixed-latency result queues and request-ID pipelines preserve structured payloads and IDs. Cache transaction staging, serialized-cache request state, and multiport-cache eviction buffers preserve declared payload structures without changing packed masking or stored-value normalization.
- Cache lookup, fill, and eviction ports, valid-only interfaces, clock-gate control ports, and CSR backdoor read ports preserve their declared payload structures across module boundaries. Delayed `ClockGate.controlled` signals also validate and register typed or packed reset signals.
- Ready/valid provider ports cannot be registered as both directional ports and inouts. Error-correction receivers reject corrected payloads with incompatible declared formats while retaining packed-bit results.

### Dependencies

- Require ROHD 0.7.5 or later in the 0.7.x series; Confapp also requires ROHD Hierarchy 0.1.2 or later in the 0.1.x series.

## 0.3.2

- Fixed compilation with ROHD 0.7.3 while retaining compatibility with ROHD 0.7.2.

## 0.3.1

- Fixed the published package's workspace metadata so consumers do not need the separate Confapp application.

## 0.3.0

### Behavioral models

- Uncertain memory writes now report through the active ROHD-VF test logger, falling back to a printed warning when no verification test is active.
- Added RTL configurator entries for cache compositions, cache scheduling and transaction transport, reusable replacement policies, and inferred SRAM. Experimental cache entries are labeled; the SRAM appears as a schematic cell inside a structural wrapper.
- Marked cache-specific controllers, ports, contracts, adapters, schedulers, replacement factories, and behavioral cache/backing-store APIs `@experimental`; they may change without a version bump. General associative, replacement-policy, and memory-storage APIs are not marked experimental by this change.
- CSR block bases, offsets, extents, logical chunk increments, and software state now support arbitrary-width addresses in RTL, Dart, and SystemC. RTL and software consistently reject overlapping or out-of-range chunks, and Verilog now matches four-state unknown-address read/write behavior.
- Preserved arbitrary-width sparse addresses in memory-file import/export and snapshots; added BigInt raw access and removed width limits from CSR frontdoor and clock-stepped associative SystemC decoding.
- Added a port-compatible parallel associative behavioral model with shared storage, state snapshots, and combinational four-state Dart and SystemC behavior. It can supply cache tags through the common associative factory. Unknown synchronous reset now consistently poisons parallel associative RTL state in both ROHD simulation and Verilog.
- Added directed wide-tag and wide-index associative regressions for concurrent updates, duplicate selection, masked matching, invalid aliases and snapshots, including RTL, Verilog, Dart and SystemC where applicable.
- Parallel associative Dart and four-state SystemC models now poison state on invalid clock transitions as ROHD RTL does. Invalid-clock Verilog edge semantics remain different and are documented.
- Corrected four-state associative key comparisons to retain definite mismatches despite unknown bits, consistently across RTL simulation, Verilog, and Dart and SystemC behavioral models.
- Added a standalone behavioral fixed-priority cache scheduler for Dart and SystemC, with three-way comparisons against generated Verilog including four-state inputs.
- Behavioral round-robin and tree pseudo-LRU replacement policies now preserve RTL four-state behavior and export standalone SystemC models with snapshots. Their synchronous reset and partial-index comparisons also agree between ROHD simulation and generated Verilog when inputs contain unknown bits.
- Added common register-file and one-cycle, single-port inferred SRAM array factories. The SRAM provides execution snapshots and standalone SystemC and can back serialized-cache data independently of flop-based tags. Serialized cache metadata can use a separate combinational-read array factory.
- Added an explicit two-state SystemC hierarchy exporter that substitutes selected portable behavioral models while retaining structural RTL elsewhere. An SRAM-backed serialized cache is compared across Dart, Verilog, and SystemC.

### Breaking changes

- CSR address, block-size, and logical-register-increment getters, description maps, `addressOf`, and software snapshot keys now use `BigInt`. Existing integer configuration constructors remain available; use the `.wide` constructors and BigInt lookup and state methods for arbitrary-width values.
- `MemoryStorageImage.entries` now uses `BigInt` address keys, and implementations of `MemoryStateAccess` must provide BigInt raw access.
- `Cache` and its named constructors now take `CacheLookupPort<T>` and `CacheFillPort<T>` instead of individual signals. Drive inputs and consume outputs on those ports, as with `MultiPortCache`. Cache lookup, fill, scheduler and transaction ports are cloneable ROHD pair interfaces.

- Multipliers, multiply-accumulates, dot products, partial-product building blocks and ones-complement adders now accept `StaticOrRuntimeParameter` controls instead of raw `bool` or `Logic` values. Construct static controls with `staticValue` and runtime controls with `runtime` or `fromLogic`. Multiplier-generator and adder callbacks use the same typed controls.
- `CarrySelectCompoundAdder` block-adder callbacks now accept `subtract` instead of `subtractIn`. `PartialProduct` custom `genPPG` callbacks and `PPGFunction` now use unified `signedMultiplicand` and `signedMultiplier` controls instead of separate static and runtime arguments.
- Automatic `PartialProduct` definition names now include radix and distinguish static from runtime signedness. Consumers that reference these generated HDL names must update them; explicit `definitionName` values are unchanged.
- Automatic `OnesComplementAdder`, `CarrySelectCompoundAdder`, and `CarrySelectOnesComplementCompoundAdder` definition names now distinguish static addition, static subtraction, and runtime subtraction. Explicit `definitionName` values are unchanged.
- SPI main and sub gaskets now asynchronously clear receive state and capture transmit data on the first enabled SPI rising edge instead of asynchronously loading `busIn` on reset. Hold `busIn` stable through the first falling SPI edge; `busOut` is zero immediately after reset. This avoids dynamic asynchronous reset values. See [SPI Gaskets](doc/components/spi_gaskets.md).
- Ready/valid interfaces no longer preserve the deprecated `PairInterface.modify` callback. Pass `uniquify` when connecting or registering an interface instead; naming is now configured at the connection rather than stored on the clone.

- Interface registration now uses ROHD's `addInterfacePorts` and `addPairInterfacePorts` APIs throughout components, tests, and examples. Tag selection, pair roles, typed payloads, and port naming are unchanged.

- Parity/ECC transmitters and receivers now preserve payload types. Receivers accept an optional `dataSchema` for typed original/corrected data; without it they retain ordinary `Logic` outputs. Custom error-checker subclasses should specify their payload type and return that type from `calculateCorrectedData`. Use explicit `<Logic>` when transmitting scalar constants. Encoded wire formats are unchanged.

- `ClockGate.controlled<T>` preserves payload type and width, fixing delayed multi-bit signals. Use `controlled<Logic>` for delayed scalar constants.
- `ReadyValidFifo<T>` now accepts any `Logic` payload.
- CSR write/read candidate builders and bit replacement now return structured `Csr` values.

- Floating-point swap/sort classes now take independent `<FpType, MetaType>` arguments and expose metadata as `MetaType?`. Explicit one-argument annotations must add the metadata type; inferred calls remain supported. Use `Logic` for scalar constant metadata. Metadata layouts, enum mappings, and codecs must match.

- Prefix topologies now preserve their payload type as `ParallelPrefix<T>`, `Ripple<T>`, `Sklansky<T>`, `KoggeStone<T>`, and `BrentKung<T>`. Use `<Logic>` for scalar constant inputs. Custom `ParallelPrefixAdder.ppGen` generators must use `ParallelPrefixGenerator<GeneratePropagate>` and preserve named `generate`/`propagate` fields instead of packed two-bit pairs. Built-in constructor tear-offs remain supported.

- `ShiftRegister<T>` and `AsyncFifo<T>` preserve payload types. Use explicit `<Logic>` for scalar constant inputs.
- `Extrema<T>` preserves payload types and defaults to the payload's comparison rather than flattening domain-specific signals into unsigned bits; pass `.packed` inputs for packed-bit ordering. Use explicit `<Logic>` for scalar constant inputs. Ordinary scalar width extension and earliest-index tie breaking are unchanged.

- Sorting now preserves payload types. Use `BitonicSort<Logic>` when scalar constant inputs should become mutable ports/state. Typed sorting uses the payload's numeric comparisons by default; pass `.packed` inputs for the prior unsigned packed ordering.
- Reduction now preserves payload types. Use `ReductionTree<Logic, Logic>` and `ReductionTreeGenerator<Logic, Logic>` when scalar constant inputs should become mutable ports/state. Structured reduction callbacks now own field/format alignment instead of receiving flattened, bit-extended operands.
- Toggle gating now preserves payload types. Use `ToggleGate<Logic>` when scalar constant inputs should become mutable ports/state.

- `condFlop` now preserves its input's static type and runtime payload schema. When registering a scalar `Const` or `LogicNet`, request `condFlop<Logic>(...)` explicitly to construct a driveable result. Null-clock calls still return their original input.

- `Serializer<T, V>` and `Deserializer<T, V>` now support typed array leaves while preserving outer-dimension transfer timing. Both data outputs are `TypedLogicArray<T, V>`; serialization of a one-dimensional input yields a rank-zero array, with the typed leaf accessible via `.scalar`. The deserializer constructor requires a leaf `valueCodec`; use `LogicValueCodec.logicValue` for existing plain-logic callers. See [Serialization](doc/components/serialization.md).
- The minimum supported Dart SDK is now 3.6.0. Applications using Dart 3.0 through 3.5 must upgrade their SDK before resolving ROHD-HCL.
- Removed `splitSelectAdderAlgorithm4Bit`, deprecated in v0.2.1; use `splitSelectAdderAlgorithmNBit(4)`.
- Removed the interface clone and divider match constructors deprecated in v0.2.1; use instance `clone()`.
- Removed the partial-product sign-extension wrappers deprecated in v0.2.1; use the corresponding `PartialProductSignExtension` strategy.
- Removed `Count.index`, deprecated in v0.2.1; use `count`.
- Removed the parity getters deprecated in v0.2.1; use `code`/`error`/`originalData`.
- `FixedPointValue` comparison operators now return `bool`, completing the transition announced in v0.2.1.
- Corrected AXI5 signal widths to match the configured protocol widths. Generated interfaces for affected `MMUSID`, `MMUSSID`, and `SUBSYSID` signals may have different port widths; designs that connect to those signals must use the corrected widths (<https://github.com/intel/rohd-hcl/pull/280>).
- `ChoiceConfigKnob<Type>` now requires a stable label for every choice, including on the Dart VM, because `Type.toString()` is not stable in minified builds. The labels are used as both display text and serialized JSON values. Existing custom configurators must migrate to the `choiceLabels` construction pattern:

  ```dart
  ChoiceConfigKnob<Type>(
    [BinaryToOneHot, OneHotToBinary],
    value: OneHotToBinary,
    choiceLabels: const {
      BinaryToOneHot: 'BinaryToOneHot',
      OneHotToBinary: 'OneHotToBinary',
    },
  );
  ```

  Labels matching the previous unminified type names, as used by the built-in configurators, preserve compatibility with existing saved values.
- `FloatingPointSqrtSimple` now rejects explicit-J-bit inputs. Use an implicit-J-bit format or normalize the input before connecting it to the square-root component.
- Explicit-J-bit NaN construction now requires at least one payload bit in addition to the J bit. Formats with a one-bit explicit mantissa are rejected because they cannot encode a quiet-NaN payload.
- Automatic definition names for `MultiplyAccumulate`, `CompressionTreeMultiplyAccumulate`, and `GenericMultiplyAccumulate` now include the effective `outputWidth`. Consumers that reference generated HDL definition names must update those names; explicitly supplied `definitionName` values are unchanged.
- Automatic `FixedToFloat`, `FloatingPointAdderSinglePath`, `FloatingPointConverter`, `FloatingPointSqrt`, and `FloatingPointSqrtSimple` definition names now include `roundingMode` so modules with different rounding logic cannot share an HDL definition. Consumers that reference generated HDL definition names must update those names; explicitly supplied `definitionName` values are unchanged.
- Automatic `DotProduct`, `CompressionTreeDotProduct`, and `GeneralDotProduct` definition names now include lane count, operand widths, radix, implementation identity, and signedness. Consumers that reference generated HDL definition names must update those names; explicitly supplied `definitionName` values are unchanged.
- Automatic `Count` definition names now include the tree radix.
- Automatic `Extrema` definition names now include the tree radix and input widths. Consumers referencing the generated `Count` or `Extrema` HDL definition names must update them; explicitly supplied `definitionName` values are unchanged.
- Removed `PartialProductMatrix.array`, which exposed the internal partial-product generator. Apply custom transformations through the `beforeGenerateOutputs` callback to `generateOutputs`.
- Made implementation-only hardware signals and connected interface clones non-public. Consumers must use documented module outputs and caller-owned interfaces instead of accessing child internals directly.
- Reorganized `lib/src` into a category/subcategory directory taxonomy. The public `package:rohd_hcl/rohd_hcl.dart` API is unchanged, but code that imports private `package:rohd_hcl/src/...` paths directly must update those paths or import the package barrel instead.
- Generated `Fifo` definitions retain their existing automatic definition names and latency, but now include the protocol-neutral `canEnqueue`, `outputValid`, and `slotReleased` output ports. External positional SystemVerilog instantiations of generated FIFO definitions must account for the additional outputs; named-port instantiations may leave them unconnected.
- `Counter.overflowed` and `Counter.underflowed` (including `GatedCounter`) are now nullable. The corresponding generated status port exists only when `trackOverflow` or `trackUnderflow`, respectively, is `true`; callers that disable tracking must handle a `null` getter instead of a tied-low signal.

### Deprecated APIs

- Deprecated `ReadyValidFifo` while retaining its existing behavior. Use `ReadyValidQueue` with registered policy and ring storage; unlike the legacy default, the queue permits a full dequeue and enqueue on the same edge.
- Deprecated `Cam` and `TagInterface` while retaining their existing behavior. Use `ParallelAssociativeMemory` and the role-specific associative ports, including typed ports for structured keys. Lookup enable and four-state comparison semantics differ; see [Memory](doc/components/memory.md).
- Restored the legacy `src/gaskets/gaskets.dart` barrel as a deprecated compatibility import. Import `package:rohd_hcl/rohd_hcl.dart` instead.
- Deprecated the unsigned-default `FixedPointValue` constructor and `FixedPointValue.populator` while preserving their existing behavior. Use `FixedPointValue.withSignedness` and `FixedPointValue.populatorWithSignedness`, which default to `signed: true` to match `FixedPoint` (<https://github.com/intel/rohd-hcl/issues/249>).
- Deprecated `FixedPoint.operator *` while preserving its previous unsigned result width and behavior. Use `FixedPoint.multiply` for a correctly signed, full-width product.
- Deprecated the `static_or_runtime_parameter.dart` import path. Import `static_or_runtime_control.dart` instead.
- Deprecated the `subtractIn` constructor parameter and protected member on `OnesComplementAdder` and `CarrySelectOnesComplementCompoundAdder`. Use `subtract` and `subtractParameter`, respectively.
- Kept the deprecated `FixedPointValue.eq`/`neq` compatibility methods. Use `==`/`!=` instead.
- Kept the deprecated `normal`/`subNormal` arguments to `FloatingPointValuePopulator.random`. Use `genNormal`/`genSubNormal` instead.
- Kept the deprecated `loadMemHex` compatibility method. Use `loadMemString` instead.

### New features and enhanced components

- Added simulation-only round-robin and tree pseudo-LRU replacement policies using the RTL replacement ports, including deferred commits and snapshots. Serialized-cache tests compare their timing with RTL replacement and data arrays at fixed read latencies of one through three cycles.
- Added `MemoryModel.registerFile` for finite `RegisterFile`-matching behavior, with synchronous reset, combinational reads, matching masked-write priority, static per-entry reset values, and behavioral SystemC export.
- Added four-state SystemC export and execution snapshots for plain-logic `MemoryModel` instances using built-in sparse storage. Generated RAM, CSR, and associative models share a sparse SystemC storage implementation; unsupported RAM storage, typed payloads, and two-state boundaries are rejected.

- Added direct-mapped, set-associative, and fully associative cache composition with blocking eviction, round-robin or tree pseudo-LRU replacement, typed payloads, pluggable replacement factories, and selectable register-file or behavioral data storage. Non-evicting fills can run alongside lookups with old-data or forwarding behavior. See [Associative Memory](doc/components/associative_memory.md).
- Added `MultiPortCache` with concurrent lookups, one accepted fill per set by default, optional distinct-way same-set fills, buffered evictions with parallel or serialized handshakes, and selectable old-data or forwarding behavior. Latency-bearing SRAM is not yet supported.
- Added a capability-checked typed `MemoryArrayFunctor` for custom cache data arrays with independent and combined concurrency limits, plus persistent replacement reservations and deferred policy commits by reserved entry. The current cache presets remain zero latency.
- `MemoryModel` supports full snapshots and restore of storage, read outputs, and in-flight delayed reads through direct methods and `stateTransactions`.
- `CsrSoftwareModel` supports execution snapshots of register state and sampled event bookkeeping at simulator tick boundaries; external signals and events remain the caller's responsibility.
- Added a clock-stepped associative software model with four-state exact and masked matching, in-flight snapshots, and a capability-limited four-state SystemC export.
- Behavioral CSR, associative memory, and cache state now reuse the sparse storage engine used by the default `MemoryModel`, while preserving each family's timing and state APIs.
- Associative-memory functors can optionally bind multiple indexed side reads without changing existing `AssociativeMemoryBuilder` callbacks.
- Added protocol-neutral transactional cache and resource-scheduler contracts, including typed request, response and eviction channels, along with a fixed-priority resource scheduler, globally serialized fixed-latency `SerializedCache`, and bounded ready/valid `CacheTransactionAdapter`. Protocol-specific miss handling and nonblocking SRAM cores remain separate work.
- Added simulation-only `BehavioralCache` with configurable concurrency, ordered same-set transactions, pluggable replacement, and persistent behavioral backing storage. Explicit extension operations provide read-through and write-allocate behavior without changing built-in cache operation semantics. Backing storage supports raw state images, and the cache supports full-state snapshot and restore including in-flight transactions with snapshot-capable replacement policies.

#### Flow control and clocking

- Added `ReadyValidInterface` and `ReadyValidFifo` in preparation for cache componentry (<https://github.com/intel/rohd-hcl/pull/281>).
- Finalized the ready/valid interface foundation with value-based `ReadyValidContract` metadata, typed payload port registration, accepted/stalled predicates, composability checks, clone-preserved contracts, and independent, ready-first, valid-first, and irrevocable interface variants. Typed registration preserves provider sidebands and nested pair subinterfaces, supports validated packed bridges between plain and structured payload ports, and applies `uniquify` naming consistently to payload, valid, ready, and recursive interface ports.
- Added `ReadyValidQueue` with registered or fall-through visibility, register or ring storage, occupancy thresholds, and synchronous flush, plus a configurator.
- Added the protocol-neutral `HardwareCoreFunctor` construction seam and a typed `FifoCoreFunctor` implementation over `Fifo`, including explicit full-replacement and empty-bypass capability requirements. FIFO core definition identities include a deterministic recursive payload-shape signature so equal-width but structurally different payloads cannot collide. Concrete ready/valid, credit, routing, and scheduling attachments remain later component work.
- Added `AsyncFifo` for safely transferring data between clock domains (<https://github.com/intel/rohd-hcl/issues/168>, <https://github.com/intel/rohd-hcl/pull/279>). Its ports and storage preserve structured, enum, and typed-array payloads without changing delay or CDC behavior (<https://github.com/intel/rohd-hcl/issues/257>).
- Synchronous FIFO storage preserves typed payloads; ready/valid adapters share recursive typed-array shape validation and FIFO definition identities.
- Exposed the module `name` argument on round-robin and related arbiters (<https://github.com/intel/rohd-hcl/pull/255>). `RotateRoundRobinArbiter` also handles zero or one request (<https://github.com/intel/rohd-hcl/pull/305>).
- `ToggleGate` preserves typed data and control through its storage and selection.

#### Memory

- Added `Cam` in preparation for cache componentry (<https://github.com/intel/rohd-hcl/pull/281>). `TagInterface<T>.typed(idWidth, schema)` and `Cam<T>` support typed tag ports, cloning, and storage; width-based scalar interfaces remain supported. CAM lookups retain bit-identity matching, duplicate-index priority, and write/invalidation behavior; layouts/codecs and index capacity are validated explicitly.
- Added parallel associative-memory contracts, lookup/update ports, typed key interfaces, and a parallel-flop implementation.
- `MemoryModel<T>` preserves typed payload interfaces and drives behavioral readback through raw leaf bits, supporting domain-specific structures such as `FixedPoint` without semantic value conversions. Raw storage, four-state values, latency, masks, and reset behavior are retained.
- Preserved typed payloads through `DataPortInterface.typed`, `MaskedDataPortInterface.typed`, and generic `Memory<T>`/`RegisterFile<T>`. Register files now use a `TypedLogicArray<T, LogicValue>` bank, including structured, enum, multidimensional, and rank-zero payloads (<https://github.com/intel/rohd-hcl/issues/256>). Existing width-based ports remain available.
- Added the `RegisterFile.setData` testbench hook for directly initializing register contents (<https://github.com/intel/rohd-hcl/pull/273>).
- Shift-register stages preserve structured, enum, and typed-array payloads without changing their delay (<https://github.com/intel/rohd-hcl/issues/257>). Added an optional `name` parameter to `ShiftRegister`.
- Expanded CSR support with heterogeneous block sizes (<https://github.com/intel/rohd-hcl/pull/285>), configurable asynchronous reset through `CsrTopConfig` (<https://github.com/intel/rohd-hcl/issues/295>, <https://github.com/intel/rohd-hcl/pull/310>), and write-only fields for command, trigger, and pulse semantics (<https://github.com/intel/rohd-hcl/issues/308>, <https://github.com/intel/rohd-hcl/pull/313>).
- Allowed configured hardware-backdoor writes to register-level read-only CSRs in RTL and the Dart and SystemC models, while retaining field access rules and frontdoor priority (<https://github.com/intel/rohd-hcl/pull/306>).

#### Interfaces

- Refactored AMBA support to add AXI4-Lite, AXI4-Stream, ACE, and ACE-Lite protocol variants while preserving the existing AXI APIs (<https://github.com/intel/rohd-hcl/pull/251>).
- Added an abstract `ApbCompleter` and an `ApbCsrCompleter` implementation for connecting APB transactions to CSR blocks (<https://github.com/intel/rohd-hcl/pull/270>).
- AXI4/AXI5 request and response channels and LTI read responses provide opt-in typed enum views. Raw ports remain unchanged; invalid-value normalization in functional simulation is not guaranteed in generated HDL. See [AXI](doc/components/amba/axi.md).

#### Dataflow and shared utilities

- Extrema selects typed payload/index candidates using typed muxes and supports a custom strict `isLessThan` comparator for record keys. Its `radix` parameter combines candidates with a balanced `ReductionTreeGenerator` tree instead of a linear comparison chain.
- Bitonic sort preserves typed data and control through its stages and supports a custom strict `isLessThan` comparator while transporting complete records and typed arrays.
- Both reduction implementations preserve typed data and control.
- Added optional early termination to `Serializer` and `Deserializer` for dynamically sized inputs (<https://github.com/intel/rohd-hcl/issues/277>, <https://github.com/intel/rohd-hcl/pull/278>).
- Shared swaps and optional flops preserve floating-point subtypes, fixed-point formats, enum mappings, and typed-array schemas.
- Floating-point swap/sort metadata ports retain structured payloads; arithmetic field operations and pipeline timing are unchanged.

#### Bit operations

- Added `Pad`, which widens to a minimum width with zeros or ones at the LSB or MSB end, `SetBits`, which sets a count of LSBs or MSBs to zeros or ones, and `WithSet`.
- Added `OneHotMux`, `PriorityMux`, and `BitwiseMux`, which supports N inputs and per-bit one-hot selects. The one-hot mux validates its cases and selector width and addresses <https://github.com/intel/rohd-hcl/issues/95>.
- Added `BitwisePopcount` with `XorPopcount` and `XnorPopcount`.
- Added a `radix` parameter to `Count` so its population count is combined with a balanced `ReductionTreeGenerator` tree instead of a linear accumulation chain.
- Rotation now also offers fixed left and right implementations.

#### Arithmetic building blocks

- Added `UnsignedAddWithOverflow`, `UnsignedMulWithOverflow`, `CeilDivide`, `Log2Ceil`, and `AbsoluteValue`, which widens by one bit so the minimum value is representable.
- Added `CircularPointer` for wrapping slot indices of any slot count.
- Preserved structures, enum mappings, and typed-array schemas through prefix ports, callback results, recursive networks, and internal aliases. Added explicit structured-layout validation while retaining scalar widths and operand order. Prefix adders use typed generate/propagate records internally; external arithmetic ports and carry behavior are unchanged.

#### Floating-point and fixed-point payloads

- `FloatToFixed<T>` accepts an optional signed `outFixed` schema, preserves its concrete subtype internally and on output, and validates explicit width compatibility. Scalar defaults remain unchanged. `Float8ToFixed` preserves structured input schemas while retaining its intentionally mode-dependent scalar output.
- Fixed-point square root retains its concrete output subtype; floating-point square-root selection preserves its fixed-point intermediate schema.
- Floating-point adders and the simple multiplier carry NaN payloads through typed optional pipeline stages and use whole-payload typed muxes for final propagated/default NaN selection.

#### IEEE rounding compatibility

- Added all `FloatingPointRoundingMode`s to floating-point value and logic operations, including adders, multipliers, converters, square root, `FixedToFloat`, and `FloatToFixed` (<https://github.com/intel/rohd-hcl/issues/191>).
- Added `roundingMode` to `FixedToFloat` and `FloatToFixed`, retaining their previous defaults of `roundNearestEven` and `truncate`, respectively.
- Unified fixed- and floating-point value rounding APIs (<https://github.com/intel/rohd-hcl/issues/173>).

#### Conversions

- Added exact, host-`double`-independent conversion between `FloatingPointValue` and `FixedPointValue`, with automatic-width lossless methods and width-constrained populator methods (<https://github.com/intel/rohd-hcl/issues/112>).
- Added `toLogic()` conversion from `FixedPointValue` and `FloatingPointValue` to constant corresponding signal types (<https://github.com/intel/rohd-hcl/issues/200>).

#### Arithmetic signal operations

- Added typed `add`, `subtract`, and `multiply` methods and direct `+` and `-` operators to `FixedPoint` signals, and arithmetic methods and operators to `FloatingPoint` signals (<https://github.com/intel/rohd-hcl/issues/199>).

#### Integer arithmetic components

- Added an optional `carryIn` to `SignMagnitudeAdder`.
- Added configurable `outputWidth` to `MultiplyAccumulate`, `CompressionTreeMultiplyAccumulate`, and `MultiplyOnly`.
- Added `GenericMultiplyAccumulate`, which composes configurable multiplier and adder generators.
- Added independent multiplicand and multiplier widths to `NativeMultiplier` and `GeneralDotProduct`; `CompressionTreeDotProduct` retains its equal-width fused-partial-product contract.

#### Accumulation

- Added the `Counter.upDown` convenience constructor for incrementing and decrementing by one (<https://github.com/intel/rohd-hcl/pull/271>).
- Added static reachable-range analysis to omit impossible overflow/underflow checks and normalization branches in `Sum` and `Counter`; `trackOverflow`/`trackUnderflow` can additionally omit unused status history flops (<https://github.com/intel/rohd-hcl/issues/90>).

#### Parameterized Configuration

- Added generic `StaticOrRuntimeControl<T>` support for statically configured values or multi-bit runtime `Logic` inputs while preserving `StaticOrRuntimeParameter` as the boolean specialization.
- Added child-module rebinding and static-pruned or runtime-mux selection to static-or-runtime controls. Low-level multiplier signedness and compound-adder block callbacks now use the same control model as top-level components.

#### Source Organization

- Grouped existing components into top-level categories: `arithmetic`, `bit_operations`, `clocking`, `dataflow`, `encodings`, `error_control`, `flow_control`, `interfaces`, `memory`, and `models`. Each category has functional subcategories, such as `arithmetic/addition`, `clocking/cdc`, `flow_control/arbitration`, `flow_control/ready_valid`, and `memory/csr`.
- Added category barrels and subcategory barrels where useful, so related components can be imported selectively. `lib/rohd_hcl.dart` now exports the category barrels.
- Moved tests under their matching category directories and subdivided larger families by source subcategory.
- Renamed the misspelled internal `mulitiplier_components.dart` barrel to `multiplication/multiplier_components.dart`.

#### Configurator Taxonomy

- Added `ComponentCategory` and `Configurator.category`/`Configurator.subcategory` so configurators can describe where a component belongs in the library taxonomy. Custom configurators default to `ComponentCategory.other` and `'uncategorized'`.
- Tagged all built-in configurators with their category and subcategory.

### Configuration application and schematics

- Migrated the configuration application and generated API-documentation schematics from the legacy D3 flow to `rohd_schematic_viewer`. The new flow renders native ROHD netlists, retains Yosys-based synthesized schematics, and redirects existing component schematic URLs to the new viewer.
- Added selectable ROHD schematic, ROHD source, generated SystemVerilog, and synthesized schematic views, including syntax highlighting, downloadable generated artifacts, configurable schematic expansion, and split-pane output.
- Migrated the configuration application to `material_ui`, including light and dark themes, and removed its legacy Flutter Material dependencies.
- Converted the root package and configuration application to a Pub workspace and added package-by-package hosted, Git, and local dependency-source selection for development.
- Updated the source-view asset mapping and generated asset list for the reorganized source tree.
- Replaced plain-text integer parameter fields in confapp with validated `IntegerKnobControl` steppers, supporting unit increment/decrement, hexadecimal input, optional blank values, and inline validation. The implementation is in `confapp/lib/hcl/view/screen/integer_knob_control.dart`, with tests mirrored under `confapp/test/hcl/view/screen/`.
- Added `PositiveIntConfigKnob` (minimum 1), `NonNegativeIntConfigKnob` (minimum 0), and optional `IntConfigKnob.minValue`; ordinary integer knobs retain signed values. Applicable component parameters declare their lower bounds while retaining defaults and saved JSON formats. Invalid integer text and below-minimum assignments now throw rather than silently retaining old values.
- Expanded the configuration application catalog, including configurators for absolute value, circular pointers, ceil division, mux and bitwise-popcount variants, bit manipulation, synchronizers, ready/valid FIFOs, and a two-register CSR example. The catalog excludes deprecated `ReadyValidFifo` and `Cam` in favor of their replacements; their configurators remain available programmatically. See [ready/valid](doc/components/ready_valid.md) and [memory](doc/components/memory.md) for behavioral differences.
- Grouped the component catalog into compact, expandable, initially collapsed category and subcategory menus using configurator metadata.
- Bundled Roboto Mono for generated source output.
- Added configuration controls for `Count`/`Extrema` radix and static-or-runtime summation values, Counter reset behavior, and overflow/underflow tracking.
- Added a lock toggle to the configuration application component menu; when unpinned, the menu slides out on hover from the left edge and hides when the pointer leaves.
- Added a lock toggle to the configuration application output toolbar; when unpinned, the toolbar slides down on hover from the top edge and hides when the pointer leaves.

### Documentation

- Reorganized the component list in `doc/README.md` by taxonomy and added a source-layout table that maps categories to their barrels and subcategories.
- Updated the new-component instructions in `CONTRIBUTING.md` and `doc/Component.md` to cover taxonomy directories, subcategory barrels, family-based test locations, configurator category tags, and confapp source assets.
- Added guides for protocol composition and associative-memory contracts, implementation selection, and migration from legacy CAM.
- Fixed stale source paths in component documentation.

### Bug fixes

- Reworked sum accumulation to avoid generated combinational feedback warnings.
- Added a divider state-case default. The multi-cycle divider retains its existing three-bit state machine using `LogicEnum`; invalid or unknown state/control behavior can differ from the untyped implementation.
- APB state comparisons now use the FSM's enum encoding.
- Corrected CAM functional lookup matching when stored tags or query bits contain X or Z, using ROHD's opt-in exact four-state case matching.
- Corrected CSR software and SystemC backdoor reads of write-only fields to preserve known bits when write data or enable contains unknown values.
- Corrected signed `FixedPoint` signal comparisons for negative and mixed-sign operands, enabling numeric ordering in typed sort modules.

- Ensured the `Serializer` counter has a valid width for single-element inputs and added regression coverage (<https://github.com/intel/rohd-hcl/issues/166>, <https://github.com/intel/rohd-hcl/pull/284>).
- Fixed `loadMemString` data loss across discontinuous sections whose starting addresses are not word-aligned (<https://github.com/intel/rohd-hcl/pull/293>).
- Prevented `FifoChecker` from reading an invalid previous error value and crashing the simulator (<https://github.com/intel/rohd-hcl/pull/292>).
- Fixed AXI4 memory-subordinate multi-beat writes so each beat is stored at its corresponding address and stale queued data cannot leak across bursts (<https://github.com/intel/rohd-hcl/issues/290>, <https://github.com/intel/rohd-hcl/pull/289>).
- Fixed CSR frontdoor decoding for non-power-of-two-aligned block base addresses and corrected the minimum required address width calculation (<https://github.com/intel/rohd-hcl/issues/294>, <https://github.com/intel/rohd-hcl/pull/309>).
- Implemented the documented write-ones-clear CSR behavior, with software writes clearing bits and backdoor hardware writes setting them (<https://github.com/intel/rohd-hcl/issues/296>, <https://github.com/intel/rohd-hcl/pull/311>).
- Enabled independent AXI4 subordinate read and write response-delay callbacks and corrected their timing behavior (<https://github.com/intel/rohd-hcl/issues/303>, <https://github.com/intel/rohd-hcl/pull/312>).
- Corrected the default `Counter` definition name.
- Made `GatedCounter` honor asynchronous reset for its count flops.
- Fixed `ClockGate` bypass mode to create module-owned free-clock and gated-clock ports rather than directly exposing parent logic.
- Corrected a fully initialized `Fifo` to wrap its reset write pointer, preserving same-cycle full dequeue/replacement behavior at depth one and non-power-of-two depths.

#### IEEE rounding compatibility bugs

- Corrected round-nearest-even sticky-bit handling in `FloatingPointMultiplierSimple` near the subnormal boundary (<https://github.com/intel/rohd-hcl/issues/194>).
- Replaced `FixedToFloat`'s custom rounding with the shared `FloatingPointRounder`.
- Verified round-nearest-even behavior across mantissa widths and subnormal boundaries (<https://github.com/intel/rohd-hcl/issues/190>).
- `FixedToFloat` overflow results now respect the selected rounding mode and use the largest finite value for formats without infinity.

#### Conversion fixes

- Fixed `FloatingPointConverter` when narrowing the mantissa and widening the exponent of a subnormal value (<https://github.com/intel/rohd-hcl/issues/241>).
- Fixed `FloatToFixed` conversion from explicit-j-bit formats.
- Fixed `FloatToFixed` overflow detection for reduced precision, rounding carry, and the exact negative power-of-two boundary.
- Fixed wide `FloatingPointValue.toString(integer: true)` conversions.

#### NaN and special values

- Fixed single-path floating-point addition of infinities and NaNs when input J-bit formats differ, including infinity signs and invalid-operation status. Shared NaN propagation preserves the selected input's format and payload.
- Corrected IEEE-754 NaN comparisons and added `hasSameEncoding()` (<https://github.com/intel/rohd-hcl/issues/252>).
- Fixed explicit-j-bit infinity and NaN encodings and quiet/signaling NaN classification.
- Fixed E4M3 exponent limits and prevented finite results from rounding into its reserved NaN encoding (<https://github.com/intel/rohd-hcl/issues/115>).
- Fixed `FloatingPointValuePopulator.random(excludeInfinity: true)` for formats without infinity.
- Fixed `FloatingPointValue.isLegalValue()` accepting explicit-j-bit unnormal encodings.

#### Subnormal handling

- Fixed `FloatingPointValue.ulp()` for subnormal values and removed its dependency on host `double` precision (<https://github.com/intel/rohd-hcl/issues/206>).
- Fixed zero multiplication with a widened output exponent in `FloatingPointMultiplierSimple` (<https://github.com/intel/rohd-hcl/issues/194>).
- `FloatingPointSqrtSimple` now reports underflow when an inexact result remains subnormal.

#### Fixed-point fixes

- Added `FixedPoint.multiply` to produce a correctly signed, full-width product.
- Fixed `FixedPointValuePopulator.canStore()` to use the rounded value and the asymmetric two's-complement range.

#### Integer arithmetic component fixes

- Preserved independent runtime signedness controls for multipliers and multiply-accumulates, including unnamed controls, and allowed one named signal to control both compression-tree multiplier operands. Conflicting scalar runtime-control input names now throw instead of silently aliasing.
- Fixed `GeneralDotProduct` truncating intermediate sums and sign-extending unsigned products in uneven reduction trees. Static and runtime operand signedness now control partial-sum extension.
- Fixed `GeneralDotProduct` passing static signedness to child multipliers as constant-valued runtime ports, and strengthened automatic definition names with lane count, operand widths, radix, implementation identity, and signedness.
- Fixed runtime-signed `GeneralDotProduct` synthesis by keeping its signed-extension control inside the inline reduction generator rather than capturing a parent signal across a reduction-module hierarchy boundary.
- Fixed `CarrySaveMultiplier` ignoring `enable` instead of stalling every pipeline stage.

#### Flow Control

- Fixed `AsyncFifo` incorrectly advancing its write pointer when full and its read pointer when empty.

#### Encodings

- Replaced `BinaryToGrayConverter` and `GrayToBinaryConverter`'s `O(2^width)` `Case`-based logic with linear XOR-based conversion.

#### Floating-point arithmetic

- Floating-point overflow uses a full magnitude comparison without an always-false mantissa comparison.
- Made `FloatingPointValue.operator /` exact and correctly rounded for arbitrary widths, removing its host-`double` dependency (<https://github.com/intel/rohd-hcl/issues/113>).
- Fixed `FloatingPointMultiplierSimple` when the output format is narrower than its inputs (<https://github.com/intel/rohd-hcl/issues/194>).
- Fixed `FloatingPointValue()` forwarding of the `signed` argument.

### Tooling and compatibility

- Updated analysis settings and added `pana` validation for pub.dev scoring (<https://github.com/intel/rohd-hcl/issues/262>, <https://github.com/intel/rohd-hcl/pull/263>).
- Updated source and analysis configuration for newer Dart lints (<https://github.com/intel/rohd-hcl/pull/282>, <https://github.com/intel/rohd-hcl/pull/300>).
- Updated GitHub workflows to Node.js 24 (<https://github.com/intel/rohd-hcl/pull/288>).
- Updated compatibility to ROHD 0.6.11 and set the Dart SDK range to `^3.6.0`.
- Pointed the root and confapp `dependency_overrides` for ROHD and its UI packages at `intel/rohd` `main`, so checked-in builds resolve from git rather than local paths.

### Verification and maintenance

- Added common smoke coverage for the generic `FloatingPointValue` and all named formats (<https://github.com/intel/rohd-hcl/issues/133>).
- Corrected the floating-point truncating exhaustive test's overflow oracle.
- Extended typed storage regressions to check unpacked payloads with Icarus and to compare plain and typed FIFOs with SystemC using explicit clock edges.
- Expanded exhaustive coverage for conversions, rounding, floating-point arithmetic, fixed-point multiplication, and multiply-accumulate widths.
- Reduced redundant randomized/exhaustive test matrices and deferred parameterized DUT construction until test execution, retaining boundary and configuration coverage while lowering test time and peak simulator memory.
- Re-enabled `previousFloatingPointValue` regressions after the upstream ROHD fix (<https://github.com/intel/rohd/pull/565>).
- Resolved stale arithmetic TODOs where exhaustive testing confirmed the existing implementation.
- Added copyright and author headers to all source, test, and example Dart files that lacked them.

### Known issues

- Berkeley TestFloat integration remains unimplemented (<https://github.com/intel/rohd-hcl/issues/135>).
- `MultiCycleDivider` improvements remain in a stale pull request (<https://github.com/intel/rohd-hcl/issues/139>).
- A 4:2 `ColumnCompressor` remains in a stale pull request (<https://github.com/intel/rohd-hcl/issues/120>).
- Static range analysis cannot prune overflow/underflow logic when bounds or initial-value ranges are dynamic; those checks are conservatively retained.
- `CompressionTreeMultiplyAccumulate` can discard precision when `c` exceeds its natural accumulation width; `GenericMultiplyAccumulate` does not.
- Potential optimizations remain in compact sign extension.
- Potential optimizations remain in `FixedToFloat` exponent prediction.
- Potential optimizations remain in the dual-path floating-point adder N-path.

## 0.2.1

- New Components:
  - Added an integer `DotProduct` component (<https://github.com/intel/rohd-hcl/pull/243>).
  - Added a `ResettableEntries` capability allowing us to initialize memories (<https://github.com/intel/rohd-hcl/pull/253>).
  - Added a new value type, `SignMagnitudeValue`, to use in testing (<https://github.com/intel/rohd-hcl/pull/232/>) and potentially for components.
- Added constraint generation to `random()` for `FixedPointValuePopulator` and `FloatingPointValuePopulator` which allows for generating random values in those types constrained by a fixed range, inclusive or exclusive (`gte`, `gt`, `lt`, `lte`), and in the case of `FloatingPointValue`, normal or subnormal numbers in that range (<https://github.com/intel/rohd-hcl/pull/232/>).
- Improved SystemVerilog output:
  - Improved default `Module` definition and instance naming throughout (<https://github.com/intel/rohd-hcl/pull/227>).
  - Improved output of SystemVerilog internal signal names throughout (<https://github.com/intel/rohd-hcl/pull/237>, <https://github.com/intel/rohd-hcl/pull/244>).
- Added `FixedPointValue` and `FloatingPointValue` operators including negation, and comparison.
  - For `FixedPointValue` this is a deprecating change as previous operators returned `LogicValue` and their future operators will return `bool` (<https://github.com/intel/rohd-hcl/pull/232/>).  For now, `bool` return methods are provided for transitioning:  `.ltBool`, `.lteBool`, `.gtBool`, and `.gteBool`.  They will be deprecated in the future for `operator <`, `operator <=`, `operator >` and `operator >=`, respectively.
- Added dynamic sign extension capability to `ReductionTree` (<https://github.com/intel/rohd-hcl/pull/246/>).
- Bug fixes:
  - Fixed bug (<https://github.com/intel/rohd-hcl/issues/239>) denormals-as-zero (DAZ) support when computing effective subtraction in floating point addition.
  - Fixed build failure (<https://github.com/intel/rohd-hcl/issues/240>) in `MultiplyAccumulate`.
- Updates for current ROHD version 0.6.6 (<https://github.com/intel/rohd/releases/tag/v0.6.6>) compatibility:
  - Updated `FIFO` to return the `LogicType` instead of just `Logic` (<https://github.com/intel/rohd-hcl/pull/254>), leveraging ROHD 0.6.6's `addTypedInput` and `addTypedOutput` capabilities.
  - Fixed use of deprecated `Port` (<https://github.com/intel/rohd-hcl/pull/231>), which is now `Logic.port` in ROHD.
  - Updated implementations of `Interface` classes to add the required `clone()` method (<https://github.com/intel/rohd-hcl/pull/245>)
- Improved internal code documentation to use more references of types (<https://github.com/intel/rohd-hcl/pull/223>).

## 0.2.0

- Added extensive variable-width floating-point support:
  - Added support classes `FloatingPointLogic` and `FloatingPointValue` (<https://github.com/intel/rohd-hcl/pull/97>), (<https://github.com/intel/rohd-hcl/pull/110>), (<https://github.com/intel/rohd-hcl/pull/131>), (<https://github.com/intel/rohd-hcl/pull/156>), (<https://github.com/intel/rohd-hcl/pull/175>), (<https://github.com/intel/rohd-hcl/pull/134>).
  - Added `FloatingPointAdder` abstract component API with implementations `FloatingPointSinglePathAdder` and `FloatingPointDualPathAdder` (<https://github.com/intel/rohd-hcl/pull/106>), with pipelining (<https://github.com/intel/rohd-hcl/pull/126>), (<https://github.com/intel/rohd-hcl/pull/182>).
  - Added explicit J-Bit option for `FloatingPointValue`  and `FloatingPointLogic` (<https://github.com/intel/rohd-hcl/pull/193>) as well as in the `FloatingPointAdderSinglePath` and `FloatingPointAdderDualPath`.  This allows for unnormalized floating-point representation by storing the leading '1' or j-bit in the mantissa.
  - Modified `FloatingPointValue` and `FloatingPointLogic` to support denormal-as-zero (DAZ) and flush-to-zero (FTZ) (<https://github.com/intel/rohd-hcl/pull/212/>).  Implemented in `FloatingPointAdderSinglePath` and `FloatingPointAdderDualPath`.
  - Added `FloatingPointConverter` component (<https://github.com/intel/rohd-hcl/pull/123>), (<https://github.com/intel/rohd-hcl/pull/161>) to convert between different widths of `FloatingPointLogic`.
  - Added `FloatingPointMultipler` base API with `FloatingPointMultiplierSimple` implementation component (<https://github.com/intel/rohd-hcl/pull/152>), (<https://github.com/intel/rohd-hcl/pull/160>).
  - Added square root components for floating-point (<https://github.com/intel/rohd-hcl/pull/188>).
- Added fixed-point support classes `FixedPointLogic` and `FixedPointValue` (<https://github.com/intel/rohd-hcl/pull/99>), (<https://github.com/intel/rohd-hcl/pull/132>), (<https://github.com/intel/rohd-hcl/pull/167>), (<https://github.com/intel/rohd-hcl/pull/172>), (<https://github.com/intel/rohd-hcl/pull/208>).
- Added `StaticOrRuntimeParameter` configuration class which provides API support for configuration of a hardware feature within a component using a single parameter for either static configuration with a `bool` or dynamic configuration with a `Logic` signal (<https://github.com/intel/rohd-hcl/pull/214>).
- Added AXI4 interface with functional model (<https://github.com/intel/rohd-hcl/pull/159>).
- Added Control Status Register capabilities (<https://github.com/intel/rohd-hcl/pull/151>), (<https://github.com/intel/rohd-hcl/pull/205>), (<https://github.com/intel/rohd-hcl/pull/197>).
- Added `Sum` and `Counter` components (<https://github.com/intel/rohd-hcl/pull/89>) which are fully-featured capabilities to track counters with multiple inputs and various options to handle overflow.
- Added `Serializer` and `Deserializer` components (<https://github.com/intel/rohd-hcl/pull/92>) which handle marshalling and unmarshalling of data onto wider or narrower interfaces.
- Added `ReductionTree` module and `ReductionTreeGenerator` component (<https://github.com/intel/rohd-hcl/pull/155>), (<https://github.com/intel/rohd-hcl/pull/180>), (<https://github.com/intel/rohd-hcl/pull/204>) which allow generalized reduction operations of arbitrary radix with pipelining.
- Added `Extrema` component (<https://github.com/intel/rohd-hcl/pull/93>).
- Added clock gating componentry (<https://github.com/intel/rohd-hcl/pull/96>), (<https://github.com/intel/rohd-hcl/pull/111>).
- Added fast `RecursiveModulePriorityEncoder` (<https://github.com/intel/rohd-hcl/pull/178>) to complement `ParallelPrefixPriorityEncoder`.
- Added `OnesComplementAdder` component (<https://github.com/intel/rohd-hcl/pull/85>).
- Added `CompoundAdder` and `CarrySelectOnesComplement` adder components (<https://github.com/intel/rohd-hcl/pull/98>), (<https://github.com/intel/rohd-hcl/pull/178>).
- Added extensive integer multiplication support:
  - Added multiplier componentry such as parameterizable Booth-encoders, different kinds of sign extension on a partial-product array, delay-driven Wallace tree compression, and selection of differnt kinds for final adders (<https://github.com/intel/rohd-hcl/pull/85>).
    - Added special visualization of partial-product arrays for debug (<https://github.com/intel/rohd-hcl/pull/102>),  (<https://github.com/intel/rohd-hcl/pull/107>).
    - Added support for pipelining (<https://github.com/intel/rohd-hcl/pull/118>), (<https://github.com/intel/rohd-hcl/pull/137>), (<https://github.com/intel/rohd-hcl/pull/138>).
    - Added support for rectangular multiplication and multiple kinds of sign extension (<https://github.com/intel/rohd-hcl/pull/154>).
  - Added components `CompressionTreeMultiplier` and `CompressionTreeMultiplyAccumulate` supporting signed and unsigned operands, both statically and logically controlled, rectangular multiplication, Booth encoding with radices 2,4,8, and 16, delay-driven Wallace tree, and configurable final adder, all  with exhaustive narrow-width testing (<https://github.com/intel/rohd-hcl/pull/144>).
  - Added wrapper class `NativeMultiplier`  (<https://github.com/intel/rohd-hcl/pull/125>).
- Added integer `MultiCycleDivider` (<https://github.com/intel/rohd-hcl/pull/87>), (<https://github.com/intel/rohd-hcl/pull/117>), (<https://github.com/intel/rohd-hcl/pull/129>), (<https://github.com/intel/rohd-hcl/pull/141>).
- Added Parallel Prefix Tree components:   adding `ParallelPrefixAdder`, `ParallelPrefixEncoder`, `ParallelPrefixIncr`, `ParallelPrefixDecr` and `ParallelPrefixOrScan` (<https://github.com/intel/rohd-hcl/pull/77>), fixing Issue (<https://github.com/intel/rohd-hcl/issues/12>).  The types of prefix trees supported are `Kogge-Stone`, `Sklansky`, `Brent-Kung`, and `Ripple`.
- Added Ready-Valid Bus Functional Model (<https://github.com/intel/rohd-hcl/pull/69>).
- Added `HammingEccTramsitter` and `HammingEccReceiver` componentry with SECC/SEDDED/SECDED, and SEDDEDTED (<https://github.com/intel/rohd-hcl/pull/74>).
- Added `BinaryToGray` and `GrayToBinary` conversion components (<https://github.com/intel/rohd-hcl/pull/54>).
- Added `EdgeDetector` component (<https://github.com/intel/rohd-hcl/pull/75>).
- Added Serial Peripheral Interface componentry and functional modeling (<https://github.com/intel/rohd-hcl/pull/148>).
- Added `Find-Nth` component (<https://github.com/intel/rohd-hcl/pull/187>).
- Modified `ShiftRegister` component to support async reset and different stage reset values (<https://github.com/intel/rohd-hcl/pull/105>).
- Modified tree form of `OneHotToBinary` to add error generation (<https://github.com/intel/rohd-hcl/pull/211>).
- Fixed bugs in `FifoChecker` sampling at clock edges that caused failures. (<https://github.com/intel/rohd-hcl/pull/70>).
- Updated `ApbTracker` for configurable widths and data (<https://github.com/intel/rohd-hcl/pull/71>).
- Breaking:  `ParityTransmitter` deprecates `parity` for `code`,`checkError` for `error` and `originalData` for `data`.
- Fixed memory model for read-after-write or read on non-zero latency (<https://github.com/intel/rohd-hcl/pull/72>).
- Fixed bug in `SparseMemoryStorage` (<https://github.com/intel/rohd-hcl/pull/195>).
- Improved `MemoryStorage` read (<https://github.com/intel/rohd-hcl/pull/176>).
- Added online schematic generation in the web generator application using [yoWASP](https://yowasp.org/) (WebAssembly form of the [yosys](https://github.com/YosysHQ/yosys) logic synthesis tool) and [d3schematics](https://github.com/Nic30/d3-hwschematic) graphics ([SVG](https://en.wikipedia.org/wiki/SVG)) generation (<https://github.com/intel/rohd-hcl/pull/84>).
- Modified code to be compatible with ROHD 0.6.0 (<https://github.com/intel/rohd-hcl/pull/150>).
- Modified code to be lint-compatible with Dart 3.8 (<https://github.com/intel/rohd-hcl/pull/202>).
- Updated flutter to version 3.27.0 (<https://github.com/intel/rohd-hcl/pull/212/>).
- Added flutter to devcontainer (<https://github.com/intel/rohd-hcl/pull/79>).
- Fixed documentation linting to be compatible with Dart 3.3.0  and above (<https://github.com/intel/rohd-hcl/pull/80>).

## 0.1.0

- The first formally versioned release of ROHD-HCL.
