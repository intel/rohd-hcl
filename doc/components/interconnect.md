# Ready/Valid Interconnect

Start with the [ready/valid routing primitives](ready_valid.md#routing-and-joining).
Use `ReadyValidSwitch` when each input offers one destination at a time, or
`ReadyValidFrameSwitch` when accepted beats must stay together until the final
beat of a frame. The same routing mechanisms are also available without
ready/valid ports.

| Need | Component | Key requirement |
| --- | --- | --- |
| Connect independently scheduled ports without buffering | [`Crossbar` or `Switch`](#lightweight-action-fabrics) | Supply matches or per-input destinations and service actions from the parent. |
| Share one memory, accelerator, or other ordered target among several clients | `ReadyValidRequestResponseRouter` | The target returns complete replies in accepted-request order. For replies in any order, use the fabric in the next row. |
| Connect tagged clients to one or more address-mapped managers that may reply out of order | [`RequestResponseFabric` or `ReadyValidRequestResponseFabric`](#non-coherent-requestresponse-fabric) | One beat per transaction direction; managers echo client identity and tag. |
| Let one input send to a free destination while another destination is stalled | `ReadyValidVirtualOutputQueueSwitch` | Traffic is single-beat or independently routed per beat; order is preserved per input/output pair, not across destinations. |
| Route several ordered words per port per cycle | [`ReadyValidCountedSpeedupSwitch`](#counted-speedup-switch) | Endpoints exchange counted bundles and the input storage supports the requested lane count. |
| Route independent beats between rectangular mesh neighbors | [`MeshRouter` or `ReadyValidMeshRouter`](ready_valid.md#xy-mesh-routers) | Each beat carries its own typed destination coordinate. |
| Share a physical link among credit-gated virtual channels | [`ReadyValidVirtualChannelRouter`](ready_valid.md#routing-and-joining) or its [recoverable variant](ready_valid.md#recoverable-virtual-channel-links) | Return credits when receiver slots are freed. Select the recoverable variant when partial packets must be aborted hop by hop. |
| Route results that can overtake each other | [Tagged flow](tagged_flow.md) | Requests and responses carry a live identity. An owner FIFO is not enough. |

These are same-clock components, not AXI controllers. Use
[protocol adapters and dedicated CDC](dataflow.md) where required.

## Lightweight Action Fabrics

`Crossbar<T>` moves typed payloads through a caller-supplied legal matching
matrix. Bit `input * outputCount + output` selects a connection, with at
most one selection per row and column. The parent supplies `inputOffers`
and `outputServices`; `inputAccepted` and `outputAccepted` identify the
transfers on that edge. Use it when the parent already owns arbitration.

`Switch<T>` builds the match from one destination per input. It arbitrates
each output independently and defaults to round-robin advancement on
accepted transfers. Choose an extra destination encoding if an address
decoder can miss, even when the number of outputs is a power of two.
An offered out-of-range destination asserts `invalidRoute` and does not
transfer. Neither core adds storage or guarantees a held offer. Reset
resets switch arbitration, not the surrounding queues.

`ReadyValidCrossbar` and `ReadyValidSwitch` preserve the transparent
ready/valid boundaries, with no added cycles. In direct compositions,
attach each direction separately. For example, put a `StorageQueue` behind a
`CreditIngressAttachmentPolicy`, provision credits to its actual capacity,
and return a credit when the switch takes its head. If the egress needs an
irrevocable offer, add a retaining stage; a match alone does not retain one.
Use the [VOQ switch](#buffered-virtual-output-queue-switch) when destination
queues, rather than a single input head, need to advance independently.

A request/response fabric can use two switches without a global owner FIFO:
decode requests by address, and route replies by a reversible client-ID
namespace. The [mixed fabric test](../../test/flow_control/control/switch_fabric_test.dart)
composes a credited client, a ready/valid client, and two ready/valid
managers. It checks slot returns under a stall and restores the clients'
original IDs even when replies overtake. Packet locking and protocol-specific
ordering remain separate from this per-beat datapath.

## Non-Coherent Request/Response Fabric

Use `ReadyValidRequestResponseFabric` with several independently paced
clients and managers. The fabric decodes unsigned addresses against disjoint
inclusive `RouteTableEntry` ranges, and two `Switch` cores arbitrate requests
and replies round-robin per output. It does not impose global reply order.
Client and manager request data must agree pairwise, as must reply data.
Packing the data field preserves its bits; it does not convert formats.

For example, given a typed `Command` with an `address` field and a typed
`Result`, connect two clients to two managers as follows:

```dart
const clients = 2;
const tagWidth = 2;
final clientRequests = List.generate(clients, (_) =>
    IrrevocableReadyValidInterface(Tagged(Command(), tagWidth: tagWidth)));
final clientResponses = List.generate(clients, (_) =>
    IrrevocableReadyValidInterface(
        Tagged(FabricResponse(Result()), tagWidth: tagWidth)));
final managerRequests = List.generate(2, (_) =>
    IrrevocableReadyValidInterface(ResourceTransaction(Command(),
        tagWidth: tagWidth, resourceCount: clients)));
final managerResponses = List.generate(2, (_) =>
    IrrevocableReadyValidInterface(ResourceTransaction(Result(),
        tagWidth: tagWidth, resourceCount: clients)));
final fabric = ReadyValidRequestResponseFabric(
  clk: clk,
  reset: reset,
  clientRequests: clientRequests,
  clientResponses: clientResponses,
  managerRequests: managerRequests,
  managerResponses: managerResponses,
  addressOf: (command) => command.address,
  addressOfName: 'commandAddress',
  addressMap: [
    RouteTableEntry.range(start: 0x10, end: 0x1f, outputPort: 0),
    RouteTableEntry.range(start: 0x20, end: 0x2f, outputPort: 1),
  ],
);
```

- A manager receives the original tag and the source client in
  `ResourceTransaction.resource`. It must echo both and may reorder replies.
  The earliest reply transfer is the edge after that manager takes its request.
- An accepted client request reserves its tag until the client takes the reply.
  The same tag is usable the following cycle, not on the reply transfer edge.
  Different clients may use the same local tag at once. The dense ownership
  table allocates one entry per representable tag per client.
- Each manager request port and client reply port has a one-entry, non-bypassing
  queue, so the first offer is visible after the enqueue edge and remains
  stable under backpressure. An unmapped request goes through one shared
  decode-error queue instead of a manager and returns the original tag with
  `decodeError` set and zero data. It follows the same tag lifetime as a normal
  request.
- A premature, unowned, wrong-manager, or duplicate buffered reply is accepted
  and discarded with the corresponding bit of `invalidResponse` asserted. An
  endpoint must return exactly one reply; there is no generation check that
  can distinguish a late duplicate from new work with the same client and tag.
- Synchronous reset suppresses transfers and clears queues and ownership.
  Reset peers together so pre-reset replies cannot alias newly issued work.
  Drive known control signals, addresses, and tags on offers.

Use the action-driven `RequestResponseFabric` to choose each transport
boundary independently. Its input acceptance bits take the offered payloads;
the parent drives each output's service action. For credit ingress, store the
offer in a provisioned queue and return the slot credit when the fabric takes
it, not when the client's transaction completes.

The [fabric regression](../../test/flow_control/control/request_response_fabric_test.dart)
checks actual transfers, out-of-order replies, errors and stalls in Dart and
generated SystemVerilog. The fabric itself does not implement AXI, TileLink,
coherence, or burst framing.

## Ordered Request/Response Router

Connect the per-client `upstreamRequests` and `upstreamResponses` lists in
matching order. `downstreamRequests` and `downstreamResponses` are the single
target's channels. The router arbitrates one request per cycle round-robin.
Declared request schemas must be mutually compatible, as must declared
response schemas; requests and responses may use different schemas. A packed
port can bridge a declared schema but does not reconcile incompatible schemas.
Each accepted request allocates one owner slot. Only acceptance of the final
response beat frees it; a final beat and a new request can share the edge
when the owner FIFO was full.

For example, two clients can share a block that queues its replies. If both
requests were accepted but the first client stalls on its reply, the target
is backpressured. The second client does not see that reply. It gets its own
reply after the first one completes.

If the target must let a later reply bypass an earlier one, use the
[tagged fabric](#non-coherent-requestresponse-fabric) instead. A cache that
answers a hit while an earlier miss is still outstanding is one example.
The fabric returns each reply to its requester by client and tag, in any
order, and also works with a single manager.

```dart
final router = ReadyValidRequestResponseRouter<Command, Frame<Result>>(
  clk: clk,
  reset: reset,
  upstreamRequests: clientRequests,
  downstreamRequests: targetRequests,
  downstreamResponses: targetResponses,
  upstreamResponses: clientResponses,
  maximumOutstanding: 4,
  responseCompletion: (reply) => reply.last,
  responseCompletionName: 'lastBeat',
);
```

Omit the predicate for single-beat replies. Give a custom predicate a stable
name distinct from `everyBeat` and other predicates used in the same design.
The router stores only owners, not data. Add a register slice if the target
requires an irrevocable request offer; response data follows the selected
target offer and inherits its stall behavior. A target whose response `valid`
waits for `ready` cannot feed a client whose `ready` waits for `valid`
without a buffer between them.

There is no empty-owner bypass: the target must not offer a same-edge
response to a request when no older request is outstanding. Such a response
is consumed and flagged on `invalidResponse`. Reset blocks both directions
and clears pending owners. Reset the target as well, or otherwise ensure
pre-reset work cannot return after new owners have been allocated.

### Action Core and Protocol Boundaries

`RequestResponseRouter<Request, Response>` is the protocol-neutral core used by
the ready/valid shell. Each requester supplies `requestOffers` and typed
`requestPayloads`. The core presents `requestAvailable` and `requestData`;
`requestService` accepts the selected offer and `requestAccepted` identifies
the requester. The target supplies a response offer, payload and completion
bit. `responseAvailable` selects the oldest recipient, its corresponding
`responseServices` action accepts the beat, and `responseCanAccept` reports
whether the target offer can transfer. An unexpected response without an owner
is accepted and flagged.

The parent can drive these actions directly and use directional attachments at
either boundary, for example an action-scheduled requester and a ready/valid
target. Requests and responses are not retained by the core: the surrounding
protocol must meet the chosen stall and retention contract. A credit boundary
needs actual reserved receiving capacity and appropriate credit returns;
the owner FIFO alone is not payload storage or a credit reservation.

## Buffered Virtual Output Queue Switch

Each input supplies a typed `PoolRequest<T>` with one destination index in
`pool`. The switch keeps a separate logical queue per input/output pair,
sharing `inputCapacity` entries across the queues for each input. An
out-of-range destination is backpressured and reported on `invalidDestination`.
All declared input and output payload schemas must be mutually compatible;
a packed port does not reconcile incompatible declared schemas.

Each output has a two-entry `ReadyValidRegisterSlice`. Arbitration considers
only outputs with an available slice slot, independently of external
`ready`. This adds one minimum cycle after the match, holds offered output
beats stable under stalls, and allows unrelated traffic to progress when an
eligible but stalled output has filled its slice. This does not reserve
ingress capacity per destination: one destination can still fill an input's
shared queue pool. A full output slice resumes admitting matches on the
cycle after it drains a slot.

The switch can commit at most one item per input and per output per cycle.
`grant` is an input-major match matrix; `committed` records acceptance
**into an output slice**, not final acceptance by the external sink. Check
external delivery with each output's `accepted`. `outputEnable` limits new
matches but never retracts a buffered offer. Reset and optional destructive
`flush` suppress transfers and clear both input queues and output slices.

The storage functor selects the per-input queue implementation, and
arbitration can use fixed priority or iSLIP-style round-robin. Neither
configuration implies a maximum matching or a network-wide progress
guarantee. Use the simpler destination switch when one head per input is
sufficient, or use a frame-aware fabric when packets must not interleave.

### VOQ Action Core and Storage

`VirtualOutputQueueSwitch<T>` separates the queueing and matching from any
particular transport. For each input, drive an `enqueue` offer and typed
`enqueueData`; an offer transfers when `canEnqueue` is high. Each
`outputServices` bit means its recipient has capacity to take a selected head
on that edge. `outputSelected` and `outputData` describe the selected transfers;
`committed` records them in input-major order. `outputEnable` additionally
restricts eligibility. A selected head must be dequeued on that edge, so a
storage implementation must clear its head-availability bit during any
refill or other hazard that prevents dequeue.

These are scheduled actions, not held output offers: selections depend on
`outputServices` and are not retained if capacity is withdrawn. An output
protocol requiring stable, irrevocable offers needs a retaining buffer.
In particular, do not connect a ready/valid consumer's `ready` directly to a
service if that consumer waits for `valid` before asserting `ready`; use a
register slice or another independently available receiving slot. Credits
likewise require real reserved capacity and returns.

The default `CachedHeadSharedMultiQueueCore<T>` uses shared register-backed
slots and provides parallel typed heads and explicit enqueue/dequeue actions.
The released `ReadyValidCachedHeadSharedMultiQueue<T>` wraps this core. The
ready/valid switch keeps its existing storage-functor parameter: an adapter
preserves custom and synchronous-memory `ParallelHeadSharedMultiQueueFunctor`
implementations, including their temporary head-refill stalls. A custom action
implementation can instead be supplied to the core through
`ParallelHeadSharedMultiQueueActionFunctor<T>`. Full storage can accept an
enqueue on the edge that a dequeue releases a slot. Reset and destructive
flush clear the queues; flush does not reset arbiter policy state.

## Counted Speedup Switch

`ReadyValidCountedSpeedupSwitch<T>` routes the leading valid lanes in a
`CompactedLanes<T>` bundle. It arbitrates over ordered prefixes of the retained
input queues, so a word never bypasses an older word on its input. Outputs use
register slices to hold their counted bundles stable under backpressure.

The [banked synchronous example](../../example/counted_speedup_switch_example.dart)
uses two inputs, two outputs, and two lanes per port. With both sinks ready,
it delivers four words in one active output cycle. That measures burst output
bandwidth, not reduced end-to-end latency or sustained throughput under stalls.

## Network-on-Chip Building Blocks

### Route Computers

- `DimensionOrderedRouteComputer` supports `DimensionOrder.xy` (default) and
  `DimensionOrder.yx`, with `dimensionOrderedTurnAllowed` for compile-time
  turn pruning.
- `MeshRouteCandidateComputer` produces a 5-bit `MeshPort` candidate mask for
  `xy`, `yx`, `westFirst`, `northLast`, `oddEven`, and `minimalAdaptive`
  algorithms.
- `LookaheadRouteComputer` precomputes both the current-hop and next-hop
  dimension-ordered `MeshPort` to take route computation off the downstream
  critical path.
- `RingRouteComputer` computes unidirectional or bidirectional shortest-path
  `RingPort` routes and asserts `crossesDateline` on wraparound hops for
  dateline virtual-channel switching.
- `TableRouteComputer` evaluates inclusive `RouteTableEntry` ranges (system
  address map) into a port index, bitmask, `noMatch`, and `multipleMatch`.

### Routers and Topologies

- `MeshRouter` and `ReadyValidMeshRouter` accept `dimensionOrder`,
  `ingressDepth`, `egressDepth`, `arbitrationPolicy`, and `pruneIllegalTurns`.
- `VirtualChannelRouter` exposes a protocol-neutral action core (`admit`,
  `take`, `ingressStatus`, `offers`) alongside `ReadyValidVirtualChannelRouter`.
  Both support `VirtualChannelSwitchAllocator.iterativeISlip` (when
  `routeVcAllocation` is enabled or `inputVcCount == 1`) and
  `outputVcCandidateGenerator` for virtual subnetworks and escape VCs.
- `MeshNetwork` / `ReadyValidMeshNetwork` wire a `columns x rows` grid of
  `MeshRouter` nodes, exposing only local endpoint ports.
- `RingRouter`, `RingNetwork`, and `ReadyValidRingNetwork` build unidirectional
  or bidirectional 1-D rings with optional `bubbleFlowControl` (requiring at
  least two free ring egress slots before local injection).

### Packetization, Width Conversion, and AXI4-Stream Bridges

- `NocPacketizer` / `NocDepacketizer` (and their `ReadyValid*` shells) reuse
  `ScheduledSerializerCore` and `ScheduledDeserializerCore` to frame typed
  `NocPacket<Header, Body>` payloads into `FlitType` (`single`, `head`, `body`,
  `tail`) `NocFlit` beats and reassemble them.
- `FlitWidthDownsizer` / `FlitWidthUpsizer` (and their `ReadyValid*` shells)
  reuse the same serializer/deserializer cores to convert between wide and
  narrow `Frame` beats while preserving `last` boundaries.
- `AxiStreamMeshIngressBridge` and `AxiStreamMeshEgressBridge` map
  `Axi4StreamInterface` beats onto `MeshFlit<AxiStreamFlitPayload>` streams
  using `TableRouteComputer` for `TDEST`-to-coordinate lookup.
