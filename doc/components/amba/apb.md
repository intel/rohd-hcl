# APB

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
| `ApbInterface.apb5()` | Adds requester-driven `PWAKEUP`, optional user fields, and `PNSE` for RME. RME requires `PPROT`. APB5 parity pins are not modeled. |

APB3 and later include `PREADY` by default. If a link omits it with
`includeReady: false`, every ACCESS completes on its first rising edge.
When wiring to a separate requester with a `PREADY` input, tie it high.
`includeSlvErr` defaults to false. APB4 and APB5 include `PSTRB` and
`PPROT` by default; `includeStrb` and `includeProt` can omit either.

For code that accepts more than one revision, use the nullable `readyPort`,
`strbPort`, `protPort`, and `nsePort` accessors to test pin presence.
`ApbInterface()` retains its original pin layout and directions for
compatibility; it does not select or validate a revision.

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

## APB BFM

| Testbench goal | Use |
| --- | --- |
| Send reads and writes to a DUT completer | `ApbRequesterAgent`; enqueue `ApbReadPacket` or `ApbWritePacket` on its sequencer |
| Respond to a DUT requester | `ApbCompleterAgent`; supplies storage, byte strobes, and optional per-request delay and errors |
| Compare accepted transfers or log them | `ApbMonitor` publishes packets; `ApbTracker` logs them |
| Check pin-level protocol rules | `ApbComplianceChecker` checks a subset of APB rules, including request stability during wait states |

See the [APB BFM tests](../../../test/amba/apb_bfm_test.dart) for readback,
strobes, delayed responses, and errors.

The requester completes packets on the rising edge that accepts ACCESS.
On a link without `PSTRB`, it rejects a sparse write instead of silently
performing a full write. A completer delay callback requires `PREADY`;
on a versioned link, an error callback requires `PSLVERR`.

### Unsupported features

The BFM agents do not model wake-up, protection decisions, or user-field
traffic. The checker can still check stability of protection, RME, and
request user pins driven by other logic. The testbench decides whether to
retry a request after an error.
