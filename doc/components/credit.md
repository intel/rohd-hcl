# Credit-Controlled Transport

Credit transport is for boundaries where capacity is provisioned before a
transfer. Unlike Ready/Valid, the sender does not wait for a same-cycle
`ready` signal. It may send only while it owns a returned-capacity credit.
Use it for decoupled pipelines, links with explicit capacity accounting, and
boundaries where a ready path is not appropriate.

Read the [Ready/Valid guide](./ready_valid.md) first when a
same-clock backpressured boundary is sufficient.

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
| Ready/Valid ingress or egress | A credit/ReadyValid adapter | Select direction explicitly; conversion adds explicit storage. |
| Multi-pool capacity | Multi-pool or shared-pool adapter | Preserve pool identity and aggregate admission policy. |
| Cross-clock credit traffic | A credit CDC bridge | Do not cross a clock domain with ordinary counter wiring. |
| Refill or admission control | `CreditReturnCoalescer`, `CreditCounter`, or a credit gate | Keep the refill and ownership rule visible in the selected component. |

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

`RoundRobinSharedPoolAdapter<T>` checks all competing source payloads and
their destination layouts, while allowing explicit packed bridges. Give a
custom grant generator a distinct, stable `grantGeneratorName` so generated
definitions distinguish arbitration policies.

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
