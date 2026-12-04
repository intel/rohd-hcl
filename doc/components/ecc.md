# Error Control

Use detection when the caller can discard or retry corrupt data, and
correction when a bounded number of errors must be recovered in hardware.
Choose the code and the transport separately.

| Need | Start with |
| --- | --- |
| Detect bit errors without correction | [Parity](parity.md), grouped parity, or a CRC over multiple beats |
| Protect a word with single-bit correction and double-bit detection | `HammingEccTransmitter`/`HammingEccReceiver` with `HammingType.secded`, or `HsiaoEccTransmitter`/`HsiaoEccReceiver` |
| Correct a bounded number of bit errors in a block | `BchCode` and a BCH decoder sized for the desired correction capacity |
| Correct symbol errors or use known erasure positions | `ReedSolomonCode`, `ReedSolomonDecoder`, or `ReedSolomonErasureDecoder` |
| Decode soft evidence or retry with better media reads | `LdpcCode` or `QcLdpcCode`, a min-sum decoder, and optionally `StorageLdpcRetryController` |
| Protect a stored word with a reusable memory backing | [`ProtectedSynchronousMemory`](memory.md#protected-synchronous-memory) |

## Hamming and Hsiao

Hamming transmitters and receivers support the following policies for positive
payload widths:

| Type | Errors detectable | Errors correctable | Extra parity bit |
| ------ | ------------------- | -------------------- | ------------------ |
| Single Error Correction (SEC) | 1 | 1 | No |
| Double Error Detection (SEDDED) | 2 | 0 | No |
| Single Error Correction, Double Error Detection (SECDED) | 2 | 1 | Yes |
| Triple Error Detection (SEDDEDTED) | 3 | 0 | Yes |

### Typed payloads and status

The Hamming and Hsiao transmitters preserve structured inputs. Supply
`dataSchema` to a receiver for typed `originalData`, `correctedData`, and
`decodeStatus.data`:

```dart
final tx = HammingEccTransmitter<Packet>(
  packet, hammingType: HammingType.secded);
final rx = HammingEccReceiver<Packet>(
  tx.transmission, dataSchema: packet, hammingType: HammingType.secded);
final Packet received = rx.originalData;
final Packet? corrected = rx.correctedData;
final BlockDecodeStatus<Packet> status = rx.decodeStatus;
```

Structured constant transmitter inputs with driveable clones retain their type
when widened to `Logic`.

The schema provides layout only: it is cloned, not driven, and its width must
match the decoded payload. Structures, fixed/floating-point formats, enums, and
typed arrays (including rank-zero arrays and custom codecs) are preserved.
Without a schema, receivers retain ordinary `Logic` outputs; specialized
receiver type arguments require a schema.

Codewords and syndromes remain bit-oriented with unchanged encoding. Correction
operates on raw received bits before applying the output schema, so an invalid
enum encoding caused by a bit flip can still be corrected. `correctedData` is
null for SEDDED and SEDDEDTED, as before.

`decodeStatus` is a module output and can be connected through a parent
hierarchy. It carries the result and syndrome as well as mutually exclusive
`corrected` and `uncorrectable` indications. Only consume the status with the
associated data (and valid transfer at a transport boundary).

Custom `ErrorCheckingReceiver` implementations must return corrected data with
the output width and a compatible declared payload format. Plain packed results
remain supported as raw bits.

### Ready/valid protection

`ReadyValidHammingEccAdapter` and `ReadyValidReedSolomonEccAdapter` protect one
offer combinationally and propagate backpressure. Incompatible declared payload
schemas are rejected; a plain `Logic` endpoint is an intentional packed
bridge. `ReadyValidPackedLaneHammingAdapter.typed` derives its lane count and
width from a one-dimensional `TypedLogicArray`; the width-based constructor
takes a packed word and explicit dimensions. Lane zero occupies the
least-significant bits of the word and of the injected fault mask.

These adapters have no storage. Keep the fault mask stable along with a stalled
valid input. Use a register or queue when the source cannot hold an offer.

## BCH and Reed-Solomon blocks

`BchCode` and `ReedSolomonCode` describe the finite field, code geometry, and
shortening. Their software `encode` methods provide reference codewords.
Use combinational decoders for a scheduled datapath, pipelined BCH decoders
for registered stages with backpressure, or `BchIterativeEncoder` when the
next message can wait for the current result.

Framed shells use `ReadyValidCodecInterface<T>`; an accepted beat carries a
complete message or codeword and explicit `start` and `last` markers. Message
and codeword schemas may differ because encoding changes the representation.
The core operates on the packed bits, with Reed-Solomon symbol zero in the
least-significant field element. A decoder's `CodecDecodeStatus` is associated
with its valid output beat. For erasure decoding, supply an `erasureMask`
with one bit per codeword symbol; the mask must accompany the
input offer through any stall.

## CRC

`SerialCrc` consumes one bit and `ParallelCrc` one packed beat per enabled
edge. Use `CrcConfiguration` or a preset from `CrcStandard` to set the
polynomial, reflection, initial value, and final XOR. Reflected configurations
consume the least-significant bit of a beat first. Reset and optional `clear`
restore the initial remainder; read `checksum` for the finalized result.
CRC detects corruption and does not provide corrected data.

## LDPC soft reads

`LdpcMinSumDecoder` is a flooding reference implementation. The QC layered
decoders use the code's structured schedule; the memory-backed version keeps
beliefs and messages in configurable synchronous storage. A decoder consumes
one signed, two's-complement log-likelihood ratio (LLR) per code variable.
Use a one-dimensional `TypedLogicArray` with variable zero at index zero, or
pack variable zero into the least-significant bits of a plain `Logic` input.
An array with the right total width but the wrong dimensions is rejected.

Use the built-in decoder functor's `buildTyped` with
`ReadyValidCodecInterface(samples)` on the input and
`ReadyValidCodecInterface(messageSchema)` on the output. The result preserves
both types, and the message, frame markers, and status stay stable until an
offered result is accepted. Calling the functor directly still supports
packed ports; custom builders can use `LdpcDecoderFunctor.typed` to opt in
to the typed API.

`StorageLdpcSoftReadResponse.typed` carries a one-dimensional
`TypedLogicArray<Logic, LogicValue>` with one element per variable.
`StorageLdpcRetryController` verifies the array geometry and retains the
typed vector through a typed decoder functor. It uses a packed bridge with
a packed-only custom builder. The width-based response constructor remains
available for packed media. Every retry consumes a full replacement vector,
and the final result stays valid until accepted.
