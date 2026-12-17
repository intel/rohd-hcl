# Memory Persistence

This guide details how memory contents are inspected, saved and restored
outside the memory's ports. The [memory guide](memory.md#persistence)
summarizes what persists and when to use each mechanism.

## State access and images

`MemoryStorageState` exposes the contents of a `MemoryStorage` through word
addresses, so tests can `peek`, `poke`, `snapshot`, and `load` state without
driving ports. It bypasses alignment and invalid-transaction callbacks, so it is
not a timing-accurate RAM model. Snapshots use `MemoryStorageImage`, containing
explicit `entries` and symbolic uncertain-address writes. Entry addresses are
`BigInt`; use `MemoryStorageImage.wide` to construct images with wide addresses
and `peekBigInt`/`pokeBigInt` for raw access. The original integer methods and
image constructor remain available. An unallocated word remains absent from
`peek`; architectural reads apply matching symbolic writes to the storage's
invalid-read value. Restore the complete image rather than just its entries.

`MemoryStorageImage` records implicit baselines separately from `entries`;
`entries` and `SparseMemoryStorage.addresses` enumerate allocated overrides,
not every reset word. Use `getData` or the state adapter's `peek` to inspect
the effective value of an address. Snapshot/restore preserves the baseline,
explicit overrides, and symbolic uncertain writes.

An uncertain address can represent a very large number of locations, so
`SparseMemoryStorage` records it symbolically rather than enumerating words.
Custom address alignment requires an `unknownAddressMatcher` and a stable
`unknownAddressMappingId` to describe which physical words an uncertain logical
address can reach. Images with symbolic writes can only be restored to storage
with the same mapping ID. Unsupported custom storage or missing matching
capabilities throw rather than silently discarding uncertainty.

## Model snapshots

`MemoryModel.snapshot()` captures that storage image together with the current
read outputs and all outstanding fixed-latency reads. `restore()` replaces the
model state and cancels later pending read completions before reinstating the
saved ones. The same operations are available through `stateTransactions`.
Images require matching port shapes, timing, reset configuration, and storage
geometry. Clock and input signals, external consumers, and custom storage
callback behavior are not captured; coordinate them when restoring.

## Flat and tiled RAM model contents

The [SRAM mapping functors](sram_mapping.md#mapping-a-memory-onto-restricted-macros)
expose a Dart `SynchronousRamContents` handle for a modeled RAM built with
`depthTiled` and/or `widthTiled`. Read it from `binding.contents` when calling
the functor, or from the return value of `binding.instantiate(...)` when
resolving separately. A directly constructed `SynchronousRamModel` also
exposes `contents`. Physical macro instances and other mapping stages do not
provide this handle.

A [default synchronous memory](memory.md#simulation-and-output) is a single
model whether or not it has an SRAM implementation, so it always provides
this handle as `LogicalSynchronousMemory.contents`.
`MemoryService(design).memories` finds each one by instance name, and
`snapshot()` and `restore(images)` on the service save and restore all or
some of them:

```dart
final memories = MemoryService(design);
final images = memories.snapshot();
memories.memories['core.cache.data']!.contents.poke(0x40, word);
memories.restore(images);
```

Use `peek(address)` and `poke(address, value)` on logical words, not tile or
slice addresses. `snapshot()` and `restore(image)` (also available through
`stateTransactions`) transfer an in-memory image between flat or differently
tiled models with the same logical depth, word width and storage reset policy.
The image preserves effective four-state word contents and symbolic uncertain
writes without walking the address space. Padding in the last tile or slice
is not part of the image.

Use the handle between settled Dart simulation ticks. It does not snapshot
read outputs, pending responses, clock or input signals, and it does not
provide file or simulator-to-simulator interchange.

## Inferred SRAM state

`InferredSram` provides `peek`, `poke`, `snapshot`, `restore`, and
`stateTransactions` for simulation. Its execution image includes the stored
words and registered read output. The same array provides standalone behavioral
SystemC with four-state or two-state ports and snapshots. Restore after signals
and delta cycles settle; external signals and scheduled events are not part of
the image. Dart, generated Verilog, and behavioral SystemC are compared on the
same cycle-by-cycle stimuli, including X/Z and replay. The [behavioral hierarchy
exporter](./behavioral_models.md#the-behavioral-model-capability) can explicitly
substitute the SRAM in an otherwise structural, two-state SystemC hierarchy. A
serialized cache with inferred SRAM data and flop-based tags is tested across
Dart, Verilog, and this SystemC hierarchy.

### Portable inferred SRAM execution state

`InferredSram.portableSnapshot()` returns a versioned text image; pass that
text to `restorePortableSnapshot()` to restore it. A four-state generated
SystemC model, or a two-state model using the `error` unknown-output policy,
exposes `portable_snapshot()` and
`restore_portable_snapshot(text)`. A standalone simulation-only SystemVerilog
model is available through `generateModelSystemVerilog(sram, 'Sram')`;
its testbench can call `dut.save_state(path)` and `dut.load_state(path)`.
The Verilog tasks use files; Dart and SystemC callers choose their own file IO.
Choosing this export does not change the normal synthesizable SRAM behavior.

The `RHCL_SRAM_V1` format is whitespace-separated: a header containing address
width, data width, depth, and explicit-entry count, then the registered output
bits, then one binary address and data word per explicit entry. Values preserve
X; output bits may also contain Z. Unwritten addresses remain distinct from
explicitly stored X words. Stored words cannot contain Z because the SRAM
normalizes writes. Images are validated before restoration and include the
registered read output, but not external signals or simulator events. Call the
operations between clock edges after pending updates and delta cycles settle;
restore external inputs separately before resuming.

This format is specific to the inferred SRAM protocol, not a general image
format for other memories. Its legacy methods do not include reset-policy
history and are not exposed by two-state SystemC with `zeroUntilReset`.
With the `error` policy, reset history does not affect output handling;
unknown outputs are still reported as errors.

For reset-policy replay, Dart `portableExecutionImage()` and
`restorePortableExecutionImage(text)`, SystemC `portable_execution_image()`
and `restore_portable_execution_image(text)`, and behavioral Verilog
`save_execution(path)` and `load_execution(path)` exchange an execution image
across all port policies. It consists of `RHCL_SRAM_EXEC_V1`, the known clock
phase and sampled-reset flag, followed by the complete `RHCL_SRAM_V1` image.
The receiving clock must match; invalid images are rejected before restoration.
Native Dart snapshots also preserve sampled-reset history. Legacy image restore
retains the receiver's reset history instead of inventing it.

Execution image operations require a settled boundary, between Dart ticks or
while SystemC is paused. External inputs, clock drivers and scheduled events
are not captured; callers must coordinate them and avoid concurrent signal or
clock updates. Restoring signals is not atomic to external observers.
Cross-backend timing equivalence assumes settled inputs and ordinary known clock
edges; same-timestamp races and invalid-clock scheduling are not portable.

## Memory files

`MemoryStorage` also reads and writes Verilog-compliant memory files:
`loadMemString` loads a `readmemh`-style string, and `dumpMemString` writes one.
The older `loadMemHex` is deprecated in favor of `loadMemString`.
