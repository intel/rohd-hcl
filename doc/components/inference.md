# Inference building blocks

Import `package:rohd_hcl/rohd_hcl.dart`. These components supply reusable
datapaths, addressing and local storage, not a complete accelerator.

## Choose building blocks

| Need | Components |
| --- | --- |
| Run attention with a whole key/value (KV) tile on hand | `FixedPointAttentionCore` or `FixedPointAttention` |
| Feed attention one KV row at a time | `FixedPointAttentionRowCore` or `FixedPointAttentionRowEngine` for a row stream; `ScratchpadFixedPointAttention` to fetch rows from local memory |
| Compute or change numeric precision | `MixedPrecisionDotProduct`, `VectorReduce`, `GroupScaleApply`, `DynamicNumericNarrowing` |
| Normalize scores or values | `OnlineSoftmaxUpdate` and `OnlineSoftmaxMerge` for score state; their weighted variants and `OnlineSoftmaxNormalize` for a value vector; `RmsNorm` for RMS normalization |
| Approximate a fixed-point function | `Exp2Approximation`, `ReciprocalApproximation`, `ReciprocalSqrtApproximation` |
| Walk or copy tensor storage | `TensorStridedAddress` for one coordinate, `TensorTileIterator` for coordinates, `TensorStridedAddressGenerator` for an address stream, and `TensorDmaEngine` for a strided copy |
| Store tiles or tensor words | `TensorScratchpad` for banked access, `TensorMaskedSramBank` for byte-enabled writes, or `TensorAccumulatingMemoryBank` for masked read-modify-write with lane-wise wrapping |
| Reshape a tile or stream | `TensorTileTranspose` for static wiring, `SystolicMatrixTranspose` for stepped square-matrix streaming, or the [tiler and untiler](#choose-scheduled-or-protocol-wrapped-tile-conversion) for framed row-major conversion |
| Route or buffer a tile | `TensorTileMulticast` for selected destinations, `GroupedQueryAttentionTileDistributor` to share a KV head across query heads, or `tensorPingPongBuffer` for a two-tile ready/valid queue |
| Walk pooling windows | `PoolingWindowSequencer` generates coordinates and padding predicates. The parent supplies samples and performs the reduction. |

### Numeric formats

Choose widths and fractional precision for the workload. Attention uses
separate formats for query/key, value, score, normalization sum, exponential,
and reciprocal arithmetic. The built-in full-domain lookup approximations
accept inputs up to 12 bits (4,096 entries).

Use one packed scale with `GroupScaleApply` when all lanes share a scale,
setting `groupSize` to the lane count. For multiple groups, supply a 1-D
`LogicArray` with one scale per group. `RmsNorm` uses the single-scale form.

## Choose action cores or protocol adapters

The **boundary** is the control interface at the component's ports, not a
different tensor operation. Choose the class that matches how data moves:

- **Actions:** A parent scheduler drives signals such as `load`, `write`, or
  `advance` on specific clock edges and obeys the core's admission conditions.
- **Ready/valid:** The shell drives those actions on handshakes. Use it when
  producers and consumers can stall independently. An offered output remains
  stable until accepted.

| Action core | Scheduling inputs | Ready/valid attachment shell |
| --- | --- | --- |
| `FixedPointAttentionCore` | `load`, optional `retire` | `FixedPointAttention` |
| `FixedPointAttentionRowCore` | `load`, `writeRow`, optional `retire` | `FixedPointAttentionRowEngine` |
| `TensorStridedAddressGeneratorCore` | `load`, optional `advance` | `TensorStridedAddressGenerator` |
| `TensorScratchpadCore<T>` | `readEnable`, `writeEnable`, optional `consumeResponses` vectors | `TensorScratchpad<T>` |
| `TensorAccumulatingMemoryBank` | `write`, `read`, optional `consumeResponse` | `ReadyValidTensorAccumulatingMemoryBank` |
| `TensorTileTiler` | `write`; observe the `complete` pulse | `ReadyValidTensorTileTiler` |
| `TensorTileUntiler` | `load`, optional `advance` | `ReadyValidTensorTileUntiler` |

Omit an optional consume, advance, or retire action to take each available
offer automatically. Some modules, such as `TensorDmaEngine` and
`ScratchpadFixedPointAttention`, already orchestrate memory transactions.
Their timing depends on the connected service, not just the compute core.
See [protocol composition](protocol_composition.md#choosing-a-boundary).

## Build a small attention engine

The [runnable attention example](../../example/attention_engine_example.dart)
composes two `TensorScratchpad` instances with `ScratchpadFixedPointAttention`.
It preloads typed key and value rows, issues a query with masks and a request
ID, and checks that the result stays stable while the sink stalls.

```sh
dart run example/attention_engine_example.dart /tmp/attention_engine.sv
```

The simulation checks for `[3, 2]` and emits the engine as SystemVerilog.
The host owns the preload and command sequence.

When the whole tile is available, `FixedPointAttentionCore` offers its
result exactly `sequenceLength` cycles after `load`, including masked
positions. When rows arrive separately, `FixedPointAttentionRowCore` offers
its result after accepting the row marked `last`; gaps between rows are
allowed. Reset discards in-flight work. An empty softmax state yields zero
without raising overflow or inexact for the unused reciprocal.

## Choose scheduled or protocol-wrapped tile conversion

`TensorTileUntiler` emits a tile in row-major order. `TensorTileTiler`
collects framed elements into a tile. They use matching tile dimensions
and compatible element schemas. For a schedule without backpressure,
connect their action interfaces directly:

```dart
final untiler = TensorTileUntiler(
  clk: clk,
  reset: reset,
  inputTile: tile,
  elementSchema: InferenceTensorStreamElement(
    tile.data.arrayElements.first.cloneTyped(name: 'sample'),
    rowCount: tile.rowCount,
    columnCount: tile.columnCount,
  ),
  load: start,
);
final tiler = TensorTileTiler(
  clk: clk,
  reset: reset,
  element: untiler.result,
  write: untiler.active,
  tileSchema: tile,
);
```

With `advance` omitted, the untiler presents the first element immediately
after `load`, then one per cycle for `rowCount * columnCount` cycles. `active`
marks those cycles and `result.last` marks the final element. Load only when
idle or on the edge that consumes the final element.

The tiler pulses `complete` after writing the final physical element or an
early `last`. Consume or retain its result before the next `write`.
Short frames, missing final markers, and inconsistent repeated masks return
diagnostics with cleared tile masks. Synchronous reset discards in-flight work.

With ready/valid, `ReadyValidTensorTileUntiler` advances only when an element
transfers. `ReadyValidTensorTileTiler` writes only on an input transfer and
holds the completed tile and diagnostics until the sink accepts them. Neither
shell adds a cycle in the unstalled case.

## Preserve tensor types through movement and storage

`InferenceTensorTile` carries typed elements, an element format, and
separate row and column masks. `SystolicMatrixTranspose` takes a typed
one-dimensional row; its length is the square matrix dimension. The output
retains the input element type, value codec, and packed/unpacked layout.

`TensorScratchpad<T>` and `TensorDmaEngine<T>` move complete words, which
may be typed rows or tiles. Pass `data: wordSchema` when constructing
`TensorScratchpadWriteRequest<T>` and `TensorScratchpadReadResponse<T>`.
Drive the request's own `data` field; the prototype supplies its schema.
Addresses and strides count words, not tensor elements.

Check element types, numeric formats, and array shapes at each connection.
Equal-width `Logic` can intentionally bridge packed bits; it cannot convert
two distinct declared formats. See [payload schemas](payload_schemas.md).

`TensorStridedAddressGeneratorCore` advances once per active cycle by default.
Load the next command only after the final address advances.

`TensorScratchpadCore` treats read/write enables as arbitration offers; the
parent retries requests that were not admitted. With the default register-file
backing, a valid read takes one bank cycle and one cycle to enter the response
slot. An invalid read returns zero with an error. Consuming a response can
free the slot for a new read on the same edge. See the
[memory guide](memory.md#shared-array-factories-and-sram) for backing choices.

`TensorAccumulatingMemoryBank` gives writes priority and serializes partial
writes and accumulation through read-modify-write. The adapter's
`TensorAccumulatingWriteRequest` carries the byte mask and an `accumulate`
bit. Accumulation wraps per lane before applying the mask.
`TensorMaskedSramBank` instead applies byte enables without accumulation.
Its reset abandons outstanding reads but does not clear stored bytes.

For model-backed memory in a SystemC simulation, see
[behavioral hierarchy export](behavioral_models.md#the-behavioral-model-capability).
Storage selection and port mapping are separate from the tensor's Dart type.

## Distribute tiles and traverse pooling windows

`TensorTileMulticast` retains a tile until all selected outputs advance.
Drive each advance bit from acceptance of its current copy. The final advance
can coincide with a new load; a zero selection retains nothing.
Use `ReadyValidTensorTileMulticast` for ready/valid inputs and outputs and
independent delivery to each selected destination. The released core name
`TensorTileMulticastCore` is deprecated in favor of `TensorTileMulticast`; see the
[deprecation plan](../../DEPRECATION_PLAN.md#tensor-tile-multicast-naming).
`GroupedQueryAttentionTileDistributor` wraps this pattern with a ready/valid
mapping from KV heads to their query heads.

Omit all four split inputs to `PoolingWindowSequencer` for an unsplit
traversal. Supply `splitCount`, `outputWidthFirst`, `outputWidthMiddle`, and
`outputWidthLast` together for runtime horizontal splits. A runtime
`splitCount` of zero still selects the unsplit geometry.

## Configurator

[Confapp](../../confapp/README.md#preview-inference-hardware) previews a
subset of these components. Where it offers **Boundary**, `actions` (the
default) generates the core and `readyValid` generates its handshaking shell.
