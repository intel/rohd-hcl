# AMBA Interfaces and Verification

Choose an AMBA bus family first, then its revision and optional signals.
ROHD-HCL provides signal interfaces, selected hardware endpoints, and
simulation agents and checkers. A signal bundle does not implement a
controller, interconnect, or coherency policy.

## Choose a bus family

| Need | Bus family and revisions | Guide |
| --- | --- | --- |
| Memory-mapped reads and writes | AXI4 and AXI5 | [AXI](./axi.md) |
| Lightweight memory-mapped accesses | AXI4-Lite and AXI5-Lite | [AXI-Lite](./axi.md#interfaces) |
| Coherency-related request and snoop signals | ACE4, ACE4-Lite, and ACE5-Lite | [ACE](./axi.md#interfaces) |
| Streaming transfers without memory-mapped addresses | AXI4-Stream and AXI5-Stream, plus the AXI5 MSI interface | [AXI-Stream](./axi.md#interfaces) |
| Peripheral and control/status register accesses | APB2, APB3, APB4, and APB5 | [APB](./apb.md) |
| Translation requests over a credit-controlled link | LTI | [LTI](./lti.md) |

## AXI, AXI-Lite, ACE, and AXI-Stream

The [AXI guide](./axi.md) covers interface selection and the supported
AXI4/AXI5 signal and verification options. Choose the interface for the
endpoint's role and transport:

- [Channel and cluster interfaces](./axi.md#interfaces), including
  [ACE4 signal layouts](./axi.md#ace4-signal-layout).
- [Credited AXI5 channels](./axi.md#credited-axi5-channels), as an alternative
  to ready/valid on supported memory-mapped channels.
- [Agents, monitors, and compliance checks](./axi.md#validation), with
  separate guidance for streams, MSI, AXI4, and AXI5.

Supported signals and checker coverage differ by revision and interface;
the existence of a port bundle does not imply complete protocol support.

## APB

The [APB guide](./apb.md) distinguishes the
[APB2-APB5 revisions](./apb.md#choose-an-apb-revision), including optional
wait states, errors, strobes, protection, wake-up, user fields, and RME.
[APB5 parity](./apb.md#apb5-parity) is an opt-in APB5 feature, not a
separate bus family.

Use an [APB hardware completer](./apb.md#apb-completer-hw) for a register
map, or [APB agents and checkers](./apb.md#apb-bfm) for testbench traffic
and pin-level validation.

## LTI

The [LTI guide](./lti.md) covers request, response, completion, tag, and
management interfaces, along with virtual-channel credit accounting.
Its [verification guidance](./lti.md#validation) describes agents,
credit drivers, link-state checks, and transaction-matching coverage.

## Hardware and verification boundaries

Import `package:rohd_hcl/rohd_hcl.dart` and register interfaces through the
[module registration helpers](../standard_interfaces.md#module-registration-helpers).
Keep the roles distinct:

- **Interfaces** declare pins and directions.
- **Hardware endpoints** implement the documented transactions and timing.
- **BFMs and agents** drive or respond to a DUT in simulation.
- **Monitors and checkers** observe traffic and report the documented subset
  of protocol rules; they do not prove complete compliance.

See each bus guide for available hardware, optional signals, reset behavior,
and unsupported features. For protocol-neutral composition, use the
[ready/valid](../ready_valid.md), [credit transport](../credit.md), and
[protocol composition](../protocol_composition.md) guides.
