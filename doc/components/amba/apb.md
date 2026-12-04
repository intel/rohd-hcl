# APB

Use `ApbInterface` for the [AMBA APB signals](https://developer.arm.com/documentation/ihi0024/latest/).
Choose a hardware completer for a register map, or an agent to drive
and respond to transfers in a testbench.

## APB Completer HW

Connect `ApbCsrCompleter` to the frontdoor read and write ports of a
[`CsrTop` or `CsrBlock`](../csr.md#choose-a-register-boundary). It merges
byte-strobed writes with the existing value and uses `responseLatency`
to delay completion. It does not enforce protection or wake-up policy,
and drives optional error and user-response outputs to zero.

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

### Unsupported features

The BFM agents do not model wake-up, protection decisions, or user-field
traffic. The checker can still check stability of protection and request
user pins driven by other logic. The testbench decides whether to retry a
request after an error.
