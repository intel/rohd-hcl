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

## Component List

The library is organized into the same component families used by the
configurator. Examples include:

- **Arithmetic:** adders, multipliers, counters, and floating-point operations.
- **Binary Math:** binary transforms, finite fields, recurrences, and PRBS.
- **Bit Operations:** searching, population counts, multiplexers, and shifting.
- **Clocking:** clock gating, event detection, and clock-domain crossing.
- **Dataflow:** sorting, selection, reduction, and serialization.
- **Encodings:** Gray code, one-hot encoding, and priority encoders.
- **Error Control:** error correction and parity.
- **Flow Control:** arbiters, FIFOs, and ready/valid queues.
- **Inference:** [fixed-point attention, tensor movement, storage, and layout](doc/components/inference.md), with a runnable [attention engine example](example/attention_engine_example.dart).
- **Interfaces:** AMBA and SPI interfaces and endpoints.
- **Memory:** register files, synchronous and banked memories, memory access and index allocation, associative memories and caches, shift registers, and CSRs.
- **Models:** memory models and protocol bus functional models.

The [component list](doc/README.md) describes the source layout, links to
component documentation, and includes ideas for future development. The
configurator offers a subset of the library's components.

Copyright (C) 2023-2026 Intel Corporation  
SPDX-License-Identifier: BSD-3-Clause
