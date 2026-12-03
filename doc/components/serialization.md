# Serialization / Deserialization

ROHD-HCL implements a `Serializer` and `Deserializer` set of components that
enable converting wide structures to a serialized narrow stream of data and
vice-versa.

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

Use `ReadyValidPacketizer` when each element needs a `Frame<T>` marker on
the wire, and `ReadyValidDepacketizer` to collect a delimited stream into a
bounded `CollectedPacket<T>` with a valid element count and framing error
flag. Use [frame width conversion](layout.md#frames) when the stream is
already framed and you need to change the number of lanes per beat, or
fragmentation/reassembly when a caller-defined transaction format determines
the fragments. See [credit transport](credit.md) for capacity and reset
considerations.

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

Scheduled serializers and packetizers compare all serialized element schemas
pairwise. Ready/valid and credit serializers also compare every source
element with the output, including when the first source element is packed.
Deserializers on those transports, depacketizers, and typed frame packers
check each output lane against the input independently. Equal-width packed
`Logic` remains an explicit bridge; it cannot make incompatible serialized
input schemas interchangeable. The transport deserializer can change the
outer array from packed to unpacked, but the array keeps the core's
`LogicValueCodec.logicValue` codec. Generated serialization identities include
declared semantic metadata and nested lane layouts.

Scheduled frame unpackers, counted-lane windows, and framed aligners retain
typed lane ports and check input lane schemas pairwise. Their ready/valid
wrappers also check every routed input/output pair, while allowing independent
output schemas when the inputs are packed. Generated identities distinguish
payload layouts and relevant control widths. Lane storage is packed internally
for routing; the declared typed output shapes and four-state values are retained.

Fragmentation and reassembly preserve typed transaction and fragment schemas
through their scheduled engines and ready/valid shells. Their callback-generated
payloads must be compatible with the declared outputs; a packed endpoint can
bridge an equal-width structured payload. Supply a stable `generatorName` that
is a valid SystemVerilog identifier and uniquely identifies each callback's
behavior and output schema. Different generators must use different names so
their generated module definitions cannot collide.

Deserialization requires a `valueCodec` for each leaf, not for an entire slice.
Pass the source array's `valueCodec` when reconstructing a transfer, or
`LogicValueCodec.logicValue` when using packed `LogicValue` semantics. Existing
plain-logic deserializer calls must add `valueCodec:
LogicValueCodec.logicValue`; transfer timing is unchanged.
For array inputs, the supplied codec must be identical to the input array's
codec; deserialization does not convert between codecs.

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

Ports, buffered inputs, and selected slices retain their hardware structure.
Dimension sizes and the deserializer length must be positive. The serializer
requires at least one input axis to remove; the deserializer accepts rank zero.
Serializer slices must have matching declared formats, although different
positions within each slice may have different formats. The deserializer
currently requires every input leaf to have the same declared format, because
its output array is constructed from one leaf prototype. Incompatible formats
are rejected rather than silently reinterpreted.

For combinational lane conversion, `PackedLanePacker<T, V>` accepts a
one-dimensional `TypedLogicArray<T, V>` and produces a packed vector.
`PackedLaneUnpacker<T, V>` takes a packed vector and a `lanes` array prototype;
its output preserves the prototype's element type, codec, and packed or
unpacked layout. Both support least- or most-significant lane first and require
a non-empty array. The prototype width must match the packed vector.

`TypedStaticPermutation` checks each mapped source against its output
prototype. `TypedSelectablePermutation` checks every source that can reach each
output under the selected static or runtime mappings; sources competing for an
output must also be pairwise compatible. Input and output array value codecs
must be the same object. Equal-width packed elements can bridge a declared
payload without making different declared formats interchangeable.

`LaneCompactor` likewise checks input lanes pairwise because any valid input
can move to an earlier output lane. Its ready/valid and framed wrappers check
every input against every output lane, retaining independent output formats
when the inputs are packed.

`ScheduledPermutationEngine<T>` retains typed input and output ports while
using packed internal slots for replay. `ReadyValidBlockInterleaver<T>`
attaches ready/valid ingress and egress to that engine. It validates endpoint
payload schemas and accepts equal-width packed bridges. It collects a whole
block before emitting, holds each output beat and its markers stable while
stalled, and starts collecting the next block only after the last output beat
transfers. An intermediate output transfer therefore does not free capacity
that the ingress can use yet.

`ReadyValidCountedLaneWindow<T>` attaches the same handshake policies to
`ScheduledCountedLaneWindow<T>`. It accepts a counted input bundle only when
there is room for a full-width bundle before the edge, even if a concurrent
advance removes lanes. An output transfer consumes the requested prefix,
not necessarily the entire advertised window. The shell blocks appends when
a partial window is stalled so its count and lanes remain stable. A lane
count is not a transport credit count.

ROHD 0.7.4 supports RTL generation for locally assembled unnamed arrays of
structured lanes.

The shell owns transport retention and accounting while the engine owns
serialization state and payload shape. See
[building a dataflow pipeline](dataflow.md) for how to use other operations
and transport boundaries together.

## Serializer

By default, enabling `flopInput` captures the input and delays the serialized
output, count, and done by one cycle. Set `alignOutputLatency: true` together
with `flopInput: true` to match the timing without input flops: the first
element passes through directly, and the remaining elements come from the
input captured on the enabled clock edge at count zero. Keep the first element
stable until that edge, including while stalled. The option has no effect when
`flopInput` is false.

`endCount` can assert `done` before the final element, but does not restart the
counter; the counter continues to the final element unless reset.

The `Serializer` is a module that accepts a wider `LogicArray` `deserialized`
for input data and optionally a `Logic` `enable` to allow for pausing
serialization. While `enable` is high, the `Serializer` sequentially outputs
chunks of data on the Logic `serialized` output until the entire `LogicArray`
`deserialized` has been transferred to the output.  At that point the
`Serializer` raises Logic `done`.  This process will continue until the Logic
`enable` is lowered, allowing for back-to-back transfers of wide data over the
Logic `serialized` stream. Alternatively, an optional input `endCount` can cause
serialization to be halted earlier than the number of steps implied by the width
of the `deserialized` input array. The semantics of `endCount` are that
serialization will drive the `done` output on the ith step where i==`endCount`.
The number of serialization steps in the current transfer is available in Logic
`count`. Lowering `enable` will pause the transfer and raising it will continue
from where it paused.

## Deserializer

The `Deserializer` is a module that accepts a `Logic` `serialized` stream over a
pre-defined `length` number of clocks.  It outputs a `LogicArray` `deserialized`
of the same length of Logic words that match the width of Logic `serialized`.
Deserialization runs while Logic `enable` is high, and Logic `done` is emitted
when deserialization is complete. This process will continue when Logic `enable`
is high, allowing for back-to-back deserialization transfers of a narrow stream
of data into wider (`length`) `LogicArray`s during `length` number of
serialization steps (clocks while `enable` is high) for each transfer.
Alternatively, the optional input `last` allows for earlier termination of
deserialization (i.e., driving of the `done` output) meaning only the first n
elements in the `deserialized` output array will contain meaningful data from
the given transfer where n is the number of cycles up to the point at which
`last` was driven. The number of serialization steps in the current transfer is
available in Logic `count`.  Lowering `enable` will pause the transfer and
raising it will continue from where it paused.
