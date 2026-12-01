# Memory backend benchmarks

This benchmark compares existing ROHD-HCL memory implementations and their
behavioral models. It measures **whole-process runtime and peak resident
memory**, not synthesized RAM area, allocated payload bytes alone, or a sum of
unrelated process peaks.

## Reproduce

From the repository root on Linux, with Dart, g++, SystemC, Icarus Verilog,
`timeout`, and Bash installed:

```sh
dart run tool/memory_benchmark.dart \
  --sizes=16,64,256 --cycles=2000 --repeats=3 \
  --timeout=180 --memory-mib=3072 --output=/tmp/hcl-memory-bench
```

The output directory must be new or empty. Cases execute sequentially, with a
fresh process for every trial. Each child has a 180-second wall-time limit and
a 3072-MiB virtual-address-space limit by default; the latter is a safety bound,
not the measured resident-memory footprint. Failed and timed-out stages are
recorded explicitly and make the runner exit nonzero. Unsupported combinations
are recorded separately, never replaced with an unrelated model.

Outputs include:

- `results.jsonl`: per-trial wall/CPU time, peak RSS, stage, status and errors.
- `summary.csv`: raw medians, runtime range, matched empty-harness baselines,
  signed adjusted estimates, simulation timing where available, and separate
  compilation time/peak RSS.
- `environment.json`: compiler/runtime versions, CPU, base commit and dirty
  worktree status.
- Per-case inputs, reference outputs, generated sources, executables and logs.

Regenerate a summary without running simulations:

```sh
dart run tool/memory_benchmark.dart --summarize=/tmp/hcl-memory-bench
```

`--families=...`, `--sizes=...`, `--cycles=...` and `--repeats=...` select smaller
or larger sweeps. Sizes must be powers of two, at least four.

## Scope and comparable boundaries

All payloads/keys/registers are 32 bits. Each size is an entry count, not bytes.
The cache size counts resident lines; its opaque metadata and sparse backing
store are additional state. These are representative configurations, not an
exhaustive sweep of every memory module, port count, payload type or policy.

| Family | Workload | Comparison |
| --- | --- | --- |
| Register file | One write and one asynchronous read; complete initialization, then mixed writes/read addresses | Flop RTL versus register-file `MemoryModel` |
| Synchronous memory | One write and one registered read; read-first collisions and clear-to-zero reset | Synchronous register-file RTL versus finite sparse `MemoryModel` |
| Inferred SRAM | One write and one registered read; full initialization then mixed traffic | Its existing sparse Dart simulation and RTL/behavioral exports; **not two different ROHD storage implementations** |
| FIFO | Fill, simultaneous dequeue/enqueue while full, drain, idle | Flop versus software payload backing in ROHD; whole-FIFO native models |
| Async FIFO | Independent clock enables, conservative fill/drain traffic and CDC settling gaps | Flop versus software payload backing in ROHD; whole-FIFO native models |
| Parallel associative memory | Full indexed initialization, then updates, invalidations, hits and misses | Parallel RTL versus behavioral parallel memory |
| Concurrent cache | Initial resident fills, then two-port request slots with response/eviction backpressure | Concurrent behavioral cache across backends; **no serialized-RTL comparison** |
| CSR | Initialize all registers, then mapped/unmapped reads and mixed writes/enables | RTL `CsrTop` versus its software model |

Two reset cycles and `size` initialization cycles precede the requested 2000
workload cycles. Each cycle has setup, rising-edge and falling-edge samples:
2018/2066/2258 total cycles, or 6048/6192/6768 checked frames after reset.
Cache traffic includes a 16-cycle drain gap after initialization and legal
16-cycle transaction slots. Requests are offered only when all are guaranteed
to transfer; a runtime assertion rejects backpressure on a pulsed request.
FIFO requests are checked against pre-edge full/empty flags to prohibit
overflow/underflow. Async clocks include simultaneous and independent edges;
this is an event-driven clock-enable workload, not an analog CDC stress test.

The ROHD model creates a reference trace once, outside measured trials. Every
ROHD RTL/model trial and native run checks every post-reset output sample
against that trace. Invalid payloads are normalized only when the protocol
declares them invalid; X bits elsewhere are compared, not coerced to zero.
This is a backend-equivalence check, not an independent proof of the reference
model's architecture. Focused tooling tests also corrupt the reference to
verify that Dart, Verilog and SystemC reject mismatches.

### Current backend availability

Register-file and finite synchronous-memory behavioral Verilog are now
implemented; CSR behavioral Verilog was brought in with the NVDLA model changes.
The historical sweep below predates these legs; its measurements are preserved
separately rather than filled with estimates.

- ROHD/Dart model: all eight families.
- ROHD RTL: all listed families except the concurrent cache, which has no
  cycle-equivalent RTL.
- SystemC model: all eight families, using four-state ports.
- RTL Verilog: all families with a matching RTL boundary.
- Verilog model: all eight benchmark families. The addressed-memory
  implementation is finite; general unbounded `MemoryModel` configurations do
  not advertise this export.
- Structural **two-state** SystemC is deliberately not measured in this
  four-state sweep. Its omitted rows mean “outside this comparison,” not that
  SystemC RTL generation is universally unavailable.

## Measurement interpretation

Dart workers are compiled **AOT once**, not run under the JIT. The common AOT
compilation is reported separately. Native SystemC uses
`g++ -std=c++17 -O2 -lsystemc`; Verilog uses Icarus `-g2012` and `vvp`.
Generation, native compilation, and execution are distinct stages.

The Linux measurement helper uses a monotonic clock around `fork`/`exec`/`wait4`
and reports `ru_maxrss` in KiB. Thus native sub-10-ms runs are not rounded to
zero as they can be by a two-decimal `/usr/bin/time` display. The outer Dart
launcher's own elapsed time is retained for diagnostics, but is **not** the
runtime used in the tables. Peak RSS includes runtime libraries, simulator
state, input vectors, expected outputs, checking logic and allocator overhead.
Compilation RSS is a separate peak and must not be added to execution RSS.

ROHD additionally reports construction, build and simulation-loop timing plus
RSS samples before/after elaboration. SystemC reports its simulation-loop
timing after loading inputs. Icarus has no portable wall-clock loop timer in
this harness, so its simulation-only field is blank; its **whole-process
runtime**, including vector loading and checking, is measured.
Compare whole-process runtime across backends; do not treat these differently
bounded internal timers as identical measurements.

### Matched empty-harness baselines

Every family/size records three additional baseline groups: ROHD AOT, Icarus,
and SystemC. Each runs the same number of recorded input vectors with identical
port widths, scheduling, and output comparison, but contains no memory
component and produces zero outputs. Both actual and empty ROHD trials load
the recorded inputs, rather than computing a workload only for one side.
Native empty harnesses reuse the real testbench generators. All baseline runs
verify their own zero-valued reference; they do not bypass the checker.

The corresponding runtime's baseline is shared by its RTL/model results for
that family/size. Three isolated-process repetitions are measured by default.
CSV fields retain **raw** `wall_ms` and `peak_rss_mib` alongside:

- `baseline_trials` / `baseline_status`: `ok`, `incomplete`, or `unavailable`
  baseline evidence. Only `ok` baseline groups produce adjustments.
- `baseline_wall_ms` / `baseline_peak_rss_mib`: median empty process costs.
- `wall_delta_ms` / `peak_rss_delta_mib`: **difference of medians**,
  actual minus baseline. Negative results are retained, not clamped.

Adjusted RSS is a **difference between process peaks**, not exact allocated
component memory: allocator granularity, noncoincident peaks, runtime behavior,
and shared-host noise remain. Small or negative deltas mean the component's
increment cannot be resolved reliably, not that it consumes negative memory.
The same caveat applies to startup-dominated runtime differences. No fixed
40-MiB deduction is assumed. Baseline compilation is recorded separately as
`baseline_compile`; execution and compilation peaks are never added or mixed.
Summarizing historical runs without baselines leaves adjusted fields empty.

The host is shared, with no CPU pinning or exclusive allocation. Trial medians
and minimum/maximum runtime are retained. Results demonstrate behavior for this
workload and configuration, not universal simulator rankings. Small designs
are particularly sensitive to fixed startup costs and benchmark-driver memory.

## Current results with baselines: 2026-11-30

The [baseline-aware CSV](memory_backends_2026-11-30_baselined.csv) contains
**114 complete component groups / 342 matching trials**, plus **72 matched
baseline groups / 216 passing trials**. Each group has three repetitions.
All eight families have ROHD/Dart, Verilog, and SystemC model measurements at
16, 64, and 256 entries. Matching RTL is also measured except for the
concurrent cache, which has no equivalent RTL boundary. The earlier
[2026-11-13 baseline-aware CSV](memory_backends_2026-11-13_baselined.csv) is
retained for historical comparison.

The sweep was run on commit
`95ef34bb5e00d39799a9a1e69a6a9ed6433e32d5` with Dart 3.13.2, g++ 13.3.0,
Icarus 12.0, and a shared WSL2 Linux host. The 256-entry ROHD associative RTL
trial hit the 180-second limit; a follow-up used an 1800-second limit, and all
three trials completed and matched all **6768 checked frames**:

- Wall times: **352.664, 373.904, and 400.755 seconds**.
- Median wall time: **373.904 seconds (6 minutes 14 seconds)**.
- Median peak RSS: **620.30 MiB**, with trial peaks of 616.04–621.25 MiB.

The merged CSV marks the five follow-up rows with `source_run`; the other 109
rows are from the full sweep. To reproduce the associative follow-up:

```sh
dart run tool/memory_benchmark.dart \
  --families=associative --sizes=256 --cycles=2000 --repeats=3 \
  --timeout=1800 --memory-mib=3072 --output=/tmp/hcl-associative-extended
```

### What the empty tests actually cost

Ranges below are the minimum/maximum **per-case medians** across the 24
family/size boundaries, not trial confidence intervals:

| Runtime | Empty wall time, ms | Empty peak RSS, MiB |
| --- | ---: | ---: |
| ROHD AOT | 84.453–595.466 | 45.29–66.03 |
| Icarus | 21.692–109.321 | 8.06–10.02 |
| SystemC | 11.241–58.240 | 9.06–16.27 |

Process and harness overhead remains significant and **is not a universal
constant**; boundary widths and vector/checker allocations also matter. Across
ROHD/Dart model cases, the difference between actual and empty process peaks
ranged from **−1.12 to +1.01 MiB**. These measurements do not resolve
component-only memory reliably for those models, but do resolve the much larger
elaborated RTL footprints for several families.

### ROHD/Dart at 256 entries: raw → adjusted

Time is whole-process seconds; memory is peak-process MiB. Adjusted values
subtract the matched empty median. Negative memory estimates are intentional.

| Family | RTL seconds | RTL MiB | Model seconds | Model MiB |
| --- | ---: | ---: | ---: | ---: |
| Register file | 72.428 → 72.295 | 181.96 → 135.23 | 1.498 → 1.365 | 47.60 → 0.87 |
| Synchronous memory | 1.459 → 1.351 | 58.50 → 11.44 | 0.127 → 0.020 | 47.60 → 0.54 |
| Inferred SRAM | 0.108 → 0.000 | 47.09 → −0.23 | 0.117 → 0.010 | 47.55 → 0.23 |
| FIFO | 42.162 → 42.065 | 183.63 → 136.53 | 0.864 → 0.767 | 47.41 → 0.31 |
| Async FIFO | 41.984 → 41.882 | 182.70 → 135.81 | 0.751 → 0.648 | 47.77 → 0.88 |
| Associative | 373.904 → 373.308 | 620.30 → 554.28 | 16.033 → 15.438 | 64.91 → −1.12 |
| Concurrent cache | n/a | n/a | 0.235 → −0.007 | 54.29 → 0.53 |
| CSR | 9.326 → 9.214 | 62.56 → 15.55 | 0.150 → 0.039 | 46.71 → −0.29 |

The SRAM columns exercise the same existing ROHD implementation, not separate
flop/software backings. Their small differences illustrate measurement noise.
Do not compute speedups from near-zero or negative adjusted values.

### Native execution at 256 entries

The following are baseline-adjusted whole-process **milliseconds**. Raw times,
matched baselines, all RSS estimates, trial ranges, and separate compilation
costs remain in the CSV.

| Family | RTL Verilog | Model Verilog | Model SystemC |
| --- | ---: | ---: | ---: |
| Register file | 2101.245 | 609.689 | 193.711 |
| Synchronous memory | 7107.845 | 30.254 | 6.160 |
| Inferred SRAM | 4.288 | 14.010 | −0.236 |
| FIFO | 1277.563 | 413.313 | 111.796 |
| Async FIFO | 1329.455 | 409.782 | 49.046 |
| Associative | 17227.992 | 6021.844 | 2417.238 |
| Concurrent cache | n/a | 655.070 | 10.457 |
| CSR | 429.008 | 313.777 | 12.656 |

Native model RSS increments remain small: SystemC estimates ranged from −0.01
to +0.98 MiB; Verilog ranged from −0.10 to +4.92 MiB. Across the complete CSV,
six time deltas and 21 RSS deltas were negative. These are retained as evidence
of measurement resolution and shared-host noise.

## Historical results without baselines: 2026-11-13

Host: Intel Core i7-1185G7, 8 logical CPUs; Linux x86-64.
Dart 3.13.2, g++ 13.3.0, Icarus 12.0, SystemC 2.3.4.
Base commit: `30907a722d8982ca699ef02c6c1de8b042a86832`, with the local memory-model
and benchmark changes present. This was not an exclusive-host run.

**312 execution trials completed with matching outputs.** The 256-entry ROHD
RTL associative case exceeded the 180-second cap; subsequent trials for that
combination were not attempted. Its peak RSS was captured on a bounded retry.
There were no functional mismatches. Only finalized legal traffic is included:
FIFO/cache measurements were rerun after strengthening their drivers' protocol
legality checks; initial exploratory measurements were discarded.

The [complete successful-case CSV](memory_backends_2026-11-13.csv) contains all
three sizes, trial counts, runtime ranges, internal timing and compilation
measurements. Per-trial JSON and environment metadata are supplied as separate
benchmark deliverables. Missing CSV simulation-only fields are deliberate;
unsupported or censored cases are not given success-shaped numeric rows.

### ROHD: RTL versus software backing/model

Each cell is **median process runtime in ms / median peak RSS in MiB** over
three fresh-process trials. Runtime includes startup, construction, build,
simulation and checking, but excludes AOT compilation and source export.

| Family | Entries | ROHD RTL: ms / MiB | ROHD model: ms / MiB |
| --- | ---: | ---: | ---: |
| Register file | 16 | 233.63 / 46.14 | 112.28 / 44.48 |
| Register file | 64 | 545.60 / 47.89 | 197.68 / 45.38 |
| Register file | 256 | 1935.15 / 59.40 | 399.92 / 45.89 |
| Synchronous memory | 16 | 185.51 / 46.12 | 101.53 / 44.73 |
| Synchronous memory | 64 | 334.50 / 47.23 | 114.38 / 44.71 |
| Synchronous memory | 256 | 3232.83 / 57.76 | 184.11 / 45.49 |
| Inferred SRAM* | 16 | 199.49 / 44.62 | 138.20 / 44.50 |
| Inferred SRAM* | 64 | 116.42 / 44.50 | 136.41 / 44.60 |
| Inferred SRAM* | 256 | 150.73 / 44.66 | 129.27 / 44.79 |
| FIFO | 16 | 204.57 / 46.88 | 187.76 / 46.06 |
| FIFO | 64 | 430.26 / 49.14 | 188.57 / 46.33 |
| FIFO | 256 | 1538.01 / 61.02 | 376.22 / 47.04 |
| Async FIFO | 16 | 176.91 / 46.89 | 162.15 / 45.52 |
| Async FIFO | 64 | 376.17 / 48.65 | 189.69 / 46.13 |
| Async FIFO | 256 | 1389.64 / 59.80 | 430.31 / 46.72 |
| Associative | 16 | 12543.57 / 74.76 | 1371.24 / 48.79 |
| Associative | 64 | 74320.16 / 183.50 | 6255.70 / 51.57 |
| Associative | 256 | >180000 / >=614.98† | 27551.94 / 63.25 |
| Concurrent cache | 16 | Not comparable | 153.56 / 50.19 |
| Concurrent cache | 64 | Not comparable | 242.61 / 50.64 |
| Concurrent cache | 256 | Not comparable | 193.25 / 51.43 |
| CSR | 16 | 469.50 / 47.25 | 180.48 / 44.55 |
| CSR | 64 | 1660.14 / 49.81 | 130.17 / 44.74 |
| CSR | 256 | 12139.39 / 60.95 | 203.53 / 45.79 |

*Both SRAM rows use the **same Dart sparse implementation**. Their differences
are measurement noise, not evidence that selecting a second ROHD SRAM mode
improves performance.

†Censored, not a median: the retry observed 614.98 MiB peak RSS before timeout.
The eventual completed-run runtime and peak RSS are unknown; both table values
are lower bounds. CPU time can exceed wall time because the Dart runtime can
use additional threads.

### Native backends at 256 entries

Cells again show **median whole-process ms / peak RSS MiB**. The CSV includes
the 16- and 64-entry measurements as well.

| Family | Verilog RTL | Behavioral Verilog | Behavioral SystemC |
| --- | ---: | ---: | ---: |
| Register file | 175.66 / 8.56 | Not advertised | 198.43 / 10.91 |
| Synchronous memory | 382.37 / 8.45 | Not advertised | 36.60 / 10.17 |
| Inferred SRAM | 51.61 / 8.13 | 39.30 / 8.22 | 35.11 / 10.14 |
| FIFO | 156.02 / 8.75 | 470.56 / 8.32 | 139.73 / 9.34 |
| Async FIFO | 120.40 / 8.58 | 380.95 / 8.39 | 66.55 / 9.33 |
| Associative | 16718.50 / 54.20 | 8109.64 / 10.20 | 6121.68 / 16.52 |
| Concurrent cache | Not comparable | 773.80 / 9.23 | 36.23 / 10.91 |
| CSR | 435.88 / 9.63 | Not advertised | 38.48 / 10.27 |

### Compilation is not free

The common Dart AOT executable took **14.42 s**, peaking at **365.26 MiB**.
It is reused across the entire sweep. Native compile costs are per generated
configuration and can likewise be amortized when reusing an executable.
The following are single compile measurements, not three-trial medians:

| SystemC model, 256 entries | Compile seconds | Compile peak MiB |
| --- | ---: | ---: |
| Register file | 70.77 | 894.5 |
| Synchronous memory | 6.85 | 221.0 |
| Inferred SRAM | 5.37 | 218.8 |
| FIFO | 4.37 | 204.1 |
| Async FIFO | 3.84 | 201.6 |
| Associative | 5.84 | 230.3 |
| Concurrent cache | 5.14 | 266.3 |
| CSR | 6.44 | 234.1 |

The register-file SystemC compile peak is particularly important: its smaller
execution footprint does **not** make its one-off compilation cheaper.
Icarus compile time/peak RSS and source-export costs are retained in the raw
results; compile measurements are also included in the CSV.

## Historical conclusions (unadjusted run)

- **Software models are useful inside ROHD already.** At 256 entries, measured
  whole-process speedups versus ROHD RTL were 4.84x for register files, 17.56x
  for synchronous memory, 4.09x for FIFO, 3.23x for async FIFO and 59.64x for CSR.
  Corresponding process memory dropped from roughly 58–61 MiB to 45–47 MiB.
  Small 16-entry FIFOs offered much less benefit.
- **Associative circuitry is the strongest memory-scaling signal.** At 64
  entries, ROHD model versus RTL was 6.26 versus 74.32 seconds and 51.57 versus
  183.50 MiB. At 256 entries, the model finished in 27.55 seconds/63.25 MiB;
  RTL exceeded 180 seconds and had already reached 614.98 MiB.
- **SystemC is attractive for repeated runs of several models**, particularly
  synchronous RAM, CSR, and the concurrent cache, provided compilation is
  amortized. It is not always faster than RTL Verilog: the register-file
  SystemC run here was slightly slower.
- **Behavioral Verilog is not automatically a performance optimization.**
  Its FIFO, async FIFO and concurrent-cache models were slower than the
  alternatives in this workload. Their simulation algorithms are useful
  optimization targets, but benchmark results alone do not establish the
  implementation-level cause.
- **Native process memory is much smaller here**, around 8–17 MiB for most
  model runs, versus roughly 45–63 MiB for the ROHD model runs. This includes
  different runtime/driver overheads; it must not be interpreted as a
  storage-only compression ratio.
- **Do not choose a backend from runtime alone.** Include construction/build,
  export, compilation, expected executable reuse, protocol compatibility and
  required four-state/image semantics. These microbenchmarks do not measure
  full-system integration, snapshot throughput or hardware resource usage.
