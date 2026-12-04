# AXI

Use AXI channel interfaces to connect RTL that implements the protocol, and
AXI agents to generate or observe transactions in a testbench. A cluster
groups pins; it does not implement a manager, subordinate, or interconnect.

For signal and transaction rules, see the Arm specifications for
[AXI4 and ACE](https://developer.arm.com/documentation/ihi0022/hc/?lang=en),
[AXI5](https://developer.arm.com/documentation/ihi0022/latest), and
[AXI-Stream](https://developer.arm.com/documentation/ihi0051/latest/).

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

`Ace4ComplianceChecker` checks stalled payload stability on all channels,
snoop address alignment, and responses without an accepted snoop in both
layouts. It additionally checks ACSNOOP encodings, CRRESP PassDirty, and
acknowledgements without a prior completed response when those signals exist.
It does not cover the full ACE protocol, including missing acknowledgements,
all data, transaction ordering, and coherency rules.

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
