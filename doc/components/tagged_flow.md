# Tagged Flow

Tagged-flow components manage several operations that are in flight at once
and may complete out of order. They give each operation an identity, track
what it waits for, order its completion and retirement, and discard or replay
it when speculation is abandoned. They are processor-neutral: an operation can
be an instruction, a bus request, a cache miss, or any work item with a bounded
tag.

A tag is an identity, not a transfer rule. `Tagged<T>`, `TaggedCompletion<T>`,
`TagCancel`, `TaggedReplay<T>`, and `OrderedTag` are payload structures that
any boundary can carry; see
[tagging over a transport](protocol_composition.md#tagging-over-a-transport).
The components here add the lifecycle around those payloads: who owns a tag,
which results belong to it, and when it may be reused.

Keep four decisions separate: a **route** chooses the destination; a **tag**
identifies the live operation; an **order group** says which operations
cannot overtake one another; and a **credit** promises capacity for a
specific unit. A particular design can pack several of these into one
field without making their lifetimes or rules the same.

The APIs are available from `package:rohd_hcl/rohd_hcl.dart`; the source is
under [`flow_control/tagged`](../../lib/src/flow_control/tagged/).

Use a FIFO when position alone identifies each response, or
`ReadyValidOutstandingWindow` if you only need to limit the number of
uncompleted requests. Use tags when results can overtake one another, when
work can be retried or canceled independently, or when several owners share a
resource. See [building a dataflow pipeline](dataflow.md) for when to add
these mechanisms.

## Choosing Components

| Need | Start with |
| --- | --- |
| Give each request a free tag, or map caller IDs to compact local tags | `ReadyValidIndexPool` with `ReadyValidTagAllocator` for new IDs; `ReadyValidTagTranslator` to restore the caller's ID on the response |
| Allocate tags for several lanes, or trade flops for synchronous memory | `ReadyValidMultiIndexPool` or `ReadyValidBankedIndexPool` for multiple offers; `ReadyValidPrefetchedIndexPool` for a memory-backed single-offer pool |
| Admit a bundle only if all of its resources accept it | `ReadyValidMultiResourceAllocationBoundary` to plan and allocate from pools; `AtomicDispatchCoordinator` to combine already computed per-resource readiness |
| Return each reply to the client that asked when replies arrive in any order | [`ReadyValidRequestResponseFabric`](interconnect.md#non-coherent-requestresponse-fabric), which routes by client and tag; `ReadyValidRequestResponseRouter` only if the target replies in request order |
| Pair operands from two independently reordered branches | [`ReadyValidTaggedJoin`](#joining-independently-reordered-branches) when each branch returns one operand per reserved tag; `ReadyValidJoin` when position identifies each pair |
| Record the order of commands and select a follow-on source | `ReadyValidOrderedChannelGate` when there is a separate follow-on input for each channel |
| Retire keyed responses from one stream in request order | `ReadyValidResponseRetirementGate` if the producer can supply the oldest response first; `ReadyValidBufferedResponseRetirement` to absorb later responses |
| Order replies within a client or ID, but not across clients or IDs | [One retirement queue per order group](#example-order-replies-within-each-client), using distinct live transaction tags |
| Hold results per tag until an external policy selects them | `ReadyValidTaggedCompletionBuffer` or `ReadyValidMultiTaggedCompletionTable` |
| Attribute an out-of-order response or resource return without reordering it | `ReadyValidResourceClassifier` and `ReadyValidResourceTracker` |
| Queue work for multiple streams or query for duplicate IDs in a FIFO | [Queueing by stream](#queueing-by-stream) |
| Keep program order with checkpoints that can be rewound | `ReadyValidRewindableOrderWindow` with a retirement selector |
| Hold work until its operands are ready, then issue the oldest | `ReadyValidIssueQueue` or `ReadyValidMultiIssueQueue` |
| Retry work later, unless it is canceled first | `ReadyValidTaggedReplayBuffer` |
| Order loads and stores and forward store data | `ReadyValidConservativeLoadStoreQueue`, `StoreForwardSelector`, and `ByteMaskedStoreForwarder` |
| Rename identities and undo the renames after a misprediction | `RenameMap` with `RenameCheckpointBank` or `ReadyValidRenameUndoLog` |
| Track which tags are live, canceled, or released | `TaggedLifecycleTracker` or `ReadyValidMultiLifecycleTracker` |
| Reject results that belong to an earlier use of a tag | `TagGenerationTracker` with `ReadyValidCompletionIdentityValidator` |
| Keep state at a known tag, or share an entry by looking up a key | [State](#state): `TaggedStateTable`, `MissStatusTable`, and `ReferenceCountedAssociativeTable` |

## Joining independently reordered branches

If the left branch returns tags `0, 2` and the right returns `2, 0`, a
positional `ReadyValidJoin` pairs the wrong items. Comparing FIFO heads for
equality instead can stall both inputs. `ReadyValidTaggedJoin<A, B>` reserves
one slot for each branch per live tag, accepts either arrival order, and
returns a `Tagged<JoinedPayload<A, B>>` with the original tag and both typed
operands.

In the parent, build the output schema from the real operand schemas.
Use `cloneTyped()` without renaming the operands. If construction reports
`Joined operand payloads must be compatible`, compare nested field names,
layout, and formats, not just widths. See
[payload compatibility](payload_schemas.md#compatibility). Pass the same
`pairs` interface to the next child; do not connect through the join's
registered copy.

In this example, `dispatch` and `work` carry the same `Tagged` request
schema, and `work.ready` is independent of `work.valid`. Connect `reserve`
(a `ValidThenReadyInterface<Logic>`) and launch on the same edge:

```dart
final pairs = IrrevocableReadyValidInterface(
  Tagged(
    JoinedPayload(
      leftResults.data.data.cloneTyped(),
      rightResults.data.data.cloneTyped(),
    ),
    tagWidth: reserve.data.width,
  ),
);
final join = ReadyValidTaggedJoin(
  clk: clk,
  reset: reset,
  reserve: reserve,
  first: leftResults,
  second: rightResults,
  downstream: pairs,
  capacity: 4,
);
reserve.data <= dispatch.data.tag;
reserve.valid <= dispatch.valid & work.ready;
work.data <= dispatch.data;
work.valid <= dispatch.valid & reserve.ready;
dispatch.ready <= work.ready & reserve.ready;
```

Give all ports the same tag width, large enough for `capacity` distinct
tags. `reserve` accepts an in-range free tag; present it without waiting for
`ready`. Neither branch may return an operand before the cycle after
reservation. The join can accept one operand on each input per cycle,
including two for the same tag. `invalidFirst` and `invalidSecond` flag
unreserved, out-of-range, or duplicate operands, which are consumed without
overwriting saved data. An out-of-range reservation is blocked and raises
`invalidReservation`; a live tag simply backpressures reservation.

Completed pairs are selected round-robin, not in reservation order. For the
crossed arrivals above, pair `2` can transfer first and remains stable if
stalled, even if pair `0` becomes complete. A reservation becomes reusable
on the cycle after its pair transfers. Put request-order retirement after
the join only if that separate ordering contract is needed.

If a branch skips work, send an explicit absence value as its operand, or
use the optional `TagCancel` input to drop the whole pair. An accepted cancel
for a live tag clears its reservation and operands, including same-edge
arrivals, and pulses `cancelApplied`. A cancel for an unreserved or invalid
tag raises `invalidCancel`; a cancel after the pair has stalled is consumed
and raises `cancelTooLate` without retracting the offer. If an external pool
owns tags, release on accepted output or applied cancellation, not merely
accepted cancellation. A cancel and a transfer for different tags can occur
on the same edge, so budget release bandwidth for both. On cancel or reset,
drain old branch traffic or check generations before reusing a tag if stale
operands can still arrive.

## Example: Progress under tag saturation

The [runnable feedback example](../../example/tagged_feedback_saturation_example.dart)
fills a two-tag pool with jobs `A0` and `B0`. A selective fork sends each
job to two workers; the left worker returns `A0` before `B0`, and the
right worker returns `B0` before `A0`. A tagged join matches the operands.
Each first-pass result becomes a second-pass request (`A1` or `B1`),
which gets a new reservation, and each second-pass result goes to a sink.

| Feedback path | What the simulation checks |
| --- | --- |
| Directly back to launch | With both tags live, the first complete pair cannot transfer until the next iteration gets a tag. Neither tag can be freed until a pair transfers. No work retires or releases a tag for four checked cycles, even with the result sink ready. |
| Through an initially empty one-entry `ReadyValidRegister` | The first pair can transfer into the feedback slot while both tags are live. That transfer releases its tag independently of the next launch. Both second passes run. After deliberately stalling the final sink, it accepts `B1` then `A1`; all four allocations have been released exactly once. |

Both versions register the tag-return path to cut the pool's same-cycle
release-to-allocation dependency. A joined result releases its tag only
after the feedback register or final sink accepts it. The feedback
register stores the **next request**, not the old tag. The initial requests
come from a separate seed input; the feedback slot starts empty.

```sh
dart run example/tagged_feedback_saturation_example.dart
```

One slot is enough here because it breaks this particular circular wait.
For another graph, check which live operation can finish when all admission
slots are occupied, and which transfers actually free those slots.

## Example: In-order replies from variable-latency workers

Two reads with compact tags 1 and 2 go to workers with different latencies.
The workers return `TaggedCompletion<Logic>` beats to one response channel.
The caller expects the replies in request order, with up to two beats per
read. Use the buffered retirement block so that an early reply for tag 2
does not prevent the worker response channel from presenting tag 1.

In the containing module, `requests` and `issuedReads` are ready/valid
interfaces carrying `Tagged<Logic>` addresses with two-bit tags.
`arrivedResponses` and `orderedResponses` carry `TaggedCompletion<Logic>`
with the same tag width. The worker must be able to assert response `valid`
without waiting for `ready`. With the caller-owned interfaces:

```dart
final retirement = ReadyValidBufferedResponseRetirement<TaggedCompletion<Logic>>(
  clk: clk,
  reset: reset,
  requestValid: requests.valid & issuedReads.ready,
  requestKey: requests.data.tag,
  upstream: arrivedResponses,
  downstream: orderedResponses,
  keyCount: 4,
  requestDepth: 2,
  responseDepthPerKey: 2,
  responseKey: (beat) => beat.tag,
  responseCompletion: (beat) => beat.finalBeat,
);
issuedReads.data <= requests.data;
issuedReads.valid <= requests.valid & retirement.requestReady;
requests.ready <= issuedReads.ready & retirement.requestReady;
```

The key is recorded on the same edge that the worker accepts the request,
not just when the caller presents it. The worker can respond starting on a
later edge, once the tag is owned. With the sink initially stalled:

| Event | What happens |
| --- | --- |
| Workers accept reads 1 and 2, in that order | Two order tokens are live; tag 1 is the head. |
| Beat `(tag: 2, final: true)` arrives first | It is buffered and cannot retire yet. |
| Beats `(tag: 1, final: false)` and `(tag: 1, final: true)` arrive | The head beat is offered and held while the sink stalls. Both beats fit in tag 1's buffer. |
| The sink accepts tag 1's first beat | Tag 1 stays at the head. |
| The sink accepts tag 1's final beat | Tag 1 is now reusable; tag 2's beat can retire next. |

The example has four possible keys but only two simultaneous requests.
Budget `requestDepth` for outstanding requests and `responseDepthPerKey` for
the beats that can queue behind a stall or an earlier request. With a single
irrevocable worker response stream, a full non-head buffer can still block
the head response behind it. The example sizes the buffers to hold whole
replies; with smaller buffers the worker needs a scheduling rule that avoids
this blockage. Check `invalidRequestKey` and `invalidResponseKey` in the
containing design; the block does not accept a response for an unowned key.

Use the cheaper `ReadyValidResponseRetirementGate` when responses do not need
storage and the source can present the requested head rather than irrevocably
stalling a later response in front of it. If the caller accepts out-of-order
responses, skip retirement ordering entirely. If you also allocate tags,
return the tag to the pool on **accepted final retirement**, not on the
first completion beat or when a later result enters the buffer.

## Example: Order replies within each client

Two clients share a variable-latency service and both send caller ID `3`.
A issues `A0` then `A1`; B issues `B0`. A's replies must be in order, but
B's reply must not wait for A to consume anything. A single order queue
would enforce more ordering than the callers require.

In the [runnable example](../../example/tagged_client_ordering_example.dart),
each client port is one order group. A `ReadyValidTagTranslator` per group
assigns distinct compact tags even when that group's caller ID repeats.
A source bit prefixes each compact tag at the worker boundary. A
`ReadyValidRoundRobinMux` arbitrates issued requests, and a
`ReadyValidDemux` splits replies on the source bit. Each group uses its own
`ReadyValidBufferedResponseRetirement` to remember issued compact tags and
absorb early replies. The translator restores the caller ID only **after**
retirement, so it cannot reuse a compact tag while a reply is still queued.

| Worker event | Client-visible behavior |
| --- | --- |
| Completes `A1` before `A0` | A's buffer accepts `A1` but cannot offer it yet. |
| Completes `A0` while A is stalled | A holds `A0` at its output. |
| Completes `B0` while A is still stalled | B accepts `B0` with ID `3`. |
| A resumes | A accepts `A0` then `A1`, both with ID `3`. |

```sh
dart run example/tagged_client_ordering_example.dart
```

The service sends one beat per request, so one response slot per live tag
is enough to absorb every admitted reply. For multibeat responses, budget
for the maximum reply or ensure the service can select an eligible reply
without blocking a shared response channel. If one client has several
independently ordered IDs, use `(client, caller ID)` to choose the group;
the repeated group ID is not a unique transaction tag.

## Cores and Shells

Stateful components separate their mechanism from its boundary, as described
in [protocol composition](protocol_composition.md#transport-cores-and-their-shells).
A core is a `Module` whose parent drives one-bit actions and reads conditions,
offers, and status. The listed `ReadyValid…` shell attaches each
ready/valid boundary to those actions and keeps the interface contracts and
endpoint schema checks. A parent that schedules the actions itself, or that
attaches another protocol, uses the core directly.

| Core | Actions | Conditions, offers, and views | Ready/valid shell |
| --- | --- | --- | --- |
| `MultiIndexPool` | `allocate` per lane, `release` of an index per lane, `restore` of a free mask | `allocationValid` with `allocationIndex` per lane, `canRestore` | `ReadyValidMultiIndexPool` |
| `PrefetchedIndexPool` | `allocate`, `release` of an index per lane, `restore` | `allocationValid` with `allocatedIndex`, `canRelease`, `canRestore` | `ReadyValidPrefetchedIndexPool` |
| `BankedIndexPool` | `allocate` per lane, `release` of an index per lane, `restore` | `allocationValid` with `allocationIndex` per lane, `canRelease` per lane, `canRestore` | `ReadyValidBankedIndexPool` |
| `SharedMultiQueueCore` | `enqueue` to a named queue, `dequeue` from a named queue, `consumeResponse` | `canEnqueue`, `canDequeue`, `responseValid` with `response` | `ReadyValidSharedMultiQueue` |
| `TaggedCompletionBuffer` | `enqueue`, `dequeue` of the selected tag, `cancel` of a tag | `canEnqueue`, `canCancel`, `outputValid` with `selectedCompletion` | `ReadyValidTaggedCompletionBuffer` |
| `GroupedCompletionTracker` | `allocate` and `update` per lane, `releaseGroups`, `cancelGroups` | Always taken; `entryStatus` and `lookupStatus` views | `ReadyValidGroupedCompletionTracker` |
| `RetirementSelector` | `retire` | `retirementValid` with `retirement`, `canTakeCompletion`, `canReleaseOrder` | `ReadyValidRetirementSelector` |
| `MultiRetirementSelector` | `retire` | `retirementValid` with `retirement`; `proposedCount` and `proposedMask` | `ReadyValidMultiRetirementSelector` |
| `RewindableOrderWindow` | `enqueue` a counted bundle, `retire` a count, `rewind` to a checkpoint | `canEnqueue`, `canRetire`, `canRewind`; `headWindow` and tail checkpoints | `ReadyValidRewindableOrderWindow` |
| `MultiIssueQueue` | `dispatch`, `wakeup` per lane, `invalidate`, `cancel`, `cancelSlots`, `issue` per lane | `canDispatch`, `issueValid` with `issueEntry` per lane; entry views | `ReadyValidMultiIssueQueue` |
| `TaggedReplayBuffer` | `enqueue`, `dequeue` of the selected tag, `cancel` of a tag | `canEnqueue`, `outputValid` with `selectedReplay` | `ReadyValidTaggedReplayBuffer` |
| `ConservativeLoadStoreQueue` | `allocate`, address and data updates, `releaseLoad`, `commitStore`, `cancelLoads`, `cancelStores`, and `takeAllocation`, `takeLoadIssue`, `takeStoreDrain` | `canAllocate`, `canReleaseLoad`, `canCancel`, `allocationValid`, `loadIssueValid`, `storeDrainValid` with their payloads; entry views | `ReadyValidConservativeLoadStoreQueue` |
| `ExternallyAllocatedLoadStoreState` | `allocate`, address, data and execution updates, `releaseLoad`, `commitStore`, `releaseStore`, `cancelLoads`, `cancelStores` | `canAllocate`, `canCancel`; entry views | `ReadyValidExternallyAllocatedLoadStoreState` |
| `RenameUndoLog` | `record`, `recover` to a checkpoint, `takeEvent` | `canRecord`, `canRecover`, `eventValid` with `recoveryEvent` | `ReadyValidRenameUndoLog` |
| `MultiMetadataTable` | `write` per lane | Always taken; entry and lookup data | `ReadyValidMultiMetadataTable` |
| `MultiScoreboard` | `markBusy` and `markReady` per lane, optional `restore` | Always taken; busy state | `ReadyValidMultiScoreboard` |
| `PhysicalRegisterState` | `markBusy` per lane, `writeback` per lane, optional `restore`, `wakeupTransfer` per lane | `canWriteback` per lane, `wakeupValid` with `wakeupData` per lane | `ReadyValidPhysicalRegisterState` |

`ReadyValidRecoverySequencer` needs no core of its own: it attaches a
`ScheduledSerializerEngine` and an `IndexedRecoveryEventDecorator`. The
consuming action of `TaggedCompletionBuffer`, `SharedMultiQueueCore`, and
`PhysicalRegisterState` is a `StaticOrRuntimeParameter`; omit it for a
consumer that takes every result, and the core generates no retention for
that result. See
[scheduled and retained results](protocol_composition.md#scheduled-and-retained-results).

A core takes an action only while its condition is high, so a shell drives
the action from the boundary's `valid` or `ready` alone. Outputs that a
consumer only observes, such as the head window of the order window or the
entry views of an issue queue, are plain outputs rather than an egress.

Admission is specific to each core. A replay buffer or completion buffer
admits by tag, so a count of free slots does not guarantee that a particular
tag can enter; an order window admits a whole counted bundle or none of it.
State each boundary's admission unit, what releases capacity, and whether a
stalled offer is retained before attaching a [credit boundary](credit.md) to
a core. A `Tagged` payload can travel over either transport; a receiver
returning a queue slot is not necessarily releasing that payload's tag.

## Allocation

`ReadyValidIndexPool` offers one free index and takes releases. The
restorable pools offer one index per allocation lane and implement
`RestorableMultiIndexAllocator`, which adds restoring a saved free set:
`ReadyValidMultiIndexPool` keeps ownership in flops or a register-file model,
`ReadyValidPrefetchedIndexPool` keeps a free ring in a synchronous memory and
prefetches free indices for a single allocation lane with multiple release
lanes, and `ReadyValidBankedIndexPool` composes independent banks into one
identity space with a `BankedMemoryLayout`. Choose the flat pool
for several lanes drawing from the same free set; choose the banked pool
when the allocation policy can use the offers available from separate banks.

The flat pool's `allocationWithdraws` abandons an already retained offer
without taking its index. A fresh offer still transfers or is retained
normally; use `allocationRequests` to stop new offers as well.

`ReadyValidTagAllocator` joins an untagged payload with an offered tag
atomically; `ReadyValidLaneTagAllocator` does so for a counted lane bundle and
`ReadyValidMultiResourceAllocationBoundary` across several resource pools
planned by `MultiPoolLaneAllocationPlan`. `AtomicDispatchCoordinator` is for
accepting an entire bundle across participants when each already computes its
own lane readiness; it does not allocate or restore ownership.
`ReadyValidTagTranslator` replaces a caller tag with a compact one and
restores it on the response. It correlates replies but does not order them.
For a multibeat response, set the completion predicate to identify the
final beat so the mapping survives the earlier transfers. A stalled request
retains its selected compact tag even when a lower tag becomes free. Request
valid and payload still follow the input provider's contract; use an
irrevocable input or an ingress register when stable stalled requests are
required. Cancellation quarantines the matching mapping while responses for
other tags or non-final beats transfer. Only an accepted final response for
that same mapping wins the cancellation race.

## Queueing by Stream

Use `ReadyValidQueue` for one ordered stream and `ReadyValidQueueBank` when
each queue should have its own reserved depth. If traffic is bursty and
capacity can be shared, use a shared multi-queue:

`ReadyValidSharedMultiQueue` keeps several ordered logical queues in one
shared pool and takes an explicit dequeue queue ID. Use
`ReadyValidCachedHeadSharedMultiQueue` to compare all heads in parallel,
for example to select among nonempty queues by priority. Use
`ReadyValidSynchronousCachedHeadSharedMultiQueue` for the same head view
with payloads and links in synchronous memories. Arbitrate on
`headAvailableQueues`, not just `nonEmptyQueues`, because an occupied queue
can be waiting for its next head to be fetched. Parallel head visibility
does not provide multiple dequeue ports.

All three block new enqueue and dequeue requests during flush. The
cached-head variants make no heads available during that cycle. An already
presented `ReadyValidSharedMultiQueue` response remains visible until the
flush edge, which clears the response stage. Use `SharedMultiQueueFunctor`
or `ParallelHeadSharedMultiQueueFunctor` to select an implementation behind
the corresponding port contract, and `SharedMultiQueueModel` as a software
reference for queue contents and shared capacity.

`ReadyValidFifoIdTracker` answers a different question: whether an ID still
appears in one ordered FIFO. It keeps a reference count per ID, so popping one
occurrence does not clear `idPresent` if another remains. Its thermometer pop
mask removes a prefix of the head window, not arbitrary IDs. Use it for
duplicate-aware presence, not unique tag allocation or response reordering.

## Completion and Retirement

`ReadyValidTaggedCompletionBuffer` queues completion beats per tag and offers
the tag an external policy selects. Use `selectEnable` when that policy can
have no valid selection, such as an order queue without a valid head. Beats
can still enqueue when there is space, and a stalled offer remains valid.
Once a beat has stalled it transfers before a cancellation of that tag is
taken, and the cancellation then purges the remaining beats. Purging a
completion does not release the tag; the lifecycle owner does that.
`ReadyValidMultiTaggedCompletionTable` stores one single-beat completion per
tag with several write and lookup ports.

`ReadyValidRetirementSelector` joins the oldest outstanding tag with its
completion, and `ReadyValidMultiRetirementSelector` retires the largest
oldest-ready prefix of a head window. Tags and packed data outside the prefix
are zero. With `connectDownstream: false`, the supplied endpoint is only a
schema and the detached observation remains held until reset. Use the core's
`retire` action for an explicitly scheduled consumer.
`ReadyValidOrderWindowRetirementAdapter`
turns the oldest entry of an order window into the token a selector consumes.
Use `ReadyValidResponseRetirementGate` if the source can supply the head
response without waiting behind a later one. If it cannot, use
`ReadyValidBufferedResponseRetirement` to accept early responses even before
the oldest request token reaches the order queue's output. The buffered block
allows just one outstanding request per key: use a distinct compact
tag per request when the caller can repeat an ID. The default flop FIFOs
normalize stored Z bits to X; the unbuffered gate does not store the payload.

`ReadyValidGroupedCompletionTracker` merges per-operation status for
compressed groups. Updates targeting no live group after release and
allocation raise `updateUnallocated` and change no state.
`ReadyValidCompressedRetirementSelector` retires only complete groups without
a pending exception or flush.
`ReadyValidAtomicCommitBoundary`, `PreciseCommitEffectGate`, and
`PreciseStoreCommitBoundary` make the side effects of a retiring operation
take place together or not at all. The atomic boundary blocks new candidates
during flush; name custom effects with `definitionIdentity` and a custom
replay key with `policyIdentity`. Its commit and effect outputs are
ready-then-valid: every output consumer must drive ready independently of
valid, and incompatible contracts are rejected at construction. Custom
`AtomicCommitEffect` implementations must also keep ready independent of
valid. Registered ingress remains composable, and a `ReadyValidRegister` at
each egress converts the atomic outputs into irrevocable offers for
valid-first consumers without changing the atomic acceptance of the effects.
`PreciseStoreCommitBoundary` names its
`isStore` callback with `storePredicateName`.
`ReadyValidCompletionIdentityValidator` drops completions whose tag generation
is stale.

## Ordering and Scheduling

`ReadyValidRewindableOrderWindow` appends counted bundles in program order,
retires a counted prefix, and rewinds to a tail checkpoint, which pairs a
physical slot with a wrapping sequence. Its head window and checkpoints are
observations. A checkpoint previewed for an offered bundle is valid to save
only if those lanes were admitted.

`ReadyValidIssueQueue` holds reservation entries until every operand is
ready and then issues by age. Use `ReadyValidMultiIssueQueue` when dispatch,
wakeup, or issue needs several lanes. `DependencyTracker`
follows one operand through wakeup and speculative invalidation, and
`ProducerDependencyMatrix` records which producers an entry waits for.
`AgeMatrixTracker` and `MultiAgeMatrixTracker` keep pairwise age;
`AgeMatrixSelector`, `WrappingAgeSelector`, and `WrappingAgeMask` choose by
age. The issue offer is ready-and-valid, not irrevocable, because an
invalidation may withdraw eligibility; add a registered stage when a stable
stalled offer is required. A custom issue selector requires a
`selectionName` distinct from the built-in policy's name.

`ResourceClassifier` and `ReadyValidResourceClassifier` attribute a request
to a resource, and require a `selectionName` for the supplied classifier
policy. `ResourceSelectionEncoder` turns a selection mask into a
lowest-index resource choice and reports zero or multiple matches.
`ReadyValidResourceTracker` keeps one outstanding request per response
key, restores the resource on each matched response, and returns one credit
to that resource on an accepted final response. A canceled key is
quarantined until its response completes. This is resource ownership
accounting on ready/valid channels; it does not reorder responses or provision
a `CreditInterface`.

## Memory Ordering

`ReadyValidConservativeLoadStoreQueue` orders loads behind older stores whose
addresses are unknown. `ReadyValidExternallyAllocatedLoadStoreState` keeps the
same state for queue identities that another component allocates, with
`LoadStoreQueuePolicy` selecting forwarding, issue, replay, and store drain and
`ReadyValidLoadStoreIssueBoundary` applying a selection atomically.
`MemoryAddressMatcher`, `StoreForwardSelector`, `ByteMaskedStoreForwarder`,
`OlderStoreMaskTracker`, `MemoryViolationDetector`, and `StoreSetPredictor`
are the building blocks for other policies.

The conservative queue accepts a load release only if no matching issue is
stalled; a release can share the issue's transfer edge. Present the release
tag independently of `ready`. A load being released cannot be newly captured
for issue. A same-edge release or store drain can fund allocation, but old
address, data, commit, and issue actions cannot mutate the replacement.

The externally allocated state instead applies late updates to the entry
that is live after release and allocation. A late mutation to a released
slot without a replacement raises `invalidMutation`; the parent must not
send old-occupant mutations with a same-edge replacement. Allocation uses a
tag wide enough for either queue; late operations use the width of their
individual load or store queue. A wide allocation tag is checked before it
can select a slot.

`ReadyValidTaggedReplayBuffer` keeps one pending replay per tag, makes it
eligible after a backoff, and removes it on cancellation. Its offer follows
the selected tag and is not irrevocable. For a memory path that must
drain stale refills after recovery, `OutOfOrderMemoryTransportBoundary`
wraps `OutOfOrderMemoryRecoveryEpochGuard` to consume old epochs while
forwarding current refills under backpressure.
`OutOfOrderMemoryReplayReferenceRelease` accepts a replay and releases
its miss-status reference on the same edge; both consumers must make
`ready` independent of `valid`.

## Recovery

`RenameMap` maps logical identities to physical tags.
`RenameCheckpointBank` restores a full snapshot, while
`ReadyValidRenameUndoLog` records each change and walks back to a checkpoint.
`SpeculationTagManager` allocates speculation identities.
`ReadyValidRecoverySequencer` emits captured state as an ordered stream, and
`PhasedRecoveryCoordinator` with `RecoveryParticipantAcknowledgmentBoundary`
sequences quiesce, cancellation, restoration, and resume across participants.
Use `ReadyValidRecoveryContextLatch` to keep a typed recovery request
available to all phases even when the coordinator takes a scalar trigger.

`TagGenerationTracker` and `MultiTagGenerationTracker` count reuses of each
tag. Use a `GenerationalTag` only when a tag may be reused while stale traffic
can still arrive; `GenerationTaggedReferenceValidator` checks a reference
against live state. `GenerationalTagObservationBridge` and its registered
variant isolate observation wiring; the registered variant adds a cycle.
Size the generation field or constrain reuse so it cannot wrap to an
identity that still has stale traffic in flight.

## State

`TaggedLifecycleTracker` and `ReadyValidMultiLifecycleTracker` record which
tags are live, canceled, or released, with owner metadata.
`ReadyValidMultiMetadataTable` stores typed metadata at a tag under ordered
write lanes. `Scoreboard`, `ReadyValidMultiScoreboard`, and
`ReadyValidPhysicalRegisterState` track readiness of direct-indexed resources.
Read the physical-register state's registered busy bitmap through its
`busyResources` output. Custom writeback, wakeup, or write-port callbacks
require a distinct `policyIdentity` or an explicit `definitionNameOverride`.

`CombinationalTaggedStateTable` and `TaggedStateTable` keep state at a tag in
flops or a synchronous memory. Use these when you already know the tag to
read or update. When a second fetch for the same cache line arrives while the
first is pending, `CombinationalMissStatusTable` or `MissStatusTable` finds
the live miss by line address and merges ownership instead of issuing a
second fetch. The containing design is still responsible for delivering
the returned data to the waiters. Use `MissStatusTableController` when the
parent manages payload storage but needs the same miss ownership and
issue/completion state. For arbitrary shared keys without miss lifecycle
state, use `ReferenceCountedAssociativeTable` to share an entry until its
last reference is released.

## Typed Payloads and Storage

Payloads keep their declared schema through ports and storage. Components
compare the payloads that share storage or selection pairwise at construction;
an equal-width plain
`Logic` endpoint is an explicit packed bridge. See
[payload schemas](payload_schemas.md).

The resource tracker checks forwarded requests and forwarded responses
separately. Completion and refill guards preserve the payload they filter,
and associative acquire and lookup tags use compatible key schemas.
Physical-register writeback values and write ports share one storage domain
and are checked pairwise. Each wakeup output is checked against its own
extractor result; a packed register port does not hide a conflicting format.

Index pools, completion, metadata, lifecycle and scoreboard tables, rename
and checkpoint banks, the order window, and scheduling state accept an
optional `storageImplementation`. Selecting `registerFileModelFunctor` moves
only that storage into a simulation model; see
[model-backed control state](behavioral_models.md#model-backed-control-state).
