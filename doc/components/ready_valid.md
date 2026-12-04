# Ready/Valid Hardware

ROHD-HCL provides typed ready/valid interfaces and queues that buffer any
`Logic` payload, including scalars, enums, structures, and typed arrays.

## Choose a component

| Need | Start with |
| --- | --- |
| Hold one item or bypass empty storage | [`ReadyValidRegister` or `ReadyValidFallThroughBuffer`](#elastic-buffers) |
| Break a timing path or absorb a burst | [`ReadyValidSkidBuffer`, `ReadyValidRegisterSlice`, or `ReadyValidQueue`](#elastic-buffers) |
| Route, broadcast, arbitrate, or join streams | [Routing and joining](#routing-and-joining) |
| Buffer results from a compute pipeline that cannot stall | [`ReadyValidFixedLatency`](#fixed-latency-compute) |
| Isolate queue capacity by destination or share it | [`ReadyValidQueueBank` or a shared multi-queue](tagged_flow.md#queueing-by-stream) |
| Cross independent clocks | [`ReadyValidAsyncFifo`](async_fifo.md#usage) |
| Limit work in flight without storing payloads | `ReadyValidOutstandingWindow`; keep completion handshakes separate |
| Stop new work and coordinate a state change | [`ReadyValidQuiesceGate` and `ReadyValidRecoveryBarrier`](#quiescing-and-recovery) |

## Interfaces and handshaking

`ReadyValidInterface<T>` pairs a `data` payload with `valid` and `ready`
signals. A transfer is accepted on a clock edge when both `valid` and `ready`
are high; `accepted` exposes their conjunction, while `stalled` indicates a
valid offer waiting for ready.

Every interface carries a `ReadyValidContract` value that records whether
`valid` may depend on `ready`, whether `ready` may depend on `valid`, and
whether `valid` and the payload must remain stable while stalled.

Choose the strongest contract that accurately describes the endpoints:

| Interface | Producer behavior | Consumer behavior | Use when |
| --- | --- | --- | --- |
| `ReadyValidInterface<T>` | No static dependency restriction | No static dependency restriction | Integrating a legacy or externally defined channel |
| `ReadyAndValidInterface<T>` | `valid` is independent of `ready` | `ready` is independent of `valid` | Both endpoints can decide independently |
| `ReadyThenValidInterface<T>` | `valid` may wait for `ready` | `ready` is independent of `valid` | A request must be granted before it is offered |
| `ValidThenReadyInterface<T>` | `valid` is independent of `ready` | `ready` may wait for `valid` | A consumer reacts only after an offer appears |
| `IrrevocableReadyValidInterface<T>` | Valid-first; payload and valid remain stable while stalled | May apply backpressure | An offered result must be retained until acceptance |

```dart
final commands = ReadyAndValidInterface<Logic>(
  Logic(name: 'command', width: 32),
);
final responses = IrrevocableReadyValidInterface<Logic>(
  Logic(name: 'response', width: 32),
);
```

An interface declares a contract; it does not add a buffer. For example, a
producer that waits for `ready` cannot connect directly to a consumer that
waits for `valid`. `requireComposable` can reject such a connection, but
check longer dependency paths through the assembled design too.

A `ReadyThenValidInterface` can be adapted with `toDownstreamReadyAndValid(clk,
reset)`, which inserts a two-entry FIFO and returns an independently asserted
ready/valid interface.

For simulation, see the [ready/valid agents and checkers](ready_valid_bfm.md)
and which endpoint behaviors they can exercise.

Connect adjacent modules through caller-owned interfaces. Registration
preserves declared payload types and metadata; an equal-width `Logic` port
may intentionally bridge packed bits, but is not a format conversion. See
[payload schemas](payload_schemas.md#compatibility) and
[module registration](standard_interfaces.md#module-registration-helpers).

Use `ValidOnlyToReadyValidDropAdapter` only if loss is acceptable: it reports
dropped inputs when its holding slot cannot accept another item. To preserve
results from a pipeline you control, reserve capacity before starting work
with [`ReadyValidFixedLatency`](#fixed-latency-compute).

## Elastic Buffers

`ReadyValidRegister<T>` is a one-entry registered stage. An occupied stage can
accept a replacement on the same edge its current item transfers.
`ReadyValidFallThroughBuffer<T>` instead presents an upstream offer directly
when empty and retains it if the offer stalls.

`ReadyValidElasticPipeline<T>` connects `depth` one-entry stages. Its default
registered stages have `depth` cycles of empty-pipeline latency; setting
`fallThrough: true` allows bypass when all stages are empty. The depth must be
at least one.

`ReadyValidSkidBuffer<T>` cuts the downstream-ready path.
`ReadyValidRegisterSlice<T>` cuts both timing directions. Use
`ReadyValidQueue<T>` for burst capacity; queue depth alone does not cut a
combinational ready path. Use `ValidOnlyDelay<T>` instead when the whole delay
line advances with one common enable and cannot backpressure locally.

`ReadyValidRegisterSlice` lowers ingress `ready` during `flush`. An already
presented output can transfer on the flush edge, which discards any entries
still held by the slice.

Buffers, pipelines, and queues check that their upstream and downstream payload
shapes and declared semantic formats match; an explicit plain packed `Logic`
payload remains usable as a bridge.

These components expose `capacity`, `occupancy`, `empty`, and `full`; their
occupancy counts retained entries, not an offer passing through an empty
fall-through stage. Their downstream interfaces provide an irrevocable offer.

For last-in, first-out behavior, use `ReadyValidLifo` or
`ReadyValidRamLifo`, not a queue. For variable-sized enqueue or dequeue
bundles, use `ReadyValidCountedQueue`; use
`ReadyValidSynchronousPrefetchedCountedQueue` when the backing has synchronous
reads and needs a prefetched head.

## Routing and joining

| Need | Use |
| --- | --- |
| Send one item to one chosen output | `ReadyValidDemux` |
| Route several inputs, with independent outputs able to transfer together | `ReadyValidSwitch`; `ReadyValidFrameSwitch` keeps each accepted frame together |
| Send one copy to every sink on the same edge | `ReadyValidBroadcastFork`; every sink must assert `ready` without waiting for `valid` |
| Let selected sinks accept their copies on different edges | `ReadyValidSelectiveFork`; it retains each pending copy |
| Arbitrate sources | `ReadyValidRoundRobinMux` advances on accepted beats; `ReadyValidFrameLockingRoundRobinMux` locks after the first accepted nonfinal beat and advances on the final transfer |
| Pair the next item from each input, even if they arrive at different times | `ReadyValidJoin`; it holds one item per input until the pair transfers |
| Pair results from branches that can reorder | [`ReadyValidTaggedJoin`](tagged_flow.md#joining-independently-reordered-branches) |

An arbitrated path is not automatically irrevocable. If its offer may change
while stalled, add a retaining stage at the output when the next component
requires stability. Frame locking prevents interleaved **transfers**; it does
not lock an unaccepted first beat.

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

### Example: Drain a command pipeline before reconfiguring

A command processor needs to clear its scratch state and load a new
configuration. Each admitted command produces one result, and the worker
can finish accepted commands without waiting for another command. The
controller sends the new configuration ID on `request` and acknowledges
`completion` when it is safe to reopen admissions.

Put a register **after** the quiesce gate. The gate can stop new admissions
immediately, but a command already accepted into the register remains an
irrevocable offer to the worker. Count commands when they enter the register
and retire them when their results transfer. Do not gate the result path.

```text
commands -> quiesce gate -> register -> worker -> results (keeps draining)
             ^                                      |
             | quiesce           one retirement <--+ accepted
             |
        recovery barrier
```

In the parent module, `commands` is a ready/valid input whose producer can
assert `valid` independently of `ready`. `workerCommands` is the input to
the worker, with the same payload schema. The controller drives `request`
and `completion.ready`; the status signals below come from the worker and
configuration loader, which both use `clk`:

```dart
final request = ReadyAndValidInterface(Logic(name: 'configurationId', width: 8));
final completion = IrrevocableReadyValidInterface(
  request.data.cloneTyped(name: 'completedConfigurationId'),
);
final workerDrained = Logic(name: 'workerDrained');
final status = RecoveryParticipantBoundary(participants: [
  RecoveryBarrierParticipantStatus(
    ready: workerDrained,
    done: workerCleared,
    failed: workerClearFailed,
  ),
  RecoveryBarrierParticipantStatus(
    ready: loaderIdle,
    done: configurationLoaded,
    failed: configurationLoadFailed,
  ),
]);
final recovery = ReadyValidRecoveryBarrier(
  clk: clk,
  reset: reset,
  request: request,
  participantReady: status.participantReady,
  participantDone: status.participantDone,
  participantFailed: status.participantFailed,
  completion: completion,
);
final admitted = ReadyAndValidInterface(commands.data.cloneTyped());
final gate = ReadyValidQuiesceGate(
  clk: clk,
  reset: reset,
  quiesce: recovery.quiesce,
  completionCount: results.accepted,
  upstream: commands,
  downstream: admitted,
  maximumInFlight: 4,
);
workerDrained <= gate.drained;
ReadyValidRegister(
  clk: clk, reset: reset, upstream: admitted, downstream: workerCommands,
);
```

On `recovery.start`, the worker begins clearing its scratch state and the
loader starts loading the ID on `recovery.context`. Each reports `done` for
this request, even if its action fails. If the last admitted command is
stalled at the worker when the request arrives, one possible sequence is:

| Rising edge | What transfers or changes |
| --- | --- |
| 0 | The request for `0x2a` transfers. `quiesce` already blocks new commands on this edge. The registered command stays valid with the same payload. |
| 1 | The worker accepts the registered command. `inFlight` is still one: admitting work and retiring it are separate events. |
| 2 | The result transfers. `inFlight` becomes zero, so the worker is ready to begin recovery on the next edge. |
| 3 | Both participants are ready. `start` pulses and both sample the latched context. |
| 4–5 | The worker and loader finish on different edges. The barrier remembers both acknowledgements. |
| 6 | `completion.valid` is high, but the controller is not ready. The ID stays `0x2a` and new admissions stay blocked. |
| 7 | The controller accepts successful completion. The next command can enter after this edge if no other recovery is pending. |

This sequence drains, rather than flushes, accepted commands. Sample
`failedParticipants` when acknowledging completion; to acknowledge a
failure without reopening admissions, keep a separate admission inhibit.
The [quiesce gate test](../../test/flow_control/ready_valid/control/ready_valid_quiesce_gate_test.dart)
exercises the counting and drain, and the
[barrier test](../../test/flow_control/ready_valid/control/ready_valid_recovery_barrier_test.dart)
exercises staggered acknowledgements and a stalled completion.
See [checking recovery in a testbench](ready_valid_bfm.md#checking-recovery)
for the transfers to monitor.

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

Use [`ReadyValidQueue`](#readyvalidqueue) for new designs. When replacing a
deprecated `ReadyValidFifo`, check full-buffer timing: `ReadyValidQueue` can
accept on the same edge it drains, whereas `ReadyValidFifo` does so only with
`allowSameCycleReplacement: true`.

---

Copyright (C) 2026 Intel Corporation  
SPDX-License-Identifier: BSD-3-Clause
