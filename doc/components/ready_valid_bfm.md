# Ready/Valid Verification

The [HCL hardware interface](ready_valid.md#interfaces-and-handshaking)
declares typed pins and a contract for composing RTL. The
[ROHD-VF](https://github.com/intel/rohd-vf) bus functional model (BFM) drives
or samples those same pins in simulation. It sees a transfer when `valid`
and `ready` are both high at the rising edge. It does not add storage or
enforce the RTL's wiring contract.

## Choosing an agent or checker

For new tests, pass the caller-owned interface's `ready`, `valid`, and
`data` signals to the VF components. Use
`LogicValueReadyValidChannelCodec` for packed four-state values, or
`ReadyValidChannelCodec` to drive and sample application-level values.

| Need | Use |
| --- | --- |
| Drive a source that holds its offer until acceptance | `ReadyValidChannelSourceAgent`; it starts offers independently of `ready` and keeps valid and payload stable through stalls. |
| Apply independent backpressure | `ReadyValidChannelSinkAgent`; it does not inspect `valid`. |
| Record actual transfers and compare transaction order or content | `ReadyValidChannelMonitor` and `FlowScoreboard`; the monitor omits transfers on edges with asserted reset. |
| Check sampled control, reset, and stall rules | `ReadyValidChannelChecker`; configure the valid-hold and payload-stability flags for the boundary being checked. Both flags default to off. |

The standard drivers exercise a **subset** of HCL's interface contracts:
an irrevocable source and an independent sink. They can test a DUT that
waits for `ready` on its output or reacts to `valid` on its input, but do
not themselves model those dependencies. Use directed stimulus for
dependent peers and negative tests. The clock-edge checker cannot prove
combinational independence or absence of handshake loops, and its flags are
not inferred from `ReadyValidContract`.

Use `blockRate` for random pauses before new source offers or for sink
backpressure, and `ReadyValidChannelActivity` for a repeatable pattern.
The standard drivers wait for initial reset release; do not rely on them
to abort an in-flight offer or restart timing on a later reset. Drive such
scenarios explicitly. The
[queue verification tests](../../test/flow_control/ready_valid/queues/ready_valid_queue_ring_harness_test.dart)
show a typed payload, seeded activity, and scoreboard checking together.

## Checking recovery

In the [command-pipeline recovery example](ready_valid.md#example-drain-a-command-pipeline-before-reconfiguring),
stall the worker after a command has entered its input register, then send
a recovery request. Check that no new command is accepted, the registered
offer is held until the worker takes it, and its result still transfers.
Stall the recovery completion too. Check that its context stays stable and
admissions resume only after the acknowledgement.

Monitor the command, result, and recovery channels separately. Enable both
stall checks on the registered worker input and on recovery completion.
Keep `quiesce` separate from reset in monitors and checkers: quiescing stops
new admissions but can leave real transfers outstanding. Use directed
checks for participant readiness, one-cycle start, done/failure ordering,
and resumption; these are not ready/valid rules.

## Existing HCL testbenches

The packed HCL BFM remains available for compatibility.
[`ReadyValidTransmitterAgent`](../../lib/src/models/ready_valid_bfm/ready_valid_transmitter_agent.dart)
is [deprecated](../../DEPRECATION_PLAN.md#readyvalid-bfm) in favor of the VF
source. Existing receiver, monitor, packet, and tracker code can stay in
place until migrated. The
[legacy BFM test](../../test/models/ready_valid_bfm_test.dart) exercises that
combination with random blocking and transaction logs.
