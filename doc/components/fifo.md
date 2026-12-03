# FIFO

ROHD-HCL comes with a simple FIFO (First In, First Out). See the
[Fifo API reference](https://intel.github.io/rohd-hcl/rohd_hcl/Fifo-class.html)
for details.

By default the implementation uses a flop-based memory (see
[`RegisterFile`](https://intel.github.io/rohd-hcl/rohd_hcl/RegisterFile-class.html))
to store data until it is ready to be popped, with independent read and write
pointers.

When `writeEnable` is high, `writeData` is added to the FIFO.  When `readEnable`
is high, `readData` is popped off the FIFO.

The FIFO has a configurable `depth`.

## Software-backed storage

Set `memoryConfiguration: const MemoryConfiguration(backing:
MemoryBacking.model)` on `Fifo` or `FifoCoreFunctor` to use software-backed
payload storage in Dart simulation. The same policy is accepted by `AsyncFifo`.
Alternatively, `storageImplementation: registerFileModelFunctor` remains
available; do not specify both. With neither, the original flop backing is
unchanged unless a flop or model `MemoryConfigurationScope` is active (see
[scoped defaults](behavioral_models.md#explicit-selection-versus-scoped-defaults)).
Initial values, including dynamic reset inputs, retain their FIFO semantics.
This option is simulation-only; omit it for the default synthesizable
implementation. The built-in model backing retains X and Z in stored payloads
for execution replay; the default flop backing still normalizes stored Z to X.

When the built-in register-file model backs the payload, a synchronous FIFO
also simulates its control in Dart by default. The model computes pointer
updates, status, error, bypass and read-data selection in software; known
pointers have integer caches and unknown values retain four-state handling.
Pass `behavioralControl: false` to keep structural pointers and control around
the model-backed payload. Other storage choices always use structural control,
and `behavioralControl: true` with them is rejected. Snapshots can be exchanged
between the two control implementations.

```dart
final fifo = Fifo<Logic>(clk, reset,
    writeEnable: writeEnable,
    writeData: writeData,
    readEnable: readEnable,
    depth: 8,
    memoryConfiguration: const MemoryConfiguration(backing: MemoryBacking.model));
```

These FIFOs require combinational payload reads. A synchronous SRAM selected
through `MemoryConfiguration` is rejected rather than silently changing FIFO
timing. A compatible asynchronous-read external register file may be supplied
through `storageImplementation`, subject to its reset and interface contract.

For SystemC simulation, `generateModelSystemCHierarchy` can generate the
FIFO's structural control while substituting its `MemoryModel` payload leaf.
A two-state regression exercises reset, enqueue, dequeue, occupancy and bypass.
That hierarchy path cannot translate behavioral control and rejects it instead
of emitting undriven control, so construct such FIFOs with
`behavioralControl: false`. To substitute a behavioral-control FIFO as a
whole, select the `Fifo` itself: its SystemC model supports two-state ports,
with `readData` qualified by `outputValid`. Normal Verilog generation emits the
behavioral FIFO as its module definition when `behavioralControl` is true, and
rejects unsupported configurations instead of emitting incomplete RTL.

For a synchronous `Fifo` using the built-in `registerFileModelFunctor`,
`snapshotExecution` and
`restoreExecution` capture and restore the payload, pointers, full flag, and
optional occupancy. Compatible FIFO instances can exchange these in-memory
images; configuration, payload layout and reset semantics must match.
For plain `Logic` payloads, `portableExecutionImage` and
`restorePortableExecutionImage` additionally exchange a versioned text image
between compatible Dart instances. The image includes the payload, control
registers and clock phase; reset configuration must match and the receiving
clock must be at the saved phase.

For a built-in model-backed synchronous FIFO with no initial entries,
`generateModelSystemVerilog(fifo, moduleName)` and
`generateModelSystemC(fifo, className)` provide standalone simulation-only
behavioral FIFOs. Verilog's `save_execution(path)` and `load_execution(path)`
tasks and SystemC's `portable_execution_image()` and
`restore_portable_execution_image(text)` methods exchange the same image with
Dart. Payloads retain X and Z and absent words remain absent. SystemC uses
four-state ports and requires a paused simulator with no pending current-time
activity. Both models require known clock, reset and enable signals on active
edges and known, in-range control state; they do not implement full four-state
control behavior. Structured payloads and initial entries are unsupported by
these standalone adapters. See the [asynchronous FIFO](async_fifo.md#usage)
for its separate backend limitations.

These operations require a
settled simulator tick boundary. The caller must stop and drain activity and
coordinate external inputs, clock edges, listeners, and scheduled simulator
events, none of which are captured. Restore updates multiple signals and is
not atomic to listeners. The `stateTransactions` endpoint advertises these quiescence and
atomicity restrictions and rejects requests without `quiescent: true`.
Flop-backed and other unsupported storage does not offer execution snapshots.
These snapshots do not include wrapper control state.

The text format begins with `RHCL_FIFO_EXEC_V1`, an opaque base64url-encoded
configuration identity, the clock phase bits, and the number of stored words.
It then contains one binary address and four-state payload per stored word,
followed by the FIFO control registers in adapter order. Async FIFO images
include both clock phases and all synchronizer registers. Images are validated
completely before replacing state; signal updates are not atomic.

## Typed Payloads

`Fifo<T>` preserves the payload type through its input, internal memory ports,
`RegisterFile<T>` storage, output, and optional bypass. `T` may be plain
`Logic`, a structure, an enum, or a `TypedLogicArray` (including
multidimensional and rank-zero arrays). For array payloads, each FIFO entry is
the entire array; no payload dimension is consumed. Array leaf codecs survive
cloning.
Structured constant `writeData` with a driveable clone retains its payload
type even when widened to `Logic`.

`FifoCoreFunctor<T>` and the existing ready/valid adapters preserve these
schemas as well. `ReadyValidFifo<T>` accepts structure-derived payloads,
including typed arrays. Its shape validation includes dimensions, unpacked axes,
leaf layouts, and codec identity.

The [asynchronous FIFO](async_fifo.md#typed-payloads) also preserves typed
payloads through its storage and read output.

## Core functor and transports

`Fifo` is the protocol-neutral synchronous core. Direct users drive
`writeEnable`, `writeData`, and `readEnable` without attaching a transport
interface.

The [protocol composition guide](./protocol_composition.md) is authoritative
for typed core construction, ready/valid mappings, storage and latency
costs, and same-cycle replacement.

`FifoCoreFunctor` provides a typed construction seam for wrappers and parent
modules. Its binding exposes enqueue capability, output validity and data, and
the slot-release event without exposing child-internal signals.

Transport wrappers map protocol events onto those actions:

- `ReadyValidFifo` maps accepted upstream/downstream transfers to enqueue and
  dequeue while preserving its legacy full-cycle behavior. It is deprecated;
  new designs should use `ReadyValidQueue` with an explicit queue policy and
  storage implementation.

## Peeking

When `readEnable` is low, the `readData` continually provides access to "peek"
the next data.

## Empty and Full

The `empty` signal indicates when nothing is in the FIFO.  The `full` signal
indicates when the FIFO can store no additional data.

## Action and Status Outputs

The FIFO exposes three protocol-neutral combinational outputs for composition:

- `canEnqueue` is high whenever an enqueue is legal. A dequeue of a retained
  entry makes a same-cycle replacement legal even while the FIFO is full.
- `outputValid` is high whenever `readData` is a legal dequeue payload. With
  bypass enabled, a write presented while empty is also a valid bypass payload.
- `slotReleased` pulses when `readEnable` removes an entry that was retained in
  storage. An empty bypass transfer does not release a stored slot.

These outputs do not change FIFO storage, latency, occupancy width, or its
existing automatic definition name. They add ports to generated `Fifo`
definitions.

## Bypass

The FIFO optionally supports a bypass if `generateBypass` is set.  When
generated, if the FIFO is empty and both `readEnable` and `writeEnable` are high
at the same time, then the FIFO will do a bypass of the internal storage,
allowing for a combinational passthrough.

## Errors

Error information can optionally be generated and provided if `generateError` is
set.  If data is popped when the FIFO is empty, or pushed when the FIFO is full,
then the `error` signal will assert.

There is no guarantee that the `error` signal will hold high once asserted.
Behavior after an error condition is undefined.

## Occupancy

Occupancy information can optionally be generated and provided if
`generateOccupancy` is set.  The `occupancy` signal will indicate the number of
items currently stored in the FIFO.

## Initial Values

If desired, the `initialValues` argument can be used to pre-load the FIFO with
data upon reset. The length of `initialValues` must be less than or equal to the
`depth` of the FIFO. A fully initialized FIFO starts with its write pointer
wrapped to the first slot, so a simultaneous full dequeue and replacement writes
the newly released slot at every supported depth. Initial values provide packed
entry bits and are checked for width rather than declared payload format.

## Protocol-Neutral Construction

`HardwareCoreFunctor<Request, Binding>` is the generic non-`Module` construction
seam for protocol-neutral cores. `FifoCoreFunctor<T>` implements that seam over
`Fifo<T>`:

- `FifoCoreRequest<T>` carries caller-owned clock, reset, enqueue, dequeue, and
  typed payload signals.
- `FifoCoreRequirements` explicitly requests full replacement, empty bypass, and
  stored-entry-only slot release semantics.
- `FifoCoreCapabilities` describes the configured depth, action semantics, and
  optional occupancy/error outputs.
- `FifoCoreBinding<T>` returns the constructed FIFO and output-only status and
  payload views.

The implementation identity is `fifo_core`, and its generated definition
identity includes the configured capabilities, payload width, and a
deterministic recursive payload-shape signature. The signature includes
structure field names and widths or array dimensions, but not the payload
instance name. Identical shapes therefore share a definition while distinct
equal-width shapes do not collide.

## Directional Protocol Attachments

Protocol wrappers compose a core through independently typed ingress and egress
attachments. The core owns only clocked storage, payload retention, and the
explicit `enqueue`/`dequeue` actions. An attachment owns one protocol boundary
and maps it onto those actions and a wrapper-owned payload signal.

`DirectionalAttachmentCapabilities` describes the storage, latency, retention,
same-cycle replacement, credit-reuse, contract, and combinational dependency
properties of one attachment. The common action and ready/valid policies are:

- `SynchronousActionAttachmentPolicy` for a caller-owned one-bit action; and
- `ReadyValidIngressAttachmentPolicy` and `ReadyValidEgressAttachmentPolicy` for
  typed ready/valid boundaries.

The deprecated `ReadyValidFifo` uses `FifoCoreFunctor` with one Ready/Valid
ingress attachment and one Ready/Valid egress attachment. It intentionally
retains its existing no-full-replacement behavior by giving the ingress
attachment `~full` rather than the core's more permissive `canEnqueue` action.
Set `allowSameCycleReplacement: true` when a scalar Ready/Valid boundary must
accept a new item on the same edge that a retained full-FIFO head transfers. The
option maps ingress eligibility to `canEnqueue`, explicitly requires that core
capability, and gives the wrapper a distinct generated definition. It does not
enable empty-FIFO bypass. New designs can use `ReadyValidQueue` with registered
policy and ring storage; the queue allows full replacement and also offers
fall-through and register storage options. See [Ready/Valid
Hardware](ready_valid.md).

Other protocols use their own typed attachments at the same core action
boundary. For example, a credited ingress may own admission accounting and map
legal credit traffic to `enqueue`, while a ready/valid egress maps `dequeue` to
its transfer handshake. Do not add a universal protocol interface, and do not
have protocol wrappers instantiate `Fifo` directly: extend the typed attachment
layer while preserving the core request/binding API.

## Example Schematic

An example schematic for one configuration is viewable here: [FIFO
Schematic](https://intel.github.io/rohd-hcl/Fifo.html)

## Testbench Utilities

The FIFO comes with both a checker and a tracker that you can leverage in your
testbench.

### Checker

The `FifoChecker` is a ROHD-VF component which will watch for proper usage of a
FIFO in your simulation. It is intended to check usage, not the internal
workings of the FIFO, which are already pre-validated in the unit tests.  This
means it covers things like underflow, overflow, and that the FIFO is empty at
the end of the test.

### Tracker

The `FifoTracker` will generate log files using the `Tracker` from ROHD-VF in
either table or JSON format.  It tracks reads and writes per timestamp,
including data pushed/popped and the current occupancy.  An example table is
shown below (from one of the unit tests):

```text
----------------------------------------
 | T        | C  | D              | O | 
 | I        | O  | A              | C | 
 | M        | M  | T              | C | 
 | E        | M  | A              | U | 
 |          | A  |                | P | 
 |          | N  |                | A | 
 |          | D  |                | N | 
 |          |    |                | C | 
 |          |    |                | Y | 
----------------------------------------
 |       55 | WR |        32'h111 | 1 | {Time: 55, Command: WR, Data: 32'h111, Occupancy: 1}
 |       75 | WR |        32'h222 | 2 | {Time: 75, Command: WR, Data: 32'h222, Occupancy: 2}
 |       75 | RD |        32'h111 | 1 | {Time: 75, Command: RD, Data: 32'h111, Occupancy: 1}
 |       85 | RD |        32'h222 | 0 | {Time: 85, Command: RD, Data: 32'h222, Occupancy: 0}

```
