# Credit-Controlled Transport

Credit transport is for boundaries where capacity is provisioned before a
transfer. Unlike Ready/Valid, the sender does not wait for a same-cycle
`ready` signal. It may send only against capacity that the receiver
guarantees will be available.

## When to choose credits

Start with [ready/valid](ready_valid.md) for a local, independently paced
boundary. If the only issue is a combinational ready path through one or two
stages, try a skid buffer or register slice first. Choose credits when the
forward path or the return path takes several cycles, or when the link
already specifies a capacity budget. A sender can then launch multiple beats
against that budget without a round trip for each individual beat. The
receiver must accept every legal send; it cannot change its mind in that
cycle. See [how to build a dataflow pipeline](dataflow.md) for the other
boundary choices.

Decide what **one credit reserves** before choosing a component: a beat
slot, one retained frame, or an entry in a particular pool. Return a credit
when that exact capacity becomes usable again, not whenever any downstream
signal toggles. A credit does not imply transaction completion or tag reuse.

## Transfer semantics

`CreditInterface<T>` carries a payload and `valid` from provider to consumer
plus `creditReturn` from consumer to provider. A provider decrements its local
credit balance for every emitted transfer. The consumer returns a credit only
when it releases one unit of the capacity that accepted transfer consumed.

Credit and ready/valid interfaces can carry the same typed payload. A
transport adapter does not convert its numeric format or layout. See
[payload schemas](payload_schemas.md#compatibility).

`CreditContract` is immutable elaboration-time metadata on a
`CreditInterface`. It specifies:

- the provider's reset credit balance;
- the maximum receiver capacity; and
- the same-cycle return/debit policy.

The contract adds no hardware ports and does not provision storage itself.
Specify it for a statically provisioned link so the adapters can check the
counts. If a constructor accepts an unspecified contract, check how the
balance is established: some resolve counts from constructor arguments, and
an external link may require runtime provisioning.

## Same-cycle accounting

Choose a `CreditSameCyclePolicy` deliberately:

| Policy | Effect | Use when |
| --- | --- | --- |
| `atomicNet` | A legal return can fund an emission in the same cycle. | Throughput matters and the return-to-eligibility combinational path is acceptable. |
| `debitThenReturn` | Admission uses the opening balance only. | Timing closure requires no same-cycle return-to-valid path. |

Both policies conserve capacity. They differ only in whether a returned credit
can authorize a new transfer on the same cycle.

## Protocol-specific credit pins

`CreditInterface<T>` and `MultiPoolCreditInterface<T>` expose `creditFlow`,
a `CreditFlowControl` view of their existing control signals. It supplies
one-hot `debit` and per-pool `creditReturn` vectors without changing the payload,
adding ports, or choosing an accounting policy. Check `invalidPool` as well as
credit conservation when the selector can contain an invalid encoding.

[AXI5 interfaces](amba/axi.md) with `useCrediting` expose native credit pins,
not `CreditFlowControl`. Apply AXI5's reset and provisioning rules when
adapting those pins. A send funded by the AXI5 shared pool consumes a shared
credit **instead of** a dedicated credit; do not model it as charging both a
private quota and a shared aggregate limit.

## Choosing a component

| Requirement | Start with | Notes |
| --- | --- | --- |
| A one-to-one credited queue | `CreditFifo` | Set the real storage depth and contract capacity together. |
| Multiple credited sources | `CreditPolicyMux` or `CreditRoundRobinMux` | Each source owns its own returned capacity. |
| One credited source to selected destinations | `CreditSelectiveFork` | Upstream capacity returns after the final selected delivery completes. |
| Ready/Valid ingress or egress | `ReadyValidToCreditAdapter`, `CreditToReadyValidAdapter` | Select direction explicitly; conversion adds storage. |
| Multiply unsigned operand pairs between credited endpoints | [`CreditCarrySaveMultiplier`](multiplier.md#credit-carry-save-multiplier) | Input credits reserve operand-pair slots; output credits reserve separate receiver slots for products. |
| Give each traffic class its own receive capacity | `MultiPoolCreditToReadyValidAdapter` | A full pool does not consume another pool's credits. |
| Limit aggregate outstanding beats across traffic classes | `SharedPoolCreditToReadyValidAdapter` | Per-pool FIFOs share an admission budget, not one physical RAM. A busy pool can consume the whole budget unless the sender and receiver enforce reservations. |
| Fairly admit several backpressured sources into a shared budget | `RoundRobinSharedPoolAdapter` | Inputs are ready/valid. Return pulses identify the source whose stored beat was consumed. |
| Change the width at the boundary | [Credit and mixed serializers and deserializers](serialization.md#choosing-a-stream-component) | A shell can perform the conversion and own its admission storage. Its input and output may count different units. |
| Cross clocks from credited input to ready/valid consumers | `CreditAsyncFifoBridge`, `MultiPoolCreditAsyncFifoBridge`, or `SharedPoolCreditAsyncFifoBridge` | These cross the payload and credit returns; coordinate reset and reprovisioning. |
| Limit admissions without changing Ready/Valid transport | `ReadyValidCreditGate` or `ReadyValidMultiPoolCreditGate` | Transfers still require `ready`; the budget is an additional condition. `CreditCounter` and `CreditReturnCoalescer` are accounting building blocks. |

## Credit and Ready/Valid conversion

Use an adapter only at a true protocol boundary:

| Direction | Component family | Capacity rule |
| --- | --- | --- |
| Credit to Ready/Valid | `CreditToReadyValid*` | The adapter owns storage because credited ingress cannot be backpressured in its send cycle. |
| Ready/Valid to credit | `ReadyValidToCredit*` | The adapter accepts only when its storage can absorb the ready/valid transfer and emits when downstream credit is available. |
| Credit to credit | `Credit*` | Storage and returned-credit attribution remain in the credited topology. |
| Ready/Valid to Ready/Valid | [Ready/Valid components](./ready_valid.md) | Backpressure is expressed directly through `ready`. |

The exact storage, latency, and combinational paths are part of the component
contract. See the [protocol composition guide](./protocol_composition.md)
before choosing a mixed topology.

### Example: A credited link between elastic stages

Suppose a ready/valid producer sends bytes to a ready/valid sink across a
same-clock link. The receiver can queue four beats and the transmitter has
two entries of staging storage. Use a shared caller-owned link interface:

```dart
final link = CreditInterface<Logic>(
  Logic(name: 'link_beat', width: 8),
  contract: const CreditContract(
    initialCredits: 4,
    maximumCredits: 4,
    sameCyclePolicy: CreditSameCyclePolicy.debitThenReturn,
  ),
);
final tx = ReadyValidToCreditAdapter<Logic>(
  clk: clk,
  reset: reset,
  upstream: producer,
  downstream: link,
  depth: 2,
);
final rx = CreditToReadyValidAdapter<Logic>(
  clk: clk,
  reset: reset,
  upstream: link,
  downstream: consumer,
  depth: 4,
);
```

The four credits come from the receiver's four slots, not the transmitter's
two. If the sink stalls, the transmitter can send four beats before it runs
out of credit. Further beats can wait in its local FIFO, which eventually
backpressures `producer`. When `consumer` accepts a queued beat, `rx` releases
one slot and returns one credit. With `debitThenReturn`, a transmitter at
zero opening credits can use that return on the next cycle, not the return
cycle. Monitor `rx.overflow` and `tx.downstreamCreditOverflow`: either
indicates that actual traffic or returns violated the capacity contract.

The snippet connects the adapters directly. If you pipeline the link's
forward and return paths, size the count for the resulting turnaround. For
example, if a send on edge `n` can first reuse its credit on edge `n + 4`,
one beat per cycle needs at least four credits even with a continuously
draining sink. Include propagation, receiver retention, and credit
eligibility in that delay. More credits hide turnaround, not a persistently
slower sink. See the runnable [mixed FIFO example](../../example/mixed_protocol_fifo_example.dart)
for actual transfers and the [serialization examples](serialization.md#choosing-a-stream-component)
for links where the unit changes from a frame to an element.

#### Batched returns

Measure turnaround from a send edge to the first edge that can **spend** its
returned credit. Include receiver dequeue, return arbitration, batching,
and any cycle imposed by the same-cycle policy. For example, if a send on
edge `n` can first reuse its credit on `n + 6`, six credits cover a
one-beat-per-cycle schedule with the sink draining. That bound assumes the
stated turnaround and enough return bandwidth; it does not cover longer
stalls or bursts.

Use `CreditReturnCoalescer` for counted returns. A periodic release policy
can send a nonempty partial batch, provided its output is accepted. A
threshold-only policy needs a way to send the remaining credits when traffic
stops. Size the pending counter for returns accumulated while the return
path stalls, and monitor `overflow`.

### Example: Two independent streams on one link

Let streams A and B share one physical beat per cycle, but drain into
different sinks. Give each stream one receive slot and keep a separate
sender credit balance for each. The sender arbitrates only among streams
with a queued beat **and** credit in that stream's pool.

```dart
final link = MultiPoolCreditInterface(Logic(name: 'beat', width: 8),
    poolCount: 2);
final sinks = [
  for (var pool = 0; pool < 2; pool++)
    IrrevocableReadyValidInterface(Logic(name: 'beat', width: 8)),
];
final receiver = MultiPoolCreditToReadyValidAdapter(
    clk: clk, reset: reset, upstream: link, downstreams: sinks, depthPerPool: 1);
```

| Event | Capacity and progress |
| --- | --- |
| A sends with `pool = 0` while sink A is stalled | A spends its only credit. Its beat stays in A's receive FIFO. |
| B sends with `pool = 1` | B can send even though A cannot. Sink B consumes the beat and returns `creditReturn[1]`. |
| A is still stalled and B has received its credit | B can send again. No credit returns to A until A's sink accepts its beat. |

Check `receiver.overflow` and `receiver.invalidPool` for invalid sends. A
shared budget does not guarantee each stream a slot. If using a shared budget,
the sender and receiver must agree on any reserved shares so that no legal
send is rejected.

## Reset and external links

Static `CreditContract` metadata assumes compatible reset behavior across the
link. An independently reset domain, external device, or reconnectable link
needs an explicit runtime reprovisioning protocol. Do not rely on a stale
counter value after one endpoint has reset.

## Further reading

- [Component guide and index](../README.md#flow-control)
- [Protocol composition](protocol_composition.md)
- [Mixed-protocol FIFO example](../../example/mixed_protocol_fifo_example.dart)
- [Mixed-protocol fan-in example](../../example/mixed_protocol_fanin_example.dart)
- [Mixed-protocol fan-out example](../../example/mixed_protocol_fanout_example.dart)
