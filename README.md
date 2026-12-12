[![Open in GitHub
Codespaces](https://github.com/codespaces/badge.svg)](https://github.com/codespaces/new?hide_repo_select=true&ref=main&repo=621521356)

[![Generator Web
App](https://img.shields.io/badge/Generator_Web_App-live-brightgreen)](https://intel.github.io/rohd-hcl/confapp/)
[![Tests](https://github.com/intel/rohd-hcl/actions/workflows/general.yml/badge.svg?event=push)](https://github.com/intel/rohd-hcl/actions/workflows/general.yml)
[![API
Docs](https://img.shields.io/badge/API%20Docs-generated-success)](https://intel.github.io/rohd-hcl/rohd_hcl/rohd_hcl-library.html)
[![Chat](https://img.shields.io/discord/1001179329411166267?label=Chat)](https://discord.gg/jubxF84yGw)
[![License](https://img.shields.io/badge/License-BSD--3-blue)](https://github.com/intel/rohd-hcl/blob/main/LICENSE)
[![Contributor
Covenant](https://img.shields.io/badge/Contributor%20Covenant-2.1-4baaaa.svg)](https://github.com/intel/rohd-hcl/blob/main/CODE_OF_CONDUCT.md)
[![Coverage](https://raw.githubusercontent.com/intel/rohd-hcl/badges/coverage/main.svg)](https://github.com/intel/rohd-hcl/actions/workflows/coverage.yml)

# ROHD Hardware Component Library

A hardware component library developed with
[ROHD](https://intel.github.io/rohd-website/). This library aims to collect a
set of reusable, configurable components t//hat can be leveraged in other designs.
These components are also intended as good examples of ROHD hardware
implementations.

Check out the [generator web app](https://intel.github.io/rohd-hcl/confapp/),
which lets you explore some of the available components, configure them, and
generate SystemVerilog.

The public library can be compiled to WebAssembly. A browser smoke test covers
component simulation, typed interfaces, and SystemVerilog generation:

```shell
dart test -p chrome -c dart2wasm test/wasm_compatibility_test.dart
```

Individual APIs and tests that require native tools or file access may still
require the Dart VM.

This project is always improving and growing! In a given category, initial
components are primarily focused on correctness with room for optimization from
there. Please feel free to contribute or provide feedback. Check out
[`CONTRIBUTING`](https://github.com/intel/rohd-hcl/blob/main/CONTRIBUTING.md)
for details on how to contribute.

This project is *not* intended to be the *only* place for reusable hardware
components developed in ROHD. It's not even intended to be the only *library*.
Contributions are welcomed to this library, but developers are also welcome to
build independent packages or libraries, even if they may overlap.

## Guidelines for Components

- All hardware components should be `Module`s so that they are convertible to
  SystemVerilog
- Components should be general and easily reusable
- Components should be as configurable as may be useful
- Components must be extensively tested
- Components must have excellent documentation and examples
- The first component in a category should be the simplest
- Focus on breadth of component types before depth in one type
- Add `extension`s to other classes to make component usage easier, when
  appropriate

## Component Families

Choose a family by the job it does in a design. The guides explain how to
select and compose related components; the [component index](doc/README.md#components)
has direct links to individual components and their contracts. Family names
below link to source barrels, but applications should import
`package:rohd_hcl/rohd_hcl.dart`.

| Family | Contents | Guides |
| --- | --- | --- |
| [Arithmetic](lib/src/arithmetic/arithmetic.dart) | Accumulation, addition, multiplication, division and roots, rounding, normalization, and numeric conversion | [Arithmetic primitives](doc/components/arithmetic_primitives.md), [fixed point](doc/components/fixed_point.md), [floating point](doc/components/floating_point.md) |
| [Binary math](lib/src/binary_math/binary_math.dart) | Binary transforms, finite fields, recurrences, LFSRs, signatures, and PRBS | [Binary math](doc/components/binary_math.md) |
| [Bit operations](lib/src/bit_operations/bit_operations.dart) | Bit and pattern search, population counts, selection, multiplexing, shifting, and bit manipulation | [Bit operations](doc/components/bit_operations.md) |
| [Clocking](lib/src/clocking/clocking.dart) | Clock and toggle gating, clock enables, event detection, and clock-domain crossing | [Clocking overview](doc/README.md#clocking) |
| [Dataflow](lib/src/dataflow/dataflow.dart) | Sorting, selection, reduction, lane layout, framing, and serialization | [Dataflow pipelines](doc/components/dataflow.md), [layout and framing](doc/components/layout.md), [serialization](doc/components/serialization.md) |
| [Encodings](lib/src/encodings/encodings.dart) | Gray, one-hot, thermometer, and priority encoding | [Encoding overview](doc/README.md#encodings) |
| [Error control](lib/src/error_control/error_control.dart) | Parity, Hamming/Hsiao protection, BCH, Reed-Solomon, CRC, and LDPC decoding and soft-read retry | [Error-control selection and composition](doc/components/ecc.md) |
| [Flow control](lib/src/flow_control/flow_control.dart) | Arbitration, FIFO storage, elastic buffering, routing, credit accounting, tagged scheduling and retirement, and recovery | [Ready/valid](doc/components/ready_valid.md), [credit transport](doc/components/credit.md), [tagged flow](doc/components/tagged_flow.md), [protocol composition](doc/components/protocol_composition.md) |
| [Inference](lib/src/inference/inference.dart) | Fixed-point attention, tensor movement, storage, layout conversion, and pooling windows | [Inference building blocks](doc/components/inference.md) |
| [Interconnect](lib/src/interconnect/interconnect.dart) | Ordered transactions, buffered switching, mesh routing, and virtual-channel recovery | [Ready/valid interconnect](doc/components/interconnect.md) |
| [Interfaces](lib/src/interfaces/interfaces.dart) | AMBA interfaces, including AXI4/AXI5, AXI-Lite, ACE, AXI-Stream, LTI, and APB, plus SPI interfaces and endpoints | [Standard interfaces](doc/components/standard_interfaces.md), [AMBA bus families and revisions](doc/components/amba/README.md) |
| [Memory](lib/src/memory/memories.dart) | Register files, synchronous and banked memories, protected storage, access and allocation, associative lookup, caches, replacement, tagged state, sequential windows, and CSRs | [Memory selection and composition](doc/components/memory.md), [associative memories and caches](doc/components/associative_memory.md), [CSRs](doc/components/csr.md) |
| [Models](lib/src/models/models.dart) | Simulation-only memory and behavioral models, protocol bus functional models, agents, and compliance checkers | [Behavioral models](doc/components/behavioral_models.md), [protocol models and verification](doc/README.md#models) |

For cross-family designs, start with [building a dataflow pipeline](doc/components/dataflow.md),
[protocol composition](doc/components/protocol_composition.md), and
[payload schemas and typed boundaries](doc/components/payload_schemas.md).
The [attention engine example](example/attention_engine_example.dart) shows
inference building blocks in a runnable design. The configurator offers a subset
of the library's components.

Copyright (C) 2023-2026 Intel Corporation  
SPDX-License-Identifier: BSD-3-Clause
