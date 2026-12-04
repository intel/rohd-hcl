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
internal register-file storage, and `readData`. Structures, floating/fixed-point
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
