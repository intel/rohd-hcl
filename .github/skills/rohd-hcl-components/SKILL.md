---
name: rohd-hcl-components
description: Use when choosing or composing ROHD-HCL components for a hardware design, or designing, implementing, reviewing, or debugging reusable components and their interfaces, tests, or documentation.
argument-hint: Describe the component or composition and its behavioral requirements
---

# ROHD-HCL component development

Use the ROHD `rohd-hardware` skill for framework fundamentals when available.
This skill covers HCL-specific design; the repository's contributor and
component documentation are authoritative.

## Find and compose existing components

1. Sketch the design as a chain or graph of named operations before writing
   signal-level logic. For each boundary, identify the typed payload, clock,
   stallability, ordering, and what accepts an item and frees its capacity.
2. Search by role (buffer, arbitrate, reshape, match, retire), not by the
   application's name. Start with the [component index](../../../doc/README.md)
   and [dataflow pipeline guide](../../../doc/components/dataflow.md). Check
   the public export, constructor, and an example or test for each candidate.
   In application code, use `package:rohd_hcl/rohd_hcl.dart` and the documented
   public APIs, not `lib/src` imports.
3. Compose the smallest blocks that meet the contract. Reuse an existing core
   and shell or adapter before writing storage, arbitration, or handshake
   logic. If no block fits, name the specific mismatch (such as latency,
   ordering, or admission) and keep custom logic limited to that gap and
   application policy. For a reusable gap, use a domain-neutral typed API
   with explicit policy points. Follow
   [component design and ownership](../../../CONTRIBUTING.md#component-design-and-ownership)
   and preserve existing behavior and compatibility.

| Need | Start with |
| --- | --- |
| Parent schedules every action, or stages run in lockstep | An action-driven core or valid-only pipeline. Keep fixed timing where it works; a shared clock alone does not ensure lockstep. |
| Same-clock stages can stall independently | Ready/valid. Use `ReadyValidQueue` for burst storage, `ReadyValidRegisterSlice` to cut timing paths, or `ReadyValidFixedLatency` to reserve result capacity around a core that cannot stall. |
| Send over a pipelined link using receiver capacity | Use [credit transport](../../../doc/components/credit.md) only if each credit guarantees admission for a defined unit and returns on release. For ready/valid endpoints, pair `ReadyValidToCreditAdapter` with `CreditToReadyValidAdapter`. |
| Cross clock domains | Use `ReadyValidAsyncFifo` or a dedicated credit CDC bridge, not an ordinary or delayed handshake. |
| Route, copy, arbitrate, or join streams | `ReadyValidDemux` selects one destination; `ReadyValidSelectiveFork` delivers copies; `ReadyValidRoundRobinMux` arbitrates sources. `ReadyValidJoin` pairs by position; [`ReadyValidTaggedJoin`](../../../doc/components/tagged_flow.md#joining-independently-reordered-branches) pairs by a reserved tag. |
| Reshape payloads | Pick from [layout and framing](../../../doc/components/layout.md) or [serialization](../../../doc/components/serialization.md) before writing bit slices or lane counters. Select the transform separately from its transport. |
| Track requests whose replies can overtake | Keep a FIFO if position suffices. Otherwise use [tagged flow](../../../doc/components/tagged_flow.md); add `ReadyValidBufferedResponseRetirement` when later replies must be accepted but the caller requires request order. Use [separate order groups](../../../doc/components/tagged_flow.md#example-order-replies-within-each-client) when clients or IDs can advance independently. Release a tag at its lifecycle boundary, not just when a transport slot returns. |

- Keep protocol-neutral functionality separate from ready/valid or credit
  transport, buffering, and accounting when the core is independently useful.
  Follow [protocol composition](../../../doc/components/protocol_composition.md).
- ROHD owns fundamental signals, simulation, and backend generation; HCL owns
  reusable hardware and component-specific models; ROHD-VF owns verification
  infrastructure. Do not introduce an upstream dependency on HCL or VF.

## Model typed payloads first

- Use `LogicStructure` for a semantic payload and `TypedLogicArray` for
  repeated structured lanes, entries, or slots. Avoid parallel lists of
  correlated fields when one typed payload expresses the contract.
- If available in the checkout, consider `MaskedLanes`, `CompactedLanes`,
  `Frame`, and `CountedFrame` payloads and matching lane components when
  their semantics fit. Keep payload semantics separate from transport
  interfaces.
- Preserve declared payload shape and semantic metadata through ports and
  storage. Equal width alone is insufficient for two declared schemas; a packed
  `Logic` bridge is intentional and does not convert formats. When multiple
  declared sources share storage or selection, check them pairwise.
  In HCL implementation code, use ROHD's `rohdPayloadsCompatible` for a
  connection or for shared or selected payloads, and `sameRohdPayloadShape`
  for a strict comparison; pass `allowRenamedClones: true` only where the
  contract allows renamed clones.
- Use `addTypedPayloadOutput` when an output must retain an existing payload's
  width and declared shape. Use ROHD's `addTypedOutput` with an appropriate
  generator for an independently defined output, not as a substitute for
  checking against an existing schema. Use `cloneTypedPayload` for checked
  retained or detached clones and `cloneInterfacePayload` for interface
  schemas that may be widened scalar constants.
- Reuse HCL's internal payload helpers only inside HCL, and follow the
  [payload schema guide](../../../doc/components/payload_schemas.md) for
  strict comparisons, constants, port directions, and upstream migration.
  Validate at construction time without adding checking hardware.
- Register inputs and interfaces with the module and use the registered
  internal copies. Compose children through parent-owned signals and
  interfaces; expose child state through actual output ports.

## Specify and verify behavior

- Document interfaces, supported configurations, timing, ordering, reset,
  backpressure and collision behavior as applicable. Include widths,
  signedness, overflow and X/Z behavior where relevant.
- Distinguish an index ranging through `N - 1` from a count that must represent
  `N`; extend an index before adding one to form a full-capacity count. Test
  capacity boundaries including one and powers of two.
- Add focused behavioral and nested parent-hierarchy tests for new behavior.
  Exercise motivating configurations and edge cases. For compositions, check
  actual transfers and payload order under stalls and reset, not just each
  child's behavior in isolation. Validate generated hardware or additional
  simulation backends where relevant and available.
  For typed boundaries, cover incompatible same-width schemas, intentional
  packed bridges, malformed clones or output generators, and relevant
  constants and renamed clones.
  Follow the [component authoring guide](../../../doc/Component.md) and
  [contribution checklist](../../../CONTRIBUTING.md#adding-a-new-component).
- Keep user-facing usage in the linked component documentation and update the
  changelog for user-visible changes. Run the repository's formatting, analysis
  and relevant tests unless the task explicitly limits validation.
