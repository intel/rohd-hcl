# Integer Multiplier

ROHD-HCL provides an abstract
[Multiplier](https://intel.github.io/rohd-hcl/rohd_hcl/Multiplier-class.html)
module which multiplies two numbers represented as two `Logic`s, potentially of
different widths, treating them as either signed (twos' complement) or unsigned.
It produces the product as a `Logic` with width equal to the sum of the widths
of the inputs. Operand signedness can be fixed or selected at runtime through
`signedMultiplicand` and `signedMultiplier`, each accepting a
`StaticOrRuntimeParameter` containing a static `bool` or one-bit `Logic`. Give
independent runtime controls distinct input names; a single named control may be
shared by both operands. Distinct sources must not share an input name.

The same signedness forms are accepted by `PartialProduct`,
`PartialProductGenerator`, `MultiplicandSelector`, and `MultiplierEncoder`. The
lower-level `selectSignedMultiplicand` and `selectSignedMultiplier` arguments
remain available as legacy runtime selectors; do not combine one with an active
unified control for the same operand. Custom `genPPG` callbacks receive the
unified `signedMultiplicand` and `signedMultiplier` arguments. The output of the
multiplier also has a signal telling us if the result is to be treated as
signed.

As of now, we have the following implementations of this abstract `Module`:

- [Carry Save Multiplier](#carry-save-multiplier)
- [Compression Tree Multiplier](#compression-tree-multiplier)

An additional kind of abstract module provided is a
[MultiplyAccumulate](https://intel.github.io/rohd-hcl/rohd_hcl/MultiplyAccumulate-class.html)
module which multiplies two numbers represented as `Logic`s and adds the result
to a third `Logic` addend. Its default output width is the sum of the input
operand widths plus one; `outputWidth` can select another width.
`GenericMultiplyAccumulate` supports a `c` addend of arbitrary width, while
`CompressionTreeMultiplyAccumulate` requires `c` to be `a.width + b.width + 1`
bits wide. Similar to `Multiplier`, operand signedness can be configured
statically or selected at runtime.

We have a high-performance implementation:

- [Compression Tree Multiply Accumulate](#compression-tree-multiply-accumulate)

The compression tree based arithmetic units are built from a set of components
for Booth-encoding, column compression, and parallel prefix adders described in
the [`Booth Encoding Multiplier Building
Blocks`](./multiplier_components.md#booth-encoding-multiplier-building-blocks)
section.

## Carry Save Multiplier

The carry-save multiplier is a digital circuit used for performing
multiplication operations. It is particularly useful in applications that
require high speed multiplication, such as digital signal processing.

The
[`CarrySaveMultiplier`](https://intel.github.io/rohd-hcl/rohd_hcl/CarrySaveMultiplier-class.html)
module in ROHD-HCL accept input parameters the clock `clk` signal, reset `reset`
signal, `Logic`s' a and b as the input pin and the name of the module `name`.
Note that the width of the inputs must be the same or `RohdHclException` will be
thrown.  The output latency is equal to the width of the inputs given by
`latency` on the component.

An example is shown below to multiply two inputs of signals that have 4-bits of
width.

```dart
const bitWidth = 4;
final a = Logic(name: 'a', width: bitWidth);
final b = Logic(name: 'b', width: bitWidth);
final reset = Logic(name: 'reset');
final clk = SimpleClockGenerator(10).clk;

final csm = CarrySaveMultiplier(clk: clk, reset: reset, a, b);

await csm.build();

reset.inject(0);

Simulator.setMaxSimTime(10000);

unawaited(Simulator.run());

Future<void> waitCycles(int numCycles) async {
    for (var i = 0; i < numCycles; i++) {
        await clk.nextPosedge;
    }
}

a.put(10);
b.put(3);

await waitCycles(csm.latency).then(
    (value) {
        print(csm.product.value.toInt());
    },
);

Simulator.endSimulation();
```

## Valid-Only Carry-Save Multiplier

Use `ValidOnlyCarrySaveMultiplier` when a pipeline can accept a result at a
fixed physical-cycle latency and does not need backpressure. It wraps the
existing `CarrySaveMultiplier` with two `ValidOnlyInterface<Logic>` operand
channels and one product channel.
`ValidOnlyInterface<T>` also supports typed payloads in other compositions;
module registration preserves structured and typed-array payload schemas.

Operand widths must match; the product width is their sum. The conjunction of
the operand valid signals is delayed by `timing.latency`, so bubbles propagate
without stalling the multiplier. `timing` also describes an initiation interval
of one, no stallability, and no flush support. Align the operand channels
before this boundary; they are not independently queued or paired later.

Only consume results when the product channel is valid. If the consumer may
stall, provide sufficient storage and admission control. See
[protocol composition](protocol_composition.md#choosing-a-boundary).

## Credit Carry-Save Multiplier

`CreditCarrySaveMultiplier` connects the existing stallable carry-save
datapath to a `CreditInterface<CarrySaveOperandPair>` and a product
`CreditInterface<Logic>`. Each operand is unsigned and has the same width;
the product has twice that width. The pair is one transfer, so independent
operand channels cannot become misaligned.

The operand link must advertise `operandDepth` initial and maximum credits.
Each credit reserves a FIFO slot for one pair and returns when that pair
dispatches into the multiply pipeline, not when its result is sent. The
input FIFO has no empty bypass. The product link has a separate explicit
contract: one credit represents one product slot at the receiver. A stalled
product remains in the pipeline until it can be sent, preserving order.
The product link's same-cycle policy determines whether a return can fund
a send on the same edge.

For a same-clock composition, a `ReadyValidToCreditAdapter` can feed
operand pairs and a `CreditToReadyValidAdapter` can receive products.
Provision product credits to match the receiver's actual capacity and
return them only when it releases a slot. Monitor `operandOverflow` and
`downstreamCreditOverflow` for protocol violations. Reset the multiplier
and both peers together; reset discards pending work and reprovisions the
balances without per-pair returns. There is no independent flush.
See the [credit guide](credit.md#transfer-semantics).

## Compression Tree Multiplier

A compression tree multiplier is a digital circuit used for performing
multiplication operations, using Booth encoding to produce addends, a
compression tree for reducing addends to a final pair, and a final adder
generated from a parallel prefix tree functor parameter. It is particularly
useful in applications that require high speed and varying width multiplication,
such as digital signal processing.

The parameters of the
[CompressionTreeMultiplier](https://intel.github.io/rohd-hcl/rohd_hcl/CompressionTreeMultiplier-class.html)
are:

- Two input terms `a` and `b` which can be different widths.
- The radix used for Booth encoding (2, 4, 8, and 16 are currently supported).
- `use42Compressors` opts into 4:2 compressors in the compression tree; it
  defaults to `false` to preserve the existing tree.
- `seGen` parameter: the type of `PartialProductSignExtension` functor to use
  which has derived classes for different styles of sign extension. In some
  cases this adds an extra row to hold a sign bit (default
  `CompactRectSignExtension` does not).  See [Sign Extension
  Options](./multiplier_components.md#sign-extension-option).
- Signed or unsigned operands:
  - `signedMultiplicand` parameter: whether the multiplicand (first arg) should
    be treated as signed (twos' complement) or unsigned.
  - `signedMultiplier` parameter: whether the multiplier (second arg) should be
    treated as signed (twos' complement) or unsigned.
- Construct a static or runtime `StaticOrRuntimeParameter` for each option.
- An optional `clk`, as well as `enable` and `reset` that are used to add a
  pipestage in the `ColumnCompressor` to allow for pipelined operation, making
  the multiplier operate in 2 cycles.

Here is an example of use of the `CompressionTreeMultiplier` with one signed
input:

```dart
    const widthA = 6;
    const widthB = 9;
    const radix = 8;
    final a = Logic(name: 'a', width: widthA);
    final b = Logic(name: 'b', width: widthB);

    a.put(15);
    b.put(3);

    final multiplier =
        CompressionTreeMultiplier(a, b, radix: radix,
            signedMultiplicand: StaticOrRuntimeParameter.staticValue(value: true));

    final product = multiplier.product;

    print('${product.value.toBigInt()}');
```

## Compression Tree Multiply Accumulate

A compression tree multiply-accumulate is similar to a compression tree
multiplier, but it inserts an additional addend into the compression tree to
allow for accumulation into this third input.

The additional parameters of the
[CompressionTreeMultiplyAccumulate](https://intel.github.io/rohd-hcl/rohd_hcl/CompressionTreeMultiplyAccumulate-class.html)
over the [CompressionTreeMultiplier](#compression-tree-multiplier) are:

- The accumulate input term `c` which must have width as sum of the two operand
  widths + 1.
- `signedAddend` selects signed or unsigned interpretation of the addend. Supply
  a `StaticOrRuntimeParameter` for a static or runtime choice.
- An optional `clk`, as well as `enable` and `reset` that are used to add a
  pipestage in the `ColumnCompressor` to allow for pipelined operation.

The default output width is the sum of the operand widths plus one to
accommodate the additional accumulate term.

`CompressionTreeMultiplyAccumulate` and `CompressionTreeDotProduct` also accept
`use42Compressors`. All three compression-tree arithmetic units accept
`delayConfig` for technology-specific input-to-output delay estimates. See
[Compression Tree](multiplier_components.md#compression-tree) for details.

Here is an example of using the `CompressionTreeMultiplyAccumulate` with all
inputs as signed:

```dart
    const widthA = 6;
    const widthB = 9;
    const radix = 8;
    final a = Logic(name: 'a', width: widthA);
    final b = Logic(name: 'b', width: widthB);
    final c = Logic(name: 'c', width: widthA + widthB + 1);

    a.put(-15);
    b.put(3);
    c.put(-5);


    final signed = StaticOrRuntimeParameter.staticValue(value: true);
    final multiplier = CompressionTreeMultiplyAccumulate(a, b, c, radix: radix,
        signedMultiplicand: signed, signedMultiplier: signed, signedAddend: signed);

    final accumulate = multiplier.accumulate;

    print('${accumulate.value.toBigInt().toSigned(widthA + widthB + 1)}');
```

## Generic Multiply-Accumulate

`GenericMultiplyAccumulate` composes a selected multiplier generator with a
separately selected adder generator. Unlike the fused compression-tree MAC, this
provides flexibility to use a native, compression-tree, or custom multiplier
strategy, at the cost of a separate multiplication and addition path. It also
supports an addend `c` wider than the product without discarding its upper bits
internally.

The optional `outputWidth` sets the `accumulate` output width. It defaults to
`a.width + b.width + 1`; narrower outputs keep the low bits, while wider outputs
extend according to the result signedness. Select a width sufficient for the
desired range, especially when `c` is wider than the product.
`multiplierIdentity` and `adderIdentity` should be supplied when custom
generators need distinct automatic HDL definition names.

```dart
final mac = GenericMultiplyAccumulate(
  a,
  b,
  c,
  NativeMultiplier.new,
  signedMultiplicand: StaticOrRuntimeParameter.staticValue(value: true),
  signedMultiplier: StaticOrRuntimeParameter.staticValue(value: true),
  signedAddend: StaticOrRuntimeParameter.staticValue(value: true),
  outputWidth: 24,
);
```

## Dot Product

ROHD-HCL provides `CompressionTreeDotProduct` and `GeneralDotProduct`.
`CompressionTreeDotProduct` combines every multiply's partial products into one
column-compression tree and requires equal multiplicand and multiplier widths.
`GeneralDotProduct` instantiates a selected multiplier per lane and uses a
balanced `ReductionTree` for lossless accumulation.

Both components accept two equal-length `List<Logic>` operand vectors. Every
multiplicand must have one common width and every multiplier must have one
common width. The two common widths may differ when using `GeneralDotProduct`
with a multiplier generator that supports mixed widths, such as
`CompressionTreeMultiplier`. `CompressionTreeDotProduct` retains its equal-width
requirement because its fused partial-product matrix assumes a common lane
geometry.

Signedness for each operand vector uses a `StaticOrRuntimeParameter` holding a
static `bool` or runtime 1-bit `Logic`. Static values are passed to child
multipliers as static configuration; runtime values are passed as internal
module inputs. The accumulated output widens by one bit at each reduction level
as required to preserve the lossless sum.

Here is an example use of `DotProduct` for a simple depth-2 dot-product
computation.

```dart
    const width = 4;
    final multiplicands = [Logic(width: width), Logic(width: width)];
    final multipliers = [Logic(width: width), Logic(width: width)];

    final multiplicandValues = [4, 8];
    final multiplierValues = [2, 3];

    for (var i = 0; i < multiplicands.length; i++) {
      multiplicands[i].put(multiplicandValues[i]);
      multipliers[i].put(multiplierValues[i]);
    }
    final dotProduct = GeneralDotProduct(multiplicands, multipliers);

    final dotValue = dotProduct.product;
    // Should be 4*2 + 8*3 = 32
```
