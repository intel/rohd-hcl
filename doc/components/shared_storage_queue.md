# Shared-Storage Queue

`SharedStorageQueue` lets several independent channels share one pool of
entries while preserving push order within each channel. It is useful when
traffic is bursty across channels and a separate FIFO per channel would waste
storage. Use it when the parent drives `push` and `pop` and lets the queue
choose an eligible channel. For independent ready/valid consumers, choose a
[private queue bank or a ready/valid shared multi-queue](tagged_flow.md#queueing-by-stream)
according to how you want to allocate capacity and select a head.

## Behavior

- **Allocation:** free entry indices come from a FIFO initialized in
  ascending order. `pushIndex` is the entry the next push will use, and `full`
  means no entry is free.
- **Ordering:** each channel keeps a linked list of its entries, tracked by a
  `SharedStorageChannelTracking` child named `ch<i>_tracking`.
- **Selection:** a `MaskRoundRobinArbiter` chooses among channels that are
  occupied and enabled by `channelEnable`. `popValid`, `popChannel`,
  `popIndex` and `popData` describe the offered entry. The arbiter's priority
  advances on every clock edge with a grant, whether or not `pop` is
  asserted. The offer can change while not popped; do not expose it directly
  as an irrevocable ready/valid output.
- **Simultaneous push and pop:** a channel holding one entry can push and pop
  in the same cycle; the pushed entry becomes the new head.
- **Reset:** synchronous; all channels empty and every entry free.
- Pop only when `popValid` is asserted, and push only when `full` is
  deasserted. Other uses corrupt the free-index FIFO.
- `entryCount` must be at least 2.

```dart
final push = Logic();
final pop = Logic();
final queue = SharedStorageQueue(
  clk: clk,
  reset: reset,
  push: push,
  pushChannel: pushChannel,
  pushData: payload,
  pop: pop,
  channelEnable: channelEnable,
  entryCount: 32,
);
push <= pushRequested & ~queue.full;
pop <= popRequested & queue.popValid;
```

Pass `occupancyObserver` to receive each channel's occupancy signal for
performance monitoring. Signals are reported in channel order during
construction and are owned by the `ch<i>_tracking` children.

## Extending the queue

Subclasses customize the queue through protected hooks:
`buildChannelTracking` (per-channel state), `arbitable` (eligibility),
`popFromDataQueue` (when the head entry is released) and
`additionalReadDataPorts` (extra payload reads). Subclasses that need fields
initialized first override `buildLogic` as a no-op and call
`super.buildLogic()` from their own constructor.

## Behavioral model

Construct with
`memoryConfiguration: const MemoryConfiguration(backing: MemoryBacking.model)`,
or construct inside a `MemoryConfigurationScope` with that configuration, to
replace the queue's control and storage with `SharedStorageQueueModel`. Ports
and cycle timing are unchanged. As with `Fifo`, pass `behavioralControl: false`
to keep the structural control around model-backed register files. Every other
backing, including the default, builds RTL.

- The model is simulation-only. It emits a behavioral SystemVerilog
  definition and a SystemC model (four-state, or two-state through the
  standard adapter), so the same configuration simulates cycle for cycle in
  Dart, Icarus and SystemC. These backends support only the base queue and
  accept structured payloads as packed bits; subclasses that customize the
  model or its hooks are rejected, and occupancy observers are driven only in
  Dart.
- Unknown controls, or an illegal pop with no grant, make all model outputs
  unknown until the next reset. The RTL may only become partly unknown.
- When a rohd_vf `Test` is running, free-index overflow or underflow is
  logged as a severe error, as `FifoChecker` does for the RTL.

The model mirrors the module's class hierarchy. A queue subclass overrides
`createModel` to return a `SharedStorageQueueModel` subclass, whose
`createChannelTracking`, `isArbitable` and `popFromDataQueue` mirror the
module hooks. `prepareExtensions` computes subclass next state from pre-edge
values and `applyExtensions` commits it. The module overrides
`loadModelEdgeInputs` and `driveModelOutputs` to pass its extra ports.

The model implements `ClockedSoftwareModel`, and the module runs it with
`runClockedSoftwareModel`; see
[composing software models](behavioral_models.md#composing-software-models).
It is built from reusable pieces:

- `FifoSoftwareModel` models `Fifo` without bypass, including pointer
  movement on overflow and underflow.
- `MaskRoundRobinArbiterModel` models `MaskRoundRobinArbiter`.
- `StructExpressionProbe` evaluates a `LogicStructure` getter, such as a
  ready predicate, on a stored `LogicValue` using the hardware definition.
