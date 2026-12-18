# SRAM Macros and Mapping

An SRAM macro has a fixed depth, width and set of ports. This guide covers
binding a memory to a macro, building a memory that is larger or has more
ports than its macros, and simulating the result. The
[memory guide](memory.md#mapping) introduces where this fits.

## External macros

`externalSynchronousRamFunctor` instantiates a named 1R1W macro that the
target flow supplies, and `externalSinglePortRamFunctor` a macro with one
shared read and write port; see
[access promises and port limits](#access-promises-and-port-limits). Each
declares the macro's entry count, word width, read latency and collision
limits, and generated RTL instantiates the module without defining it.

For a byte-masked macro using the default wrapper interface, configure
`externalSynchronousRamFunctor(..., maskSegmentWidth: 8)`. Its generated
instance has a `write_mask` input and a `MASK_WIDTH` parameter equal to the
number of mask bits. Unmasked writes through this functor drive all mask bits
high; masked ports must use the configured segment width. The default, with no
`maskSegmentWidth`, retains the unmasked macro interface and rejects masked
requests. The macro must implement the declared read latency and collision
policy.

The wrapper interface has one `clk` port. For a macro whose write and read
ports use different clocks, set `separateClocks: true`: the instance then
has `write_clk` and `read_clk` ports in place of `clk`, and the functor
serves a memory with a
[separate read clock](memory.md#a-separate-read-clock). One clock drives
both ports of a memory without one. Declare its collisions
`SynchronousRamReadUnderWrite.undefined`:

```dart
final macro = externalSynchronousRamFunctor(
  definitionName: 'sram_1r1w2c_1kx64',
  supportedReadUnderWrite: {SynchronousRamReadUnderWrite.undefined},
  maximumEntryCount: 1024,
  maximumDataWidth: 64,
  maximumReadLatency: 1,
  maskSegmentWidth: 8,
  separateClocks: true,
);
```

```systemverilog
sram_1r1w2c_1kx64 #(.DEPTH(1024), .WIDTH(64), .READ_LATENCY(1),
    .READ_UNDER_WRITE("UNDEFINED"), .MASK_WIDTH(8))
  buffer_tile_0 (.write_clk(wr_clk), .read_clk(rd_clk),
    .write_data(...), .write_en(...), .write_addr(...), .write_mask(...),
    .read_en(...), .read_addr(...), .read_data(...), .read_valid(...));
```

### Native two-port macros

`externalTrueDualPortRamFunctor` uses native 2RW macros in the same mapping
chain. It accepts up to two logical reads and two logical writes and routes
any two enabled operations to separate physical ports. A client with more
than two logical ports must promise a combined limit, for example
`SynchronousMemoryAccess.atMost(accesses: 2)`. Same-address writes are
rejected and reported even if their masks are disjoint. An oversubscribed
cycle is reported; no operation reaches the macro, and enabled reads return
X at the declared latency.

#### Example: Wrap an OpenRAM-style 2RW macro

Suppose an academic SRAM generator supplies `openram_demo_2rw_32x256`, a
256-word, 32-bit macro with two symmetric read/write ports. This is an
illustrative name and pinout, not a released Sky130 cell. In this example,
both ports sample on the rising edge, return read data with one cycle of
latency, and return the old word when the other port writes the same address.

| Port 0 / port 1 pins | Meaning |
| --- | --- |
| `clk0` / `clk1` | Clock inputs, both driven by the same ROHD clock |
| `csb0` / `csb1` | Active-low chip select for each port |
| `web0` / `web1` | Low selects write; high selects read when selected |
| `addr0` / `addr1` | 8-bit word address |
| `din0` / `din1`, `dout0` / `dout1` | 32-bit write inputs and read outputs |
| `wmask0` / `wmask1` | Four active-high byte enables, bit 0 for the low byte |
| `sleep` | Shared active-high sleep input, tied low |

Describe those pins in Dart, then bind the macro to the controller's logical
ports. This example uses one write port and one read port, which can both
issue in the same cycle:

```dart
final macro = externalTrueDualPortRamFunctor(
  definitionName: 'openram_demo_2rw_32x256',
  minimumEntryCount: 256,
  maximumEntryCount: 256,
  minimumDataWidth: 32,
  maximumDataWidth: 32,
  minimumReadLatency: 1,
  maximumReadLatency: 1,
  maskSegmentWidth: 8,
  supportedReadUnderWrite: {SynchronousRamReadUnderWrite.readFirst},
  clockPin: null, // Clock pins are named separately below.
  resetPin: null, // The macro has no reset pin.
  tieOffs: {'sleep': LogicValue.zero},
  portPins: [
    for (final suffix in [0, 1])
      SramReadWritePins(
        clock: 'clk$suffix',
        address: 'addr$suffix',
        writeData: 'din$suffix',
        readData: 'dout$suffix',
        enable: SramControlPin('csb$suffix', activeLow: true),
        writeEnable: SramControlPin('web$suffix', activeLow: true),
        writeMask: SramControlPin('wmask$suffix'),
      ),
  ],
);

final write = MaskedDataPortInterface(32, 8, segmentWidth: 8);
final read = SynchronousReadDataPortInterface(32, 8);
// Connect the controller's write and read requests to these interfaces.
macro(
  clk: clk,
  reset: reset,
  writePorts: [write],
  readPorts: [read],
  entryCount: 256,
  readLatency: 1,
  readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
  name: 'scratchpad',
);
```

Supply the macro's Verilog model alongside the generated RTL for simulation,
and its library definition to the synthesis flow. ROHD emits the named-port
instance, so there is no hand-written wrapper and no `readValid` pin to
connect. Check a real macro's pinout and timing before using this pattern.

The generated wrapper delays each accepted read's enable and routing
selection by the macro latency to produce logical `valid` and deliver data
to the right port. Reset clears the wrapper pipeline, not the stored words.
Use `parameters` only if the macro declares Verilog parameters to override.
Specify the macro's cross-port read-under-write behavior; `noChange` is not
supported because physical ports are reassigned each cycle. This interface
describes a single clock domain.

For independent 1R1W macros, pass `Sram1R1WPins` as `portPins` to
`externalSynchronousRamFunctor`. It names separate read and write addresses,
data, and enables, with an optional write mask. Read and write clock pins
may share a name, and one logical clock then drives both. A macro whose
clock pins have different names can also serve a memory with a
[separate read clock](memory.md#a-separate-read-clock): the read clock
drives its read clock pin and the generated `valid`, and the read reset
suppresses reads. Its collisions must then be declared
`SynchronousRamReadUnderWrite.undefined`. Both functors keep their existing
wrapper interfaces when `portPins` is omitted.

The adapter uses the named-port and parameter instantiation primitive in
ROHD (`ExternalSystemVerilogModule`), the same kind of instantiation used
by ROHD Bridge. It does not parse Verilog or infer pin roles, latency, or
collision behavior from a module declaration.

#### Sky130 compatibility check

The [OpenRAM Sky130 256 × 32 model](https://github.com/efabless/sky130_sram_macros/tree/ebfbf5775c8cd433ad38a4d825e46c2275231511/sky130_sram_1kbyte_1rw1r_32x256_8)
has one RW port and one read-only port, not two RW ports. To use it
as 1R1W, bind `Sram1R1WPins` to `clk0`, `csb0`, `addr0`, `din0`, and
`wmask0` for writes, and `clk1`, `csb1`, `addr1`, and `dout1` for reads.
Both `csb` pins are active low. Tie `web0` low, leave `dout0` unused,
and set `maskSegmentWidth: 8`. Use `SynchronousRamReadUnderWrite.undefined`
because the model warns on a same-address read and write.

An out-of-tree Verilator check with the unmodified model used the automatic
mapper to build a 512 × 32 memory from two macros. It verified tile
selection, simultaneous reads and writes to different words, byte masks,
and storage retention through reset. The macro model samples requests on
the rising edge and produces read data after the falling edge plus a
delay; the test checked what a downstream register captured on the next
rising edge. This checks functional binding, not physical timing or layout.

#### ASAP7 compatibility check

The BSD-3-Clause [ASAP7 `srambank_64x4x32_6t122` model](https://github.com/The-OpenROAD-Project/asap7_sram_0p0/blob/522eeccbccefcd66e61893fa1059df24d95e9f86/generated/verilog/srambank_64x4x32_6t122.v)
is a 256 × 32 single-port SRAM with registered read data and no byte
mask. An out-of-tree Verilog shim matched the fixed
`externalSinglePortRamFunctor` interface: `en` drives `banksel`, `addr`
drives `ADDRESS`, `write_data` drives `wd`, and `dataout` returns
`read_data`. The shim drives `read` with `en & ~write_en` and `write`
with `en & write_en`. Unlike the 1R1W and 2RW adapters, the single-port
functor does not yet accept a native pin descriptor.

With `SynchronousMemoryAccess.exclusive()` (at most one logical read or
write per cycle), the automatic mapper built a 512 × 32 memory from two
macros and added one output stage for a two-cycle read response. The
unmodified upstream model passed in Icarus and Verilator: back-to-back
reads across tiles returned the correct data and `valid`, and reset
flushed a pending response without clearing storage. The test controller
held macro requests inactive during reset. The mapper rejected the same
configuration with unrestricted access. This was a functional simulation,
not a physical timing or layout check.

### Inferred multi-port RTL

`inferredSynchronousRamFunctor()` is a synthesizable backing that takes its
logical geometry and port counts from the request. It emits one indexed
Verilog array with read-first behavior and no storage reset, on a common
clock or with the reads on a
[separate read clock](memory.md#a-separate-read-clock).
Separate masked writes proceed concurrently to distinct words. Same-address
writes are blocked and reported, and a concurrent read then sees the old word.
It simulates as a sparse model. The synthesis flow decides
whether the requested shape infers a hard RAM or is implemented in flops;
there is no guarantee of hard RAM inference for arbitrary port counts.

## Mapping a memory onto restricted macros

A `SynchronousMemoryFunctor` advertises what it can build: port counts, depth
and width limits, read latency, collision behavior, masking and storage reset.
A mapping functor takes one functor and returns another with one restriction
lifted. It preserves the contract the client requested, or refuses the request
with the reason, so the memory a component was designed against keeps its
behavior.

| Mapping | Lifts | How |
| --- | --- | --- |
| `depthTiled(tileEntryCount: n)` | Maximum depth | High address bits select a tile holding a contiguous address range. Each tile receives only its row address, and the last tile is shorter. |
| `widthTiled(sliceWidth: n)` | Maximum width | Bit slices share the address and enables. A mask is divided with its data, so the slice width must be a multiple of the mask segment width. |
| `outputRegistered(stages: n)` | Read-data timing | Registers data and `valid`. The added cycles are part of the advertised read latency. |
| `accessChecked()` | Unreported out-of-range accesses | Reports an enabled access at or above the entry count, returns X for such a read and drops such a write. |
| `banked(bankCount: n)` | Too few ports | Selects one of `n` banks from each address. Ports can then share a bank's port; see [access promises](#access-promises-and-port-limits). |
| `replicated()` | Too few read ports | Copies of the memory receive every write, and each serves as many read ports as the macro accepts. |
| `multiWritten()` | Too few write ports | One copy per write port, with a live value table that records which copy holds each word. |
| `maskAdapted()` | A fixed or missing write mask | Repeats mask bits for a macro with finer segments, or builds the mask from one slice per segment for a macro without one. |
| `withAccessPromise(access)` | A client that does not state its access pattern | Passes the integrator's promise to the memory below. |

`depthTiled`, `widthTiled`, `maskAdapted`, `outputRegistered` and
`withAccessPromise` keep each port's logic in its own domain, and so pass a
[separate read clock](memory.md#a-separate-read-clock) to an implementation
that supports one: tile selection and masks are computed from the write
port, and added output stages use the read clock. The other mappings relate
reads to writes in one clock domain and refuse such a request.

Mappings chain from the macro outward. The tile depth and slice width default
to the largest the macro advertises:

```dart
final macro = externalSynchronousRamFunctor(
  definitionName: 'macro1kx64',
  supportedReadUnderWrite: {SynchronousRamReadUnderWrite.readFirst},
  maximumEntryCount: 1024,
  maximumDataWidth: 64,
  maskSegmentWidth: 8,
);
final sram = macro.depthTiled().outputRegistered();

// A 32K x 64 byte-masked memory: 32 macros with 10-bit addresses, and a
// read latency of two cycles.
final write = MaskedDataPortInterface(64, 15);
final read = SynchronousReadDataPortInterface(64, 15);
sram(
  clk: clk,
  reset: reset,
  writePorts: [write],
  readPorts: [read],
  entryCount: 32768,
  readLatency: 2,
  readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
  name: 'mem',
);
```

The result is an ordinary functor. Pass it as the `sramFunctor` of a
`MemoryConfiguration` to map every memory in a scope the same way; a component
needs no change. A write and a read proceed in the same cycle, including to
the same tile, because a tile keeps the macro's separate ports. A read of the
address being written follows the macro's collision policy.

Calling the functor, as above, elaborates the macros in place. Through a
default `MemoryConfiguration` the memory instead simulates as one sparse
model with the mapping's contract, and the macros are elaborated only when
[`MemoryService.generateSystemVerilog()`](memory.md#selecting-an-output-view)
generates them:

```dart
final design = MemoryConfigurationScope.run(
    MemoryConfiguration(sramFunctor: sram), () => MyDesign(clk, reset));
await design.build(); // No macro is elaborated.
final rtl = await MemoryService(design).generateSystemVerilog();
```

Memories with the same implementation, geometry and ports share one
generated definition.

Tiling and output registering keep the port structure of the macro; `banked`,
`replicated` and `multiWritten` add ports. No mapping arbitrates between
requests: a mapping either serves every request or refuses to be built. The
tile depth is a power of two. Width and mask slices are packed, so a payload
with unpacked dimensions cannot be sliced. A request that already fits is
passed to the macro unchanged.

`replicated` and `multiWritten` need no promise from the client, at the cost
of more macros. Three read ports over a 1R1W macro use three copies; two
write ports use two, and `macro.replicated().multiWritten()` serves both.
The live value table has one entry per word, or per mask segment for masked
writes, and is built from flops. It is cleared or kept through reset as the
macro's storage is, so a word that was never written still reads as the
macro's unwritten word. `multiWritten` provides read-first and write-first
collisions; two writes to one address in the same cycle are outside the
contract.

A request states the mask segment width of each write port, and capabilities
state the width a macro requires in `maskSegmentWidth`, so a mismatch is
refused when the request is resolved. `maskAdapted` removes that requirement
when the request's segments are a multiple of the macro's, and gives a macro
without masks a mask of any segment width.

A resolved binding lists the rules its client must respect:

```dart
final binding = sram.resolve(request);
print(binding.describe());
// Memory implementation macro1kx64_depth1024_oreg1 (external):
//   Geometry: 32768 entries of 64 bits on 1 write and 1 read port(s).
//   Read latency: data and valid follow an enabled read by 2 cycle(s).
//   ...
```

## Choosing a mapping automatically

`AutomaticMemoryMapper` chooses, for each request, one of several
implementations and the mappings that make it serve the request. For every
option it applies only what the request needs, in a fixed order from the macro
outward: `maskAdapted`, `widthTiled`, `depthTiled`, then `banked` when the
client promises `distinctBanks` and otherwise `replicated` and
`multiWritten`, and finally `outputRegistered` when the requested read latency
is longer than the macro provides. An option whose mapping still cannot serve
the request is skipped, and when none can, the error names the reason for
each.

Among the options that can, the mapper takes the lowest cost, and the earlier
option on a tie. The cost is the number of macro instances times the option's
`instanceCost`, which a technology supplies, for example from a table of
macro areas. The default is the number of bits an instance stores. The cost
does not count the logic of the mappings or a live value table.

```dart
const areas = {'macro1kx64': 1500.0, 'macro4kx32': 2500.0};
final mapper = AutomaticMemoryMapper([
  for (final macro in [macro1kx64, macro4kx32])
    MemoryMacroOption(macro,
        instanceCost: (entryCount, dataWidth) => areas[macro.identity]!),
]);

final plan = mapper.plan(request); // 32K x 64
// plan.option.functor is macro4kx32: 16 instances cost less than 32.
// plan.mappings: [widthTiled(sliceWidth: 32),
//                 depthTiled(tileEntryCount: 4096)]

final configuration = MemoryConfiguration(sramFunctor: mapper.functor);
```

`mapper.functor` is an ordinary functor, so every memory in a scope can be
mapped this way, and `mapper.plan(request)` shows the choice without building
anything. Its `simulationModel` makes the same choice over the options'
models. The options must share a storage reset behavior, an implementation
kind and a write latency, because the functor advertises one of each.

To change how the default mapper ranks macros, supply an `instanceCost`
callback per option, for example using the macro's Liberty area. The callback
receives the physical geometry, not the whole plan. To change which mappings
are tried or to score the whole plan, provide your own
`SynchronousMemoryFunctor` as `MemoryConfiguration.sramFunctor`. It can
compose the same mapping extensions and supply a matching simulation model.
The default mapper's per-option planning steps are private; subclassing it
does not provide hooks to reorder those steps, and its default model creates
a new base mapper rather than retaining subclass behavior.

## Access promises and port limits

A memory states how many accesses it serves in a cycle, and a client states
how many it can enable. `SynchronousMemoryCapabilities` has
`maximumConcurrentReads`, `maximumConcurrentWrites` and
`maximumConcurrentAccesses`; a memory whose read and write ports share one
physical port sets the last to one. A request carries a
`SynchronousMemoryAccess` promise:

| Promise | The client guarantees |
| --- | --- |
| `SynchronousMemoryAccess.unrestricted()` | Nothing; every port may be enabled in every cycle. This is the default. |
| `SynchronousMemoryAccess.exclusive()` | At most one read or write per cycle. |
| `SynchronousMemoryAccess.atMost(reads:, writes:, accesses:)` | At most the given numbers per cycle. |
| `SynchronousMemoryAccess.distinctBanks(n, mapping: m)` | No two writes and no two reads in a cycle address the same of `n` banks. With `acrossReadsAndWrites`, a read and a write do not either. |

A request is refused, with the reason, when the client could exceed what the
memory serves. `externalSinglePortRamFunctor` binds a macro with one shared
port, so it accepts a one-write, one-read request only with a promise such as
`exclusive`:

```dart
final singlePort = externalSinglePortRamFunctor(
  definitionName: 'macro_1rw',
  maximumEntryCount: 1024,
  maskSegmentWidth: 8,
);
singlePort(
  clk: clk,
  reset: reset,
  writePorts: [write],
  readPorts: [read],
  entryCount: 1024,
  readLatency: 1,
  readUnderWrite: SynchronousRamReadUnderWrite.undefined,
  access: const SynchronousMemoryAccess.exclusive(),
  name: 'mem',
);
```

Banking is how a memory gets more ports than its macros have. `banked` gives
each bank every port of a kind when the macro accepts that many, and one
shared port otherwise. Two-write, two-read storage over 1R1W macros therefore
needs the client to promise `distinctBanks`, and over single-port macros to
promise it across reads and writes:

```dart
final twoPort = macro.banked(bankCount: 4);
twoPort(
  clk: clk,
  reset: reset,
  writePorts: [writeA, writeB],
  readPorts: [readA, readB],
  entryCount: 4096,
  readLatency: 1,
  readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
  access: const SynchronousMemoryAccess.distinctBanks(4),
  name: 'mem',
);
```

A component states its own access pattern in its request. Where it does not,
`functor.withAccessPromise(access)` lets the integrator state it for a whole
`MemoryConfiguration`.

A memory that relies on a promise checks it. On an access that breaks the
promise, the single-port functor and `banked` keep the access from the macro:
a write is dropped, a read returns X with `valid` asserted, and the violation
is reported through a `MemoryAccessViolationReporter`. The model does the
same, because it is the same hardware around a model of the macro. Use
[`BankedSynchronousMemory`](#banked-memories) instead when competing requests
must be arbitrated and denied; its grants are part of its interface.

A mapping reads the client's promise from `SynchronousMemoryBuildScope` and
passes the applicable part to the memory below. Depth tiling changes
addresses, so it passes the limits but not a bank guarantee.

## Simulating a mapped memory

Every functor has a `simulationModel`: a software model that advertises the
same limits and follows the same contract. The model of a mapping is that
mapping applied to the macro's model, so the tiles, slices and output stages
are the same hardware in both. A design that elaborates and passes against the
model therefore does not rely on behavior outside the declared contract.
Select it by pairing a model backing with the SRAM functor:

```dart
final logical = MemoryConfiguration(sramFunctor: sram); // The default backing.
final modeled =
    MemoryConfiguration(backing: MemoryBacking.model, sramFunctor: sram);
final mapped =
    MemoryConfiguration(backing: MemoryBacking.sram, sramFunctor: sram);
```

The default simulates one sparse model of the whole memory, which is the
fastest and elaborates nothing per macro. It follows the mapping's contract
and [reports an access that breaks it](memory.md#contract-enforcement). The
model backing simulates the mapped structure, so it also shows how that
mapping responds to such an access. The SRAM backing elaborates the macros
themselves.

Under each backing the same requests are accepted or refused, read data
arrives in the same cycle, and `restrictions` are identical. Without an
`sramFunctor`, a model backing remains the unrestricted sparse model described
under [synchronous memory software backing](memory_models.md#synchronous-memory-software-backing).

The model of an external macro is a `SynchronousRamModel`. It keeps words in a
sparse `MemoryModel` and reproduces the behavior a client can observe:

| Contract | Model behavior |
| --- | --- |
| `readFirst`, `writeFirst` | A read of the address being written returns the old or the new word. |
| `undefined` | The bits being written read as X; other bits return stored data. |
| `noChange` | The read data repeats its previous value. |
| No storage reset | Bits read as X until written, and words are kept through reset. |
| Clear-to-zero reset | Reset clears every word. |
| Unused addresses | An enabled read at or above the entry count returns X with `valid`; such a write is ignored. |
| Access rules, when given | A `SynchronousRamAccessChecker` reports an access that breaks the promise, writes to one word, or an unused address; see [contract enforcement](memory.md#contract-enforcement). |

This behavior is structural around the sparse storage, so Dart simulation and
generated Verilog agree, including the X values. The model also exports
SystemC: `generateSystemC` emits a four-state model that reproduces the same X
values. In a two-state hierarchy, select each `SynchronousRamModel` as a
behavioral leaf; unknown read data is then reported as an error while `valid`
is high, and is not checked otherwise. Simulating the mapped memory itself,
not its model, still requires the macro's own implementation from the target
flow.

`accessChecked()` gives the model and the mapped memory the same response to
an access outside the memory. It reports each violation through a
`MemoryAccessViolationReporter`: a severe log entry in a ROHD-VF test, or the
supplied `onViolation` callback, in Dart simulation, and `$error` in generated
SystemVerilog. Apply it outermost. The offending access never reaches the
macro, so the response does not depend on how the macro treats an unused
address.

The reporter has only a custom SystemVerilog definition. A SystemC hierarchy
that contains one must select it as a behavioral leaf, alongside the storage
models. Its SystemC model reports with `SC_REPORT_ERROR`, which stops
simulation unless the report handler is configured otherwise.

## Banked memories

`BankedSynchronousMemory` composes a flat memory from independently addressed
banks that share read latency and read-under-write behavior. `bankMapping`
selects the bank:

| Mapping | Bank | Row | Use |
| --- | --- | --- | --- |
| `lowAddressBits`, `modulo` | Address modulo the bank count | The quotient | Interleaves consecutive addresses, so simultaneous accesses to neighboring addresses reach different banks. |
| `highAddressBits` | The high address bits | The low bits | Gives each bank a contiguous range of a power-of-two number of rows, for a memory split only because a macro is too shallow. Only the last bank can be shorter. |

Each bank receives its row address, no wider than its depth needs, and its
backing is checked against the depth of a bank, not of the whole memory.
`outputStages` registers the selected read data and `valid`; the memory's
`readLatency` is then the bank latency plus those stages.

`MemoryBankAdmission` grants requests under a
`SynchronousMemoryBankConflictPolicy`: `disallow` grants only conflict-free
requests, `lowestPortWins` grants the lowest-numbered competing port, and
`stall` grants nothing while any conflict exists. The memory exposes the
result as `admissionGrants`; a caller retains a denied request and retries it
later. Which requests compete depends on the banks:

- By default any two requests to one bank compete, which is what a bank with
  one shared port requires.
- With `independentReadWritePorts`, a bank's read and write ports are
  separate, so only two writes, or two reads, to one bank compete. A read of
  the address being written follows `readUnderWrite`. A memory with one write
  and one read port then never denies a request and builds no admission
  logic.

A bank is given every port of a kind when its backing accepts that many. When
the backing accepts only one, the ports share it, which admission makes safe.
1R1W macros can therefore back a memory with several write and read ports.

```dart
// A 32K x 64 byte-masked memory from 32 contiguous 1K macros, with a
// registered read mux: readLatency is 2.
final memory = BankedSynchronousMemory(
  clk, reset, [write], [read],
  entryCount: 32768,
  bankCount: 32,
  bankMapping: SynchronousMemoryBankMapping.highAddressBits,
  independentReadWritePorts: true,
  outputStages: 1,
  memoryFunctor: macro1kx64,
);
```

`BankAddressMapper` provides the address split used by both. For an
interleaved mapping the bank is the address modulo the bank count and the row
is the quotient: power-of-two counts use low address bits and a shift, and
other counts use constant modulo and division. For `highAddressBits`, which
requires `entryCount`, the bank is the high address bits and the row the low
bits. Its optional `entryCount` produces an `inRange` flag. The coordinates
match `SynchronousMemoryBankTopology`, which also gives each bank's depth and
row address width, so a software model and the hardware agree. Use the mapper
directly when a design needs the same banking outside these components.
For software address layouts, use `BankedMemoryLayout` with
`MemoryBankingPolicy.highAddressBits` to match this mapping. Its existing
`contiguous` policy instead balances entries across banks and can give
different boundaries for uneven depths.

```dart
final mapper = BankAddressMapper(address, bankCount: 3, entryCount: 9);
// mapper.bank, mapper.row, and mapper.inRange
```
