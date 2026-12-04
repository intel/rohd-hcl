# AXI

Part of the [AMBA bus family guide](./README.md).

Use AXI channel interfaces to connect RTL that implements the protocol, and
AXI agents to generate or observe transactions in a testbench. A cluster
groups pins; it does not implement a manager, subordinate, or interconnect.

For signal and transaction rules, see the Arm specifications for
[AXI4 and ACE](https://developer.arm.com/documentation/ihi0022/hc/?lang=en),
[AXI5](https://developer.arm.com/documentation/ihi0022/latest), and
[AXI-Stream](https://developer.arm.com/documentation/ihi0051/b).

## Interfaces

| Need | Use |
| --- | --- |
| A memory-mapped read/write interface | `Axi4Cluster` or `Axi5Cluster`; use individual channel or read/write interfaces when you need only those ports |
| A lightweight memory-mapped interface | `Axi4LiteCluster` or `Axi5LiteCluster` |
| An ACE or ACE-Lite port | Choose the interface for the endpoint's coherency role; see [ACE4 signal layout](#ace4-signal-layout) for full ACE4 |
| A stream with no memory-mapped address channel | `Axi4StreamInterface` or `Axi5StreamInterface`; use `Axi5MsiInterface` for the MSI form |

Use the [module registration helpers](../standard_interfaces.md#module-registration-helpers)
to connect each `PairInterface` from the correct role. The
[AXI4 tests](../../../test/amba/amba4/axi4_test.dart) and
[AXI5 tests](../../../test/amba/amba5/axi5_test.dart) show channel and cluster
connections.

### ACE4 signal layout

Use `Ace4Cluster(legacyMode: false, ...)` for the ACE4 pin layout, including
snoop and acknowledgement signals, ACE4 response and control widths, and
no WID. Check the selected layout when connecting an external endpoint.
The cluster accepts separate read and write ID widths, per-channel USER
widths, and a snoop data width. Omitted overrides use the shared settings.

```dart
final ace = Ace4Cluster(
  legacyMode: false,
  arUserWidth: 4,
  rUserWidth: 8,
  snoopDataWidth: 64,
);
```

Both layouts support request and snoop-data drivers and monitors, as well as
`Ace4SnoopResponseChannelDriver` and `Ace4SnoopResponseChannelMonitor`.
`Axi4RequestPacket` carries SNOOP and AWUNIQUE where present; omitted values
drive zero, as do omitted DOMAIN and BAR values. Specifying SNOOP or AWUNIQUE
on a channel without that signal is an error. For the ACE4 pin layout,
`Ace4AcknowledgementDriver` can acknowledge accepted responses on the next
cycle when the manager can complete them immediately. The default
`legacyMode: true` layout has no RACK or WACK.

#### Checking ACE4 snoops and same-line ordering

`Ace4ComplianceChecker` checks stalled payload stability, snoop address
alignment, and CR offers without a previously accepted AC in both
layouts. On the ACE4 signal layout it also checks selected `CRRESP`
flags, CD framing and accepted `DataTransfer` obligations, and
acknowledgement timing. CD may arrive before CR; each burst still needs
a matching data-bearing snoop response and an earlier accepted AC.
These checks use public [Arm IHI 0022H.c](https://developer.arm.com/documentation/ihi0022/hc),
sections D3.3, D3.5–D3.9, D5.2, D6.2, and D13.2.

```dart
final checker = Ace4ComplianceChecker(
  sys,
  ace,
  parent: parent,
  cacheLineBytes: 64,
  requireDrained: true,
);
```

With `legacyMode: false`, pass the actual `cacheLineBytes` to check the
exact CD burst length and same-line ordering for coherent and
cache-maintenance requests on the observed link. An R or B offer must
wait for earlier snoops to the line to receive CR; a snoop must wait for
the earlier response's RACK or WACK. Secure and Non-secure addresses are
separate. Without the line size, the checker checks legal CD lengths but
does not infer cache-line identity. Enable `requireDrained` only in tests
that finish all snoops and acknowledgements; reset discards pending
work. Use `reportViolations: false` to inspect `checker.violations`
without logging errors. See the [ACE4 pin traces](../../../test/amba/amba4/ace4_compliance_test.dart).

This is not a cache model or a checker for ACE5-Lite, DVM sequences,
cache contents, or system-wide coherency. Use a coherency scoreboard
to validate ownership, data visibility, and multiple endpoints.

### Typed protocol field views

AXI4 and AXI5 address channels expose `sizeEnum` and `burstEnum` views, and
their read and write response channels expose `respEnum`. Each view is
created only when accessed and is `null` if its raw field is absent.

```dart
final ar = Axi4ArChannelInterface();
final isIncrementing = ar.burstEnum!.eq(Axi4BurstField.incr);
```

These are derived views, not additional ports. Connect and drive the raw
`size`, `burst`, and `resp` signals; they retain reserved values, X, and Z.
In Dart simulation, an unmapped or unknown value becomes X in the view,
and `valueEnum` throws for it. This includes AXI5/ACE responses not encoded
in `Axi5RespField`. Use the raw signal to inspect reserved or unknown values
in generated HDL.

### Credited AXI5 channels

Use `useCrediting: true` on AXI5 AR, AW, W, R, and B interfaces to select
credited transport instead of ready/valid. This follows the credited transport
rules in section A2.4 of
[Arm IHI 0022L](https://developer.arm.com/documentation/ihi0022/l).
AXI5-Lite, ACE5-Lite, AXI5-S, and the AC/CR snoop channels remain ready-based.

- AR, AW, and W support 1-8 resource planes. R and B have one plane.
- Every credited channel has `PENDING` and a `CRDT` bit per plane. `RP` is
  present only when there is more than one plane.
- `sharedCredits: true` adds `SHAREDCRD` and `CRDTSH`, and requires multiple
  planes. A shared credit can fund a transfer on any plane; it does not change
  that transfer's `RP`.
- For compatibility, the old `numRp: 0` default selects one plane when
  crediting is enabled. Invalid plane counts and shared-credit combinations
  are rejected. In particular, single-plane credited channels now correctly
  include `CRDT` without an `RP` port.

Create interfaces and agents before starting a VF test. For example:

```dart
final ar = Axi5ArChannelInterface(
  config: Axi5ArChannelConfig(),
  useCrediting: true,
  numRp: 2,
  sharedCredits: true,
);
final sender = Axi5MainArChannelAgent(sys: sys, ar: ar, parent: parent);
final receiver =
    Axi5SubordinateArChannelAgent(sys: sys, ar: ar, parent: parent);
```

The interface's `creditFlow` exposes the same payload-independent
`CreditFlowControl` view as HCL's
[`CreditInterface` and `MultiPoolCreditInterface`](../credit.md).
Its `debit` and `creditReturn` vectors use one bit per independent accounting
pool: dedicated planes first, then the optional shared pool at index `numRp`.
For a shared transfer, the accounting pool is the shared pool while the AXI
`RP` still carries its original plane. This is not aggregate shared-capacity
accounting that debits both a dedicated pool and a shared total.

The view adds no AXI ports or credit state. AXI pin names, payload signals,
and directions remain intact, including the reversed sender/receiver roles
of R and B. Hardware can connect the event bits to existing credit accounting
components. AXI BFMs use VF's `CreditChannelChecker` over these same events.

#### Packets and scheduling

Existing packet constructors still work. Omitted credit metadata selects plane
zero and prefers a dedicated credit, falling back to a shared credit when
available. During a test's run phase, a request can select another plane:

```dart
final request = Axi5ArChannelPacket(
  request: Axi5RequestSignalsStruct(addr: 0x100),
  prot: Axi5ProtSignalsStruct(),
  memAttr: Axi5MemoryAttributeSignalsStruct(),
  credit: const Axi5CreditSelection(resourcePlane: 1),
);
sender.sequencer.add(request);
await request.completed;
```

Set `sharedCredit: false` to require a dedicated credit or `true` to require a
shared credit. A null value allows automatic selection. R/W packets have a
packet-level default, and each `Axi5DataSignalsStruct` can override it with
per-beat `credit` metadata. Every beat in one packet must use the same resource
plane, though its dedicated/shared choice can differ. Clones preserve both
levels of metadata.

Drivers account for every transferred beat, not just the whole packet. They
can bypass a credit-starved plane with another queued plane, while retaining
order within each plane. `timeoutCycles` measures a lack of beat or queue
activity, not total burst duration, and is suspended during reset.
W monitors reassemble interleaved planes separately
and record each beat's actual credit source. An omitted `last` value is derived
from the beat's position in its packet. Trackers expose an optional
`creditColumnWidth` column, for example `1:dedicated,1:shared`.

The caller must keep AW and W transfers of a transaction on the same plane
and obey AXI's ID and ordering requirements. Channel agents do not schedule
multi-channel transactions; use the [transaction checker](#checking-axi5-transactions)
to check an assembled testbench.

On the AR, AW, W, R, B, AC, and CR drivers, set `linkUtilizationEnabled` to
`false` to exclude a period from link utilization statistics and to `true`
to resume collection. See the [deprecation plan](../../../DEPRECATION_PLAN.md#axi5-bfm)
for migration from the legacy method.

#### Credit timing and reset

Transmitters start with zero credits. A receiver must provide 1-15 dedicated
credits per plane and can provide up to 15 shared credits. Neither a returned
credit nor a newly consumed credit is reused in the same sampled cycle.
Credit underflow, overflow, invalid selections, and unknown active controls
are errors, not implicit ready/valid fallbacks.

Agents infer transport from their interfaces. An explicit `useCredit` argument
must agree with the interface. A credited receiver has a `creditDriver` and a
null `readyDriver`; a ready-based receiver has the reverse. The existing
`readyFrequency` setting controls credit-grant probability in credited mode.

The default `Axi5CreditDriver` provisions one credit per pool and consumes each
received beat immediately, returning its credit on a later edge. Instantiate
this driver alongside a monitor when different capacities are needed, using
`creditsPerResourcePlane`, `sharedCreditCount`, and `returnFrequency`.
`disable()` stops new grants; it cannot revoke already granted credits.
A model that retains received beats must supply its own release-driven credit
returns rather than use this immediate-consumption receiver.

`PENDING` must precede `VALID`. The supplied senders keep `PENDING` asserted,
including during reset, as permitted by AXI. They do not implement
transfer-level clock-gating optimization.

On reset, valid and return signals are cleared and credit balances are
revoked. Hold reset across a rising edge so VF accounting samples it.
The agents keep `VALID` and credit returns low through the first edge
that samples `ARESETn` high.
After reset, the receiver reprovisions capacity. Unsent queued packets
wait for fresh credits; a partially transmitted R/W packet fails its
`completed` future and is discarded rather than silently replayed. Monitors
discard partial bursts. Higher-level BFMs remain responsible for resetting
their outstanding transaction state.

Executable examples and regressions are in
[the AXI5 BFM tests](../../../test/amba/amba5/axi5_bfm_test.dart) and
[the credited channel tests](../../../test/amba/amba5/axi5_credit_bfm_test.dart).

## Hardware boundary

HCL supplies the signal interfaces and testbench agents, not a synthesizable
AXI controller. Implement or bind the endpoint's transaction logic separately;
generic [ready/valid components](../ready_valid.md) do not by themselves enforce
AXI channel ordering or burst semantics.

## Validation

Choose a main or subordinate agent for the matching AXI generation; use a
stream agent for AXI-Stream. Drivers convert packets to pin activity and
monitors reconstruct accepted transfers. Use monitor streams in a scoreboard
or attach trackers for logs. The AXI4 read/write and ACE4 checkers cover
specific rules, not complete protocol compliance.

Use `Axi4SubordinateMemoryAgent` when a testbench needs storage behind an
AXI4 subordinate. It matches write addresses with complete data bursts and
can delay responses. It is not a coherent cache or hardware controller.
See the [memory-agent tests](../../../test/amba/amba4/axi4_memory_subordinate_test.dart)
and the [AXI4](../../../test/amba/amba4/axi4_bfm_test.dart) and
[AXI5](../../../test/amba/amba5/axi5_bfm_test.dart) BFM examples.

### Checking AXI-Stream

Attach `AxiStreamChannelChecker.axi4` or `.axi5` to an existing stream.
The checker samples rising edges and uses ROHD-VF for stalled `TVALID`
and payload stability. Its protocol rules follow public
[Arm IHI 0051B](https://developer.arm.com/documentation/ihi0051/b),
sections 2.2–2.9, 3.1, and 3.3:

- `TVALID` stays low during reset and through the first two edges that
  sample `ARESETn` high. An offer transfers only when `TREADY` is sampled
  high on a rising edge.
- Byte lanes with `TKEEP=0` or `TSTRB=0` do not require stable `TDATA`.
  An asserted `TSTRB` outside `TKEEP` is reserved. Absent `TKEEP` means
  all lanes are kept, and absent `TSTRB` follows `TKEEP`.
- `TWAKEUP` is not part of the transfer payload. It can assert after
  `TVALID`. Once asserted together with a stalled offer, it must stay
  high until that offer sees `TREADY`.
- General streams may interleave different `(TID, TDEST)` pairs. On an
  AXI5-Stream link declaring `Continuous_Packets`, pass
  `continuousPackets: true` to prohibit interleaving and to allow omitted
  byte lanes only at the upper end of a last beat. This profile requires
  no `TSTRB` pin. If `TLAST` is absent, the check treats each beat as a
  single-transfer packet.

`TUSER` is checked as transfer information by default. When the signal
has a field for each byte, supply `userBitsPerByte` so the checker excludes
user bits corresponding to null bytes. Use `reportViolations: false` to
inspect `violations` without logging failures. The checker does not
certify interconnect ordering, endpoint compatibility, combinational
timing, parity, or interrupt-message semantics. Those need dedicated tests.

The AXI4-Stream driver sends packed data in least-significant-byte-first
order. It pads a partial final beat and, when `keep` is omitted, qualifies
only the bytes supplied. The AXI4 monitor reconstructs accepted frames
by `(TID, TDEST)` through `TLAST`. `userByBeat` carries user fields in
beat order; the packet's `user` field still gives the final beat's user
value when monitored.

The AXI5 driver and monitor use one packet item per beat. They do not
infer frame boundaries when `TLAST` is absent. On both generations,
the driver's completion future resolves on the final handshake. An
interrupted offer fails its future on reset; queued items can still send
after release. The AXI4 monitor discards partial frames on reset. AXI5
packets retain their numeric API, so use raw signals for four-state
payload inspection.

See the [AXI-Stream compliance tests](../../../test/amba/axi_stream_compliance_test.dart)
for backpressure, interrupted frames, sparse data, and interleaving.

### Checking MSI transport

`Axi5MsiInterface` is HCL's fixed 64-bit AXI5-Stream profile. It exposes
`TDATA`, `TVALID`, `TREADY`, and optional `TWAKEUP`, without ID, routing,
byte qualifier, or framing pins. Use the existing AXI5-Stream agents and
`AxiStreamChannelChecker.axi5`. The tests verify that the pin shape
survives cloning and that a full-width message transfers exactly once
under backpressure, with and without wake-up. The checker treats the
64-bit word as opaque; interrupt encoding, routing, and delivery are
endpoint responsibilities.

### Checking AXI4 and AXI4-Lite

Attach `Axi4ReadComplianceChecker` to AR/R and
`Axi4WriteComplianceChecker` to AW/W/B. The checkers use the pre-edge
values at rising clock edges and do not drive pins. Their rules are
based on public [Arm IHI 0022H.c](https://developer.arm.com/documentation/ihi0022/hc),
sections A3.1–A3.4 and B1:

- Reuse ROHD-VF to check that `VALID` and transmitter fields stay stable
  under backpressure. Pending transactions are discarded on reset.
- Count only transfers with both `VALID` and `READY`. An R offer requires
  an accepted AR, and B requires the accepted AW and final W beat, even
  while the response is stalled. W may transfer before AW.
- Track reads and write responses in order within an ID, check `LAST`
  against the accepted request, and check baseline response codes.
  `EXOKAY` requires an exclusive request; AXI4-Lite has no exclusives.
- Check ordinary AXI4 burst sizes, lengths, wrap alignment, the 4 KiB
  boundary, and write-byte lanes. AXI4-Lite requests have one full-width
  beat and can omit `LAST`; their byte strobes remain supported.

Violations log at `SEVERE` by default. Pass `reportViolations: false` to
assert the contents of `violations` in a negative test. These are
edge-sampled checks, not a static pin-profile audit, a coherency checker,
or a memory scoreboard. For example, they do not prove the absence of
combinational paths, or validate the implementation of an exclusive
monitor. Use `useLast: false` on an AXI4-Lite cluster when connecting to
the standard pin layout; the legacy constructor default is unchanged.
See the [AXI4 compliance traces](../../../test/amba/amba4/axi4_compliance_test.dart).

### Checking AXI5 pin configuration

Use `checkAxi5PinConfiguration` before simulation to validate the actual
pins of an ordinary AXI5 link. Supply a read cluster, a write cluster,
or both from the same boundary. The checker works without attaching agents:

```dart
final pinIssues = checkAxi5PinConfiguration(
  sys: sys,
  read: cluster.read,
  write: cluster.write,
);
if (pinIssues.isNotEmpty) {
  throw StateError(pinIssues.join('\n'));
}
```

For AXI5-Lite, wrap the Lite pins in `Axi5ReadCluster` and
`Axi5WriteCluster` and pass `profile: Axi5PinProfile.axi5Lite`.
AXI5-Lite still permits IDs and `SIZE`, but not credited transport,
burst framing (`LEN`, `BURST`, `LAST`), or exclusive `LOCK` pins.

The check uses the elaborated pins, not configured widths for disabled
mixins. It verifies direction (the manager is the provider), transport
pins, standard widths, and shared properties such as address and data
widths, request/response ID and loopback widths, and the sum of USER
widths on R. For credited links, AW and W must agree on their plane count;
AR can use a different count, and shared credits are enabled independently
on each request or write-data channel.

For new examples use `respWidth: 2` on ordinary R and B channels. The
checker accepts omitted response pins and 2- or 3-bit pins; it reports
the legacy four-bit default without changing the constructors. This is
a check of one declared pin layout, not a check of connected endpoints,
tie-offs, extension-specific properties, or RTL timing. Pins outside the
checked baseline are identified as such.

For a direct connection, use `checkAxi5EndpointCompatibility` with the
manager and subordinate system ports and their respective read or write
clusters. It audits both endpoints and checks that channels and pins have
matching presence and widths, including optional sidebands and the credit
pins that encode resource-plane geometry. Both sides use the same profile.
The check does not infer legal tie-offs, verify wiring, or negotiate link
properties not represented by pins. Use an adapter for differing layouts.

### Checking AXI5 channels

Attach an `Axi5ChannelChecker` to each memory-mapped AR, AW, W, R, or B
channel you want to check. It uses pre-edge values at rising clock edges
and does not drive the bus. It reuses ROHD-VF's `ReadyValidChannelChecker`
and `CreditChannelChecker`; HCL maps the AXI pins and supplies AXI rules.

```dart
final channelChecker = Axi5ChannelChecker(
  sys: sys, channel: cluster.read.r, parent: parent,
);
```

Based on public [Arm IHI 0022L](https://developer.arm.com/documentation/ihi0022/l):

- **Reset (§A2.1, §A2.3, §A2.4.1):** `VALID` must be low through the first
  rising edge that samples reset released, even when `READY` is low. In
  credited mode, `CRDT` and `CRDTSH` must also be low; credit balances restart
  at zero. `PENDING` may stay high through reset.
- **Ready mode (§A2.3):** A stalled offer must hold `VALID` and all configured
  transmitter payload and sideband bits through acceptance. On R and B, that
  means the subordinate's payload.
- **Credit mode (§A2.4.1–§A2.4.4):** `VALID` requires `PENDING` on the prior
  sampled cycle. `RP` must select a configured plane even when using a shared
  credit. Each pool has a separate limit of 15. A return cannot fund a
  same-edge send, and a send from a full pool cannot make room for a
  same-edge return. Simultaneous events are legal when both were eligible
  before the edge.

The checker logs violations at `SEVERE` and retains them in
`channelChecker.violations`. For negative tests, pass `reportViolations: false`.
It does not detect asynchronous glitches, prove the absence of combinational
dependencies, or infer a receiver's capacity below the protocol maximum. Use
the [transaction checker](#checking-axi5-transactions) for cross-channel rules.
See the [channel traces](../../../test/amba/amba5/axi5_credit_bfm_test.dart).

### Checking AXI5 transactions

Attach `Axi5TransactionChecker` to the read cluster, write cluster, or both
for ordinary memory-mapped AXI5 bursts. It checks offered fields and response
dependencies, even during backpressure, but advances its transaction state
only on accepted transfers. It works in ready and credited modes and does
not drive the bus.

```dart
final checker = Axi5TransactionChecker(
  sys: sys,
  parent: parent,
  read: cluster.read,
  write: cluster.write,
);
```

Pair AXI5-Lite pins in `Axi5ReadCluster` and `Axi5WriteCluster` to use the
same checker. An absent `AxLEN` means one beat; absent `AxBURST` means
INCR, and absent `AxSIZE` means the data bus width. An absent `WSTRB`
implies all byte lanes are enabled, so omit it only on a link that can
legally send full-width writes with every lane enabled.

Violations are logged at `SEVERE` and exposed through `checker.violations`.
Use `reportViolations: false` to inspect diagnostics in negative tests
without logging them. Reset clears pending transactions, not diagnostics.
Set `maxTransactionBytes` to the link's declared `Max_Transaction_Bytes`
if it is smaller than the default 4096. Set `readInterleavingDisabled: true`
only when the link declares `Read_Interleaving_Disabled`.

The R driver can take a different `Axi5DataSignalsStruct.response` on
each beat. `Axi5RChannelPacket.response` is still the default for beats
without an override. The R monitor assembles packets by ID and retains
each beat's response; use `responseForBeat(index)` rather than the
packet-wide summary, which still reflects the final beat. For R and B,
`busyLevel` preserves the full two-bit value; `busy` remains the Boolean
compatibility view.

### Comparing both sides of an AXI5 path

Use `Axi5LinkScoreboard` for a transparent memory-mapped AXI5 or AXI5-Lite
path. It checks endpoint compatibility and compares accepted transmitter
pins in both directions. The two boundaries share a clock and reset but
can stall and accept beats on different cycles.

```dart
final scoreboard = Axi5LinkScoreboard(
  sys: sys,
  parent: parent,
  managerRead: managerSide.read,
  managerWrite: managerSide.write,
  subordinateRead: subordinateSide.read,
  subordinateWrite: subordinateSide.write,
);
// After running stimulus and draining the path:
final issues = [...scoreboard.failures, ...scoreboard.verifyComplete()];
if (issues.isNotEmpty) {
  throw StateError(issues.join('\n'));
}
```

AR, AW, and W are compared in order within each resource plane (one stream
in ready/valid mode). R and B are compared in order within each ID, so
different IDs can complete out of order. Ready, pending, and credit-pool
selection are link-local. The scoreboard compares raw four-state payloads,
including inactive byte lanes, without narrowing addresses, masks, or data.
It reports changed, reordered, and unexpected beats while sampling. Call
`verifyComplete()` before reset or after draining to detect missing beats;
reset discards pending expectations but retains reported failures.

Still attach channel and transaction checkers at each boundary to verify
legality. The scoreboard does not model ID/address translation, data-width
conversion, clock-domain crossing, or the subordinate's memory effects, and
cannot distinguish a swap of otherwise identical beats.

### Sending and observing wide AXI5 values

Use `Axi5RequestSignalsStruct.wide`, `Axi5DataSignalsStruct.wide`, and
`Axi5UserSignalsStruct.wide` to provide `BigInt` addresses, write strobes,
and USER values that fit the configured pins. Read them back as `address`,
`strobes`, and `userValue` so monitor-to-driver replay preserves the high
bits. The R and W BFMs still store USER at packet granularity; use the
scoreboard to compare USER on each accepted beat. A 1024-bit data bus,
for example, can carry a 128-bit write strobe:

```dart
final beat = Axi5DataSignalsStruct.wide(
  data: BigInt.one << 1023,
  strb: (BigInt.one << 127) | BigInt.one,
);
```

Existing integer constructors still work. Deprecated `addr`, `strb`, and
`user` getters throw if the value cannot fit exactly in `int`. These are
numeric packet fields; use raw signals or the link scoreboard for X/Z.

### AXI5 compliance coverage

The scope below refers to public [Arm IHI 0022L](https://developer.arm.com/documentation/ihi0022/l).
Use the static pin checks and both sampled checkers for baseline coverage.
Use the scoreboard when verifying a transparent path between two boundaries.
Passing these checks does not certify an endpoint or an optional profile.

| IHI 0022L | Checked on the link | Requires additional validation |
| --- | --- | --- |
| §A2.1, §A2.3–§A2.6: transport and dependencies | Reset and release, stable stalled offers, `PENDING`, resource planes, credit bounds and pre-edge eligibility, R after AR, and B after AW and the final W transfer. | Asynchronous and setup/hold timing, combinational-path and independent-progress properties, pipelined links, and receiver capacity below the protocol maximum. |
| §A3.1–§A3.3: bursts, data, and responses | Known sampled framing fields, allowed burst types and lengths, `SIZE` versus bus width, transaction-byte and address-boundary limits, wrap alignment, `LAST`, `WSTRB` byte lanes, baseline `RESP` codes, and per-beat R responses. AXI5 packets support full-width numeric addresses, USER fields, and strobes. | Other optional properties (for example `Consistent_DECERR`) and four-state replay through numeric BFM packets. |
| §A4: request attributes | Reserved baseline `AxCACHE` encodings. | Behavior of memory types, protection, QoS, regions, and translation. |
| §A5: IDs and ordering | Matching accepted IDs, `IDUNQ` overlap and response echo, same-ID resource-plane rules, and per-plane AW/W association including early W. The two-sided scoreboard checks beat preservation and per-ID/per-plane order. | End-to-end effects on memory, translated paths, and ordering of otherwise indistinguishable beats. |
| §A6 and later extensions | Per-transaction exclusive alignment and size, `EXOKAY` eligibility and read consistency. Selected active extensions are reported as outside this checker rather than decoded as ordinary bursts. | Exclusive monitor and memory effects, atomics, no-data or multi-response writes, cache maintenance, coherent opcodes, read chunking, tagging, and interface protection. |
| §A2–§A6, §A12 and §B2: static pin configuration | Clock and reset pins, core widths and directions, companion pins and cross-channel properties, AXI5-Lite exclusions, and pin compatibility between two endpoints. | Wiring, tie-offs, and extension-specific properties. ACE and AXI-Stream have separate protocols. |

The [AXI5 compliance traces](../../../test/amba/amba5/axi5_credit_bfm_test.dart)
include both legal boundary cases and deliberately invalid offers. The
[round-trip tests](../../../test/amba/amba5/axi5_bfm_test.dart) run the
pin check and both sampled checkers against ready, credited, and Lite BFMs.
