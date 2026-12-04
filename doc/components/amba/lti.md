# LTI

Use `LtiCluster` to connect an LTI port, and LTI agents to exercise it in
simulation. Refer to the [Arm LTI specification](https://developer.arm.com/documentation/ihi0089/latest)
for transaction rules.

## Interfaces

`LtiCluster` groups the `LA` request, `LR` response, `LC` completion,
optional `LT` tag, and `LM` management interfaces. Use an individual
channel `PairInterface` when a module handles only that channel.
On credited channels, `credit` carries one return bit per virtual channel;
`vc` is present when there is more than one virtual channel. The read
response also exposes a derived `respEnum` for decoding known encodings.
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
initiator and responder logic around the agents. Supply a scoreboard for
the ordering and completion rules your DUT must satisfy.
