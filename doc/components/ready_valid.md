# Ready/Valid Hardware

ROHD-HCL provides typed ready/valid interfaces and queues that buffer any
`Logic` payload, including scalars, enums, structures, and typed arrays.

## Interfaces and handshaking

`ReadyValidInterface<T>` pairs a `data` payload with `valid` and `ready`
signals. A transfer is accepted on a clock edge when both `valid` and `ready`
are high; `accepted` exposes their conjunction, while `stalled` indicates a
valid offer waiting for ready.

Every interface carries a `ReadyValidContract` value that records whether
`valid` may depend on `ready`, whether `ready` may depend on `valid`, and
whether `valid` and the payload must remain stable while stalled. The default
`ReadyValidInterface<T>` contract is unconstrained to preserve existing
constructor behavior.

Choose the strongest contract that accurately describes the endpoints:

| Interface | Producer behavior | Consumer behavior | Use when |
| --- | --- | --- | --- |
| `ReadyValidInterface<T>` | No static dependency restriction | No static dependency restriction | Integrating a legacy or externally defined channel |
| `ReadyAndValidInterface<T>` | `valid` is independent of `ready` | `ready` is independent of `valid` | Both endpoints can decide independently |
| `ReadyThenValidInterface<T>` | `valid` may wait for `ready` | `ready` is independent of `valid` | A request must be granted before it is offered |
| `ValidThenReadyInterface<T>` | `valid` is independent of `ready` | `ready` may wait for `valid` | A consumer reacts only after an offer appears |
| `IrrevocableReadyValidInterface<T>` | Valid-first; payload and valid remain stable while stalled | May apply backpressure | An offered result must be retained until acceptance |

Contracts compare by value, survive interface cloning, support requirement
checks with `satisfies`, and can reject a direct provider/consumer dependency
cycle with `requireComposable` or the corresponding interface convenience
methods.

```dart
final commands = ReadyAndValidInterface<Logic>(
  Logic(name: 'command', width: 32),
);
final responses = IrrevocableReadyValidInterface<Logic>(
  Logic(name: 'response', width: 32),
);
```

These interfaces declare contracts; choosing a generic interface does not
prove that a surrounding composition is free of combinational loops.

A `ReadyThenValidInterface` can be adapted with `toDownstreamReadyAndValid(clk,
reset)`, which inserts a two-entry FIFO and returns an independently asserted
ready/valid interface.

Ready/valid registration with `addPairInterfacePorts` preserves the concrete
payload type, including `LogicStructure` payloads, by using ROHD typed module
ports for data and scalar ports for ready and valid. Subclass provider sidebands
and nested pair subinterfaces continue through normal ROHD traversal. When an
intentionally retyped connection uses a plain packed `Logic` on one side,
registration creates a typed bridge from the target payload template after
validating width; two declared payloads must also have matching recursive
layout and declared semantic format, including GF field, fixed-point signedness,
and floating-point format metadata. Pass `uniquify` when connecting or registering an
interface to rename data, valid, ready, sidebands, and nested interface ports.
Nested subinterface naming is applied before the connection's `uniquify`.
Compatible structured constant sources with driveable clones are supported by
ready/valid and valid-only registration. For scalar constant sources, use
`ReadyValidInterface<Logic>` or `ValidOnlyInterface<Logic>` so the registered
local payload can be driveable; a concrete `Const` payload type cannot be
driven as a module port.
Declared payload clones must preserve their runtime type and semantic format;
interface cloning, typed bridge registration, and storage reject incompatible
clones.

Ready-only payload registration follows the same typed-port and packed-bridge
rules. The ready-only, valid-only, and ready/valid conversion adapters validate
their endpoint schemas and preserve typed boundaries. The valid-only ingress
adapter still reports dropped items when its one-entry buffer is blocked.
`ReadyValidAsyncFifo` also checks endpoint schemas; its generated definition
and its backing `AsyncFifo` definition distinguish synchronizer depth and
payload layout. Its default flop backing normalizes stored Z bits to X, as
described in the [AsyncFifo guide](async_fifo.md#software-backed-storage).

## Elastic Buffers

`ReadyValidRegister<T>` is a one-entry registered stage. An occupied stage can
accept a replacement on the same edge its current item transfers.
`ReadyValidFallThroughBuffer<T>` instead presents an upstream offer directly
when empty and retains it if the offer stalls.

`ReadyValidElasticPipeline<T>` connects `depth` one-entry stages. Its default
registered stages have `depth` cycles of empty-pipeline latency; setting
`fallThrough: true` allows bypass when all stages are empty. The depth must be
at least one.

`ReadyValidSkidBuffer<T>` cuts the downstream-ready path, while
`ReadyValidRegisterSlice<T>` cuts both timing directions and optionally
supports a destructive flush. Their generated definitions distinguish payload
layouts and optional control ports. `ValidOnlyDelay<T>` likewise validates and
preserves payload schemas across its globally stallable delay.

`ReadyValidRegisterSlice` lowers ingress `ready` during `flush`. An already
presented output can transfer on the flush edge, which discards any entries
still held by the slice.

Buffers, pipelines, and queues check that their upstream and downstream payload
shapes and declared semantic formats match; an explicit plain packed `Logic`
payload remains usable as a bridge.

These components expose `capacity`, `occupancy`, `empty`, and `full`; their
occupancy counts retained entries, not an offer passing through an empty
fall-through stage. Their downstream interfaces provide an irrevocable offer.

`ReadyValidLifo<T>` and `ReadyValidRamLifo<T>` also validate payload layouts
across push and output ports. The RAM-backed stack checks its optional
replacement payload against both endpoints; plain packed bridges remain valid.
Their generated definitions distinguish the payload layouts and replacement
port configuration.

The ready/valid demux and broadcast and selective forks validate each
source-to-destination payload connection. A packed input can bridge to
independently declared output schemas. `ReadyValidJoin` validates each input
against its corresponding joined output field and preserves those field types.
Their generated definitions distinguish endpoint schemas and port layouts.

`ReadyValidFramedResourceOwner`, `ReadyValidResponseRetirementGate`, and
`ReadyValidBufferedResponseRetirement` validate input and output payload
schemas while allowing explicit packed bridges. Their generated definitions
distinguish endpoint layouts, the owner's optional control ports, and
retirement key widths.

`ReadyValidStorageQueue` and its resolved storage bindings validate input and
output payload schemas. `ReadyValidQueueBank` checks each queue output against
the tagged enqueue payload independently, allowing packed bridges.

`ReadyValidCountedQueue` and `ReadyValidSynchronousPrefetchedCountedQueue`
validate all potentially shared input lane schemas and each routed output
lane. They retain typed lanes and allow explicit packed bridges.

`ReadyValidSharedMultiQueue` validates the enqueue and dequeue payload
schemas. Its parallel cached-head variants preserve typed payloads in their
head outputs and storage, including the synchronous-memory variant.

`ReadyValidThermometerPopFifo` and `ReadyValidFifoIdTracker` retain typed
payload schemas in their direct head windows and validate their clones.

For authors building a custom protocol shell around an action-driven core, see
[protocol composition](protocol_composition.md).

## Fixed-latency compute

`ReadyValidFixedLatency<Input, Output, Id>` wraps an in-order compute core and
reserves result capacity when each request is accepted. Its core generator
receives the clock, synchronous reset, `start` pulse, and typed input data, and
returns the typed output. The core must produce exactly one result per start,
in order, after the configured `latency` cycles, continue advancing through
bubbles, and accept starts at the configured `initiationInterval`. The wrapper
does not stall the core. For zero latency, the result is combinational in the
same cycle as `start`.
The core result may be a structured constant when its format matches the
downstream payload.

The registered result queue adds transport latency beyond the core latency.
It retains the typed result together with any ID as a structured payload.
Results remain stable while stalled. An optional `requestId` is sampled with
each input and made available as `resultId` alongside its output; the caller
can use a structured `Id` to preserve named fields. Use `Logic` for `Id` when
IDs are not supplied. The caller must keep the ID stable with a stalled input.
Structured constant IDs with driveable clones retain their type even when
widened to `Logic`.
Reset suppresses transfers and discards outstanding requests and results on the
reset edge. The core must be ready to accept new starts afterward; reset its
state if necessary.

`capacity` counts all accepted but unretired requests, including in-flight
work, and defaults to `latency + 1`. Smaller positive capacities are allowed
but can reduce throughput. A downstream transfer may permit admission on the
same edge, so downstream ready can affect upstream ready combinationally.
Check the surrounding composition for loops. `error` reports an invalid
retirement or result-buffer overflow; with a core meeting the contract it
should remain low. The wrapper's `timing` describes the core, not the
additional queue latency or the wrapper's admission capacity.

```dart
final upstream = ReadyValidInterface(Logic(width: 8));
final downstream = ReadyValidInterface(Logic(width: 8));
final requestId = Logic(width: 4);
final wrapper = ReadyValidFixedLatency<Logic, Logic, Logic>(
  clk: clk,
  reset: reset,
  upstream: upstream,
  downstream: downstream,
  requestId: requestId,
  latency: 0,
  coreIdentity: 'Invert8',
  coreGenerator: ({required clk, required reset, required start, required data}) =>
      data ^ Const(0xff, width: 8),
);
final resultId = wrapper.resultId!;
```

`coreIdentity` must be a SystemVerilog-safe identifier fragment that uniquely
identifies the generated core configuration. Keep using the caller-owned
interfaces to connect neighboring modules.

## ReadyValidQueue

`ReadyValidQueue<T>` buffers a typed payload with an explicit visibility policy
and storage architecture. `ReadyValidQueuePolicy.registered` waits until an item
is stored before presenting it; `fallThrough` can pass an offer through an empty
queue. `ReadyValidQueueStorage.registers` uses a pipeline of elastic registers,
while `ring` uses a pointer-based FIFO. Both permit a full queue to accept a
replacement when its current head transfers.

The queue exposes `occupancy`, `empty`, `full`, `almostFull`, and `almostEmpty`.
An optional synchronous `flush` discards all items retained on that edge.
By default, transfers may still occur, including an empty-queue bypass;
newly accepted items that do not bypass are discarded along with the rest of
the queue. Set `blockIngressOnFlush: true` to suppress ingress `ready` and
empty-queue bypass while `flush` is high. An already buffered output can
still transfer.

```dart
final queue = ReadyValidQueue<Logic>(
  clk: clk,
  reset: reset,
  upstream: upstream,
  downstream: downstream,
  depth: 4,
  policy: ReadyValidQueuePolicy.registered,
  storage: ReadyValidQueueStorage.ring,
);
```

## Quiescing and recovery

Ready/valid controls when a transfer is accepted. It does not cancel accepted
work, restore state, or identify responses belonging to an earlier operation.
Ordinary congestion needs backpressure, not recovery. Recovery is an additional
control transaction for bringing several stateful components to a mutually
consistent state before admitting more work.

Typical uses include:

- **Aborting a DMA or accelerator operation:** stop new commands, account for
  outstanding memory transactions, and discard incomplete results.
- **Recovering from a frame error:** discard partial data together with its
  metadata and restore framing state before processing another frame.
- **Rolling back speculation:** cancel younger operations and coordinate
  changes to ordering, allocation, and rename state.
- **Reconfiguring a pipeline or changing context:** reach a safe boundary before
  changing configuration, invalidating state, or reusing identifiers.

### Component responsibilities

- [`ReadyValidQuiesceGate`](../../lib/src/flow_control/ready_valid/control/ready_valid_quiesce_gate.dart)
  stops admissions while `quiesce` is high. Its `inFlight` count tracks accepted
  downstream transfers minus the supplied `completionCount`; `drained` means
  quiescing is requested and that count is zero. Completions must remain able
  to retire while admissions are stopped.
- [`RecoveryParticipantBoundary`](../../lib/src/flow_control/control/recovery_participant_boundary.dart)
  packs typed `RecoveryBarrierParticipantStatus` values into ordered
  `participantReady`, `participantDone`, and `participantFailed` masks. It is
  combinational and protocol-neutral: it neither retains status nor performs
  recovery. A participant's `ready` means it can begin recovery, not that it
  accepts a ready/valid data transfer.
- [`ReadyValidRecoveryBarrier`](../../lib/src/flow_control/ready_valid/control/ready_valid_recovery_barrier.dart)
  coordinates a recovery request and acknowledged completion. Participants
  implement the actual cancellation, invalidation, rewind, replay, or restore
  operations; the barrier does not choose those policies. Request and
  completion contexts must have compatible declared schemas; equal-width
  packed bridges are allowed. The retained context preserves the request
  schema.

### Recovery lifecycle

1. **Request and quiesce.** Offer an application-defined recovery context on
   the barrier's `request` channel. The barrier latches it on acceptance.
   `quiesce` asserts for a pending request and throughout the non-idle phases;
   use it to stop new work without blocking completion or recovery traffic.
2. **Reach a safe point.** Each participant asserts `participantReady` when it
   can safely start its recovery action. A drain-before-reconfiguration
   participant can use its quiesce gate's `drained` indication, provided that
   the gate accounts for all relevant work.
3. **Start recovery.** Once all participants are ready, the barrier pulses
   `start` for one cycle. The latched `context` selects each participant's
   application-specific action.
4. **Collect results.** Participants may finish in different cycles. The
   barrier accumulates done indications and records failure bits. Status must
   belong to the current transaction; participants must not leave stale done
   or failure indications from an earlier recovery.
5. **Acknowledge and resume.** After all done indications have been observed,
   the barrier offers the original context on its irrevocable `completion`
   channel. Inspect `failedParticipants` when deciding how to handle the
   result. Quiescing continues until completion is accepted; a subsequent
   pending recovery request can keep it asserted.

For example, before reconfiguring a DMA-fed compute pipeline, stop new DMA
commands but allow responses and accepted compute work to drain. Once the DMA
and compute participants are ready, start their configuration/state updates.
Resume admissions only after their recovery actions and the barrier completion
have been acknowledged.

### Safety and policy boundaries

- **Preserve irrevocable offers.** An offered item that is stalled on an
  irrevocable channel cannot simply disappear when recovery starts.
  `ReadyValidQuiesceGate` gates admission; it is not an output-retention buffer.
  Keep irrevocable retention outside the gated boundary, or quiesce only at a
  legal boundary where no such offer is outstanding.
- **Account for all accepted work.** A gate's count covers only transfers
  admitted through that gate. Queues elsewhere in the stack, outstanding memory
  operations, and participant-local work need their own drain or cancellation
  accounting. Keep the paths needed to finish recovery operational.
- **Handle late responses and side effects.** Flushing a queue does not undo a
  committed memory write or cancel an external transaction. Drain responses or
  use an explicit generation/epoch policy to reject stale replies before
  identifiers are reused.
- **Define failure and timeout behavior.** A failure bit does not substitute
  for `participantDone` or automatically release the barrier. There is no
  built-in timeout, rollback, or escalation policy. Completion acknowledgement
  is separate from a decision to resume normal processing after a failure.
- **Coordinate reset and clock domains explicitly.** Resetting this control
  logic does not reset external devices or erase their pending responses.
  These recovery controls are not CDC primitives; cross-clock participants
  require suitable status and command handshakes.

## Legacy ReadyValidFifo

`ReadyValidFifo` is deprecated but remains available for compatibility. For new
designs use the queue above. Unlike the default legacy FIFO, a queue can accept
a replacement on the same cycle a full queue drains, so check any upstream
timing assumptions when migrating.

`ReadyValidFifo<T extends Logic>` buffers a typed payload between upstream and
downstream ready/valid interfaces. Its default depth is 8. The upstream side
deasserts `ready` when full, and the downstream side deasserts `valid` when
empty. It is a reference protocol shell: its storage is constructed
through `FifoCoreFunctor`, while `ReadyValidIngressAttachmentPolicy` and
`ReadyValidEgressAttachmentPolicy` map the two ready/valid boundaries to the
core's enqueue and dequeue actions. Future protocol combinations reuse that
core-and-directional-attachment pattern rather than introducing another FIFO
wrapper architecture.

Payload cloning preserves array rank, leaf types, and value codecs. By default,
a full FIFO does not accept a replacement on the same cycle it dequeues:
upstream `ready` becomes high after that edge releases a slot. Set
`allowSameCycleReplacement: true` to opt into full-FIFO replacement; while full,
upstream `ready` then reflects whether the downstream transfer will release the
retained head on the edge. This changes only full-buffer admission, not
empty-FIFO bypass behavior.

Create and retain the interface instances at the composition boundary, then pass
them into the FIFO. Continue to use those caller-owned interfaces to connect
neighboring modules; the FIFO's connected internal interface clones are
implementation details.

```dart
class Packet extends LogicStructure {
  late final Logic payload;

  Packet({String? name})
      : super([Logic(name: 'payload', width: 8)], name: name ?? 'packet') {
    payload = elements.single;
  }

  @override
  Packet clone({String? name}) => Packet(name: name ?? this.name);
}

final upstream = ReadyValidInterface<Packet>(Packet(name: 'upstream_packet'));
final downstream =
    ReadyValidInterface<Packet>(Packet(name: 'downstream_packet'));

final fifo = ReadyValidFifo<Packet>(
  clk: clk,
  reset: reset,
  upstream: upstream,
  downstream: downstream,
  depth: 4,
);
```

The upstream interface is the caller's producer-to-FIFO connection; the
downstream interface is the caller's FIFO-to-consumer connection.

---

Copyright (C) 2026 Intel Corporation  
SPDX-License-Identifier: BSD-3-Clause
