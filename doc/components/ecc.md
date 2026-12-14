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

## Parity

Parity detects errors without correcting them. See the [parity guide](parity.md)
for single-bit and grouped parity generation and checking.

## Engines and transport

Choose an encoding/decoding engine independently of ingress and egress.
`CodecFrame<T>` and `CodecDecodeStatus` are protocol-neutral payloads.
The ready/valid adapter import continues to export these payloads for existing
callers.

| Engine | Ready/valid shell |
| --- | --- |
| Combinational `BchEncoder` | `ReadyValidBchEncoder` |
| `BchIterativeEncoder` | `ReadyValidBchIterativeEncoder` |
| `BchSingleErrorPipelinedDecoder` | `ReadyValidBchSingleErrorPipelinedDecoder` |
| `BchTwoErrorPipelinedDecoder` | `ReadyValidBchTwoErrorPipelinedDecoder` |
| `BchGeneralPipelinedDecoder` | `ReadyValidBchGeneralPipelinedDecoder` |
| `LdpcMinSumDecoder` | `ReadyValidLdpcMinSumDecoder` |
| `QcLdpcLayeredMinSumDecoder` | `ReadyValidQcLdpcLayeredMinSumDecoder` |
| `QcLdpcMemoryLayeredMinSumDecoder` | `ReadyValidQcLdpcMemoryLayeredMinSumDecoder` |
| Combinational Reed-Solomon encoders/decoders | `ReadyValidReedSolomonEncoder`, `ReadyValidReedSolomonDecoder`, `ReadyValidReedSolomonErasureDecoder` |

CRC, parity, Hamming/Hsiao, combinational BCH decoders, and LDPC encoders
operate independently of transport. Clocked BCH/LDPC engines use plain names;
their ready/valid shells attach them with shared directional attachment
policies rather than implementing another encoding/decoding algorithm.

### Scheduled or retained results

Clocked engines extend `CodecEngine<Input, Output>`:

- The caller owns `accept` and `inputFrame`. An input is sampled at a rising
  edge only when `accept & canAccept` is high.
- `resultValid` identifies the associated typed `result` and decoder status.
  Each input frame carries one complete block, including its `start`/`last`
  markers. Input and result schemas may differ.
- Omit `consumeResult`, or fix it true, when the consumer always takes a valid
  result. No runtime consumption input is generated. A single isolated result
  is valid for one cycle; consecutive pipeline results can remain valid on
  consecutive cycles. Scheduled consumption does not make LDPC latency fixed.
- Supply a runtime `StaticOrRuntimeParameter` to hold each result, its markers,
  and status until a rising edge with `resultValid & consumeResult`. Fixing
  consumption false is rejected.
- Synchronous reset aborts pending work and clears result validity. Data and
  status are meaningful only with `resultValid`.

For example, a caller-scheduled iterative encoder needs no protocol interface:

```dart
final input = CodecFrame(message);
final engine = BchIterativeEncoder(
  clk: clk,
  reset: reset,
  code: code,
  accept: launch,
  inputFrame: input,
  resultSchema: CodecFrame(codewordSchema),
);
// Launch only when engine.canAccept; sample engine.result with resultValid.
```

For a retained result, add
`consumeResult: StaticOrRuntimeParameter.runtime(take, name: 'consumeResult')`.
The iterative BCH encoder admits only one block and cannot replace a result
on its consumption edge. Its polynomial division takes
`code.fullLength - code.parityBits` cycles after acceptance.
BCH pipelines keep their elastic stage storage (minimum depth two for the
single-error decoder and three for the other decoders). LDPC cores admit a
replacement on the consumption edge when not processing another block.
Always use `canAccept`, rather than assuming an initiation interval.

To attach ready/valid yourself, use
`ReadyValidIngressAttachmentPolicy<CodecFrame<T>>(coreGatesAccept: true)`
and `ReadyValidEgressAttachmentPolicy<CodecFrame<U>>(coreGatesTransfer: true)`.
Create the engine's runtime consumption control with the egress policy's
`transferControl`. For iterative BCH, also set
`supportsSameCycleReplacement: false` on ingress. Existing shells do this
already; [protocol composition](protocol_composition.md#codec-engines-and-their-shells)
describes the shared boundary.

## Hamming and Hsiao

### Hamming

Hamming transmitters and receivers support the following policies for positive
payload widths:

| Type | Errors detectable | Errors correctable | Extra parity bit |
| ------ | ------------------- | -------------------- | ------------------ |
| Single Error Correction (SEC) | 1 | 1 | No |
| Double Error Detection (SEDDED) | 2 | 0 | No |
| Single Error Correction, Double Error Detection (SECDED) | 2 | 1 | Yes |
| Triple Error Detection (SEDDEDTED) | 3 | 0 | Yes |

### Hsiao

`HsiaoEccTransmitter` and `HsiaoEccReceiver` provide SECDED using an Hsiao
code rather than a configurable Hamming policy.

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

The combinational encoders generate parity with balanced XOR trees. Syndrome
generation and Chien search use the same approach for fixed polynomial
evaluation points. Reed-Solomon Forney evaluation also folds its fixed
scaling factors into those trees and shares the derivative inverse when it
doesn't depend on position. The transforms remain combinational and do not
add pipeline stages. Syndrome, parity, and correction guarantees are for
binary inputs; the exact propagation of X/Z can differ between RTL
implementations.

Framed shells use `ReadyValidCodecInterface<T>`; an accepted beat carries a
complete message or codeword and explicit `start` and `last` markers. Message
and codeword schemas may differ because encoding changes the representation.
The core operates on packed bits. A decoder's `CodecDecodeStatus` is associated
with its valid output beat.

### BCH

`BchCode` describes a primitive binary BCH code. Use combinational decoders
for a scheduled datapath, pipelined BCH cores for elastic registered stages,
or `BchIterativeEncoder` when the next message can wait for the current
result. `BchGeneralDecoder` requires at least twice its configured correction
capacity in consecutive syndromes and exposes detected, corrected, and
uncorrectable indications.

### Reed-Solomon

Reed-Solomon operates on finite-field symbols, with symbol zero in the
least-significant field element. `ReedSolomonDecoder` corrects unknown symbol
errors; `ReedSolomonErasureDecoder` also accepts an `erasureMask` with one bit
per codeword symbol. Its configured erasure count plus twice the unknown-error
capacity must not exceed the parity-symbol budget. The mask must accompany
the input offer through any stall.

## CRC

`SerialCrc` consumes one bit and `ParallelCrc` one packed beat per enabled
edge. Use `CrcConfiguration` or a preset from `CrcStandard` to set the
polynomial, reflection, initial value, and final XOR. Reflected configurations
consume the least-significant bit of a beat first. Reset and optional `clear`
restore the initial remainder; read `checksum` for the finalized result.
CRC detects corruption and does not provide corrected data.

## LDPC soft reads

`LdpcEncoder` builds a systematic codeword from an arbitrary parity-check
matrix; the QC encoder uses a quasi-cyclic code description. For soft-decision
decoding, select a min-sum implementation for the code and storage needs.

`LdpcMinSumDecoder` is a flooding reference implementation. The QC layered
decoders use the code's structured schedule; the memory-backed version keeps
beliefs and messages in configurable synchronous storage. A decoder consumes
one signed, two's-complement log-likelihood ratio (LLR) per code variable.
Use a one-dimensional `TypedLogicArray` with variable zero at index zero, or
pack variable zero into the least-significant bits of a plain `Logic` input.
An array with the right total width but the wrong dimensions is rejected.

Use `floodingMinSumLdpcDecoderFunctor`,
`layeredMinSumLdpcDecoderFunctor`, or
`memoryLayeredMinSumLdpcDecoderFunctor` to select a neutral implementation.
Their `buildTyped` accepts `accept`, `inputFrame`, `resultSchema`, and optional
`consumeResult`, in addition to the clock, reset, code, LLR width, and name.
Both sample arrays and message schemas retain their declared types:

```dart
final recipe = floodingMinSumLdpcDecoderFunctor(maxIterations: 8);
final decoder = recipe.buildTyped(
  clk: clk,
  reset: reset,
  code: code,
  llrWidth: llrWidth,
  accept: launch,
  inputFrame: CodecFrame(samples),
  resultSchema: CodecFrame(messageSchema),
  name: 'decoder',
);
```

For a ready/valid composition, use the existing decoder functor's `buildTyped` with
`ReadyValidCodecInterface(samples)` on the input and
`ReadyValidCodecInterface(messageSchema)` on the output. The result preserves
both types, and the message, frame markers, and status stay stable until an
offered result is accepted. Calling the functor directly still supports
packed ports; custom builders can use `ReadyValidLdpcDecoderFunctor.typed` to opt in
to the typed API.

`StorageLdpcSoftReadResponse.typed` carries a one-dimensional
`TypedLogicArray<Logic, LogicValue>` with one element per variable.
`StorageLdpcRetryController` verifies the array geometry and retains the
typed vector through a typed decoder functor. It uses a packed bridge with
a packed-only custom builder. The width-based response constructor remains
available for packed media. Every retry consumes a full replacement vector,
and the final result stays valid until accepted.
