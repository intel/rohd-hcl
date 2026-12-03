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

Credit interface module ports retain structured or typed-array payload schemas.
Equal-width packed vectors can bridge a declared payload. Connections between
declared payloads must have matching layouts and semantic metadata; a packed
bridge does not make two incompatible declared schemas compatible. The
single-pool FIFO and the single-, multi-, and shared-pool credit-to-ready/valid
adapters validate their endpoint schemas, as does the single-pool
ready/valid-to-credit adapter. Credit CDC bridges and credited or mixed
policy muxes and selective forks also validate the payloads they connect.
Mux inputs are checked pairwise, so a packed output cannot hide an
incompatibility between two declared input schemas.

`CreditContract` is immutable elaboration-time metadata on a
`CreditInterface`. It specifies:

- the provider's reset credit balance;
- the maximum receiver capacity; and
- the same-cycle return/debit policy.

The contract adds no hardware ports. It allows a component to validate that
the connected channel has enough real storage and compatible reset behavior.
An unspecified contract is appropriate only when an external system
provisions capacity at runtime.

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

Protocol-specific interfaces can expose the same view without changing their
standard wire layout, so HCL accounting and VF credit checkers apply without
adapting the payload into a second transport. Credited AXI5 channels
(`useCrediting`, with per-plane `CRDT`/`RP` and an optional shared `CRDTSH`
pool) do not yet provide `creditFlow`. Such a view would map dedicated planes
to individual accounting pools and append the shared pool, keeping the AXI
resource plane separate from the accounting pool.

AXI requires zero transmitter credits at reset, explicit receiver provisioning,
and `debitThenReturn` eligibility. Its shared pool is an alternative credit
source, not a shared aggregate limit charged alongside a dedicated pool.

## Choosing a component

| Requirement | Start with | Notes |
| --- | --- | --- |
| A one-to-one credited queue | `CreditFifo` | Set the real storage depth and contract capacity together. |
| Multiple credited sources | `CreditPolicyMux` or `CreditRoundRobinMux` | Each source owns its own returned capacity. |
| One credited source to selected destinations | `CreditSelectiveFork` | Upstream capacity returns after the final selected delivery completes. |
| Ready/Valid ingress or egress | `ReadyValidToCreditAdapter`, `CreditToReadyValidAdapter` | Select direction explicitly; conversion adds storage. |
| Different capacities for different classes | `MultiPoolCreditToReadyValidAdapter`, `SharedPoolCreditToReadyValidAdapter` | Preserve pool identity. Choose shared-pool admission when the contract also limits total storage. |
| Change the width at the boundary | [Credit and mixed serializers and deserializers](serialization.md#choosing-a-stream-component) | A shell can perform the conversion and own its admission storage. Its input and output may count different units. |
| Cross-clock credit traffic | `CreditAsyncFifoBridge` and its multi-pool or shared-pool variants | Do not cross a clock domain with ordinary counter wiring. |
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

`RoundRobinSharedPoolAdapter<T>` checks all competing source payloads and
their destination layouts, while allowing explicit packed bridges. Give a
custom grant generator a distinct, stable `grantGeneratorName` so generated
definitions distinguish arbitration policies.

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
single undifferentiated pool does not guarantee each stream a slot. With
shared storage, the sender and receiver must agree on any reserved shares so
that a legal send cannot be rejected.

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
