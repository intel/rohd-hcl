# APB

Part of the [AMBA bus family guide](./README.md).

Use `ApbInterface` for the AMBA APB signals.
Choose a hardware completer for a register map, or an agent to drive
and respond to transfers in a testbench.

## Choose an APB revision

Use the named constructors for new designs. They follow the signal matrix
in public [Arm IHI 0024E](https://developer.arm.com/documentation/ihi0024/e),
Appendix B. Each exposes only the options available for that revision.

| Constructor | Supported pins and transfers |
| --- | --- |
| `ApbInterface.apb2()` | Single access cycle, no `PREADY` or `PSLVERR`, whole-word writes. |
| `ApbInterface.apb3()` | Optional wait states and error responses; no `PSTRB` or `PPROT`. |
| `ApbInterface.apb4()` | Adds selectable byte strobes (`PSTRB`) and protection (`PPROT`). |
| `ApbInterface.apb5()` | Adds requester-driven `PWAKEUP`, optional user fields, `PNSE` for RME, and opt-in parity checks. RME requires `PPROT`. |

APB3 and later include `PREADY` by default. If a link omits it with
`includeReady: false`, every ACCESS completes on its first rising edge.
When wiring to a separate requester with a `PREADY` input, tie it high.
`includeSlvErr` defaults to false. APB4 and APB5 include `PSTRB` and
`PPROT` by default; `includeStrb` and `includeProt` can omit either.

For code that accepts more than one revision, use the nullable `readyPort`,
`strbPort`, `protPort`, and `nsePort` accessors to test pin presence.
`ApbInterface()` retains its original pin layout and directions for
compatibility; it does not select or validate a revision.

## APB5 parity

Set `includeParity: true` on `ApbInterface.apb5()` to select
`Check_Type = Odd_Parity_Byte_All` from Arm IHI 0024E, chapter 5.
The default remains no check pins; earlier revisions and the legacy
constructor are unchanged. Cloning retains the selected check-pin layout.

```dart
final apb = ApbInterface.apb5(
  includeParity: true,
  includeSlvErr: true,
);
ApbParityGenerator(apb, direction: ApbDirection.fromRequester);
ApbParityGenerator(apb, direction: ApbDirection.fromCompleter);
final parity = ApbParityChecker(apb);
```

Generators drive only their endpoint's check pins, not the payload or bus
controls. Connect payload drivers separately. Do not add another generator
for a direction already driven by an APB BFM or hardware completer.

`ApbParityGenerator` and `ApbParityChecker` reuse the
[grouped-parity components](../parity.md#typed-payloads) with odd parity.
Each byte group, including its check bit, has an odd number of set bits.
Check bit zero protects the least-significant byte; the highest group can be
partial for addresses and user fields. `PCTRLCHK` covers `PPROT`, `PWRITE`,
and `PNSE` together; absent optional controls contribute zero.
There is a separate inverted check bit for each `PSEL` and for `PENABLE`,
`PREADY`, and optional `PWAKEUP` and `PSLVERR`. `PSTRBCHK` protects all
strobe bits together. Optional payloads have check pins only when present.
Use `parityPayloads` to enumerate covered signals and `port` or `tryPort`
to access check pins such as `PADDRCHK` and `PSEL0CHK`.

The checker qualifies errors according to table 5-1 of the specification:

| Check group | Active checking window, outside reset |
| --- | --- |
| Select and wake-up | Every cycle, including idle |
| Address, combined control, enable, and request user | A completer is selected, including SETUP |
| Write data, strobes, and write user | A completer is selected for a write |
| Ready | Selected ACCESS, including wait states |
| Read data and read user | Completing a read |
| Slave error and response user | Completing either transfer direction |

When `PREADY` is absent, an ACCESS completes immediately. Write-data checks
cover **all** byte lanes even when their strobes are low. Read-data checks
remain required on a completing error response.

`ApbParityChecker.errors` provides per-check combinational indications,
with aggregate `requestError`, `responseError`, and `error` outputs.
Sample these at rising `PCLK` edges. Reset suppresses every error output;
unknown protected bits or check bits can produce an unknown indication.
The checker does not correct data, reject writes, assert `PSLVERR`, or
choose a retry policy. The endpoint or system owns that decision.

## APB Completer HW

Connect `ApbCsrCompleter` to the frontdoor read and write ports of a
[`CsrTop` or `CsrBlock`](../csr.md#choose-a-register-boundary). It merges
byte-strobed writes with the existing value when `PSTRB` is present,
otherwise it writes the full word. It uses `responseLatency` to delay
completion and requires `PREADY`, as does `ApbCompleter`. It does not
enforce protection or wake-up policy, and drives optional error and
user-response outputs to zero.

For another target, derive from `ApbCompleter` to reuse its setup/access
sequencing. Supply the downstream operation and assert `upstreamValid`
when its response is ready.

`ApbCompleter` generates response check pins automatically when parity is
enabled, including in `ApbCsrCompleter`. It does not act on request parity
errors; compose a passive `ApbParityChecker` and decide error policy in the
surrounding design.

## APB BFM

| Testbench goal | Use |
| --- | --- |
| Send reads and writes to a DUT completer | `ApbRequesterAgent`; enqueue `ApbReadPacket` or `ApbWritePacket` on its sequencer |
| Respond to a DUT requester | `ApbCompleterAgent`; supplies storage, byte strobes, and optional per-request delay and errors |
| Compare accepted transfers or log them | `ApbMonitor` publishes packets; `ApbTracker` logs them |
| Check pin-level protocol rules | `ApbComplianceChecker` checks a subset of APB rules, including request stability during wait states and enabled APB5 parity checks |

See the [APB BFM tests](../../../test/amba/apb_bfm_test.dart) for readback,
strobes, delayed responses, and errors.

The requester completes packets on the rising edge that accepts ACCESS.
On a link without `PSTRB`, it rejects a sparse write instead of silently
performing a full write. A completer delay callback requires `PREADY`;
on a versioned link, an error callback requires `PSLVERR`.

Parity-enabled agents generate their own check pins automatically.
Unsupported requester protection, RME, wake-up, and user fields are driven
to zero, as are completer user fields, so their check bits are defined.
For parity-valid error reads, set `invalidReadDataOnError: false` on
`ApbCompleterAgent`; its existing default intentionally returns unknown
data on an error, which also makes the read-data parity unknown.

`ApbComplianceChecker` samples parity on rising clock edges, reporting
mismatches and unknown enabled payload/check bits. Its `violations` list
retains diagnostics across reset; `reportViolations: false` disables
logging without discarding diagnostics. See the
[parity fault and RTL tests](../../../test/amba/apb_parity_test.dart)
for corrupted byte groups, partial-width fields, and check-enable windows.

### Unsupported features

The BFM agents do not model wake-up, protection decisions, or user-field
traffic. The checker can still check stability of protection, RME, and
request user pins driven by other logic. The testbench decides whether to
retry a request after an error.

## Sharing a requester

`ApbAddressDecoder(upstream, [(base: ..., size: ..., bus: ...), ...])`
routes one APB4 requester to non-overlapping byte-address windows. Use a fresh
clone of the upstream interface for each target, with `PREADY` and `PSLVERR`
present. The decoder drives target clocks, resets, and request pins; only the
addressed target sees `PSEL`. Addresses are not rebased. APB's stable address
through setup and access keeps the response selection stable across wait
states, without a queue or extra cycle. An unmapped access completes with zero
read data and `PSLVERR` without selecting a target.
