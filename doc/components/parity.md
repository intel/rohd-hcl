# Parity

ROHD-HCL implements a `Parity` component for error checking. For satisfying the
functionality of Parity error checking in `Logic` data, ROHD-HCL provides 2
`Module`, namely `ParityTransmitter` and `ParityReceiver`.

## Parity Transmitter

The `ParityTransmitter` accepts the original data, produces its parity bit on
`code`, and exposes the combined code-and-data bus on `transmission`.

## Parity Receiver

The `ParityReceiver` accepts that `transmission` bus and exposes the payload as
`originalData` and the received parity bit as `code`. A parity mismatch raises
`error` and `uncorrectableError`; `correctableError` is low because parity
detects errors but does not correct them.

Please visit [API
docs](https://intel.github.io/rohd-hcl/rohd_hcl/rohd_hcl-library.html) for more
details about parity.

## Typed payloads

`ParityTransmitter<T>` preserves the input payload schema. Since the packed
transmission does not describe that schema, pass `dataSchema` to
`ParityReceiver<T>` to obtain a typed `originalData`:

```dart
final tx = ParityTransmitter<Packet>(packet);
final rx = ParityReceiver<Packet>(tx.transmission, dataSchema: packet);
final Packet received = rx.originalData;
```

Structured constant transmitter inputs with driveable clones retain their type
when widened to `Logic`.

The schema is cloned, never driven, and must match the payload width. Without a
schema, receivers retain ordinary `Logic` outputs. Specialized receiver type
arguments require a schema. `correctedData` remains null for parity. The code
and transmission stay packed bits, with unchanged bit ordering. Detection uses
raw received bits even when an enum schema normalizes an invalid received
encoding to X.

`GroupedParityTransmitter` and `GroupedParityReceiver` apply one parity bit
per `groupSize` consecutive payload bits. The least-significant parity bit
protects the least-significant group, and the final group may be partial.
They use the same typed payload convention and report a parity mismatch in
any group without attempting correction.

Grouped parity defaults to even parity. Set `oddParity: true` on both the
transmitter and receiver to make each data group and its check bit have odd
parity. Existing defaults and packed bit ordering are unchanged. Unknown
protected bits propagate through the parity calculation. The
[APB5 parity adapters](./amba/apb.md#apb5-parity) reuse this mode for byte
groups and separately qualified control signals.
