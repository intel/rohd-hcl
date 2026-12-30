
# ROHD-HCL Component Guide and Index

Use this index to find modules for a design and check their timing, interface,
and storage contracts. The guides distinguish synthesizable hardware from
simulation models. Import the package barrel rather than `lib/src` paths:

```dart
import 'package:rohd_hcl/rohd_hcl.dart';
```

- [Static or Runtime Parameters](./static_or_runtime_parameters.md)
- [Utilities and Building Blocks](./utilities.md)
- [How to Build a Great Component in ROHD](./Component.md)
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
| Lane layout, framing, or width conversion | [Dataflow](#dataflow) |
| Admit, buffer, schedule, or retire work | [Flow control](#flow-control) |
| Move tensor data or compose a numeric pipeline | [Inference](#inference) |
| Route traffic or connect protocol endpoints | [Interconnect](#interconnect) or [interfaces](#interfaces) |
| Storage with a particular latency, mask, collision, or reset contract | [Memory](#memory) |
| Clock enables or a genuine clock-domain crossing | [Clocking](#clocking) |

Choose a [ready/valid contract](./components/ready_valid.md#interfaces-and-handshaking)
that describes both endpoints. Keep caller-owned signals at component
boundaries, and distinguish synthesizable implementations from simulation-only
models. Capability metadata does not by itself prove timing closure, freedom
from handshake loops, or CDC safety.

For a role not listed here, search this directory by the operation and its
synonyms, not just the application name. Once a guide gives you a class name,
search for that exact name in `lib` and `test`. Check that it is exported
through the package barrel, then read the constructor and a usage example or
test for the timing, reset, and payload contract you need.

## Source Layout

The [component families overview](../README.md#component-families) summarizes
the contents and links to family guides and source barrels.
Sources under [`lib/src`](../lib/src) are organized by the component's primary function. Each
category has a barrel file that exports its components directly or through
subcategory barrels. The package barrel exports every category barrel.
The website's API documentation groups these barrels into documentation-only
family indexes and lists the separate generic migration entry points together.
Family index pages are not public import paths; applications should continue
to use the package barrel and the documented migration imports. The website
build uses `dart tool/generate_family_documentation.dart`; plain `dart doc` does
not generate the family indexes.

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

- [Error-control selection and typed status](./components/ecc.md), including
  [Hamming](./components/ecc.md#hamming), [Hsiao](./components/ecc.md#hsiao),
  [BCH](./components/ecc.md#bch),
  [Reed-Solomon](./components/ecc.md#reed-solomon),
  [CRC](./components/ecc.md#crc), and [LDPC](./components/ecc.md#ldpc-soft-reads).
- [Protocol-neutral codec engines and transport shells](./components/ecc.md#engines-and-transport).
- [Parity and grouped parity](./components/parity.md).
- [Protected synchronous memory](./components/memory.md#protected-synchronous-memory).

### Flow control

- **Arbitration:** [priority and round-robin arbiters](./components/arbiter.md).
- **FIFO storage:** [synchronous FIFO](./components/fifo.md),
  [asynchronous FIFO](./components/async_fifo.md), and
  [multi-channel shared-storage queue](./components/shared_storage_queue.md).
- **Ready/valid:** [interfaces and handshaking](./components/ready_valid.md#interfaces-and-handshaking),
  [elastic buffers and pipelines](./components/ready_valid.md#elastic-buffers),
  [routing and joining](./components/ready_valid.md#routing-and-joining), and
  [quiescing and recovery](./components/ready_valid.md#quiescing-and-recovery).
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

- [Attention, tensor movement, storage, and layout](./components/inference.md),
  with guidance on [direct actions versus ready/valid](./components/inference.md#choose-action-cores-or-protocol-adapters).

### Interconnect

- [Lightweight action fabrics](./components/interconnect.md#lightweight-action-fabrics)
- [Non-coherent request/response fabric](./components/interconnect.md#non-coherent-requestresponse-fabric)
  for address-mapped managers that may reorder tagged replies.
- [Ordered request/response router](./components/interconnect.md#ordered-requestresponse-router)
  for sharing a target that replies in accepted-request order.
- [Buffered virtual output queue switch](./components/interconnect.md#buffered-virtual-output-queue-switch)
- [Counted speedup switch](./components/interconnect.md#counted-speedup-switch)
- [XY mesh routers](./components/ready_valid.md#xy-mesh-routers)
- [Recoverable virtual-channel links](./components/ready_valid.md#recoverable-virtual-channel-links)
  for independent service across destinations under backpressure.

### Interfaces

- **AMBA:** [bus families, revisions, interfaces, and endpoints](./components/amba/README.md).
- **SPI:** [interface](./components/standard_interfaces.md#spi) and
  [main and subordinate endpoints](./components/spi_gaskets.md).
- [Interface registration helpers](./components/standard_interfaces.md#module-registration-helpers).

### Memory

- **Storage:** [choose a memory](./components/memory.md#choose-a-memory),
  [quick start](./components/memory.md#quick-start)
  with [output views](./components/memory.md#selecting-an-output-view),
  [kinds of memory](./components/memory.md#kinds-of-memory) including
  [register files](./components/memory.md#register-files),
  [FIFOs and LIFOs](./components/memory.md#fifos-and-lifos) and
  [synchronous memories](./components/memory.md#synchronous-memories),
  [ports and masks](./components/memory.md#ports),
  [persistence](./components/memory.md#persistence) with its
  [image and snapshot details](./components/memory_persistence.md),
  [backing store](./components/memory.md#backing-store) with
  [array factories and inferred SRAM](./components/memory.md#shared-array-factories-and-sram),
  [memory access composition](./components/memory.md#memory-access-composition),
  [index allocation](./components/memory.md#index-allocation),
  [sequential windows](./components/memory.md#sequential-windows),
  and [shift registers](./components/shift_register.md).
- **SRAM mapping:** [mapping overview](./components/memory.md#mapping),
  [mapping onto restricted macros](./components/sram_mapping.md#mapping-a-memory-onto-restricted-macros),
  [choosing a mapping automatically](./components/sram_mapping.md#choosing-a-mapping-automatically),
  [access promises and port limits](./components/sram_mapping.md#access-promises-and-port-limits),
  [simulating a mapped memory](./components/sram_mapping.md#simulating-a-mapped-memory),
  and [banked memories](./components/sram_mapping.md#banked-memories).
- **Associative:** [choose a lookup component](./components/associative_memory.md#choose-an-associative-component),
  [parallel memory example](./components/associative_memory.md#parallel-memory-example),
  [scheduled scan and invalidation cores](./components/associative_memory.md#scheduled-scan-and-invalidation-cores),
  including [matching and selection](./components/associative_memory.md#matching-and-selection-without-storage)
  and [legacy CAM migration](./components/associative_memory.md#migrating-from-legacy-cam).
- **Tagged and shared state:** [direct-indexed tables, miss coalescing, and
  reference-counted entries](./components/tagged_flow.md#state).
- **Write coalescing:** [in-order write buffer core and ready/valid shell](./components/memory.md#in-order-write-coalescing).
- **Cache:** a [write-back cache](./components/associative_memory.md#write-back-cache)
  between a ready/valid client and a slower store and its
  [cycle-equivalent model](./components/associative_memory.md#write-back-cache-model),
  [cache organization and RTL components](./components/associative_memory.md#cache-organization-examples),
  [nonblocking cache with tagged refills](./components/associative_memory.md#nonblocking-transactional-cache),
  [transaction contracts, scheduling, and adapters](./components/associative_memory.md#transactional-cache-composition-contracts),
  the [concurrent behavioral cache](./components/associative_memory.md#concurrent-behavioral-cache),
  and [the cycle-accurate serialized model](./components/associative_memory.md#serialized-timing)
  for supported `SerializedCache` configurations. Cache-specific APIs are
  experimental.
- **Replacement:** [round-robin and tree pseudo-LRU policies](./components/associative_memory.md#replacement-policies).
- **Control/status registers:** [CSR definitions, blocks, and tops](./components/csr.md),
  including the [whole-top software implementation](./components/csr.md#whole-top-software-implementation).

### Models

- **Memory and behavioral models:** [memory models](./components/memory.md#modeling),
  the [memory model reference](./components/memory_models.md),
  [behavioral model capability and SystemC](./components/behavioral_models.md),
  [choosing a backing with `MemoryConfigurationScope`](./components/behavioral_models.md#explicit-selection-versus-scoped-defaults),
  [composing software models](./components/behavioral_models.md#composing-software-models), and
  [associative software reference](./components/associative_memory.md#clock-stepped-software-reference).
- **Bus functional models:** [AMBA agents, monitors, and checkers](./components/amba/README.md#hardware-and-verification-boundaries),
  [ready/valid](./components/ready_valid_bfm.md), and [SPI](./components/spi_bfm.md).

## Ideas for Future Development

These are possible additions, not a roadmap. Start from an existing building
block and identify the contract that a new use case actually needs:

- Dataflow: credit shells for tag- or bundle-specific admission where
  capacity can be reserved explicitly. The [dataflow guide](./components/dataflow.md#check-progress-and-capacity)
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
