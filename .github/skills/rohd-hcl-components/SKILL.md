---
name: rohd-hcl-components
description: Use when choosing or composing ROHD-HCL components for a hardware design, or designing, implementing, reviewing, or debugging reusable components and their interfaces, tests, or documentation.
argument-hint: Describe the component or composition and its behavioral requirements
---

# ROHD-HCL component development

Use the ROHD `rohd-hardware` skill for framework fundamentals when available.
The component authoring guide covers
[wiring patterns](../../../doc/Component.md#wiring-patterns) and
[early elaboration](../../../doc/Component.md#early-elaboration-and-nested-modules).
This skill covers HCL-specific design.

## Find and compose existing components

For an application with a supplied brief and smoke test, first identify the
top-level ABI, the working directory, and the smoke entry point. Use the
provided test adapter and command; read their implementation only when
diagnosing a failure.

1. Sketch the design as a chain or graph of named operations before writing
   signal-level logic. For each boundary, identify the typed payload, clock,
   stallability, ordering, and what accepts an item and frees its capacity.
2. Pick candidates from the table. If the
   [common API patterns](#common-constructor-and-payload-apis) or a supplied
   wiring example cover the constructor and contract, wire the parent and
   build it rather than rereading the implementation. Otherwise, check the
   exact signature or one example for the missing argument, payload, or
   timing contract. Use the [component index](../../../doc/README.md) only
   if the role is still unclear. Compile with the public
   `package:rohd_hcl/rohd_hcl.dart` import, not `lib/src`.
3. Use a component that owns the required behavior before composing lower-level
   storage or handshakes. Reusing a FIFO does not replace tag matching,
   retirement ordering, or commit logic. Before writing custom state, name
   which contract the reusable block cannot meet. Keep custom logic limited
   to that gap and application policy. For a reusable gap, use a domain-neutral
   typed API with explicit policy points. Follow
   [component design and ownership](../../../CONTRIBUTING.md#component-design-and-ownership)
   and preserve existing behavior and compatibility.

Before choosing parts, read the guide for each protocol the design touches.
Each opens with a chooser table of sibling components:
[ready/valid](../../../doc/components/ready_valid.md),
[credit](../../../doc/components/credit.md),
[tagged flow](../../../doc/components/tagged_flow.md) for work that
completes out of order,
[interconnect](../../../doc/components/interconnect.md) for shared targets,
and [protocol composition](../../../doc/components/protocol_composition.md)
for cores and shells. If a component's contract rules out what you need,
such as reply order, stalls, or capacity, find the sibling that allows it
in that chooser before writing custom logic.

| Need | Start with |
| --- | --- |
| Parent schedules every action, or stages run in lockstep | An action-driven core or valid-only pipeline. Keep fixed timing where it works; a shared clock alone does not ensure lockstep. |
| Same-clock stages can stall independently | Ready/valid. Use `ReadyValidQueue` for burst storage, `ReadyValidRegisterSlice` to cut timing paths, or `ReadyValidFixedLatency` to reserve result capacity around a core that cannot stall. |
| Send over a pipelined link using receiver capacity | Use [credit transport](../../../doc/components/credit.md) only if each credit guarantees admission for a defined unit and returns on release. For ready/valid endpoints, pair `ReadyValidToCreditAdapter` with `CreditToReadyValidAdapter`. |
| Cross clock domains | Use `ReadyValidAsyncFifo` or a dedicated credit CDC bridge, not an ordinary or delayed handshake. |
| Route, copy, or arbitrate streams | `ReadyValidDemux` selects one destination; `ReadyValidSelectiveFork` tracks acceptance of each selected copy; `ReadyValidRoundRobinMux` arbitrates sources. See [routing and joining](../../../doc/components/ready_valid.md#routing-and-joining). |
| Match independent replies | `ReadyValidJoin` pairs by arrival position. [`ReadyValidTaggedJoin`](../../../doc/components/tagged_flow.md#joining-independently-reordered-branches) reserves tags and matches reordered operands. Use the linked example to derive its typed result. |
| Retire out-of-order replies in request order | [`ReadyValidBufferedResponseRetirement`](../../../doc/components/tagged_flow.md#completion-and-retirement) accepts later replies while waiting for the oldest. Use [separate order groups](../../../doc/components/tagged_flow.md#example-order-replies-within-each-client) when clients or IDs can advance independently. A completion entering a buffer is not necessarily the event that releases its tag. |
| Commit a result with conditional side effects | [`ReadyValidAtomicCommitBoundary`](../../../doc/components/tagged_flow.md#completion-and-retirement) retains a candidate and strobes only the required sinks on the commit edge; those sinks must be able to assert `ready` independently of `valid`. Check whether the spec constrains raw `valid` or only transfers. |
| Share targets among clients, or connect network nodes | Choose [interconnect](../../../doc/components/interconnect.md) by contract: `ReadyValidRequestResponseRouter` needs replies in request order; `ReadyValidRequestResponseFabric` routes tagged replies in any order, such as cache hits that pass misses. `Switch` routes offers and `MeshRouter` routes addressed mesh beats; each has a ready/valid shell. |
| Route one APB requester to address windows | `ApbAddressDecoder` routes APB4 requests to disjoint windows; it does not rebase addresses. Check the [APB contract](../../../doc/components/amba/apb.md#sharing-a-requester) for required pins and unmapped accesses. |
| Store words or share a memory port | Start with the [memory guide](../../../doc/components/memory.md#choose-a-memory). Use `MemoryPortArbiter` or its ready/valid shell when raw read responses need per-client reservation and buffering. |
| Select bytes in a wider memory beat | `SubwordAccess` handles naturally aligned little-endian lanes and masks; it does not issue requests, handle traps, or retain metadata for delayed reads. See [memory access composition](../../../doc/components/memory.md#memory-access-composition). |
| Search keys or construct a cache | Choose an [associative component](../../../doc/components/associative_memory.md#choose-an-associative-component) by lookup timing, update behavior, result shape, and backing. [`ReadyValidWriteBackCache`](../../../doc/components/associative_memory.md#write-back-cache) caches reads and writes in front of a slower ready/valid store. `ReadThroughCache` covers one read miss of immutable data, without response backpressure. |
| Detect or correct data errors | Choose the [codec and transport](../../../doc/components/ecc.md#engines-and-transport) separately. Start with [`BchCode` and `BchSingleErrorDecoder`](../../../test/error_checking/bch/bch_single_error_decoder_test.dart) for one-bit BCH correction or [`HsiaoEccReceiver`](../../../test/error_checking/protection/hsiao_grouped_parity_test.dart) for Hsiao SECDED. Check code layout and status; use `ProtectedSynchronousMemory` for protected storage. |
| Build an inference datapath | Start with [inference building blocks](../../../doc/components/inference.md#choose-building-blocks): attention, tensor storage and movement, numeric operations, and tile layout are separate choices. |
| Remove holes or change frame width | [`LaneCompactor`](../../../doc/components/layout.md#compaction-and-counted-windows) packs selected lanes in order and returns a count. [`ReadyValidFrameUnpacker`](../../../doc/components/layout.md#frames) sends counted lanes as narrower beats. Use [serialization](../../../doc/components/serialization.md) for fixed-size arrays. |

- Keep protocol-neutral functionality separate from ready/valid or credit
  transport, buffering, and accounting when the core is independently useful.
- Names are search clues, not a substitute for checking ports and contracts.
  Many neutral cores have a plain name and their shells use `ReadyValid`,
  but established inference APIs have exceptions: `FixedPointAttention` is a
  ready/valid shell and `FixedPointAttentionCore` exposes actions.
  `TensorTileMulticast` is an action core; `ReadyValidTensorTileMulticast`
  is its ready/valid shell. `TensorTileMulticastCore` is deprecated.
  `SynchronousScanAssociativeMemory` scans a synchronous key store that may
  use different backings.
- `MemoryReadResponseBuffer` holds a configurable number of raw read responses;
  `SingleEntryMemoryReadResponseBuffer` is its one-entry form. Their
  `responseReady` indicates space for a response now, not a reservation for
  a future response. Account for buffered and outstanding reads before issuing; see
  [memory access composition](../../../doc/components/memory.md#memory-access-composition).
- ROHD owns fundamental signals, simulation, and backend generation; HCL owns
  reusable hardware and component-specific models; ROHD-VF owns verification
  infrastructure. Do not introduce an upstream dependency on HCL or VF.

## Common constructor and payload APIs

Import `package:rohd/rohd.dart` for signals and ports. Use the value returned
by `addInput('word', word, width: word.width)` or
`addTypedInput('request', request)` inside the module. For an optional
clock, `final localClk = addInput('clk', clk ?? Logic());` gives a non-null
local port; do the same for reset and use those locals in children and
`Sequential`. Drive the `addOutput` result with `<=`.

| Need | Constructor and access |
| --- | --- |
| Repeated scalar lanes | `LogicArray([n], w, name: 'lanes')` creates `n` lanes of width `w`; use `lanes.arrayElements[i]`. Pack with `lanes.arrayElements.rconcat()` when lane zero belongs in the low bits. |
| Repeated structured lanes | `TypedLogicArray<Beat, LogicValue>([n], Beat.new)` uses a fresh `Beat` for each lane. The builder accepts optional `{String? name}`. |
| Sparse or dense lane record | `MaskedLanes(lanes, mask)` exposes `lanes` and `validMask` (one bit per lane); `CompactedLanes(lanes, countWidth: widthFor(n + 1))` exposes `lanes`, `validCount`, and `consumedMask`. |
| Frame or count | `Frame(payload)` exposes `data` and `last`. `CountedFrame(payload, countWidth: widthFor(n + 1))` also exposes `validElements` for up to `n` lanes. |
| Tag or pair | `Tagged(payload, tagWidth: tagWidth)` exposes `tag` and `data`. `JoinedPayload(left, right)` exposes `first` and `second`. |
| Ready/valid link | `ReadyAndValidInterface(payload)` has independent ready and valid; `ValidThenReadyInterface(payload)` lets ready depend on valid; `IrrevocableReadyValidInterface(payload)` also holds the offer until acceptance. Each exposes `data`, `valid`, `ready`, and `accepted` (`valid & ready`). |

- Stateful transport blocks such as `ReadyValidRegister` take `clk:`,
  `reset:`, `upstream:`, and `downstream:`. `ReadyValidQueue` also needs
  `depth:`.
- `ReadyValidTaggedJoin` takes `clk:`, `reset:`, `reserve:`, `first:`,
  `second:`, `downstream:`, and `capacity:`. A typical `reserve` is a
  `ValidThenReadyInterface<Logic>` carrying only the tag. Use independent
  ready/valid links with `Tagged` operands and an irrevocable
  `Tagged<JoinedPayload<A, B>>` link for the result. Derive the pair from
  unrenamed clones of the two operand payloads.
- `LaneCompactor(maskedLanes: input, countWidth: widthFor(n + 1))`
  is combinational. Read its `compactedLanes` output port; the
  parent, not the compactor, owns the handshake.
- A `Logic` can belong to only one `LogicStructure`. To wrap a member of
  an existing payload, construct the new payload with `member.cloneTyped()`
  and drive that clone from `member`. Cloning does not connect signals.

## Model typed payloads first

- Use `LogicStructure` for a semantic payload and `TypedLogicArray` for
  repeated structured lanes, entries, or slots. Avoid parallel lists of
  correlated fields when one typed payload expresses the contract.
- Give constants the intended field width. For a packed scalar mux with a
  runtime selector and `Const` arms, write
  `mux<Logic>(select, Const(2, width: 2), Const(0, width: 2))`, including
  inside nested muxes. An inferred `Mux<Const>` cannot drive a runtime
  result. For structured muxes, keep the concrete payload type and use
  compatible branch schemas.
- Keep payload semantics separate from transport interfaces.
- Preserve declared payload shape and semantic metadata through ports and
  storage. Equal width alone is insufficient for two declared schemas; a packed
  `Logic` bridge is intentional and does not convert formats. When multiple
  declared sources share storage or selection, check them pairwise.
  In HCL implementation code, use ROHD's `rohdPayloadsCompatible` for a
  connection or for shared or selected payloads, and `sameRohdPayloadShape`
  for a strict comparison; pass `allowRenamedClones: true` only where the
  contract allows renamed clones.
- Use `addTypedPayloadOutput` when an output must retain an existing payload's
  width and declared shape. Use ROHD's `addTypedOutput` with an appropriate
  generator for an independently defined output, not as a substitute for
  checking against an existing schema. Use `cloneTypedPayload` for checked
  retained or detached clones and `cloneInterfacePayload` for interface
  schemas that may be widened scalar constants.
- Reuse HCL's internal payload helpers only inside HCL, and follow the
  [payload schema guide](../../../doc/components/payload_schemas.md) for
  strict comparisons, constants, port directions, and upstream migration.
  Validate at construction time without adding checking hardware.

## Wire component boundaries

- Inside a module, drive logic from the local ports returned by registration
  (for example, `addInput` or `addPairInterfacePorts`). Those copies belong
  to that module, not to its parent.
- In the parent, create one interface for a link and pass the same instance
  to both child constructors. Use that parent-owned instance to inspect the
  handshake or payload. Do not wire through `producer.downstream` or
  `consumer.upstream`; even public Dart fields can hold child-local port
  copies. Read documented child output ports for status outside the link.
- Check the payload schema and the
  [ready/valid contracts](../../../doc/components/ready_valid.md#interfaces-and-handshaking).
  The producer drives `valid` and data; the consumer drives `ready`. Do not
  directly connect a producer that waits for `ready` to a consumer that
  waits for `valid`.
- For a join or a new typed link, make endpoints from one schema factory or
  use an unrenamed `cloneTyped()` of the actual payload. Keep nested fields,
  array layout, and formats unchanged. Use the
  [tagged join example](../../../doc/components/tagged_flow.md#joining-independently-reordered-branches)
  rather than restating the result layout by hand.

For example, in a parent's constructor with registered `clk`, `reset`,
`upstream`, and `downstream` ports:

```dart
final link =
    IrrevocableReadyValidInterface<Logic>(Logic(name: 'data', width: 8));
ReadyValidRegister<Logic>(
    clk: clk, reset: reset, upstream: upstream, downstream: link, name: 'first');
ReadyValidRegister<Logic>(
    clk: clk, reset: reset, upstream: link, downstream: downstream, name: 'second');
```

Construct and build the enclosing parent early with the real schemas and
interfaces. This catches constructor-time type and schema errors as well as
elaboration errors. Then verify a transfer through it under backpressure;
a successful build does not check handshake behavior.

## Iterate in the native simulator

- Run design code through `dart test -r compact test/your_test.dart`,
  including generators and RTL export, and reset the simulator between
  tests. Do not iterate with `dart run` or `dart compile`: they recompile
  the whole program on every invocation, while the test runner reuses an
  incremental kernel. The reporter affects only progress output.
- Resolve dependencies with `dart pub get`. In a cold workspace, warm
  `dart test` with a small test in the same package that imports the public
  ROHD and ROHD-HCL libraries; a hello-world test does not warm those
  imports. Keep `.dart_tool/test/` between runs. See the
  [warm-up example](../../../CONTRIBUTING.md#cloning-and-running-the-tests).
- To compare microarchitectures, build each candidate inside
  `MemoryConfigurationScope.run(const MemoryConfiguration(backing:
  MemoryBacking.model), build)`. Supported memories, caches and FIFOs then
  use [behavioral storage](../../../doc/components/behavioral_models.md#explicit-selection-versus-scoped-defaults)
  with the same ports and cycle timing. Build without the scope for RTL,
  and compare both on one short workload before trusting the model.
- Use short directed workloads that expose the structural difference, and
  run several candidates in one test process. Keep long regressions for
  the chosen design.
- Export RTL only when needed, from the already-built module after the
  checks pass, not from a separate Dart program.
- If a warmed test is slow, separate runner startup, module build,
  simulation steps and RTL export before changing timeouts or clearing
  caches. With a subprocess driver, report its exit and diagnostics; when
  filtering test output through a pipeline, preserve the exit status.

## Export SystemVerilog

Construct the requested top-level `Module` with the required `definitionName`.
Build it with `await top.build()`, then write `top.dumpSystemVerilog()` to the
requested `.sv` file. This is the public ROHD API for exporting the complete
hierarchy into one string.

Keep typed payloads unless the RTL boundary must be flat. Yosys 0.33's
`read_verilog -sv` cannot parse ports with multiple packed dimensions. Prefer
a frontend that supports them, such as `read_slang` in a recent Yosys build.
If a legacy parser is mandatory, use a single packed `Logic` vector at the
affected port where the interface permits it. Check the whole hierarchy:
flattening only the top ports does not change child port declarations. See
[packed port compatibility](../../../doc/components/payload_schemas.md#packed-port-compatibility).

## Specify and verify behavior

- Document interfaces, supported configurations, timing, ordering, reset,
  backpressure and collision behavior as applicable. Include widths,
  signedness, overflow and X/Z behavior where relevant.
- For new public names, describe the operation and important boundary or
  lifecycle distinction; use consistent names for related cores, shells,
  payloads, and models. Check established names and compatibility before
  renaming or introducing aliases.
- Distinguish an index ranging through `N - 1` from a count that must represent
  `N`; extend an index before adding one to form a full-capacity count. Test
  capacity boundaries including one and powers of two.
- Add focused behavioral and nested parent-hierarchy tests for new behavior.
  Exercise motivating configurations and edge cases. For compositions, check
  actual transfers and payload order under stalls and reset, not just each
  child's behavior in isolation. Validate generated hardware or additional
  simulation backends where relevant and available.
  For typed boundaries, cover incompatible same-width schemas, intentional
  packed bridges, malformed clones or output generators, and relevant
  constants and renamed clones.
  Follow the [component authoring guide](../../../doc/Component.md) and
  [contribution checklist](../../../CONTRIBUTING.md#adding-a-new-component).
- Keep user-facing usage in the linked component documentation and update the
  changelog for user-visible changes. Run the repository's formatting, analysis
  and relevant tests unless the task explicitly limits validation.
