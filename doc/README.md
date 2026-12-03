
# ROHD-HCL Component Guide and Index

This index groups the library's components by category and links to their
documentation. Some APIs are experimental, simulation-only, or retained for
compatibility; the linked documentation describes their status and limitations.
This is the lasting usage entry point, organized by functionality rather than
PR numbers or merge order. Ideas for further development are listed separately
below; contribution workflow is in [CONTRIBUTING.md](../CONTRIBUTING.md).

Some in-development items will have opened issues, as well. Feel free to create
a pull request or file issues to add more ideas to this list. If you plan to
develop and contribute a component, please be sure to open an issue so that
there are not multiple people working on the same thing. Make sure to check if
someone else has an open issue for a certain component before starting.

Applications should import the package barrel rather than `lib/src` paths:

```dart
import 'package:rohd_hcl/rohd_hcl.dart';
```

- [Static or Runtime Parameters](./static_or_runtime_parameters.md)
- [Utilities and Building Blocks](./utilities.md)
- [Payload Schemas and Typed Boundaries](./components/payload_schemas.md)

## Choosing and composing components

Choose the operation first, then its timing, storage, and transport boundary.
The same arithmetic or storage core can serve different interfaces without
duplicating its algorithm.

| Need | Start with |
| --- | --- |
| Move from fixed timing to elastic, credited, or tagged processing | [Building a dataflow pipeline](./components/dataflow.md) |
| Arithmetic, rounding, saturation, or representation conversion | [Arithmetic](#arithmetic) |
| Binary transforms, field operations, recurrence, or test sequences | [Binary math](#binary-math) |
| Bit selection, population count, encoding, or routing | [Bit operations](#bit-operations) and [encodings](#encodings) |
| Direct actions or an independently paced stream | [Protocol composition](./components/protocol_composition.md#choosing-a-boundary) |
| Storage with a particular latency, mask, collision, or reset contract | [Memory](#memory) |
| Clock enables or a genuine clock-domain crossing | [Clocking](#clocking) |

Choose a [ready/valid contract](./components/ready_valid.md#interfaces-and-handshaking)
that describes both endpoints. Keep caller-owned signals at component
boundaries, and distinguish synthesizable implementations from simulation-only
models. Capability metadata does not by itself prove timing closure, freedom
from handshake loops, or CDC safety.

## Source Layout

Sources under `lib/src` are organized by the component's primary function. Each
category has a barrel file that exports its components directly or through
subcategory barrels. The package barrel exports every category barrel.
The website's API documentation groups these barrels into documentation-only
family indexes and lists the separate generic migration entry points together.
Family index pages are not public import paths; applications should continue
to use the package barrel and the documented migration imports. The website
build uses `tool/gh_actions/generate_documentation.sh`; plain `dart doc` does
not generate the family indexes.

| Category | Barrel | Subcategories |
| --- | --- | --- |
| [Arithmetic](#arithmetic) | [`arithmetic.dart`](../lib/src/arithmetic/arithmetic.dart) | `accumulation`, `addition`, `conversion`, `division_and_roots`, `finite_field`, `floating_point`, `multiplication`, `multiply_accumulate`, `normalization`, `prefix_networks`, `signals`, `values` |
| [Binary math](#binary-math) | [`binary_math.dart`](../lib/src/binary_math/binary_math.dart) | `algebra`, `prbs`, `recurrence` |
| [Bit operations](#bit-operations) | [`bit_operations.dart`](../lib/src/bit_operations/bit_operations.dart) | `population_count`, `search`, `selection`, `shifting` |
| [Clocking](#clocking) | [`clocking.dart`](../lib/src/clocking/clocking.dart) | `cdc`, `event_detection`, `gating`, `generation` |
| [Dataflow](#dataflow) | [`dataflow.dart`](../lib/src/dataflow/dataflow.dart) | `layout`, `ordering`, `reduction`, `selection`, `serialization` |
| [Encodings](#encodings) | [`encodings.dart`](../lib/src/encodings/encodings.dart) | `gray`, `one_hot`, `priority`, `thermometer` |
| [Error control](#error-control) | [`error_control.dart`](../lib/src/error_control/error_control.dart) | `protection` |
| [Flow control](#flow-control) | [`flow_control.dart`](../lib/src/flow_control/flow_control.dart) | `arbitration`, `attachments`, `control`, `credit`, `ready_valid`, `storage`, `tagged` |
| [Inference](./components/inference.md) | [`inference.dart`](../lib/src/inference/inference.dart) | Flat source layout; catalog groups are described in the inference guide |
| [Interfaces](#interfaces) | [`interfaces.dart`](../lib/src/interfaces/interfaces.dart) | `amba` (`amba4`, `amba5`, `endpoints`), `spi` (`endpoints`) |
| [Memory](#memory) | [`memories.dart`](../lib/src/memory/memories.dart) | `access`, `allocation`, `associative`, `behavioral`, `cache`, `contracts`, `csr`, `miss_status`, `replacement`, `sequential`, `state`, `storage`, `tagged_state` |
| [Models](#models) | [`models.dart`](../lib/src/models/models.dart) | `amba`, `memory`, `ready_valid_bfm`, `spi_bfm` |

The configurator tags each configurable component by category and subcategory,
and the confapp sidebar groups components accordingly. The inference catalog
also exposes shared runtime narrowing and systolic transpose blocks whose
sources remain in arithmetic and dataflow.

Confapp includes inference, compute, binary-math, recurrence, and fixed-latency
configurators as well as the existing catalog. Its generic ready/valid
fixed-latency entry wraps a delay-line example, not an arbitrary user-supplied
core. In binary-math controls, matrix rows are comma-separated binary strings
with output or state bit zero first; polynomials, field constants, offsets,
and seeds are hexadecimal, and tap indices are zero-based decimal integers.
PRBS configurations can use a standard or a custom polynomial.

Expand **Inference** in the sidebar for attention, tensor movement and layout,
local storage, and numeric processing. See the
[inference configurator guide](./components/inference.md#configurator)
for scheduling boundaries and typed tensor controls.

Compression-tree multiplier, MAC, and dot-product controls optionally accept
custom delay tables. Enter comma-separated nonnegative delays in input order,
one entry per input for each output; use `x` for disconnected 4:2 `cout`
paths. The default 4:2 table in the editor is derived from two 3:2 stages.
Leave custom tables disabled to retain the built-in timing heuristics.

## Components

### Arithmetic

- **Accumulation:** [unsigned accumulator](./components/arithmetic_primitives.md#accumulator),
  [sums](./components/summation.md#sum),
  [counters](./components/summation.md#counter), and
  [gated counters](./components/summation.md#gated-counter).
- **Addition and subtraction:**
  - [Ripple carry adder](./components/adder.md#ripple-carry-adder).
  - [Parallel prefix adder](./components/adder.md#parallel-prefix-adder).
  - [Compound adder](./components/adder.md#compound-adder) and
    [carry-select ones' complement compound adder](./components/adder.md#carry-select-ones-complement-compound-adder).
  - [Native adder](./components/adder.md#native-adder).
  - [Ones' complement adder/subtractor](./components/adder.md#ones-complement-adder-subtractor)
    and [sign-magnitude adder](./components/adder.md#sign-magnitude-adder).
- **Multiplication and accumulation:**
  - [Carry-save multiplier](./components/multiplier.md#carry-save-multiplier).
  - [Valid-only multiplication](./components/multiplier.md#valid-only-carry-save-multiplier).
  - [Compression-tree multiplier](./components/multiplier.md#compression-tree-multiplier).
  - [Compression-tree multiply-accumulate](./components/multiplier.md#compression-tree-multiply-accumulate)
    and [generic multiply-accumulate](./components/multiplier.md#generic-multiply-accumulate).
  - [Dot product](./components/multiplier.md#dot-product).
  - [Booth encoding and compression building blocks](./components/multiplier_components.md).
- **Division and roots:** [integer divider](./components/divider.md),
  [direct and ready/valid divider wrappers](./components/divider.md#choosing-a-control-interface),
  [ceil division and logarithm](./components/arithmetic_primitives.md#division-and-logarithms),
  [fixed-point square root](./components/fixed_point.md#fixedpointsqrt), and
  [floating-point square root](./components/floating_point.md#floatingpointsqrt).
- **Rounding and normalization:** [numeric narrowing](./components/arithmetic_primitives.md#numeric-narrowing),
  [absolute value](./components/arithmetic_primitives.md#absolute-value)
  and [leading digit and zero anticipation](./components/leading_digit_anticipate.md).
- **Prefix networks:** [prefix operations and typed networks](./components/parallel_prefix_operations.md)
  for operations such as priority finding, bitwise scans, incrementing, and
  decrementing.
- **Floating point:** [values and formats](./components/floating_point.md#floatingpointvalue),
  [adders](./components/floating_point.md#floatingpointadder),
  [multiplier](./components/floating_point.md#floatingpointmultiplier),
  [converter](./components/floating_point.md#floatingpointconverter), and
  [classification and comparison](./components/floating_point.md#floating-point-classification-and-comparison),
  [status](./components/floating_point.md#floating-point-status).
- **Fixed point:** [values, signals and arithmetic](./components/fixed_point.md),
  [fixed-to-float](./components/fixed_point.md#fixedtofloat), and
  [float-to-fixed](./components/fixed_point.md#floattofixed).
- **Other primitives:** [unsigned arithmetic with overflow](./components/arithmetic_primitives.md#arithmetic-with-overflow)
  and [circular pointer](./components/arithmetic_primitives.md#circular-pointer).

### Binary math

- [Binary algebra and finite fields](./components/binary_math.md#algebra-and-finite-fields).
- [Recurrences, LFSRs, and signatures](./components/binary_math.md#recurrences-and-signatures).
- [PRBS generation and checking](./components/binary_math.md#prbs-generation-and-checking).

### Bit operations

- **Population count:** [count zeros or ones](./components/count.md) and
  [bitwise population count](./components/bit_operations.md#bitwise-population-count).
- **Search:** [find bits](./components/find.md),
  [find patterns](./components/find_pattern.md), and
  [leading and trailing zeros](./components/bit_operations.md#leading-and-trailing-zeros).
- **Prefix selection:** [first-match prefix](./components/bit_operations.md#first-match-prefix).
- **Selection:** [one-hot, priority, and bitwise multiplexers](./components/bit_operations.md#multiplexers)
  and sparse-to-dense boolean scatter, illustrated with
  [reduction trees](./components/reduction_tree.md).
- **Shifting and bit manipulation:** [rotate](./components/rotate.md),
  [signed shifter](./components/shifter.md), and
  [padding and bit replacement](./components/bit_operations.md#padding-and-bit-replacement).

### Clocking

- [Clock gating](./components/clock_gating.md) and [toggle gating](./components/toggle_gate.md).
- [Edge detection](./components/edge_detector.md).
- [Clock-domain synchronizer](./components/async_fifo.md#synchronizer-module).
- [Divided-rate clock enable](./components/clock_gating.md#clock-enable-divider).

### Dataflow

- [Building a dataflow pipeline](./components/dataflow.md): choose fixed
  timing, elastic stages, credited links, or tagged processing.
- [Bitonic sort](./components/sort.md#bitonic-sort).
- [Reduction trees](./components/reduction_tree.md).
- [Extrema selection](./components/extrema.md).
- [Serialization and deserialization](./components/serialization.md) convert
  between wider arrays and narrower streams.
- [Layout and framing](./components/layout.md): lane packing, permutation and
  interleaving, lane compaction, counted-lane windows, frame packing,
  fragmentation, and reassembly, as scheduled engines with ready/valid shells.
- [Minimum and second minimum](./components/layout.md#selection).

### Encodings

- [One-hot codecs](./components/onehot.md).
- [Binary/Gray conversion](./components/binary_gray.md).
- [Thermometer conversion](./components/binary_gray.md#thermometer-conversion).
- [Parallel-prefix and recursive priority encoders](./components/priority_encoder.md).

### Error control

- [Error-correcting codes](./components/ecc.md).
- [Parity transmitter and receiver](./components/parity.md).

### Flow control

- **Arbitration:** [priority and round-robin arbiters](./components/arbiter.md).
- **FIFO storage:** [synchronous FIFO](./components/fifo.md),
  [asynchronous FIFO](./components/async_fifo.md), and
  [multi-channel shared-storage queue](./components/shared_storage_queue.md).
- **Ready/valid:** [interfaces and handshaking](./components/ready_valid.md#interfaces-and-handshaking),
  [elastic buffers and pipelines](./components/ready_valid.md#elastic-buffers),
  [queue](./components/ready_valid.md#readyvalidqueue),
  [quiescing and recovery](./components/ready_valid.md#quiescing-and-recovery), and
  [legacy FIFO](./components/ready_valid.md#legacy-readyvalidfifo).
- **Composition:** [protocol-neutral cores](./components/protocol_composition.md#transport-cores-and-their-shells)
  and [directional attachments](./components/protocol_composition.md#directional-attachments)
  for ready/valid and credit boundaries.
- **Tagged flow:** [allocation, matching, completion and retirement, scheduling, memory
  ordering, recovery, and tagged state](./components/tagged_flow.md) for
  operations that are in flight together, with examples of
  [joining reordered branches](./components/tagged_flow.md#joining-independently-reordered-branches),
  [global retirement](./components/tagged_flow.md#example-in-order-replies-from-variable-latency-workers),
  and [per-client retirement](./components/tagged_flow.md#example-order-replies-within-each-client),
  plus a list of
  [cores and shells](./components/tagged_flow.md#cores-and-shells).
- **Credit transport:** [capacity accounting, routing, adapters, and CDC](./components/credit.md),
  including a [credited link between ready/valid stages](./components/credit.md#example-a-credited-link-between-elastic-stages)
  and [independent streams on a shared link](./components/credit.md#example-two-independent-streams-on-one-link).
  The [LTI BFM](./components/amba/lti.md#validation) models credit-based traffic.

### Inference

- [Attention, tensor movement, storage, and layout](./components/inference.md).

### Interfaces

- **AMBA:** [AXI, AXI-Lite, ACE, and AXI-S](./components/amba/axi.md),
  [LTI](./components/amba/lti.md), and [APB](./components/amba/apb.md).
- **SPI:** [interface](./components/standard_interfaces.md#spi) and
  [main and subordinate endpoints](./components/spi_gaskets.md).
- [Interface registration helpers](./components/standard_interfaces.md#module-registration-helpers).

### Memory

- **Storage:** [register files and masked ports](./components/memory.md),
  [synchronous and banked memories](./components/memory.md#synchronous-memories),
  [memory access composition](./components/memory.md#memory-access-composition),
  [index allocation](./components/memory.md#index-allocation),
  [sequential windows](./components/memory.md#sequential-windows),
  [array factories and inferred SRAM](./components/memory.md#shared-array-factories-and-sram),
  and [shift registers](./components/shift_register.md).
- **Associative:** [parallel associative memory and legacy CAM](./components/associative_memory.md),
  [scheduled scan and invalidation cores](./components/associative_memory.md#scheduled-scan-and-invalidation-cores),
  including [matching and selection](./components/associative_memory.md#matching-and-selection-without-storage)
  and [legacy CAM migration](./components/associative_memory.md#migrating-from-legacy-cam).
- **Tagged and shared state:** [direct-indexed tables, miss coalescing, and
  reference-counted entries](./components/tagged_flow.md#state).
- **Cache:** [cache organization and RTL components](./components/associative_memory.md#cache-organization-examples),
  [transaction contracts, scheduling, and adapters](./components/associative_memory.md#transactional-cache-composition-contracts),
  the [concurrent behavioral cache](./components/associative_memory.md#concurrent-behavioral-cache),
  and its [serialized timing](./components/associative_memory.md#serialized-timing),
  which matches `SerializedCache` cycle for cycle. Cache-specific APIs are
  experimental.
- **Replacement:** [round-robin and tree pseudo-LRU policies](./components/associative_memory.md#replacement-policies).
- **Control/status registers:** [CSR definitions, blocks, and tops](./components/csr.md),
  including the [whole-top software implementation](./components/csr.md#whole-top-software-implementation).

### Models

- **Memory and behavioral models:** [memory models](./components/memory.md#memory-models),
  [behavioral model capability and SystemC](./components/behavioral_models.md),
  [choosing a backing with `MemoryConfigurationScope`](./components/behavioral_models.md#explicit-selection-versus-scoped-defaults), and
  [associative software reference](./components/associative_memory.md#clock-stepped-software-reference).
- **Bus functional models:** [AXI](./components/amba/axi.md#validation),
  [LTI](./components/amba/lti.md#validation), [APB](./components/amba/apb.md#apb-bfm),
  [ready/valid](./components/ready_valid_bfm.md), and [SPI](./components/spi_bfm.md).

## Ideas for Future Development

These are possible additions, not a roadmap. Start from an existing building
block and identify the contract that a new use case actually needs:

- Dataflow: credit shells for tag- or bundle-specific admission where
  capacity can be reserved explicitly. The [dataflow guide](./components/dataflow.md#how-complete-is-the-layer)
  explains why a generic pool credit is not enough for those boundaries.
- Arithmetic: logarithms beyond [`Log2Ceil`](./components/arithmetic_primitives.md#division-and-logarithms),
  wider or more general inverse-square-root implementations beyond the
  [fixed-point lookup approximations](./components/inference.md#choose-building-blocks),
  and binary-coded decimal (BCD).
- Bit operations: a component exposing the total number of pattern occurrences.
  [FindPattern](./components/find_pattern.md) already finds the first or nth
  occurrence, but does not expose its internal count.
- Encodings: programmable logic arrays (PLAs), 8b/10b line coding, and a
  dedicated Gray-coded counter built on the existing
  [binary and Gray conversions](./components/binary_gray.md).
- Error control: a configurable streaming CRC generator and checker on top
  of the [binary recurrence primitives](./components/binary_math.md).
  For interleaving, start with the existing [layout blocks](./components/layout.md#packing-and-permutation).
- Interconnect: coherent and non-coherent networks on chip, beyond standalone
  arbiters, switches, and [credit routing blocks](./components/credit.md#choosing-a-component).
- Interfaces and models: additional protocol interfaces or endpoints (for
  example AHB, UART, or PCIe), and CXL models.

## Adding a New Component

Follow the [contribution checklist](../CONTRIBUTING.md#adding-a-new-component)
and [component authoring guide](./Component.md). Keep usage documentation in
the topic guides linked above.

----------------

Copyright (C) 2023-2026 Intel Corporation SPDX-License-Identifier: BSD-3-Clause
