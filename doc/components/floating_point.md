# Floating-Point Components

Floating-point operations require meticulous precision, and have standards like
[IEEE-754](<https://standards.ieee.org/ieee/754/6210/>) which govern them.  To
support floating-point components, we have created a parallel to
[Logic](https://intel.github.io/rohd/rohd/Logic-class.html)/[LogicValue](https://intel.github.io/rohd/rohd/LogicValue-class.html)
which are part of [ROHD](<https://intel.github.io/rohd-website/>). Here,
[FloatingPoint](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint-class.html)
is the [Logic](https://intel.github.io/rohd/rohd/Logic-class.html) wire in a
component that carries
[FloatingPointValue](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointValue-class.html)
literal values, a subclass of
[LogicValue](https://intel.github.io/rohd/rohd/LogicValue-class.html). An
important distinction is that these classes are parameterized to create
arbitrary size floating-point values.

## FloatingPointValue

The
[FloatingPointValue](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointValue-class.html)
class comprises the sign, exponent, and mantissa
[LogicValue](https://intel.github.io/rohd/rohd/LogicValue-class.html)s that
represent a floating-point number.
[FloatingPointValue](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointValue-class.html)s
can be converted to and from Dart native
[Double](https://api.dart.dev/stable/3.6.0/dart-core/double-class.html)s, as
well as constructed from integer and string representations of their fields.
They can be operated on (+, -, *, /) and compared. This is useful for helping
validate
[FloatingPoint](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint-class.html)
logic components.

In an IEEE-style implicit-J-bit format, a finite normal value has a
significand of `1 + fraction` scaled by `2^(exponent - bias)`. A subnormal
has a zero exponent field, a nonzero fraction, and no implicit leading one.
Its fraction is scaled by `2^(1 - bias)`, the same scale used for the
smallest normal exponent.

Conversions from the native `double` are supported, both in rounded and
unrounded forms.  This is quite useful in testing narrower width floating point
components leveraging the `double` native operations for validation.

Appropriate string representations, comparison operations, and operators are
available.  The usefulness of
[FloatingPointValue](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointValue-class.html)
is in the testing of
[FloatingPoint](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint-class.html)
components, where we can leverage the abstraction of a floating-point value type
to drive and compare floating-point values operated upon by floating-point
components.

A `FloatingPointValue` can be converted to a constant `FloatingPoint` signal
with `toLogic()`. `FloatingPoint` signals support direct `+`, `-`, unary `-`,
and `*` operators as well as `add`, `subtract`, and `multiply` methods. The
named arithmetic methods optionally select a `FloatingPointRoundingMode` and
default to round-nearest-even. Comparisons use `eq`, `neq`, `lt`, `lte`, `gt`,
and `gte`; `>` and `>=` are also available as operators. ROHD reserves `<` and
`<=` for signal assignment, so they cannot be comparison operators.

The available rounding modes are `truncate`, `roundNearestEven`,
`roundNearestTiesAway`, `roundTowardsZero`, `roundTowardsInfinity`, and
`roundTowardsNegativeInfinity`. `truncate` and `roundTowardsZero` have the same
finite-result behavior.

Finite values can be converted exactly between fixed-point and floating-point
representations with `FixedPointValue.toFloatingPointValue()` and
`FloatingPointValue.toFixedPointValue()`. These conversions are independent of
host `double` precision.

### Typed transport and optional pipeline stages

The shared `swap` and `condFlop` utilities preserve floating-point subtypes,
fixed-point formats, and structured or typed-array payloads. For example, `final
FloatingPoint32 registered = condFlop(clk, sample);` retains the floating-point
fields without a cast. With a null clock, `condFlop` returns the original signal
without adding latency. Enable and reset behavior are unchanged. When
registering a scalar constant, use `condFlop<Logic>(clk, Const(...))` to request
a driveable signal rather than an immutable constant output.

Floating-point swap/sort modules independently preserve payload and metadata
types as `FloatingPointSwap<FpType, MetaType>`,
`FloatingPointConditionalSwap<FpType, MetaType>`, `FloatingPointSort<FpType,
MetaType>`, and `FloatingPointSortByExp<FpType, MetaType>`. Optional metadata
outputs have type `MetaType?`; fields are accessible without casting. Structured
and typed-array metadata use typed muxes and must have matching recursive
layouts, enum mappings, and value codecs. The swap/sort modules and the
`FloatingPointUtilities.sort` and `sortByExp` functions require matching
floating-point operand formats.
Compatible floating-point constants are supported as operands.

```dart
final sorter = FloatingPointSort(a, b, metaA: packetA, metaB: packetB);
final Packet firstMetadata = sorter.outMetaA!;
```

Calls with inferred type arguments remain supported. Explicit old
`FloatingPointSort<FloatingPoint32>` annotations must now supply the metadata
type, for example `FloatingPointSort<FloatingPoint32, Packet>`. Use `Logic` as
the metadata type for scalar constants so outputs are driveable; with no
metadata, optional outputs remain absent.
Structured constant metadata with driveable clones retains its type when
widened to `Logic`.

The single-path and dual-path adders and the simple multiplier retain propagated
NaNs as floating-point payloads through their optional pipeline stage, rather
than transporting sign and mantissa as unrelated signals. Final NaN selection
also uses a whole-payload typed mux. NaN payload selection, quieting,
reset/enable behavior, exception flags, and latency are unchanged. Square-root
selection also keeps fixed-point intermediates typed while leaving the
underlying shifts and digit-recurrence arithmetic bit-oriented. Exponent,
significand, rounding, and conversion calculations continue to operate on bits
where that is the algorithm's intended representation.

### Subnormals As Zero

Both for compatibility and for optimization we provide an option to flag
floating-point numbers to be treated as zero when they become subnormal.  On
input to a component, this is commonly known as Denormal-as-Zero (or DAZ).  On
output from a component this is commonly known as Flush-to-Zero (FTZ).  By
setting the boolean on the input `FloatingPoint` called `subNormalAsZero` you
indicate DAZ for components that support this mode (our floating-point adders,
currently).  By setting the same flag on the output `FloatingPoint`, you
indicate FTZ.

### Explicit J-Bit

In intermediate floating-point computations, it may be necessary to avoid
normalization and simply store the current mantissa without shifting it left to
move its leading 1 into the implicit j-bit location (no zeros before) and adjust
the exponent.  We allow this by representing the j-bit explicitly in the
mantissa as a leading '1', even when the floating-point is 'normal', or has a
positive exponent field.  Typically, only sub-normals can have the leading j-bit
stored in the mantissa.  While, in general, this can create a loss in accuracy,
in some specific cases we can leverage avoiding normalization without loss of
accuracy if we tailor our components to carry more precision and save the
latency of normalization.

Our `FloatingPointAdderSinglePath` and `FloatingPointConverter` modules
currently support operations with either input or output explicit j-bit
representations.

`FloatingPointAdderSinglePath` can be specified to produce an explicit j-bit output by providing an output of that type.  If an output is not provided, then the adder will produce an output of implicit-j-type unless both inputs are explicit-jbit.  

Explicit J-bit computations are enabled by an `explicitJBit` constructor flag
for `FloatingPoint` as well as `FloatingPointValue`. An explicit-J-bit NaN must
also have at least one payload bit beyond its J bit; a one-bit explicit mantissa
cannot represent a quiet NaN.

### Floating Point Constants

The various IEEE constants representing corner cases of the field of
floating-point values for a given size of
[FloatingPointValue](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointValue-class.html):
infinities, zeros, limits for normal (e.g. mantissa in the range of $[1,2)$) and
sub-normal numbers (zero exponent, and mantissa <1).

For any basic arbitrary width `FloatingPointValue` ROHD-HCL supports the
following constants in that format.

- `negativeInfinity`: smallest possible number
- `positiveInfinity`: Largest possible number: all 1s in the exponent, all 0s in
  the mantissa
- `negativeZero`: The number zero, negative form
- `positiveZero`: The number zero, positive form
- `smallestPositiveSubnormal`: Smallest nonzero positive value; exponent
  field zero, only the least significant fraction bit set
- `largestPositiveSubnormal`: Largest positive subnormal; exponent field
  zero, all fraction bits set
- `smallestPositiveNormal`: Smallest positive normal value; exponent field
  one and fraction zero
- `largestLessThanOne`: Largest number smaller than one
- `one`: The number one
- `smallestLargerThanOne`: Smallest number greater than one
- `largestNormal`: Largest positive number, most positive exponent, full
  mantissa
- `nan`: Quiet NaN; in the default implicit-J-bit format, the exponent is
  all ones and the most significant fraction bit is set

### Special subtypes

As 64-bit double-precision and 32-bit single-precision floating-point types are
most common, we have
[FloatingPoint32Value](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint32Value-class.html)
and
[FloatingPoint64Value](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint64Value-class.html)
subclasses with direct converters from Dart native
[Double](https://api.dart.dev/stable/3.6.0/dart-core/double-class.html).

Other special widths of floating-point values supported are:

- [FloatingPoint16Value](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint16Value-class.html)
- [FloatingPoint8E4M3Value](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint8E4M3Value-class.html)
- [FloatingPoint8E5M2Value](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint8E5M2Value-class.html)
- [FloatingPointBF16Value](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointBF16Value-class.html)
- [FloatingPointTF32Value](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointTF32Value-class.html)

Finally, we have a [random value
constructor](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointValuePopulator/random.html)
generator for testing purposes, generating valid
[FloatingPointValue](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointValue-class.html)
types, optionally constrained to normal range (mantissa in $[1, 2)$).

### Populators

A `FloatingPointValuePopulator` is similar to a builder design pattern that
helps populate the components of a `FloatingPointValue` predictably across
different special subtypes. The general pattern is to call the `populator`
static function on a `FloatingPointValue` (or special subtype), then
subsequently call one of the population methods on the provided populator to
receive a completed object. Some examples are shown below:

```dart
// a [FloatingPointBF16Value] with a value representing the selected constant
FloatingPointBF16Value.populator()
    .ofConstant(FloatingPointConstants.smallestLargerThanOne);

// a custom exponent and mantissa width for a non-special-subtype
FloatingPointValue.populator(exponentWidth: 5, mantissaWidth: 6)
    .ofDouble(1.23);
```

Included in the `FloatingPointValuePopulator` is a `random()` floating-point
value generator that can generate `FloatingPointValue`s in a constrained range
such as

$$lowerBoundFPV < generatedFPV <= upperBoundFPV$$

or

$$lowerBoundFPV <= generatedFPV < upperBoundFPV$$

or any other variants of $<$, $<=$, $>$, and $>=$. Use `genNormal` and
`genSubNormal` to constrain generation to normal or subnormal values,
respectively. An example of its use is

```dart
const exponentWidth = 4;
const mantissaWidth = 4;
FloatingPointValuePopulator populator() => FloatingPointValue.populator(
        exponentWidth: exponentWidth, mantissaWidth: mantissaWidth);

final lt = populator().ofBinaryStrings('0', '1100', '0001');
final gt = populator().ofBinaryStrings('0', '1011', '1111');
final expected = populator().ofBinaryStrings('0', '1100', '0000');
final fpv = populator().random(Random(), lt: lt, gt: gt);
```

This example produces the single available `FloatingPointValue` available in the
range denoted by `expected`.

`FloatingPointValue` types also have a `clonePopulator` function which creates a
new `FloatingPointValuePopulator` with the same characteristics (e.g. mantissa
and exponent widths) to construct a similar `FloatingPointValue` as the
original.

## FloatingPoint

The
[FloatingPoint](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint-class.html)
type is a
[LogicStructure](https://intel.github.io/rohd/rohd/LogicStructure-class.html)
which comprises the [Logic](https://intel.github.io/rohd/rohd/Logic-class.html)
bits for the sign, exponent, and mantissa used in hardware floating-point.  This
type is provided to simplify and abstract the declaration and manipulation of
floating-point bits in hardware.  This type is parameterized like
[FloatingPointValue](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointValue-class.html),
for exponent and mantissa width.

Again, like
[FloatingPointValue](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointValue-class.html),
[FloatingPoint64](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint64-class.html)
and
[FloatingPoint32](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint32-class.html)
subclasses are provided as these are the most common floating-point number
types.

## Floating-point classification and comparison

`FloatingPointClassifier` reports the sign and whether the value is zero,
subnormal, normal, infinity, quiet NaN, or signaling NaN. Classification does
not flush subnormals even when they are configured as zero for arithmetic.

`FloatingPointComparator` reports less, equal, greater, and unordered results.
NaNs are unordered, signed zeros compare equal, and `subNormalAsZero` flushes
subnormal operands for comparison. The comparator requires matching operand
formats.

Both modules accept explicit-J-bit inputs when `alignExplicitJBit: true` is
specified. A shared leading-one detector and shift network canonicalizes
unnormalized inputs without losing precision; classification and comparison
then use the numerical value, including noncanonical zero and infinity
encodings. Comparison applies `subNormalAsZero` after canonicalization. The
option defaults to false, rejecting explicit-J inputs and generating no
alignment logic for implicit-J inputs. Alignment requires at least two
exponent bits so that canonical normal values can be represented.

## FloatingPointAdder

- [FloatingPointAdderSinglePath](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointAdderSinglePath-class.html)
  supports implicit and explicit J-bit inputs and outputs. `adderGen` selects
  the internal adder and `widthGen` partitions the internal compound adder.
- [FloatingPointAdderDualPath](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointAdderDualPath-class.html)
  uses the Seidel-Even architecture to reduce latency. The near path
  handles effective subtraction when the stored exponents differ by zero or
  one; the far path handles the other cases. Inputs and output must use an
  implicit J bit and at least three exponent bits.

Both produce `sum` and `status` and default to
`FloatingPointRoundingMode.roundNearestEven`. Supplying `clk` adds a pipeline
stage with optional `reset` and `enable`.

## Floating-Point Status

The adders, multiplier, converter, and square root expose a typed
`FloatingPointStatus` output named `status`. Its fields are `invalid`,
`divideByZero`, `overflow`, `underflow`, and `inexact`. Underflow indicates a
tiny result that is inexact after rounding. Consult each operation's contract
for supported formats, rounding, and pipeline timing.

## FloatingPointSqrt

The
[FloatingPointSqrtSimple](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointSqrtSimple-class.html)
component computes a square root with the selected `FloatingPointRoundingMode`.
It accepts normal and subnormal inputs, produces correctly rounded normal or
subnormal outputs, and supports both odd and even mantissa widths. It also
handles the floating-point special values defined by the input format. The
component currently requires the implicit-J-bit representation; explicit-J-bit
inputs are not supported. Its rounding mode defaults to
`FloatingPointRoundingMode.roundNearestEven`. It is not optimized for circuit
performance, but provides the key functional behavior of floating-point square
root using the logical
[FloatingPoint](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint-class.html)
and literal
[FloatingPointValue](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointValue-class.html)
type abstractions.

## FloatingPointMultiplier

[FloatingPointMultiplierSimple](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointMultiplierSimple-class.html)
multiplies two
[FloatingPoint](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPoint-class.html)
operands with matching exponent and mantissa widths. The `product` uses the
first operand's format unless you supply `outProduct` to select a different
format. Subnormals are supported; the multiplier rejects denormal-as-zero
(DAZ) inputs and flush-to-zero (FTZ) outputs.

`roundingMode` applies whenever the exact finite product is not representable
in the output format. This includes same-width normal products that lose
significand bits and tiny products that shift into the subnormal range or
round to zero. On finite overflow, the mode and sign select infinity or the
largest finite magnitude. Formats without infinity use the largest finite
magnitude.

The **constructor** defaults to `FloatingPointRoundingMode.truncate`
(toward zero, without incrementing the retained significand).
`FloatingPoint.multiply()` and the `*` operator default to round-to-nearest-even.

For example, with three exponent bits and three fraction bits, squaring
the largest positive subnormal (`7/32`) gives an exact product of `49/1024`.
With the same output format, `truncate` returns `1/32` and `roundNearestEven`
returns `2/32`. Both set `status.underflow` and `status.inexact`: the rounded
results are tiny and neither is exact.

`multGen` selects the significand multiplier (`NativeMultiplier.new` by
default), and `priorityGen` selects the leading-one detector
(`RecursiveModulePriorityEncoder.new` by default). Supplying `clk` adds a
pipeline stage with optional `reset` and `enable`.

## FloatingPointConverter

[FloatingPointConverter](https://intel.github.io/rohd-hcl/rohd_hcl/FloatingPointConverter-class.html)
translates arbitrary-width floating-point
logic structures from one size to another, including handling subnormals and
infinities. Its `roundingMode` selects how discarded precision and finite
overflow are rounded, defaulting to
`FloatingPointRoundingMode.roundNearestEven`. The converter rejects a source
configured for denormal-as-zero (DAZ) or a destination configured for
flush-to-zero (FTZ).

For unnormalized explicit-J inputs, `alignExplicitJBit: true` enables the
same canonicalization used by the classifier and comparator. It reuses the
converter's rounding and exponent conversion for other precisions; its
`priorityGen` also selects the canonicalizer's leading-one detector. The
default converter behavior is unchanged. This opt-in path requires IEEE
infinity and signaling-NaN encodings and at least two exponent bits for the
source; an explicit-J
destination must also have those special values and at least one fraction
bit.

Here is an example using the converter to translate from 32-bit single-precision
floating point to 16-bit brain (bfloat16) floating-point format.

```dart
final fp32 = FloatingPoint32();
final bf16 = FloatingPointBF16();
FloatingPointConverter(fp32, bf16);

final one = FloatingPoint32Value.populator()
    .ofConstant(FloatingPointConstants.one);
fp32.put(one);
expect(bf16.floatingPointValue.toDouble(), equals(1.0));
```

## Wider Outputs

`FloatingPointAdderSinglePath` accepts a wider mantissa through `outSum`,
but its output exponent width must match the input exponent width.
`FloatingPointMultiplierSimple` accepts wider or narrower exponent and
mantissa fields through `outProduct`. Rounding follows the chosen product
format, not the widths of the inputs.
