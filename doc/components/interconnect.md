# Ready/Valid Interconnect

Start with the [ready/valid routing primitives](ready_valid.md#routing-and-joining).
Use `ReadyValidSwitch` when each input offers one destination at a time, or
`ReadyValidFrameSwitch` when accepted beats must stay together until the final
beat of a frame. The components below add state those switches do not track.

| Need | Component | Key requirement |
| --- | --- | --- |
| Share one memory, accelerator, or other ordered target among several clients | `ReadyValidRequestResponseRouter` | The target returns complete replies in accepted-request order. |
| Let one input send to a free destination while another destination is stalled | `ReadyValidVirtualOutputQueueSwitch` | Traffic is single-beat or independently routed per beat; order is preserved per input/output pair, not across destinations. |
| Route results that can overtake each other | [Tagged flow](tagged_flow.md) | Requests and responses carry a live identity. An owner FIFO is not enough. |

These are same-clock components, not AXI controllers or a network topology.
Use [protocol adapters and dedicated CDC](dataflow.md) where required.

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
reply after the first one completes. Use a different design if the target
must let the second reply bypass the first.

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
