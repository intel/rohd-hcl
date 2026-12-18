# Asynchronous FIFO

Use an asynchronous FIFO for ordered data that must cross independent clocks.

| Need | Use |
| --- | --- |
| Ready/valid producer and consumer in different domains | `ReadyValidAsyncFifo` |
| Parent schedules reads and writes in each domain | `AsyncFifo` |
| Credited producer in another domain | [Credit CDC bridges](credit.md#choosing-a-component) |
| Cross a stable one-bit control level | [`Synchronizer`](#synchronizer-module), not a data FIFO |
| Both endpoints share a clock | [`Fifo`](fifo.md) or [`ReadyValidQueue`](ready_valid.md#readyvalidqueue) |

## Usage

Both FIFO forms require a power-of-two `depth` of at least two and at least
two synchronizer stages (`syncStages`, default two).

Connect `ReadyValidAsyncFifo.upstream` in the write domain and `downstream`
in the read domain. The producer sees `ready` when there is room; the
consumer sees an irrevocable offer when data is available. For direct
actions, `AsyncFifo` writes on `writeClk` edges with `writeEnable && !full`
and advances on `readClk` edges with `readEnable && !empty`. Requests while
full or empty respectively do not transfer. The head is combinationally
visible on `readData`; interpret it only while `empty` is low.

The FIFO synchronizes Gray-coded pointers. A write becomes visible in the
read domain after the write pointer crosses, and a read frees capacity in
the write domain after the read pointer crosses. Size for that round trip
when you need sustained throughput with a shallow FIFO.

Assert each reset on its own clock to discard queued work, and keep
traffic stopped until both domains have reset and their synchronizers
have settled. Two reset ports do not make a one-sided reset safe while the
other domain keeps transferring. Verify reset and traffic with independent
clocks; place the synchronizer stages and constrain the CDC paths for the
target technology. Simulation does not establish metastability safety.

### Basic Example

```dart
final asyncFifo = AsyncFifo(
  writeClk: wrClk,
  readClk: rdClk,
  writeReset: wrRst,
  readReset: rdRst,
  writeEnable: wrEn,
  writeData: wrData,
  readEnable: rdEn,
  depth: 16,
);
```

### Typed Payloads

`AsyncFifo<T>` preserves the type and schema of `writeData` through its ports,
internal storage, and `readData`. Structures, floating/fixed-point
signals, enums, and typed arrays do not require casts or manual packing:

```dart
final fifo = AsyncFifo<FloatingPoint32>(
  writeClk: wrClk,
  readClk: rdClk,
  writeReset: wrRst,
  readReset: rdRst,
  writeEnable: wrEn,
  writeData: sample,
  readEnable: rdEn,
  depth: 16,
);
final FloatingPoint32 received = fifo.readData;
```

Use `AsyncFifo<Logic>` for a scalar constant input. A typed payload still
uses the same FIFO timing; it does not change the CDC contract.

### SRAM-backed storage

By default the payload is held in flops that the read domain reads
combinationally. A deep or wide FIFO can instead hold it in a synchronous
memory that is written on `writeClk` and read on `readClk`. The SRAM needs
separate read and write clocks.

Configure an SRAM for the design with a `MemoryConfigurationScope`, as for
any other memory, and each asynchronous FIFO that it can serve uses it
without a change to the FIFO. To choose for one FIFO, name an SRAM in its
`memoryConfiguration`, or give a `storageReadLatency`:

```dart
final fifo = AsyncFifo(
  writeClk: wrClk,
  readClk: rdClk,
  writeReset: wrRst,
  readReset: rdRst,
  writeEnable: wrEn,
  writeData: wrData,
  readEnable: rdEn,
  depth: 1024,
  memoryConfiguration: MemoryConfiguration(sramFunctor: twoClockMacros),
);
```

| Arguments | Payload storage |
| --- | --- |
| Neither, the default | The SRAM of the configuration in scope, with a read latency of one cycle, when it can hold the payload on two clocks. Otherwise flops with combinational reads: with no SRAM in scope, or one that has a single clock or not this geometry. |
| `memoryConfiguration` with an `sramFunctor` and the `automatic` or `sram` backing | That SRAM, with a read latency of `storageReadLatency`, or one cycle. |
| `storageReadLatency` | A [synchronous memory](memory.md#a-separate-read-clock) with that read latency, built by `memoryConfiguration` or the configuration in scope: by default a sparse model in simulation and an inferable array in generated RTL. |

The memory must support a
[separate read clock](memory.md#a-separate-read-clock). An SRAM in scope
that does not is passed over, and the FIFO keeps its flops; a FIFO whose own
arguments ask for one is refused when it is constructed.
`storageReadLatency` reports the read latency of the storage in use, and is
null for flops. A FIFO that keeps more than 20,000 payload bits in flops
because the SRAM in scope cannot hold them warns with the SRAM's reason, in
the log of a ROHD-VF test or otherwise printed. A bare macro does not tile:
configure a mapping such as an
[`AutomaticMemoryMapper`](sram_mapping.md#choosing-a-mapping-automatically)
over it so that a deep or wide FIFO is built from several macros. Give the
FIFO `MemoryConfiguration(backing: MemoryBacking.flop)` to choose flops
without a warning. As with any
memory, the default backing simulates as a model and chooses its
implementation when output is generated, a `MemoryService` finds the memory
and saves its contents, and `MemoryBacking.sram` elaborates the macros.
`ReadyValidAsyncFifo` takes the same two arguments.

The interface and its rules are unchanged: `readData` is the head while
`empty` is low, and `readEnable` takes it. The read domain reads words ahead
of the consumer into `storageReadLatency + 1` output entries, reserving an
entry before it issues each read. What differs from flop storage is timing:

- A word reaches `readData` `storageReadLatency + 1` read-clock cycles later.
- A slot is freed for the writer when its word is taken with `readEnable`,
  not when it is read from the memory. The FIFO therefore holds `depth`
  words, including those read ahead, and no word is overwritten while it is
  being read.
- The round trip that a shallow FIFO must be sized for is longer by the
  same cycles. With two synchronizer stages, eight entries sustain a word
  in every cycle at a read latency of one, and a latency of two needs 16.

The FIFO's pointers keep the memory's two-clock rule: a word is read only
after the write pointer that covers it has crossed into the read domain, and
is written again only after the read pointer that released it has crossed
back. Execution snapshots of the whole FIFO are available only with the
built-in model backing described below; save the payload of a FIFO with
synchronous storage through its memory.

### Software-backed storage

Set `memoryConfiguration: const MemoryConfiguration(backing:
MemoryBacking.model)` or `storageImplementation: registerFileModelFunctor`, or
construct under a model-backed `MemoryConfigurationScope`, to use
software-backed payload storage for simulation. An explicit backing overrides
the scope. `ReadyValidAsyncFifo` uses the scoped choice for its internal FIFO.
The model replaces storage, not the clocked pointers or synchronizers. The
default backing is synthesizable flops with combinational reads.

With the built-in model backing, `snapshotExecution` captures payload state,
both binary and Gray pointers, and every stage of both synchronizers.
`restoreExecution` accepts an image from an async FIFO with matching depth,
synchronizer stages, and payload layout. Model-backed storage retains X and
Z; the default flop backing normalizes stored Z to X. Structured payloads
are supported by in-memory snapshots.

For plain `Logic` payloads, `generateModelSystemVerilog` and
`generateModelSystemC` can export the model-backed `AsyncFifo` itself.
Verilog's `save_execution(path)` and `load_execution(path)` and SystemC's
`portable_execution_image()` and `restore_portable_execution_image(text)`
exchange `RHCL_FIFO_EXEC_V1` images with Dart. The SystemC model uses
four-state ports. Both native models require known clock, reset, enable,
and pointer state when operating.

Stop and drain both clock domains and use a settled simulator tick boundary.
External signals, scheduled events, wrapper state, and physical metastability
are not captured. Coordinate inputs and clock phases on restore; its multiple
signal updates are not atomic to listeners. `stateTransactions` requires
`quiescent: true`. Other backings do not advertise execution snapshots.

## Synchronizer Module

`Synchronizer` samples a control level into the destination clock. A short
pulse can be missed, and synchronizing multiple bits independently does
not make them coherent. Use a handshake for events that must not be lost,
or an async FIFO for data.

```dart
final sync = Synchronizer(
  destClk,
  dataIn: sourceSignal,
  reset: destReset,
  stages: 2,  // Number of flip-flop stages (default: 2)
);
```

## Example: Producer-Consumer System

See the complete example in
[async_fifo_example.dart](../../example/async_fifo_example.dart) which
demonstrates:

- Two independent clock domains (fast write, slow read)
- Continuous data streaming
- Full/empty flag handling
- SystemVerilog generation

## Additional Resources

- For single-clock FIFOs, see [FIFO documentation](./fifo.md)
- For Gray code converters, see [Binary-Gray documentation](./binary_gray.md)
- For general CDC principles, refer to industry standards on clock domain
  crossing

---

Copyright (C) 2026 Intel Corporation  
SPDX-License-Identifier: BSD-3-Clause
