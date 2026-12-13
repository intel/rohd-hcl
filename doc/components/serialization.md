# Serialization / Deserialization

Use serialization to send a wide array one slice or element at a time.
Use deserialization to collect those transfers into a wide value. Choose
framing separately from the transfer protocol.

## Choosing a stream component

Use [`Serializer`](#serializer) and [`Deserializer`](#deserializer) when a
parent schedules each step with an enable. Choose a shell when either end
needs its own acceptance rule. The transport forms below convert between a
one-dimensional typed array and an element stream:

| Input to output transport | Array to elements | Elements to array |
| --- | --- | --- |
| Ready/valid to ready/valid | `ReadyValidSerializer` | `ReadyValidDeserializer` |
| Credit to credit | `CreditSerializer` | `CreditDeserializer` |
| Ready/valid to credit | `ReadyValidToCreditSerializer` | `ReadyValidToCreditDeserializer` |
| Credit to ready/valid | `CreditToReadyValidSerializer` | `CreditToReadyValidDeserializer` |

Each boundary counts its own transfer unit:

- In the runnable [serializer example](../../example/serialization_transport_matrix_example.dart),
  the credited input has one frame credit for `[0x31, 0x32]`. The first
  ready/valid element can stall without freeing the input frame. Only
  accepting `0x32`, the final element, returns the frame credit.
- In the [deserializer example](../../example/deserialization_transport_matrix_example.dart),
  each input credit instead reserves a slot for one element in the admission
  FIFO. It returns when that element moves from the FIFO into the frame
  collector, not when the complete array is accepted downstream.

| If the stream needs... | Use |
| --- | --- |
| An explicit end marker | `ReadyValidPacketizer` emits `Frame<T>` elements with `last` on the final beat. |
| Variable frame length up to a bound | `ReadyValidDepacketizer` collects a `CollectedPacket<T>` with a count. It reports `framingError` if the final slot arrives without `last`. |
| A different number of lanes per framed beat | [Frame packers and unpackers](layout.md#frames); the count keeps padding out of the result. |
| Application-defined fragments rather than equal slices | [`ReadyValidFragmenter` and `ReadyValidReassembler`](layout.md#frames) |

## Typed arrays and dimensions

The direct `Serializer` and `Deserializer` support `TypedLogicArray<T, V>`,
where `T extends Logic` is the hardware leaf type and `V` is its semantic
value type. Leaves can be plain `Logic`, `LogicEnum`, or a custom
`LogicStructure` with a type-preserving `clone`. `LogicArray` remains a
supported input as the ordinary
`TypedLogicArray<Logic, LogicValue>` specialization.

Serialization removes **only the outermost dimension**. An input shaped `[10, 2,
3]` emits ten `[2, 3]` slices with the same typed leaves and codec.
Deserializing those slices with length 10 reconstructs `[10, 2, 3]`. No
repackaging into a one-dimensional array is required.

Both `Serializer<T, V>.serialized` and `Deserializer<T, V>.deserialized` are
statically typed as `TypedLogicArray<T, V>`. A one-dimensional serializer input
produces a **rank-zero** output with dimensions `[]`; use
`serializer.serialized.scalar` (or `.at([])`) to access the leaf as `T`.
Multidimensional inputs produce array slices, with no cast required. Specify the
deserializer's leaf type explicitly for custom or enum leaves; its input can be
either that leaf or an array slice, including a rank-zero array. Deserializing a
rank-zero input produces shape `[length]`.
Structured constant inputs with driveable clones retain their leaf type.
Array and leaf clones must retain their declared payload types and formats.

The direct deserializer's `valueCodec` describes a leaf, not an entire slice.
Pass the input array's codec or `LogicValueCodec.logicValue` for packed
`LogicValue` semantics. The ready/valid and credit shells above use
one-dimensional arrays with `LogicValueCodec.logicValue`.

Match the declared schemas of slices sharing a stream and of lanes sharing
a destination. An equal-width packed bridge does not change numeric
formats. See [payload schemas](payload_schemas.md#compatibility).

For example, with `clk` and `reset` supplied by the surrounding design:

```dart
enum Phase { idle, busy, done }

final phases = TypedLogicArray<LogicEnum<Phase>, LogicValue>(
  [4, 2],
  ({name}) => LogicEnum(Phase.values, name: name),
);
final serializer = Serializer(phases, clk: clk, reset: reset);
final deserializer = Deserializer<LogicEnum<Phase>, LogicValue>(
  serializer.serialized,
  4,
  valueCodec: phases.valueCodec,
  clk: clk,
  reset: reset,
);
// Each transfer is a [2] slice; the aggregate has dimensions [4, 2].
final LogicEnum<Phase> first = deserializer.deserialized.at([0, 0]);
```

Dimension sizes and the deserializer length must be positive. The serializer
requires at least one input axis to remove; the deserializer accepts rank zero.
Different positions within a serializer slice can have different formats if
every slice has the same layout. The direct deserializer builds its array
from one leaf prototype, so all input leaves must have the same format.

## Serializer

`Serializer` offers the slice indexed by `count` and advances on each
enabled edge. With no `enable` it steps every cycle. `done` marks the final
slice. `endCount` can mark an earlier slice with `done` as well; it neither
halts nor restarts the counter.

With `flopInput: true`, the serializer captures the array at the start and
delays `serialized`, `count`, and `done` by a cycle. Add
`alignOutputLatency: true` to bypass that delay on the first slice: keep
the input stable through the enabled edge at count zero, and subsequent
slices come from the captured array.

## Deserializer

`Deserializer` writes one slice at the current `count` on each enabled edge.
Use `done` to consume the assembled `deserialized` array. An enabled `last`
ends collection early and makes the next enabled input start a new array.
Only the slices written in the short transfer belong to it; the remaining
slots are not cleared. Use `ReadyValidDepacketizer` if the consumer needs an
explicit valid count and the ability to stall a completed packet.
