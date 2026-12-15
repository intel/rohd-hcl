# Protocol Composition

Use an existing protocol shell when it matches the ports your design needs.
Use the action core directly when the parent schedules transfers, or attach
another protocol when no existing shell fits. The APIs are available from
`package:rohd_hcl/rohd_hcl.dart`.

## Choosing a Boundary

| Boundary | Use when | Start with |
| --- | --- | --- |
| Direct actions | The parent schedules legal actions and consumes the resulting offers | A [memory core](#memory-cores-and-their-shells), [codec engine](#codec-engines-and-their-shells), or [scheduled layout engine](layout.md#engines-and-shells) |
| Valid-only | Results advance on a known schedule; there is no local backpressure | `ValidOnlyDelay` for bubbles and sidebands, or [valid-only multiplication](multiplier.md#valid-only-carry-save-multiplier) for a compute stage |
| Ready/valid | A producer and consumer can stall independently | [`ReadyValidQueue`](ready_valid.md#readyvalidqueue), or [`ReadyValidFixedLatency`](ready_valid.md#fixed-latency-compute) to wrap compute that cannot stall |
| Credit | The sender launches against receiver capacity provisioned in advance | [`CreditFifo` or directional adapters](credit.md#choosing-a-component) |

The payload's algorithm stays in the domain core. An ingress attachment
translates acceptance into core actions; an egress attachment translates core
offers and consumption into the output protocol. Reuse existing storage,
arbitration, and arithmetic rather than duplicating an algorithm for each
protocol pair.

Use caller-owned interfaces to connect neighboring modules. Internally
registered clones belong to the child and do not replace the caller's
connection points. Capabilities describe a particular implementation, not a
universal protocol or a proof that the composition is loop-free.

To choose a boundary for an entire pipeline, see
[Building a Dataflow Pipeline](dataflow.md). For an operation with several
boundary forms, compare the [serializer variants](serialization.md#choosing-a-stream-component)
or [divider wrappers](divider.md#choosing-a-control-interface).

For fixed-latency in-order compute, `FixedLatencyTracker` provides
protocol-neutral admission, completion, and retirement scheduling. It enforces
the initiation interval and limits accepted but unretired work; the caller
must retain completed results and retire each exactly once. Its `error`
signals a premature retirement. The
[`ReadyValidFixedLatency`](ready_valid.md#fixed-latency-compute) wrapper uses
this tracker and a result queue to add ready/valid transport and optional IDs.
Neither component stalls the compute core.

## Core, Request, and Binding

`HardwareCoreFunctor<Request, Binding>` is a typed construction seam:

- The **functor** names a construction recipe and advertises immutable
  `capabilities`, including a configuration identity.
- The caller creates a **request** containing its own action and payload signals
  and any required core behavior.
- `construct` builds the child module and returns a **binding** with the child
  module and its output ports. Action inputs remain owned by the caller.

The functor's identity must be a SystemVerilog-safe identifier fragment.
Capabilities describe the specific core; they are not a universal protocol or a
promise that an attachment can implement every transport policy.

## Codec Engines and Their Shells

Clocked BCH and LDPC engines expose a typed `CodecEngine<Input, Output>`
boundary: `accept`, `canAccept`, `inputFrame`, `resultValid`, and `result`.
Omitting `consumeResult` selects a scheduled consumer; a runtime
`StaticOrRuntimeParameter` retains the result until consumed.
`CodecFrame<T>` and `CodecDecodeStatus` belong to error control, not transport.

`ReadyValidCodecEngineShell` registers caller-owned interfaces and connects
an engine through the shared ingress and egress attachment policies, with
`coreGatesAccept` and `coreGatesTransfer` enabled. The iterative BCH shell
also disables same-cycle replacement. Concrete shells expose decoder status
through actual parent output ports. BCH/LDPC engines have plain names and
their shells use the `ReadyValid` prefix; see the
[engine inventory and timing contracts](ecc.md#engines-and-transport).

Use the engine directly for parent-owned scheduling, or use a shell where the
composition genuinely needs ready/valid. For example,
`StorageLdpcRetryController` still uses a ready/valid LDPC shell to sequence
media responses and hold the final result. Neither the LDPC algorithm nor its
typed construction recipe requires that transport.

## FIFO Core

`FifoCoreFunctor<T>` constructs a synchronous `Fifo<T>`. Its
`FifoCoreRequest<T>` supplies `clk`, synchronous `reset`, `enqueue`, `dequeue`,
and typed `payload`. `FifoCoreRequirements` can require full replacement, empty
bypass, and release of stored slots. Construction rejects unsupported
requirements.

The binding exposes `canEnqueue`, `outputValid`, `output`, `slotReleased`,
`full`, and `empty`. `occupancy` and `error` are nullable unless requested with
`generateOccupancy` and `generateError`. `slotReleased` indicates a dequeue that
releases a retained entry; an empty bypass does not release a stored slot.

`generateBypass` enables an empty enqueue/dequeue bypass. Full replacement means
a dequeue can make room for an enqueue on the same edge even when the FIFO is
already full. Whether a *shell* offers that opportunity is a separate policy
decision. FIFO definition names describe the configured capabilities and data
width. Sharing a name does not relax the typed payload contract.

## Directional Attachments

`ReadyValidIngressAttachmentPolicy<T>` maps an upstream boundary to an admission
action and payload:

```text
upstream.ready = canAccept
accept         = upstream.valid & canAccept
payload        = upstream.data
```

`ReadyValidEgressAttachmentPolicy<T>` maps a core offer to the downstream
boundary:

```text
downstream.valid = offerValid
downstream.data  = payload
transfer         = offerValid & downstream.ready
```

Some cores qualify an action themselves: they take it only while the matching
condition is high and ignore it otherwise. For such a core, construct the
ingress policy with `coreGatesAccept: true` or the egress policy with
`coreGatesTransfer: true`. The action is then the boundary signal alone:

```text
accept   = upstream.valid       // coreGatesAccept
transfer = downstream.ready     // coreGatesTransfer
```

These give the same transfers as the gated forms. Use `coreGatesAccept` for a
core whose condition depends on the offer, as an arbiter's grant does. The two
forms otherwise differ only in simulation while the core's state is unknown,
for example before reset: a core stage that computes `~occupied | transfer`
sees a known `ready` directly, where `offerValid & ready` would be unknown.
This is three-valued logic and is the same in ROHD and in a SystemVerilog
simulation of the generated design.

The caller supplies the action signals and connects the binding outputs.
Attachments validate payload widths and declared structured or enum shapes.
Their `DirectionalAttachmentCapabilities` describe properties such as external
storage depth, added latency, retention, replacement, and backward combinational
dependencies. This metadata describes the composition; it does not create
storage or prove that a surrounding design is free of combinational loops.

`SynchronousActionAttachmentPolicy` is available for direct synchronous actions
and validates that an action is one bit.

For [lightweight fabrics](interconnect.md#lightweight-action-fabrics),
`Crossbar` applies a supplied match, while `Switch` generates one from
destinations and per-output arbitration. Both qualify offers and service
actions themselves. They expose actual acceptance separately from the grant
and do not reserve any storage for a credited boundary.

The [mesh router](ready_valid.md#xy-mesh-routers) keeps routing, arbitration,
and typed ingress and egress slots in `MeshRouter`. Its ready/valid shell
attaches each direction separately. An ingress slot is released when its
head enters egress storage, not when the destination consumes the flit.

`CreditIngressAttachmentPolicy<T>` maps a credited sender, which cannot be
backpressured in its send cycle, onto the same admission action. By default it
requires a `CreditContract` with both the initial credits and the maximum
credits equal to `capacity`. The attachment checks the contract but does not
allocate storage:

```text
accept                = upstream.valid & canAccept
payload               = upstream.data
overflow              = upstream.valid & ~canAccept
upstream.creditReturn = slotReleased
```

`CreditEgressAttachmentPolicy<T>` constructs a `CreditCounter` for the
downstream contract and emits a retained offer only when a credit is
available:

```text
emit             = offerValid & creditAvailable
downstream.valid = emit
downstream.data  = payload
```

## Memory Cores and Their Shells

A memory core is a `Module` with the plain component name. Its parent owns
one-bit actions and reads the core's conditions and held offers; the core
takes an action only while the matching condition is high. A shell is named
for its protocol and attaches each of its boundaries to one action with a
directional attachment policy.

| Core | Actions | Conditions and offers | Ready/valid shell |
| --- | --- | --- | --- |
| `MemoryIndexAllocator`, `FreeIndexQueue` | `allocate`, `release` with `releaseIndex` | `canAllocate` with `allocatedIndex`, `canRelease` | `ReadyValidMemoryIndexAllocator`, `ReadyValidFreeIndexQueue` |
| `MemoryPortArbiter` | `readOffers` with addresses, `writeOffers` with requests, `consumeResponses` | `readAccepted`, `writeAccepted`, `responseAvailable` with `responseData` | `ReadyValidMemoryPortArbiter` |
| [`InOrderWriteCoalescingBuffer`](memory.md#in-order-write-coalescing) | `enqueue` with `enqueueData`, `drainEnable`, `consumeHead` | `canEnqueue`, `headValid` with `head` | `ReadyValidInOrderWriteCoalescingBuffer` |
| `SynchronousScanAssociativeMemory` | `update`, `lookup`, `consumeResponse` | `canUpdate`, `canLookup`, `responseValid` with `response` | `ReadyValidSynchronousScanAssociativeMemory` |
| `AssociativeInvalidator` | `load`, `advance`, `consumeCompletion` | `canLoad`, `updateValid` with `updateIndex`, `completionValid` | `ReadyValidAssociativeInvalidator` |
| `KvCacheBlockTable` | `install`, `lookup`, `invalidate`, `consumeResult`, `consumeInvalidationCompletion` | `canInstall`, `canLookup`, `canInvalidate`, `resultValid` with `result`, `invalidationCompletionValid` | `ReadyValidKvCacheBlockTable` |

These cores qualify their own actions, so their shells attach with
`coreGatesAccept` and `coreGatesTransfer`. The arbiter requires it: a grant
depends on the offer it answers.

A credit shell needs more than `canAccept`: the caller must reserve capacity
for every legal send and return it at a defined release event. For example,
space for one read response does not imply a grant to any bank on any cycle.
Use a ready/valid arbiter at the bank boundary, or put a credit admission
buffer in front of it. A write coalescer may accept several writes that
merge into one entry, so one credit return per drain would not account for
each input. An invalidator's update goes directly or through ready/valid to
the associative memory's update port.

### Scheduled and Retained Results

A consumer that can stall needs each result held until it takes it; a
scheduled consumer does not. A core therefore takes the action that consumes a
result as a `StaticOrRuntimeParameter` (see
[static or runtime controls](../static_or_runtime_parameters.md)) and generates
only the logic that its consumer needs:

| Control | Consumer | What the core generates |
| --- | --- | --- |
| Omitted, or fixed true | Scheduled: takes every result in the cycle it is presented | No input and no retention; the result is presented for one cycle |
| Runtime action | May stall, as a ready/valid consumer can | The input, and the logic that holds the result until the action |

A control fixed false is rejected, because the result would never be taken.

The attachment supplies the control.
`ReadyValidEgressAttachmentPolicy.transferControl` returns the runtime action
that `attach` drives, and `SynchronousActionAttachmentPolicy.transferControl`
returns the fixed form. A shell asks its policy for the control and passes it
to the core it builds:

```dart
final consume = Logic(name: 'consume_response');
final egress = ReadyValidEgressAttachmentPolicy<AssociativeLookupResponse>(
    coreGatesTransfer: true);
final core = SynchronousScanAssociativeMemory(
  // ...
  consumeResponse: egress.transferControl(consume, name: 'consumeResponse'),
);
egress.attach(
  downstream: lookupResponse,
  offerValid: core.responseValid,
  payload: core.response,
  transfer: consume,
);
```

A parent that schedules its own accesses constructs the core without the
control.

| Core | Control | Generated only for a runtime control |
| --- | --- | --- |
| `MemoryPortArbiter` | Each client's entry in `consumeResponses` | That client's response buffer, its reservation counter and its reservation term in read arbitration |
| `InOrderWriteCoalescingBuffer` | `consumeHead` | The state that locks a stalled head in the existing buffer; no extra word storage |
| `SynchronousScanAssociativeMemory` | `consumeResponse` | The response register and the admission term that waits for it |
| `AssociativeInvalidator` | `advance`, `consumeCompletion` | The input that paces the updates or holds the completion |
| `KvCacheBlockTable` | `consumeResult`, `consumeInvalidationCompletion` | Whatever its scan memory and invalidator generate; the choice passes to them |

A scheduled form behaves as the retained form does when its action is always
asserted, with one exception: a scheduled arbiter client receives the memory's
response `readLatency` cycles after its read is accepted, one cycle sooner
than a retained client, and only `maximumOutstandingReads` bounds its reads. A
retained core keeps its definition name and a scheduled one adds a suffix.

The allocators have no such control. `allocate` is a demand for an index, not
backpressure on a result, so it is always a runtime action.

A new core resolves its control with `resolveTransferControl`, and can use
`transferIsRetained` and `scheduledTransferSuffix` for its fields and
definition name.

## Transport Cores and Their Shells

Each core below is a `Module` whose parent owns one-bit actions. A core takes
an action only while the matching condition is high and ignores it otherwise,
so the shell can pass the raw offer (`valid`) or consume signal (`ready`);
use `coreGatesAccept` or `coreGatesTransfer` for that mapping.
Conditions that account for a same-cycle action, such as a dequeue funding an
enqueue into a full queue, are documented on each core.

| Core | Actions | Conditions and offers | Ready/valid shell |
| --- | --- | --- | --- |
| `CountedQueue<T>` | `enqueue` a counted lane bundle, `dequeue` a requested lane count | `canEnqueue`, `headValid` with `head` | `ReadyValidCountedQueue` |
| `StorageQueue<T>` | `enqueue`, `dequeue`, optional `flush` | `canEnqueue`, `headValid` with `head` | `ReadyValidStorageQueue` |
| `QueueBank<T>` | `enqueue` to the queue named by `enqueueQueue`, one `dequeue` bit per queue | `canEnqueue`, `enqueueQueueValid`, one `headValid` bit and `head` per queue | `ReadyValidQueueBank` |
| `RamLifo<T>` | `push`, `pop`, optional `replaceTop` | `canPush`, `topValid` with `topData`, `canReplaceTop` | `ReadyValidRamLifo` |
| `FramedResourceOwner<T>` | `transfer` a beat, `allocate`, `takeRelease`, optional `cancel` and `completion` | `canTransfer`, `transferValid`, `canAllocate`, `releaseValid` with `releaseResource` | `ReadyValidFramedResourceOwner` |
| `RecoveryBarrier<C>` | `request` with a context, `complete` | `canRequest`, `completionValid` with the retained context | `ReadyValidRecoveryBarrier` |
| `TokenBucket` | `spend` with a `cost` | `canSpend` | `ReadyValidTokenBucket` |

`Lifo` with `ReadyValidLifo`, `InFlightWindowCore` with
`ReadyValidOutstandingWindow` and `ReadyValidQuiesceGate`, and the
[memory cores](#memory-cores-and-their-shells) follow the same division.

A shell keeps its interface contracts, its upstream-versus-downstream schema
checks, and any diagnostics specific to the transport. Where the core's
actions correspond to a handshake, the shell attaches them with a policy:

- A shell without storage between its boundaries attaches both to one
  action. `ReadyValidTokenBucket` passes its payload straight through: its
  egress, with `coreGatesTransfer: true`, yields the consumer's `ready`, and
  its ingress accepts with `canAccept = ready & canSpend`, so one `spend` is
  both the upstream acceptance and the downstream transfer.
- A condition may combine the core's condition with another boundary's
  signal. The replacement boundary of `ReadyValidRamLifo` accepts with
  `canReplaceTop & ~downstream.ready & ~upstream.valid`, so it yields to a
  push or a ready consumer.
- A core that must see the raw offer is attached with `coreGatesAccept: true`.
  `ReadyValidFramedResourceOwner` presents its upstream beat and its
  allocation offer that way, because the core takes the allocation only
  together with the first beat. The shell retains cancellation while an
  irrevocable downstream beat is stalled: that beat transfers first, then
  cancellation blocks subsequent beats and releases ownership. A pulsed cancel
  is not lost, and reset clears the pending cancellation. The action core's
  immediate cancellation behavior is unchanged.
- An egress whose core qualifies the dequeue itself, as the `StorageQueue`
  and `QueueBank` output stages do, uses the egress policy with
  `coreGatesTransfer: true`.
- When a downstream payload may be a packed bridge of the stored schema, the
  shell carries the core's offer into a clone of the downstream payload before
  attaching it.

Because a core has no protocol in it, the same core can serve another
boundary. This credit shell uses the `StorageQueue` core that
`ReadyValidStorageQueue` attaches to ready/valid:

```dart
final enqueue = Logic(name: 'enqueue');
final dequeue = Logic(name: 'dequeue');
final payload = upstream.data.cloneTyped(name: 'enqueue_data');
final core = StorageQueue<Logic>(
  clk: clk,
  reset: reset,
  enqueue: enqueue,
  enqueueData: payload,
  dequeue: dequeue,
  storageDepth: depth,
  outputBufferDepth: 0,
);
CreditIngressAttachmentPolicy<Logic>(capacity: core.capacity).attach(
  upstream: upstream,
  canAccept: core.canEnqueue,
  slotReleased: dequeue,
  accept: enqueue,
  payload: payload,
  overflow: addOutput('overflow'),
  name: name,
);
CreditEgressAttachmentPolicy<Logic>(
  contract: downstream.contract.resolve(context: name),
).attach(
  clk: clk,
  reset: reset,
  downstream: downstream,
  offerValid: core.headValid,
  payload: core.head,
  emit: dequeue,
  name: name,
);
```

Here `upstream` and `downstream` are the shell's registered `CreditInterface`
ports. Advertise only capacity the core admits unconditionally: a storage with
implementation-owned response slots can refuse an enqueue before it is full.

## Tagging Over a Transport

`Tagged<T>` and `TaggedCompletion<T>` carry transaction identity, not a
transfer rule. Use ready/valid or credit attachments to move those payloads.
Keep allocation, completion, and cancellation policy separate from the
transport; a slot becoming free is not necessarily the end of a tag's lifetime.

The [tagged serializer example](../../test/flow_control/tagged/tagged_serialization_pilot_test.dart)
passes only the frame data to `ScheduledSerializerCore`. The surrounding
logic captures the tag on `loadAccepted` and uses it with `last` to form
each `TaggedCompletion`. The tag and final beat stay stable while stalled.
The ingress attachment returns one frame credit on `frameReleased`, not one
credit per element. When the credit contract allows same-cycle reuse, the last
beat of the old frame still carries the old tag while the next frame is loaded.
This needs one tag register because the core retains only one frame. A core
with multiple outstanding or reordered operations needs a way to associate
each result with its originating tag.

When identity affects storage itself, keep that behavior in the action core.
`TaggedReplayBuffer` stores one pending replay per tag, applies backoff and
cancellation, and leaves selection to the parent. Connect its enqueue and
dequeue actions directly for scheduled use, or use `ReadyValidTaggedReplayBuffer`
for ready/valid. Its output offer is not irrevocable: a new selection or
cancellation can change a stalled offer. A global count of free slots cannot
fund arbitrary incoming tags: an enqueue can still be blocked by its own
occupied slot. Credited ingress would need capacity guaranteed for the
specific tag, or a separate buffer that can accept any credited arrival.

`TaggedCompletionBuffer` instead queues completion beats in FIFO order for
each tag. The parent chooses a tag to read; dequeuing from that tag may make
room for an enqueue on the same edge. An accepted cancellation purges all
remaining beats for its tag and discards a same-edge enqueue to it. This
reclaims buffer slots, not the transaction tag.

The default scheduled consumer takes each valid selected beat with no dequeue
port or selection-hold logic. `ReadyValidTaggedCompletionBuffer` attaches a
runtime dequeue and holds the selected beat until it transfers. A cancellation
can suppress a matching beat before it stalls, but once any beat stalls,
cancellation waits until the cycle after that beat transfers. This prevents
cancellation from withdrawing an irrevocable offer or making output validity
depend on downstream readiness.

`RewindableOrderWindow` exposes a live head view and tail checkpoints. An
enqueue appends a counted bundle in program order; retirement frees slots by
count and can make room for an enqueue on the same edge. An offered rewind
blocks enqueue, and a valid checkpoint discards the suffix after it.
`allowRetireWithRewind` allows retirement on the same edge; if the checkpoint
is before the new head, only retirement takes effect. The core compares the
full widths of the enqueue and retire counts before narrowing them for ring
arithmetic.

`ReadyValidRewindableOrderWindow` attaches ready/valid ingress to the three
commands. The head lanes are a view, not an irrevocable egress offer.
Checkpoints preview the offered enqueue bundle even when it cannot enter;
use a preview as a saved checkpoint only when the corresponding lanes were
actually admitted.

### Checking recovery and replacement boundaries

- Check `ready` and actual transfers on the recovery edge, not just empty
  state afterward. Block new admissions during a destructive flush unless
  accepting and dropping them is part of the documented contract. Test
  stalled and already transferable results separately. The
  [ready/valid register slice and queue](ready_valid.md) allow an already
  presented output to transfer on the flush edge. The slice blocks new inputs;
  for the queue, set `blockIngressOnFlush: true` to do the same.
- For same-edge release and replacement, state which occupant each update
  can target. Drive invalid and out-of-range updates in tests and check both
  their diagnostics and that they leave no unintended state. Use asymmetric
  capacities to catch tag-width assumptions, and qualify inactive lanes
  before retaining a partial bundle.
- Expose observations through ports on the owning module, and give inactive
  attachments defined controls. Build the component below a parent that
  consumes those outputs to check the boundary.
- Include configurable behavior in definition names and functor identities.
  Distinct caller policies need distinct stable names even when they use the
  same schema. Generate RTL with both settings in one hierarchy.

The [tagged flow guide](tagged_flow.md#cores-and-shells) lists every tagged
core with its actions and ready/valid shell, and the
[layout and framing guide](layout.md#engines-and-shells) lists the scheduled
dataflow engines.

## Example: Ready/Valid FIFO Shell

This example shows the seam, not a replacement for the higher-level queue. It
registers the caller-owned interfaces at the module boundary, constructs the
FIFO from module-local signals, and attaches each direction.

```dart
class FifoShell extends Module {
  FifoShell({
    required Logic clk,
    required Logic reset,
    required ReadyValidInterface<Logic> upstream,
    required ReadyValidInterface<Logic> downstream,
    int depth = 4,
    bool allowReplacement = false,
  }) {
    final localClk = addInput('clk', clk);
    final localReset = addInput('reset', reset);
    final input = addPairInterfacePorts(
        upstream, PairRole.consumer, uniquify: (name) => 'input_$name');
    final output = addPairInterfacePorts(
        downstream, PairRole.provider, uniquify: (name) => 'output_$name');

    final enqueue = Logic(name: 'enqueue');
    final dequeue = Logic(name: 'dequeue');
    final payload = input.data.cloneTyped();
    final binding = FifoCoreFunctor<Logic>(depth: depth).construct(
      FifoCoreRequest<Logic>(
        clk: localClk,
        reset: localReset,
        enqueue: enqueue,
        dequeue: dequeue,
        payload: payload,
        requirements: FifoCoreRequirements(fullReplacement: allowReplacement),
      ),
      name: 'fifo_core',
    );

    ReadyValidIngressAttachmentPolicy<Logic>(
      supportsSameCycleReplacement: allowReplacement,
      storageDepth: depth,
    ).attach(
      upstream: input,
      canAccept: allowReplacement ? binding.canEnqueue : ~binding.full,
      accept: enqueue,
      payload: payload,
    );
    ReadyValidEgressAttachmentPolicy<Logic>().attach(
      downstream: output,
      offerValid: binding.outputValid,
      payload: binding.output,
      transfer: dequeue,
    );
  }
}
```

Keep using the caller-owned interfaces to connect adjacent modules; the
registered interfaces inside the shell are local clones. With replacement
enabled, downstream readiness can affect upstream readiness in the same cycle.
Check the surrounding handshake contracts for combinational cycles. The example
does not enable empty bypass.

`CreditFifo` uses the same `FifoCoreFunctor` with credit attachments. Use
`ReadyValidQueue` for a ready/valid queue; not every queue uses this particular
construction seam.
