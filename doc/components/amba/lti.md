# LTI

Part of the [AMBA bus family guide](./README.md).

Use `LtiCluster` to connect an LTI port, and LTI agents to exercise it in
simulation. Refer to the public [Arm IHI 0089E](https://developer.arm.com/documentation/ihi0089/e)
for transaction rules.

## Interfaces

`LtiCluster` groups the `LA` request, `LR` response, `LC` completion,
optional `LT` tag, and `LM` management interfaces. Use an individual
channel `PairInterface` when a module handles only that channel.
`credit` carries one return bit per virtual channel and `creditFlow`
adapts the pins to the existing credit accounting interface. `vc` is
present when there is more than one virtual channel. The read response
also exposes a derived `respEnum` for decoding known encodings.
See the [interface examples](../../../test/amba/amba5/lti_test.dart).

## Hardware boundary

These are port definitions, not an LTI controller. The endpoint must
implement transaction ordering, link management, and credit accounting.
See [credit-controlled transport](../credit.md) for generic capacity blocks.

## Validation

Choose `LtiMainClusterAgent` or `LtiSubordinateClusterAgent` for the
testbench side of a DUT connection. Drivers accept packets and expose
credit hooks; monitors provide packets for scoreboards or trackers. Use
`LtiCreditDriver` to provision and return credits in the testbench.
The [LTI BFM example](../../../test/amba/amba5/lti_bfm_test.dart) puts
initiator and responder logic around the agents. The management drivers
hold the reset-release sample low; the testbench still controls opening,
closing, and credit provisioning.

### Checking an LTI link

Attach `LtiComplianceChecker` to the observed `LtiCluster`. Use the same
1–8 VCs and the same ID width on LA and LR. Configure equal 1–16-bit
completion tags on LR, LC, and any LT channel. The checker is opt-in and
does not alter the defaults or drive pins.

```dart
final checker = LtiComplianceChecker(sys: sys, link: link, parent: parent);
```

- **Link state (§B8–§B9):** Checks reset release, the ordered closed,
  opening, open, and closing phases, and which signals can send or grant
  credits in each state. Outstanding requests and completions must drain
  before the manager closes.
- **Flow control (§B2.2–§B2.3):** Reuses ROHD-VF to check up to 15 credits
  per VC. A credit must be available before a send; a send from a full
  pool cannot make room for a return on the same edge. Reset and link
  close discard old credits.
- **Transactions (§B2.1, §B4–§B6):** Matches LR to LA by VC and ID.
  When IDs are present, checks their reuse against the order group.
  Completions consume previously issued LR responses by tag, in any
  order. LA and its LR may transfer on the same edge; LR and its LC
  may not. Reserved LR response codes are reported.

Use `reportViolations: false` to inspect `violations` without logging
errors. The [LTI pin traces](../../../test/amba/amba5/lti_compliance_test.dart)
include legal overlap, early completion, and reopening without credits.
The checker does not verify translation results, LT invalidation,
end-to-end ordering, or forward progress across VCs; use a scoreboard
and targeted scenarios for those rules.
