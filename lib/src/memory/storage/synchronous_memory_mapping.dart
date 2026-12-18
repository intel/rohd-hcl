// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_memory_mapping.dart
// Mapping functors that build a synchronous memory from restricted ones.
//
// 2026 December 16
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/memory/storage/banked_memory_builder.dart';
import 'package:rohd_hcl/src/memory/storage/synchronous_ram_contents.dart';

/// Mapping functors: each returns a functor that lifts one restriction of
/// this one while preserving the client's contract.
///
/// A mapping functor advertises its own capabilities, derived from this
/// functor's, and divides each request into requests this functor accepts.
/// Read latency, collision behavior, masking and storage reset are passed
/// through unchanged, and a request that this functor cannot honor is
/// refused with its reason. Mappings can be chained, innermost first:
///
/// ```dart
/// final sram = macro
///     .widthTiled(sliceWidth: 32)
///     .depthTiled(tileEntryCount: 1024)
///     .outputRegistered();
/// ```
///
/// The [SynchronousMemoryFunctor.simulationModel] of a mapping is the same
/// mapping applied to this functor's model, so the model and the mapped
/// memory accept the same requests and respond in the same cycles.
/// {@category Memory}
extension SynchronousMemoryMapping on SynchronousMemoryFunctor {
  /// Drops and reports every write that shares its address with another
  /// enabled write. Independent reads and writes to other addresses proceed.
  ///
  /// Any read of the rejected address sees the old word: no write to that
  /// address reaches the backing, even if the write masks are disjoint.
  SynchronousMemoryFunctor withDistinctWriteAddresses(
          {void Function(String)? onViolation}) =>
      SynchronousMemoryFunctor(
          identity: '${identity}_distinctWrites',
          capabilities: capabilities.withDistinctWriteAddresses(),
          simulationModel: () => simulationModel.withDistinctWriteAddresses(
              onViolation: onViolation),
          resolve: (request) => resolve(request).contract,
          build: ({
            required clk,
            required reset,
            required writePorts,
            required readPorts,
            required entryCount,
            required readLatency,
            required writeLatency,
            required readUnderWrite,
            required name,
          }) {
            final blocked =
                List<Logic>.generate(writePorts.length, (_) => Const(0));
            final violations = <String, Logic>{};
            for (var left = 0; left < writePorts.length; left++) {
              for (var right = left + 1; right < writePorts.length; right++) {
                final a = writePorts[left];
                final b = writePorts[right];
                final collision = a.en & b.en & a.addr.eq(b.addr);
                violations['write ports $left and $right address the same word '
                    'in one cycle'] = collision;
                blocked[left] = blocked[left] | collision;
                blocked[right] = blocked[right] | collision;
              }
            }
            if (violations.isNotEmpty) {
              MemoryAccessViolationReporter(clk, reset, violations,
                  onViolation: onViolation, name: '${name}_write_conflicts');
            }
            final inner = resolve(SynchronousMemoryBuildScope.request!);
            final contents = inner.instantiate(
                clk: clk,
                reset: reset,
                writePorts: violations.isEmpty
                    ? writePorts
                    : [
                        for (final (index, port) in writePorts.indexed)
                          _writePortLike(port, port.addrWidth)
                            ..en.gets(port.en & ~blocked[index])
                            ..addr.gets(port.addr)
                            ..data.gets(port.data)
                            .._maskFrom(port),
                      ],
                readPorts: readPorts,
                name: name);
            SynchronousMemoryBuildScope.publishContents(contents);
          });

  /// Builds memories of any depth from tiles of at most [tileEntryCount].
  ///
  /// The high address bits select a tile and the low bits address a row
  /// within it, so each tile holds a contiguous address range and receives
  /// only its row address. One tile is enabled for each access, and the
  /// last tile is shorter when the depth is not a multiple of the tile
  /// depth, but never shorter than this functor's minimum depth.
  ///
  /// [tileEntryCount] must be a power of two of at least two. It defaults
  /// to the largest power of two within this functor's advertised depth.
  /// A request that fits one tile is passed through unchanged.
  ///
  /// The read-data selection after the tiles is combinational. Add
  /// [outputRegistered] when many tiles make it timing-critical.
  SynchronousMemoryFunctor depthTiled({int? tileEntryCount}) {
    final limit = capabilities.maximumEntryCount;
    if (tileEntryCount == null && limit == null) {
      throw ArgumentError('Specify tileEntryCount for a memory '
          'implementation without a maximum entry count.');
    }
    final tile = tileEntryCount ?? (1 << (limit!.bitLength - 1));
    if (tile < 2 || tile & (tile - 1) != 0) {
      throw ArgumentError.value(tile, 'tileEntryCount',
          'The tile depth must be a power of two of at least two.');
    }
    if (tile < capabilities.minimumEntryCount ||
        limit != null && tile > limit) {
      throw ArgumentError.value(
          tile,
          'tileEntryCount',
          'Memory implementation $identity supports entry counts '
              '${capabilities.minimumEntryCount}..${limit ?? 'unbounded'}.');
    }
    final rowBits = tile.bitLength - 1;
    final minimumDepth = capabilities.minimumEntryCount;

    List<int>? tileDepths(int entryCount) => entryCount <= tile
        ? null
        : [
            for (var base = 0; base < entryCount; base += tile)
              max(min(tile, entryCount - base), minimumDepth),
          ];

    return SynchronousMemoryFunctor(
        identity: '${identity}_depth$tile',
        capabilities: _mappedCapabilities(capabilities,
            anyEntryCount: true, separateReadClock: true),
        simulationModel: () => simulationModel.depthTiled(tileEntryCount: tile),
        resolve: (request) {
          final depths = tileDepths(request.entryCount);
          for (final depth in depths?.toSet() ?? {request.entryCount}) {
            _resolveInner(
                this,
                _subRequest(request,
                    entryCount: depth,
                    addrWidth: depths == null ? null : rowBits,
                    access: request.access.limitsOnly));
          }
          return _contractFor(this, request);
        },
        build: (
            {required clk,
            required reset,
            required writePorts,
            required readPorts,
            required entryCount,
            required readLatency,
            required writeLatency,
            required readUnderWrite,
            required name}) {
          final depths = tileDepths(entryCount);
          if (depths == null) {
            final inner = this(
                clk: clk,
                reset: reset,
                writePorts: writePorts,
                readPorts: readPorts,
                entryCount: entryCount,
                readLatency: readLatency,
                writeLatency: writeLatency,
                readUnderWrite: readUnderWrite,
                access: SynchronousMemoryBuildScope.access.limitsOnly,
                name: name);
            SynchronousMemoryBuildScope.publishContents(inner.contents);
            return;
          }
          final tileWidth = writePorts.isNotEmpty
              ? writePorts.first.addrWidth - rowBits
              : readPorts.first.addrWidth - rowBits;
          Logic selects(Logic address, int index) =>
              address.getRange(rowBits).eq(Const(index, width: tileWidth));

          final tileReads = <List<SynchronousReadDataPortInterface>>[];
          final contents =
              <({int base, int low, SynchronousRamContents? contents})>[];
          for (final (index, depth) in depths.indexed) {
            final writes = [
              for (final source in writePorts)
                _writePortLike(source, rowBits)
                  ..en.gets(source.en & selects(source.addr, index))
                  ..addr.gets(source.addr.getRange(0, rowBits))
                  ..data.gets(source.data),
            ];
            for (final (port, source) in writePorts.indexed) {
              final target = writes[port];
              if (target is MaskedDataPortInterface &&
                  source is MaskedDataPortInterface) {
                target.mask <= source.mask;
              }
            }
            final reads = [
              for (final source in readPorts)
                SynchronousReadDataPortInterface<Logic>.typed(
                    source.data, rowBits)
                  ..en.gets(source.en & selects(source.addr, index))
                  ..addr.gets(source.addr.getRange(0, rowBits)),
            ];
            final inner = this(
                clk: clk,
                reset: reset,
                writePorts: writes,
                readPorts: reads,
                entryCount: depth,
                readLatency: readLatency,
                writeLatency: writeLatency,
                readUnderWrite: readUnderWrite,
                access: SynchronousMemoryBuildScope.access.limitsOnly,
                name: '${name}_tile_$index');
            tileReads.add(reads);
            contents
                .add((base: index * tile, low: 0, contents: inner.contents));
          }
          SynchronousMemoryBuildScope.publishContents(RamContentsBuilder.tile(
              entryCount: entryCount,
              dataWidth: (writePorts.firstOrNull ?? readPorts.first).dataWidth,
              children: contents));

          // At most one tile responds, so the responses can be merged
          // without a priority chain.
          for (final (port, read) in readPorts.indexed) {
            read.valid <=
                [for (final reads in tileReads) reads[port].valid]
                    .concat()
                    .or();
            read.data <=
                [
                  for (final reads in tileReads)
                    reads[port].data.packed &
                        reads[port].valid.replicate(read.dataWidth),
                ].reduce((left, right) => left | right);
          }
        });
  }

  /// Builds memories of any width from bit slices of at most [sliceWidth].
  ///
  /// Every slice receives the same address and enables. A masked write is
  /// divided with its data, so each mask segment must lie within one slice:
  /// [sliceWidth] must be a multiple of the port's mask segment width. The
  /// last slice is narrower when the width is not a multiple of the slice
  /// width, but never narrower than this functor's minimum width; unused
  /// high bits are written as zero and discarded on reads.
  ///
  /// [sliceWidth] defaults to this functor's maximum data width. A request
  /// that fits one slice is passed through unchanged. Sliced words are
  /// packed, so a payload with unpacked dimensions is refused.
  SynchronousMemoryFunctor widthTiled({int? sliceWidth}) {
    final limit = capabilities.maximumDataWidth;
    if (sliceWidth == null && limit == null) {
      throw ArgumentError('Specify sliceWidth for a memory implementation '
          'without a maximum data width.');
    }
    final slice = sliceWidth ?? limit!;
    if (slice < capabilities.minimumDataWidth ||
        limit != null && slice > limit) {
      throw ArgumentError.value(
          slice,
          'sliceWidth',
          'Memory implementation $identity supports data widths '
              '${capabilities.minimumDataWidth}..${limit ?? 'unbounded'}.');
    }
    final minimumWidth = capabilities.minimumDataWidth;

    // The used width of each slice, and the possibly wider width presented
    // to this functor.
    List<({int low, int used, int width})>? slices(int dataWidth) =>
        dataWidth <= slice
            ? null
            : [
                for (var low = 0; low < dataWidth; low += slice)
                  (
                    low: low,
                    used: min(slice, dataWidth - low),
                    width: max(min(slice, dataWidth - low), minimumWidth),
                  ),
              ];

    return SynchronousMemoryFunctor(
        identity: '${identity}_width$slice',
        capabilities: _mappedCapabilities(capabilities,
            anyDataWidth: true, separateReadClock: true),
        simulationModel: () => simulationModel.widthTiled(sliceWidth: slice),
        resolve: (request) {
          final parts = slices(request.dataWidth);
          for (final segment in request.maskSegmentWidths ?? const <int?>[]) {
            if (segment != null &&
                parts != null &&
                parts.any((part) =>
                    part.low % segment != 0 ||
                    part.used % segment != 0 ||
                    part.width % segment != 0)) {
              throw ArgumentError('Mask segments of $segment bits do not '
                  'align with $slice-bit slices. Choose a sliceWidth that is '
                  'a multiple of the mask segment width.');
            }
          }
          for (final width in parts?.map((part) => part.width).toSet() ??
              {request.dataWidth}) {
            _resolveInner(this, _subRequest(request, dataWidth: width));
          }
          return _contractFor(this, request);
        },
        build: (
            {required clk,
            required reset,
            required writePorts,
            required readPorts,
            required entryCount,
            required readLatency,
            required writeLatency,
            required readUnderWrite,
            required name}) {
          final ports = <DataPortInterface>[...writePorts, ...readPorts];
          final parts = slices(ports.first.dataWidth);
          if (parts == null) {
            final inner = this(
                clk: clk,
                reset: reset,
                writePorts: writePorts,
                readPorts: readPorts,
                entryCount: entryCount,
                readLatency: readLatency,
                writeLatency: writeLatency,
                readUnderWrite: readUnderWrite,
                access: SynchronousMemoryBuildScope.access,
                name: name);
            SynchronousMemoryBuildScope.publishContents(inner.contents);
            return;
          }
          if (ports.any((port) => _hasUnpackedDimensions(port.data))) {
            throw ArgumentError('Width tiling stores packed slices and '
                'cannot divide a payload with unpacked dimensions.');
          }
          final addrWidth = ports.first.addrWidth;
          final sliceReads = <List<SynchronousReadDataPortInterface>>[];
          final contents =
              <({int base, int low, SynchronousRamContents? contents})>[];
          for (final (index, part) in parts.indexed) {
            final writes = <DataPortInterface>[];
            for (final source in writePorts) {
              final DataPortInterface target;
              if (source is MaskedDataPortInterface) {
                final segment = source.segmentWidth;
                if (part.low % segment != 0 ||
                    part.used % segment != 0 ||
                    part.width % segment != 0) {
                  throw ArgumentError('Mask segments of $segment bits do '
                      'not align with $slice-bit slices. Choose a sliceWidth '
                      'that is a multiple of the mask segment width.');
                }
                final masked = MaskedDataPortInterface<Logic>(
                    part.width, addrWidth,
                    segmentWidth: segment);
                masked.mask <=
                    source.mask
                        .getRange(part.low ~/ segment,
                            (part.low + part.used) ~/ segment)
                        .zeroExtend(masked.mask.width);
                target = masked;
              } else {
                target = DataPortInterface<Logic>(part.width, addrWidth);
              }
              target.en <= source.en;
              target.addr <= source.addr;
              target.data <=
                  source.data.packed
                      .getRange(part.low, part.low + part.used)
                      .zeroExtend(part.width);
              writes.add(target);
            }
            final reads = [
              for (final source in readPorts)
                SynchronousReadDataPortInterface<Logic>(part.width, addrWidth)
                  ..en.gets(source.en)
                  ..addr.gets(source.addr),
            ];
            final inner = this(
                clk: clk,
                reset: reset,
                writePorts: writes,
                readPorts: reads,
                entryCount: entryCount,
                readLatency: readLatency,
                writeLatency: writeLatency,
                readUnderWrite: readUnderWrite,
                access: SynchronousMemoryBuildScope.access,
                name: '${name}_slice_$index');
            sliceReads.add(reads);
            contents.add((base: 0, low: part.low, contents: inner.contents));
          }
          SynchronousMemoryBuildScope.publishContents(RamContentsBuilder.tile(
              entryCount: entryCount,
              dataWidth: ports.first.dataWidth,
              children: contents));
          for (final (port, read) in readPorts.indexed) {
            read.valid <= sliceReads.first[port].valid;
            read.data <=
                [
                  for (final (index, part) in parts.indexed)
                    sliceReads[index][port].data.getRange(0, part.used),
                ].rconcat();
          }
        });
  }

  /// Registers read data and `valid` for [stages] cycles after this memory.
  ///
  /// The returned functor's read latency is this functor's plus [stages],
  /// and it is advertised that way: a request for less is refused. Use it
  /// to cut the read-data path after [depthTiled] selection.
  SynchronousMemoryFunctor outputRegistered({int stages = 1}) {
    if (stages < 1) {
      throw ArgumentError.value(stages, 'stages', 'Must be positive.');
    }
    return SynchronousMemoryFunctor(
        identity: '${identity}_oreg$stages',
        capabilities: _mappedCapabilities(capabilities,
            extraReadLatency: stages, separateReadClock: true),
        simulationModel: () => simulationModel.outputRegistered(stages: stages),
        resolve: (request) {
          _resolveInner(this,
              _subRequest(request, readLatency: request.readLatency - stages));
          return _contractFor(this, request);
        },
        build: (
            {required clk,
            required reset,
            required writePorts,
            required readPorts,
            required entryCount,
            required readLatency,
            required writeLatency,
            required readUnderWrite,
            required name}) {
          final reads = [
            for (final source in readPorts)
              SynchronousReadDataPortInterface<Logic>.typed(
                  source.data, source.addrWidth)
                ..en.gets(source.en)
                ..addr.gets(source.addr),
          ];
          this(
              clk: clk,
              reset: reset,
              writePorts: writePorts,
              readPorts: reads,
              entryCount: entryCount,
              readLatency: readLatency - stages,
              writeLatency: writeLatency,
              readUnderWrite: readUnderWrite,
              access: SynchronousMemoryBuildScope.access,
              name: name);
          // The added stages follow the read responses, in their domain.
          final readClk = SynchronousMemoryBuildScope.readClock ?? clk;
          final readReset = SynchronousMemoryBuildScope.readReset ?? reset;
          for (final (port, read) in readPorts.indexed) {
            var valid = reads[port].valid;
            var data = reads[port].data.packed;
            for (var stage = 0; stage < stages; stage++) {
              valid = flop(readClk, valid, reset: readReset);
              data = flop(readClk, data);
            }
            read.valid <= valid;
            read.data <= data;
          }
        });
  }

  /// Reports enabled accesses outside the memory and keeps them from it.
  ///
  /// An enabled read at or above the entry count returns X with `valid`
  /// asserted after the read latency, and such a write is dropped. Neither
  /// reaches this functor, so the response does not depend on how its
  /// implementation treats unused addresses. Each violation is reported
  /// through a [MemoryAccessViolationReporter], which calls [onViolation]
  /// in Dart simulation and `$error` in generated SystemVerilog.
  ///
  /// Apply this outermost. A memory whose entry count fills its address
  /// space has no unused addresses and is passed through unchanged.
  SynchronousMemoryFunctor accessChecked(
          {void Function(String message)? onViolation}) =>
      SynchronousMemoryFunctor(
          identity: '${identity}_checked',
          capabilities: _mappedCapabilities(capabilities),
          simulationModel: () =>
              simulationModel.accessChecked(onViolation: onViolation),
          resolve: (request) {
            _resolveInner(this, request);
            return _contractFor(this, request);
          },
          build: (
              {required clk,
              required reset,
              required writePorts,
              required readPorts,
              required entryCount,
              required readLatency,
              required writeLatency,
              required readUnderWrite,
              required name}) {
            final ports = <DataPortInterface>[...writePorts, ...readPorts];
            final addrWidth = ports.first.addrWidth;
            if (BigInt.from(entryCount) == BigInt.one << addrWidth) {
              this(
                  clk: clk,
                  reset: reset,
                  writePorts: writePorts,
                  readPorts: readPorts,
                  entryCount: entryCount,
                  readLatency: readLatency,
                  writeLatency: writeLatency,
                  readUnderWrite: readUnderWrite,
                  access: SynchronousMemoryBuildScope.access,
                  name: name);
              return;
            }
            Logic outside(DataPortInterface port) =>
                port.en & port.addr.gte(Const(entryCount, width: addrWidth));

            final violations = <String, Logic>{};
            final writes = <DataPortInterface>[];
            for (final (index, source) in writePorts.indexed) {
              final violation = outside(source);
              violations['write port $index address is at or above the '
                  'entry count $entryCount'] = violation;
              final target = _writePortLike(source, addrWidth)
                ..en.gets(source.en & ~violation)
                ..addr.gets(source.addr)
                ..data.gets(source.data);
              if (target is MaskedDataPortInterface &&
                  source is MaskedDataPortInterface) {
                target.mask <= source.mask;
              }
              writes.add(target);
            }
            final reads = <SynchronousReadDataPortInterface>[];
            final readViolations = <Logic>[];
            for (final (index, source) in readPorts.indexed) {
              final violation = outside(source);
              violations['read port $index address is at or above the '
                  'entry count $entryCount'] = violation;
              readViolations.add(violation);
              reads.add(SynchronousReadDataPortInterface<Logic>.typed(
                  source.data, addrWidth)
                ..en.gets(source.en & ~violation)
                ..addr.gets(source.addr));
            }
            this(
                clk: clk,
                reset: reset,
                writePorts: writes,
                readPorts: reads,
                entryCount: entryCount,
                readLatency: readLatency,
                writeLatency: writeLatency,
                readUnderWrite: readUnderWrite,
                access: SynchronousMemoryBuildScope.access,
                name: name);
            MemoryAccessViolationReporter(clk, reset, violations,
                onViolation: onViolation, name: '${name}_violations');

            for (final (port, read) in readPorts.indexed) {
              var violated = readViolations[port];
              for (var stage = 0; stage < readLatency; stage++) {
                violated = flop(clk, violated, reset: reset);
              }
              read.valid <= reads[port].valid | violated;
              read.data <=
                  mux(
                      violated,
                      Const(LogicValue.filled(read.dataWidth, LogicValue.x)),
                      reads[port].data.packed);
            }
          });

  /// Builds a memory from [bankCount] banks of this functor, selected from
  /// each address by [mapping].
  ///
  /// Banking lets a memory have more ports than its banks. A bank is given
  /// every port of a kind when this functor accepts that many. When it
  /// accepts only one, the ports of that kind share it, and when it serves
  /// one access in a cycle, as a single-port memory does, reads and writes
  /// share the bank too. Ports that share must never address one bank in
  /// the same cycle, so the request must promise it with
  /// [SynchronousMemoryAccess.distinctBanks] for this [bankCount] and
  /// [mapping], or by enabling few enough accesses. A request without such a
  /// promise is refused; use `BankedSynchronousMemory` when requests must be
  /// arbitrated and denied.
  ///
  /// An access that breaks the promise does not reach its bank: a write is
  /// dropped, a read returns X with `valid` asserted, and the violation is
  /// reported through a [MemoryAccessViolationReporter], which calls
  /// [onViolation] in Dart simulation.
  SynchronousMemoryFunctor banked({
    required int bankCount,
    SynchronousMemoryBankMapping mapping =
        SynchronousMemoryBankMapping.lowAddressBits,
    void Function(String message)? onViolation,
  }) {
    if (bankCount < 1) {
      throw ArgumentError.value(bankCount, 'bankCount', 'Must be positive.');
    }
    BankPortPlan planFor(int writePorts, int readPorts) =>
        BankPortPlan(capabilities,
            writePorts: writePorts, readPorts: readPorts);

    return SynchronousMemoryFunctor(
        identity: '${identity}_banks${bankCount}_${mapping.name}',
        capabilities: _mappedCapabilities(capabilities,
            anyEntryCount: true,
            anyWritePorts: true,
            anyReadPorts: true,
            anyConcurrency: true),
        simulationModel: () => simulationModel.banked(
            bankCount: bankCount, mapping: mapping, onViolation: onViolation),
        resolve: (request) {
          final topology = SynchronousMemoryBankTopology(
              bankCount: bankCount,
              mapping: mapping,
              entryCount: request.entryCount)
            ..validate();
          final plan = planFor(request.writePortCount, request.readPortCount);
          if (!plan.satisfiedBy(request.access,
              bankCount: bankCount, mapping: mapping)) {
            final across =
                plan.sharedPort ? ', acrossReadsAndWrites: true' : '';
            throw ArgumentError('Memory implementation $identity gives each '
                'bank ${plan.bankWritePorts} write and ${plan.bankReadPorts} '
                'read port(s)${plan.sharedPort ? ' that share one access' : ''}'
                ', so ${request.writePortCount} write and '
                '${request.readPortCount} read port(s) need the request to '
                'promise SynchronousMemoryAccess.distinctBanks($bankCount, '
                'mapping: ${mapping.name}$across) or fewer accesses.');
          }
          final depths = {
            for (var bank = 0; bank < bankCount; bank++)
              topology.bankEntryCount(bank),
          };
          for (final depth in depths) {
            _resolveInner(
                this,
                SynchronousMemoryRequest(
                    dataWidth: request.dataWidth,
                    addrWidth: topology.rowAddressWidth,
                    entryCount: depth,
                    writePortCount: plan.bankWritePorts,
                    readPortCount: plan.bankReadPorts,
                    maskedWritePorts:
                        plan.bankWritePorts == request.writePortCount
                            ? request.maskedWritePorts
                            : [request.maskedWritePorts.contains(true)],
                    maskSegmentWidths:
                        plan.bankWritePorts == request.writePortCount
                            ? request.maskSegmentWidths
                            : null,
                    readLatency: request.readLatency,
                    writeLatency: request.writeLatency,
                    readUnderWrite: request.readUnderWrite,
                    requiredResetBehavior: request.requiredResetBehavior,
                    protectedPartialWritePolicy:
                        request.protectedPartialWritePolicy,
                    access: plan.bankAccess));
          }
          return _contractFor(this, request);
        },
        build: (
            {required clk,
            required reset,
            required writePorts,
            required readPorts,
            required entryCount,
            required readLatency,
            required writeLatency,
            required readUnderWrite,
            required name}) {
          final plan = planFor(writePorts.length, readPorts.length);
          buildBankedMemory(
              clk: clk,
              reset: reset,
              writePorts: writePorts,
              readPorts: readPorts,
              entryCount: entryCount,
              bankCount: bankCount,
              mapping: mapping,
              policy: SynchronousMemoryBankConflictPolicy.disallow,
              plan: plan,
              bankReadLatency: readLatency,
              reportDenied: true,
              onViolation: onViolation,
              name: name,
              buildBank: (
                      {required writePorts,
                      required readPorts,
                      required entryCount,
                      required name}) =>
                  this(
                      clk: clk,
                      reset: reset,
                      writePorts: writePorts,
                      readPorts: readPorts,
                      entryCount: entryCount,
                      readLatency: readLatency,
                      writeLatency: writeLatency,
                      readUnderWrite: readUnderWrite,
                      access: plan.bankAccess,
                      name: name));
        });
  }

  /// Serves any number of read ports from copies of this memory.
  ///
  /// Every copy receives every write, so the copies always hold the same
  /// words, and each serves as many read ports as this functor accepts.
  /// Read latency, collisions and masking are those of this functor. A
  /// request with few enough read ports is passed through unchanged.
  SynchronousMemoryFunctor replicated() {
    final perCopy = capabilities.maximumReadPorts;
    if (perCopy == null || perCopy < 1) {
      throw ArgumentError('Memory implementation $identity needs a positive '
          'maximum read-port count to be replicated.');
    }
    // The number of read ports served by each copy.
    List<int> copies(int readPorts) => readPorts <= perCopy
        ? [readPorts]
        : [
            for (var first = 0; first < readPorts; first += perCopy)
              min(perCopy, readPorts - first),
          ];

    return SynchronousMemoryFunctor(
        identity: '${identity}_copies',
        capabilities: _mappedCapabilities(capabilities, anyReadPorts: true),
        simulationModel: () => simulationModel.replicated(),
        resolve: (request) {
          for (final readPorts in copies(request.readPortCount).toSet()) {
            _resolveInner(this, _subRequest(request, readPortCount: readPorts));
          }
          return _contractFor(this, request);
        },
        build: (
            {required clk,
            required reset,
            required writePorts,
            required readPorts,
            required entryCount,
            required readLatency,
            required writeLatency,
            required readUnderWrite,
            required name}) {
          final sizes = copies(readPorts.length);
          var first = 0;
          for (final (copy, size) in sizes.indexed) {
            this(
                clk: clk,
                reset: reset,
                writePorts: sizes.length == 1
                    ? writePorts
                    : [
                        for (final source in writePorts)
                          _writePortLike(source, source.addrWidth)
                            ..en.gets(source.en)
                            ..addr.gets(source.addr)
                            ..data.gets(source.data)
                            .._maskFrom(source),
                      ],
                readPorts: readPorts.sublist(first, first + size),
                entryCount: entryCount,
                readLatency: readLatency,
                writeLatency: writeLatency,
                readUnderWrite: readUnderWrite,
                access: SynchronousMemoryBuildScope.access,
                name: sizes.length == 1 ? name : '${name}_copy_$copy');
            first += size;
          }
        });
  }

  /// Serves masked writes of any segment width that this functor's own
  /// masking, or lack of it, allows.
  ///
  /// When this functor requires one mask segment width, a masked write
  /// whose segments are a multiple of it is served by repeating each mask
  /// bit. When this functor has no masked writes, the word is divided into
  /// one slice per mask segment and a mask bit enables the write of its
  /// slice, so every masked write port must use one segment width and the
  /// payload must be packed. A functor that already accepts any segment
  /// width is returned unchanged.
  SynchronousMemoryFunctor maskAdapted() {
    final fine = capabilities.maskSegmentWidth;
    if (capabilities.supportsMaskedWrites && fine == null) {
      return this;
    }
    final sliced = !capabilities.supportsMaskedWrites;

    // The one segment width of the masked ports, or null without any.
    int? sliceWidth(List<int?> segments) {
      final widths = segments.whereType<int>().toSet();
      if (widths.length > 1) {
        throw ArgumentError('Write ports of a memory whose masks are built '
            'from slices must use one mask segment width.');
      }
      return widths.singleOrNull;
    }

    void checkMultiple(int segment) {
      if (segment % fine! != 0) {
        throw ArgumentError('Mask segments of $segment bits are not a '
            'multiple of the $fine-bit segments of $identity.');
      }
    }

    return SynchronousMemoryFunctor(
        identity: '${identity}_masks',
        // Masks are adapted from the write port alone, in its domain.
        capabilities: _mappedCapabilities(capabilities,
            masksWrites: true,
            anyMaskSegment: true,
            anyDataWidth: sliced,
            separateReadClock: true),
        simulationModel: () => simulationModel.maskAdapted(),
        resolve: (request) {
          final segments = request.maskSegmentWidths;
          if (!request.maskedWritePorts.contains(true)) {
            _resolveInner(this, request);
          } else if (!sliced) {
            segments?.whereType<int>().forEach(checkMultiple);
            _resolveInner(
                this,
                _subRequest(request,
                    keepMaskSegmentWidths: false,
                    maskSegmentWidths: segments == null
                        ? null
                        : [
                            for (final segment in segments)
                              if (segment == null) null else fine,
                          ]));
          } else if (segments != null) {
            _resolveInner(
                this,
                _subRequest(request,
                    dataWidth: sliceWidth(segments),
                    maskedWritePorts:
                        List.filled(request.writePortCount, false),
                    keepMaskSegmentWidths: false));
          }
          return _contractFor(this, request);
        },
        build: (
            {required clk,
            required reset,
            required writePorts,
            required readPorts,
            required entryCount,
            required readLatency,
            required writeLatency,
            required readUnderWrite,
            required name}) {
          void inner(List<DataPortInterface> writes,
                  List<SynchronousReadDataPortInterface> reads, String name) =>
              this(
                  clk: clk,
                  reset: reset,
                  writePorts: writes,
                  readPorts: reads,
                  entryCount: entryCount,
                  readLatency: readLatency,
                  writeLatency: writeLatency,
                  readUnderWrite: readUnderWrite,
                  access: SynchronousMemoryBuildScope.access,
                  name: name);

          final masked = writePorts.whereType<MaskedDataPortInterface>();
          if (masked.isEmpty) {
            inner(writePorts, readPorts, name);
            return;
          }
          if (!sliced) {
            inner([
              for (final source in writePorts)
                if (source is MaskedDataPortInterface)
                  () {
                    checkMultiple(source.segmentWidth);
                    return MaskedDataPortInterface<Logic>.typed(
                        source.data, source.addrWidth,
                        segmentWidth: fine!)
                      ..en.gets(source.en)
                      ..addr.gets(source.addr)
                      ..data.gets(source.data)
                      ..mask.gets([
                        for (var bit = 0; bit < source.mask.width; bit++)
                          source.mask[bit]
                              .replicate(source.segmentWidth ~/ fine),
                      ].rconcat());
                  }()
                else
                  source,
            ], readPorts, name);
            return;
          }

          final ports = <DataPortInterface>[...writePorts, ...readPorts];
          if (ports.any((port) => _hasUnpackedDimensions(port.data))) {
            throw ArgumentError('Masks built from slices store packed '
                'slices and cannot divide a payload with unpacked '
                'dimensions.');
          }
          final width =
              sliceWidth([for (final port in masked) port.segmentWidth])!;
          final addrWidth = ports.first.addrWidth;
          final sliceReads = <List<SynchronousReadDataPortInterface>>[];
          for (var slice = 0; slice < ports.first.dataWidth ~/ width; slice++) {
            final reads = [
              for (final source in readPorts)
                SynchronousReadDataPortInterface<Logic>(width, addrWidth)
                  ..en.gets(source.en)
                  ..addr.gets(source.addr),
            ];
            inner([
              for (final source in writePorts)
                DataPortInterface<Logic>(width, addrWidth)
                  ..en.gets(source is MaskedDataPortInterface
                      ? source.en & source.mask[slice]
                      : source.en)
                  ..addr.gets(source.addr)
                  ..data.gets(source.data.packed
                      .getRange(slice * width, (slice + 1) * width)),
            ], reads, '${name}_segment_$slice');
            sliceReads.add(reads);
          }
          for (final (port, read) in readPorts.indexed) {
            read.valid <= sliceReads.first[port].valid;
            read.data <=
                [for (final reads in sliceReads) reads[port].data].rconcat();
          }
        });
  }

  /// Serves any number of write ports from one copy of this memory per
  /// write port and a live value table.
  ///
  /// Each write port writes its own copy. A table with one entry per word,
  /// and per mask segment for masked writes, records which copy was written
  /// last, and a read returns that copy's data. The table is built from
  /// flops, or from a sparse model when this functor is a simulation model,
  /// and it is cleared or kept through reset as this functor's storage is:
  /// a word that was never written reads as this functor's unwritten word.
  ///
  /// The request's read-under-write policy must be read-first or
  /// write-first. Two writes to one address in the same cycle are outside
  /// the contract, as the result depends on the table. This functor must
  /// accept one write port together with the request's read ports; apply
  /// [replicated] first when it does not. A request with few enough write
  /// ports is passed through unchanged.
  SynchronousMemoryFunctor multiWritten() {
    final perCopy = capabilities.maximumWritePorts;
    if (perCopy == null || perCopy < 1) {
      throw ArgumentError('Memory implementation $identity needs a positive '
          'maximum write-port count to serve more write ports.');
    }
    const policies = {
      SynchronousRamReadUnderWrite.readFirst,
      SynchronousRamReadUnderWrite.writeFirst,
    };
    final supported =
        capabilities.supportedReadUnderWrite.intersection(policies);
    if (supported.isEmpty) {
      throw ArgumentError('Memory implementation $identity supports neither '
          'read-first nor write-first collisions.');
    }
    final modeled = capabilities.implementationKind ==
        SynchronousMemoryImplementationKind.simulationOnly;
    final clears = capabilities.resetBehavior ==
        SynchronousMemoryResetBehavior.clearToZero;

    return SynchronousMemoryFunctor(
        identity: '${identity}_writers',
        capabilities: _mappedCapabilities(capabilities,
            anyWritePorts: true,
            readUnderWrite: supported,
            distinctWriteAddresses: true),
        simulationModel: () => simulationModel.multiWritten(),
        resolve: (request) {
          if (request.writePortCount <= perCopy) {
            _resolveInner(this, request);
          } else {
            final segments = request.maskSegmentWidths;
            if ((segments?.whereType<int>().toSet().length ?? 0) > 1) {
              throw ArgumentError('Write ports that share a live value '
                  'table must use one mask segment width.');
            }
            for (var writer = 0; writer < request.writePortCount; writer++) {
              _resolveInner(
                  this,
                  _subRequest(request,
                      writePortCount: 1,
                      maskedWritePorts: [request.maskedWritePorts[writer]],
                      keepMaskSegmentWidths: false,
                      maskSegmentWidths:
                          segments == null ? null : [segments[writer]]));
            }
          }
          return _contractFor(this, request);
        },
        build: (
            {required clk,
            required reset,
            required writePorts,
            required readPorts,
            required entryCount,
            required readLatency,
            required writeLatency,
            required readUnderWrite,
            required name}) {
          final access = SynchronousMemoryBuildScope.access;
          if (writePorts.length <= perCopy) {
            this(
                clk: clk,
                reset: reset,
                writePorts: writePorts,
                readPorts: readPorts,
                entryCount: entryCount,
                readLatency: readLatency,
                writeLatency: writeLatency,
                readUnderWrite: readUnderWrite,
                access: access,
                name: name);
            return;
          }
          final dataWidth = writePorts.first.dataWidth;
          final addrWidth = writePorts.first.addrWidth;
          final segmentWidths = {
            for (final port in writePorts)
              if (port is MaskedDataPortInterface) port.segmentWidth,
          };
          if (segmentWidths.length > 1) {
            throw ArgumentError('Write ports that share a live value table '
                'must use one mask segment width.');
          }
          final segmentWidth = segmentWidths.singleOrNull ?? dataWidth;
          final segments = dataWidth ~/ segmentWidth;
          final idWidth = max(1, (writePorts.length - 1).bitLength);

          // One copy per write port, each serving every read port.
          final copyReads = <List<SynchronousReadDataPortInterface>>[];
          for (final (writer, source) in writePorts.indexed) {
            final reads = [
              for (final read in readPorts)
                SynchronousReadDataPortInterface<Logic>.typed(
                    read.data, addrWidth)
                  ..en.gets(read.en)
                  ..addr.gets(read.addr),
            ];
            this(
                clk: clk,
                reset: reset,
                writePorts: [source],
                readPorts: reads,
                entryCount: entryCount,
                readLatency: readLatency,
                writeLatency: writeLatency,
                readUnderWrite: readUnderWrite,
                access: access,
                name: '${name}_writer_$writer');
            copyReads.add(reads);
          }

          // The table records, for each segment, the last copy written.
          Logic segmentsWritten(DataPortInterface port) =>
              port is MaskedDataPortInterface
                  ? port.mask
                  : Const(LogicValue.filled(segments, LogicValue.one));
          final tableWrites = <DataPortInterface<Logic>>[];
          for (final (writer, source) in writePorts.indexed) {
            final DataPortInterface<Logic> target;
            if (segments > 1) {
              target = MaskedDataPortInterface<Logic>(
                  segments * idWidth, addrWidth,
                  segmentWidth: idWidth)
                ..mask.gets(segmentsWritten(source));
            } else {
              target = DataPortInterface<Logic>(idWidth, addrWidth);
            }
            target.en <= source.en;
            target.addr <= source.addr;
            target.data <= Const(writer, width: idWidth).replicate(segments);
            tableWrites.add(target);
          }
          final tableReads = [
            for (final read in readPorts)
              SynchronousReadDataPortInterface<Logic>(
                  segments * idWidth, addrWidth)
                ..en.gets(read.en)
                ..addr.gets(read.addr),
          ];
          if (modeled) {
            SynchronousRamModel(clk, reset, tableWrites, tableReads,
                entryCount: entryCount,
                readLatency: readLatency,
                storageReset: capabilities.resetBehavior,
                name: '${name}_live_values');
          } else {
            // A table over storage that keeps its words through reset must
            // keep its own, so its flops are then not reset.
            SynchronousRegisterFile(
                clk, clears ? reset : Const(0), tableWrites, tableReads,
                entryCount: entryCount,
                readLatency: readLatency,
                name: '${name}_live_values');
          }

          for (final (port, read) in readPorts.indexed) {
            read.valid <= copyReads.first[port].valid;
            final selected = <Logic>[];
            for (var segment = 0; segment < segments; segment++) {
              var writer = tableReads[port]
                  .data
                  .getRange(segment * idWidth, (segment + 1) * idWidth);
              if (readUnderWrite == SynchronousRamReadUnderWrite.writeFirst) {
                // The table reads the copy written before this cycle.
                for (final (index, source) in writePorts.indexed) {
                  var written = source.en &
                      read.en &
                      source.addr.eq(read.addr) &
                      segmentsWritten(source)[segment];
                  for (var stage = 0; stage < readLatency; stage++) {
                    written = flop(clk, written, reset: reset);
                  }
                  writer = mux(written, Const(index, width: idWidth), writer);
                }
              }
              Logic slice(int copy) =>
                  copyReads[copy][port].data.packed.getRange(
                      segment * segmentWidth, (segment + 1) * segmentWidth);
              var data = slice(writePorts.length - 1);
              for (var copy = writePorts.length - 2; copy >= 0; copy--) {
                data = mux(
                    writer.eq(Const(copy, width: idWidth)), slice(copy), data);
              }
              selected.add(data);
            }
            read.data <= selected.rconcat();
          }
        });
  }

  /// Accepts requests for a client that is known to keep the [access]
  /// promise but does not state it.
  ///
  /// A component declares its access pattern in its request. Where it does
  /// not, the integrator can state the pattern here so that a memory with
  /// fewer independent ports, such as a single-port macro, accepts the
  /// request. The promise is passed to this functor, which refuses it when
  /// it is not enough. An implementation that relies on a promise reports
  /// accesses that break it.
  SynchronousMemoryFunctor withAccessPromise(SynchronousMemoryAccess access) =>
      SynchronousMemoryFunctor(
          identity: '${identity}_promised',
          capabilities: _mappedCapabilities(capabilities,
              anyConcurrency: true, separateReadClock: true),
          simulationModel: () => simulationModel.withAccessPromise(access),
          resolve: (request) {
            _resolveInner(this, _subRequest(request, access: access));
            return _contractFor(this, request);
          },
          build: (
                  {required clk,
                  required reset,
                  required writePorts,
                  required readPorts,
                  required entryCount,
                  required readLatency,
                  required writeLatency,
                  required readUnderWrite,
                  required name}) =>
              this(
                  clk: clk,
                  reset: reset,
                  writePorts: writePorts,
                  readPorts: readPorts,
                  entryCount: entryCount,
                  readLatency: readLatency,
                  writeLatency: writeLatency,
                  readUnderWrite: readUnderWrite,
                  access: access,
                  name: name));
}

/// Capabilities of a mapping over an implementation with capabilities [inner].
SynchronousMemoryCapabilities _mappedCapabilities(
        SynchronousMemoryCapabilities inner,
        {bool anyEntryCount = false,
        bool anyDataWidth = false,
        bool anyWritePorts = false,
        bool anyReadPorts = false,
        bool anyConcurrency = false,
        Set<SynchronousRamReadUnderWrite>? readUnderWrite,
        bool anyMaskSegment = false,
        bool masksWrites = false,
        bool distinctWriteAddresses = false,
        bool separateReadClock = false,
        int extraReadLatency = 0}) =>
    SynchronousMemoryCapabilities(
        distinctWriteAddresses:
            distinctWriteAddresses || inner.distinctWriteAddresses,
        // Only a mapping that keeps the read path in the read domain can
        // pass a separate read clock to the implementation below.
        supportsSeparateReadClock:
            separateReadClock && inner.supportsSeparateReadClock,
        supportsMaskedWrites: masksWrites || inner.supportsMaskedWrites,
        supportedReadUnderWrite:
            readUnderWrite ?? inner.supportedReadUnderWrite,
        resetBehavior: inner.resetBehavior,
        implementationKind: inner.implementationKind,
        supportedBankConflictPolicies: inner.supportedBankConflictPolicies,
        minimumBankCount: inner.minimumBankCount,
        maximumBankCount: inner.maximumBankCount,
        supportedBankMappings: inner.supportedBankMappings,
        minimumWritePorts: inner.minimumWritePorts,
        maximumWritePorts: anyWritePorts ? null : inner.maximumWritePorts,
        minimumReadPorts: inner.minimumReadPorts,
        maximumReadPorts: anyReadPorts ? null : inner.maximumReadPorts,
        minimumEntryCount: anyEntryCount ? 1 : inner.minimumEntryCount,
        maximumEntryCount: anyEntryCount ? null : inner.maximumEntryCount,
        minimumDataWidth: anyDataWidth ? 1 : inner.minimumDataWidth,
        maximumDataWidth: anyDataWidth ? null : inner.maximumDataWidth,
        minimumReadLatency: inner.minimumReadLatency + extraReadLatency,
        maximumReadLatency: inner.maximumReadLatency == null
            ? null
            : inner.maximumReadLatency! + extraReadLatency,
        writeLatency: inner.writeLatency,
        maximumConcurrentReads: anyConcurrency || anyReadPorts
            ? null
            : inner.maximumConcurrentReads,
        maximumConcurrentWrites: anyConcurrency || anyWritePorts
            ? null
            : inner.maximumConcurrentWrites,
        maximumConcurrentAccesses:
            anyConcurrency ? null : inner.maximumConcurrentAccesses,
        maskSegmentWidth: anyMaskSegment ? null : inner.maskSegmentWidth);

/// The part of [request] that a mapping passes to the implementation below.
SynchronousMemoryRequest _subRequest(SynchronousMemoryRequest request,
        {int? dataWidth,
        int? addrWidth,
        int? entryCount,
        int? readLatency,
        SynchronousMemoryAccess? access,
        int? writePortCount,
        int? readPortCount,
        List<bool>? maskedWritePorts,
        List<int?>? maskSegmentWidths,
        bool keepMaskSegmentWidths = true}) =>
    SynchronousMemoryRequest(
        dataWidth: dataWidth ?? request.dataWidth,
        addrWidth: addrWidth ?? request.addrWidth,
        entryCount: entryCount ?? request.entryCount,
        writePortCount: writePortCount ?? request.writePortCount,
        readPortCount: readPortCount ?? request.readPortCount,
        maskedWritePorts: maskedWritePorts ?? request.maskedWritePorts,
        maskSegmentWidths: maskSegmentWidths ??
            (keepMaskSegmentWidths ? request.maskSegmentWidths : null),
        readLatency: readLatency ?? request.readLatency,
        writeLatency: request.writeLatency,
        readUnderWrite: request.readUnderWrite,
        requiredResetBehavior: request.requiredResetBehavior,
        protectedPartialWritePolicy: request.protectedPartialWritePolicy,
        bankConflictPolicy: request.bankConflictPolicy,
        bankCount: request.bankCount,
        bankMapping: request.bankMapping,
        access: access ?? request.access,
        separateReadClock: request.separateReadClock);

/// Checks that [inner] honors [request] exactly, without changing its timing.
void _resolveInner(
    SynchronousMemoryFunctor inner, SynchronousMemoryRequest request) {
  final contract = inner.resolve(request).contract;
  if (contract.readLatency != request.readLatency ||
      contract.writeLatency != request.writeLatency ||
      contract.readUnderWrite != request.readUnderWrite) {
    throw ArgumentError('Memory implementation ${inner.identity} selects '
        'timing or collision behavior different from the request, which a '
        'mapping cannot preserve.');
  }
}

/// The contract a mapping over [inner] presents for [request].
SynchronousMemoryContract _contractFor(
        SynchronousMemoryFunctor inner, SynchronousMemoryRequest request) =>
    SynchronousMemoryContract(
        readLatency: request.readLatency,
        writeLatency: inner.capabilities.writeLatency,
        readUnderWrite: request.readUnderWrite,
        bankConflictPolicy: request.bankConflictPolicy,
        bankCount: request.bankCount,
        bankMapping: request.bankMapping,
        resetBehavior: inner.capabilities.resetBehavior,
        implementationKind: inner.capabilities.implementationKind);

/// A write port with the payload schema and masking of [source].
DataPortInterface _writePortLike(DataPortInterface source, int addrWidth) =>
    source is MaskedDataPortInterface
        ? MaskedDataPortInterface<Logic>.typed(source.data, addrWidth,
            segmentWidth: source.segmentWidth)
        : DataPortInterface<Logic>.typed(source.data, addrWidth);

bool _hasUnpackedDimensions(Logic signal) =>
    signal is LogicArray && signal.numUnpackedDimensions > 0;

extension on DataPortInterface {
  /// Drives this port's mask from [source] when both ports are masked.
  void _maskFrom(DataPortInterface source) {
    final target = this;
    if (target is MaskedDataPortInterface &&
        source is MaskedDataPortInterface) {
      target.mask <= source.mask;
    }
  }
}
