# Layout and Framing

These dataflow components change the shape of data without choosing how it is
transported: they pack and permute lanes, compact sparse lanes, slide a window
over counted lanes, and split or rebuild framed transactions. Each stateful
operation is a *scheduled* engine whose parent drives explicit actions; a
ready/valid or credit shell attaches a boundary to those actions. See
[protocol composition](protocol_composition.md) for the pattern and
[serialization](serialization.md) for the serializer and deserializer.

The APIs are available from `package:rohd_hcl/rohd_hcl.dart`; the source is
under [`dataflow/layout`](../../lib/src/dataflow/layout/) and
[`dataflow/serialization`](../../lib/src/dataflow/serialization/).

## Choosing Components

| Need | Component |
| --- | --- |
| Convert a typed lane array to or from one packed vector | `PackedLanePacker`, `PackedLaneUnpacker` |
| Reorder elements with fixed wiring | `StaticPermutation`, `TypedStaticPermutation` |
| Choose among several fixed orders | `SelectablePermutation`, `TypedSelectablePermutation` |
| Interleave or deinterleave a rectangular block | `BlockInterleaver` (one wide block), `ReadyValidBlockInterleaver` (a stream of elements) |
| Move the valid lanes of a sparse vector to the front | `LaneCompactor`, `ScheduledLaneCompactor`, `ReadyValidLaneCompactor`, `ReadyValidFramedLaneCompactor` |
| Consume a variable number of lanes from a lane stream | `ScheduledCountedLaneWindow`, `ReadyValidCountedLaneWindow` |
| Realign framed counted lanes to an offset | `ScheduledFramedLaneAligner`, `ReadyValidFramedOffsetCountedLaneAligner` |
| Change the width of a framed stream | `ReadyValidFramePacker`, `ReadyValidFrameUnpacker`, `ReadyValidTypedFramePacker` |
| Split one transaction into fragments and rebuild it | `ReadyValidFragmenter`, `ReadyValidReassembler` |
| Serialize a frame across a ready/valid or credit boundary | [`ReadyValidSerializer`, `CreditSerializer` and the mixed forms](serialization.md) |
| Find the two smallest values and the index of the smallest | `MinimumAndSecondMinimum` |

## Packing and Permutation

`PackedLanePacker<T, V>` packs a one-dimensional `TypedLogicArray<T, V>` into
a vector, and `PackedLaneUnpacker<T, V>` splits a vector into the lanes of an
array prototype, keeping its element type, codec, and packed or unpacked
layout. Both take the lane order, least- or most-significant lane first.

`StaticPermutation` reorders fixed-width elements of a packed vector from a
`PermutationDescriptor`; `TypedStaticPermutation` does so for typed arrays.
The selectable forms choose among several descriptors with a static or
runtime selection. A static permutation is wiring; a runtime selector
chooses combinationally, without adding a pipeline stage.
`BlockInterleaver` applies the row-column interleave to one block.

For circular bit shifts within a packed word, use `RotateLeftFixed` or
`RotateRightFixed` for a fixed wiring permutation. Use `RotateLeft` or
`RotateRight` when a signal supplies the amount; `maxAmount` bounds the
supported choices and a larger runtime amount leaves the word unchanged.
Fixed amounts wrap modulo the word width, so a negative amount rotates in
the opposite direction. Supply `definitionName` explicitly if distinct
rotator configurations need distinct reserved SystemVerilog names.
The `rotateLeft` and `rotateRight` extensions also take a
`StaticOrRuntimeControl<int>`.

`ScheduledPermutationEngine<T>` collects a block one element at a time and
replays it in permuted order. `write` captures an element while `collecting`
and `advance` takes the current output while `emitting`.
`ReadyValidBlockInterleaver<T>` attaches a framed ready/valid stream to it.
The engine collects a whole block before it emits, and begins the next block
only after the last output transfers.

## Compaction and Counted Windows

`MaskedLanes<T>` carries lanes with a validity mask and `CompactedLanes<T>`
carries valid lanes packed toward lane zero with a count. `LaneCompactor<T>`
converts the first to the second combinationally and in stable order.
`ScheduledLaneCompactor<T>` retains a compacted result under capture and
release actions; `ReadyValidLaneCompactor<T>` and
`ReadyValidFramedLaneCompactor<T>` attach ready/valid boundaries, the framed
form keeping the frame's final-beat marker with its lanes.

`ScheduledCountedLaneWindow<T>` buffers counted lanes and presents the oldest
as a window. `write` appends a bundle when a full-width bundle fits, and
`advance` removes the requested number of leading lanes, so the consumer need
not take the whole window. `ReadyValidCountedLaneWindow<T>` holds a partial
window stable while it is stalled. A lane count describes a payload; it is
not a credit count, and one output transfer does not correspond to one input
bundle.

`ScheduledFramedLaneAligner<T>` and
`ReadyValidFramedOffsetCountedLaneAligner<T>` shift a framed counted-lane
stream by a starting offset and present framed masked lanes.

## Frames

`ReadyValidFramePacker` gathers narrow framed beats into wider counted beats
and `ReadyValidFrameUnpacker` does the reverse through
`ScheduledFrameUnpacker`. `ReadyValidTypedFramePacker<T>` collects typed
beats into counted frames of typed lanes through `ScheduledTypedFramePacker`.

`ReadyValidFragmenter` expands one transaction into a bounded sequence of
framed fragments, and `ReadyValidReassembler` collects one bounded frame and
rebuilds the transaction. Their `ScheduledFragmenterEngine` and
`ScheduledReassemblerEngine` call a generator that the caller supplies; give
each generator a stable `generatorName`, because it distinguishes the
generated module definition.

## Engines and Shells

| Scheduled engine | Shells |
| --- | --- |
| `ScheduledSerializerCore`, `ScheduledDeserializerCore` | `ReadyValidSerializer`, `ReadyValidDeserializer`, `CreditSerializer`, `CreditDeserializer`, and the ready/valid-to-credit and credit-to-ready/valid forms |
| `ScheduledPermutationEngine` | `ReadyValidBlockInterleaver` |
| `ScheduledLaneCompactor` | `ReadyValidLaneCompactor`, `ReadyValidFramedLaneCompactor` |
| `ScheduledCountedLaneWindow` | `ReadyValidCountedLaneWindow`, and inside `ScheduledFramedLaneAligner` |
| `ScheduledFramedLaneAligner` | `ReadyValidFramedOffsetCountedLaneAligner` |
| `ScheduledFrameUnpacker`, `ScheduledTypedFramePacker` | `ReadyValidFrameUnpacker`, `ReadyValidFramePacker`, `ReadyValidTypedFramePacker` |
| `ScheduledFragmenterEngine`, `ScheduledReassemblerEngine` | `ReadyValidFragmenter`, `ReadyValidReassembler` |

Use an engine directly when the parent already schedules its actions. Before
attaching a credit boundary, identify what the engine admits and what frees
its capacity. The serializer returns one frame credit when the last element
of that frame transfers; the counted-lane window and the block interleaver
have no output event that corresponds to one input, so they are not credited
by returning one credit per output transfer.

## Selection

`MinimumAndSecondMinimum` reports the smallest value, the second smallest,
and the index of the smallest among its inputs, as a min-sum decoder's check
node requires. For a single minimum or maximum, use
[`Extrema`](extrema.md).

## Typed Payloads

Lanes and elements keep their declared schema. A component checks the
payloads that can reach the same output pairwise at construction and names
the layout in its generated definition; an equal-width plain `Logic` is an
explicit packed bridge. Internal lane storage may be packed for routing while
the typed ports and four-state values are retained. See
[payload schemas](payload_schemas.md).
