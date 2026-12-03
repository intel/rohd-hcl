# Building a Dataflow Pipeline

Choose the operation, the transfer boundary, and the ordering rule separately.
A pipeline can use one clock and still have stages that pause independently.
Keep fixed timing where it is useful; add buffering and handshakes only where
work can arrive or leave at different rates. Add tags only where position in
the stream no longer identifies the operation.

## Start with a fixed pipeline

Consider a pixel stage that adds 20 to each unsigned byte, then clamps the
result to 255. It has two registered stages and can start one pixel per clock:

```dart
Logic brightenPixel(Logic clk, Logic pixel) {
  final sum = flop(clk, pixel.zeroExtend(9) + Const(20, width: 9));
  return flop(clk, mux(sum[8], Const(255, width: 8), sum.getRange(0, 8)));
}
```

For a source and sink that run in lockstep, call `brightenPixel` directly.
If the source sometimes has no pixel, delay its valid bit through two
resettable registers alongside the data. A bubble still advances; the sink
ignores its data. Delay any sideband, such as end-of-line, by the same amount.
If the whole path can pause together, a common clock enable (for example
[`ValidOnlyDelay`](ready_valid.md#elastic-buffers) for a delay line) can be
simpler than giving every stage a handshake. Pause data, valid, and sidebands
together. Neither variant lets just the sink stop while the source continues.

## Make the boundary elastic

Now put the same pixel stage ahead of a sink that sometimes stalls. Stopping
new inputs is not enough: any pixels already in the two-stage core will still
finish. Wrap just the continuously advancing core in
[`ReadyValidFixedLatency`](ready_valid.md#fixed-latency-compute):

```dart
final pixels = ReadyAndValidInterface<Logic>(Logic(name: 'pixel', width: 8));
final results =
    IrrevocableReadyValidInterface<Logic>(Logic(name: 'bright', width: 8));
final brighten = ReadyValidFixedLatency<Logic, Logic, Logic>(
  clk: clk,
  reset: reset,
  upstream: pixels,
  downstream: results,
  latency: 2,
  initiationInterval: 1,
  capacity: 3,
  coreIdentity: 'BrightenPixel',
  coreGenerator: ({required clk, required reset, required start, required data}) =>
      brightenPixel(clk, data),
);
```

The source drives `pixels.valid` and `pixels.data`; the sink drives
`results.ready`. Use those caller-owned interfaces to connect neighbors. The
core clocks through bubbles and has no start-dependent side effects, so it
does not need `start`. The wrapper reserves a slot on each accepted input.
With the sink blocked and three accepted pixels not yet consumed, it stops
accepting new pixels. Pending results still finish and stay in order; an
offered result stays stable until accepted. The result queue adds transport
latency beyond the two core stages. This is a bounded stall buffer, not a way
to sustain a source rate higher than the sink's long-term service rate.

Choose the next boundary based on what changed:

| What the design needs | Use |
| --- | --- |
| One elastic stage, or low empty-path latency | `ReadyValidRegister` for a registered stage; `ReadyValidFallThroughBuffer` to bypass when empty. |
| A timing cut or more burst storage | `ReadyValidSkidBuffer` to cut the ready path, `ReadyValidRegisterSlice` to cut both directions, or `ReadyValidQueue` for a configurable FIFO. A deeper FIFO is not necessarily a timing cut. See [elastic buffers](ready_valid.md#elastic-buffers). |
| Choose one receiver, deliver copies, or arbitrate between senders | `ReadyValidDemux` selects one destination; `ReadyValidSelectiveFork` delivers each item to selected destinations; `ReadyValidRoundRobinMux` arbitrates inputs. Use `ReadyValidFrameLockingRoundRobinMux` when beats from different frames must not interleave. |
| Recombine two streams | `ReadyValidJoin` pairs the next item from each input, even if they arrive on different cycles. For independently reordered branches, use [`ReadyValidTaggedJoin`](tagged_flow.md#joining-independently-reordered-branches). If a branch can drop an item, define what happens to its partner. |
| Keep separate queues for several destinations or classes | Choose a [queue bank or shared multi-queue](tagged_flow.md#queueing-by-stream) based on whether capacity should be isolated or shared and whether scheduling needs all heads at once. |
| Change data shape rather than transport | [Layout and framing](layout.md) covers permutation, compaction, lane windows, width conversion, and fragmentation. [Serialization](serialization.md#choosing-a-stream-component) covers arrays, beats, and framed packets. |
| Break a long same-clock ready path with provisioned capacity | Use [credited transport](credit.md#when-to-choose-credits) if the link is better served by sending against reserved receiver slots. For a clock-domain crossing use `ReadyValidAsyncFifo` or a dedicated [credit CDC bridge](credit.md#choosing-a-component), not ordinary ready/valid or credit wires. |
| Allow several independent operations to finish in a different order | Use [tagged flow](tagged_flow.md#example-in-order-replies-from-variable-latency-workers). For an in-order path, a FIFO or an outstanding count is often sufficient. |

For example, if four pixel lanes are `[p0, invalid, p2, invalid]`, a
permutation can only reorder all four lanes. A `ReadyValidFramedLaneCompactor`
emits the valid lanes `[p0, p2]` at the front with a count of two and preserves
the end-of-line marker. Use a frame packer instead if every input beat is
valid and the goal is to combine several narrow beats into a wide one.
Keep the count and marker with the typed payload through any intervening
queue; a lane count is not a count of transport transfers.

## How complete is the layer?

For bounded streaming and request/response dataflow, the main building blocks
are in place: layout and rate conversion, buffering, fan-in and fan-out,
admission, explicit clock crossings, and tagged allocation, completion,
retirement, and replay. A same-clock in-order stream needs only a small subset
of these. A variable-latency service can add bounded reordering without
adopting processor-specific scheduling, memory ordering, or recovery policy.

This is a set of components, not a complete dataflow fabric. Two places where
composition still does real work:

- **Ordering scope.** Joining by tag and retiring in request order are
  separate operations. Match independent operands first. When replies
  must be ordered only within a client or ID, use
  [per-group retirement](tagged_flow.md#example-order-replies-within-each-client)
  instead of one global order queue.
- **Admission by tag or bundle.** Credits work where an advertised unit
  guarantees admission. A free slot for one tag is not a free slot for
  another, and a partly free lane window may not accept a whole bundle.
  Use ready/valid at that boundary, or reserve the matching capacity or
  buffer credited arrivals before the operation.

The containing design still owns queue sizing, arbitration, reset and
cancellation across blocks, and progress through feedback paths. In particular,
a cycle of full queues can prevent progress even if each link is locally
correct. The [tag saturation example](tagged_flow.md#example-progress-under-tag-saturation)
shows how one feedback slot lets a completed operation free its tag before
the next iteration needs one. Check the assembled graph under backpressure
before treating a new specialized primitive as the solution. See the [future development
ideas](../README.md#ideas-for-future-development) for possible extensions.
