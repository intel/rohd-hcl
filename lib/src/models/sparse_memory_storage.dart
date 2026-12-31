// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// sparse_memory_storage.dart
// Implementation of memory storage.
//
// 2023 June 12
// Author: Max Korbel <max.korbel@intel.com>

import 'package:collection/collection.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/exceptions.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';
import 'package:rohd_vf/rohd_vf.dart' as vf;

/// Determines whether a physical word could be reached by an uncertain
/// logical address after applying a custom alignment function.
typedef UnknownAddressMatcher = bool Function(
    LogicValue uncertainAddress, LogicValue physicalAddress);

/// A symbolic write to all words compatible with an uncertain address.
class UncertainMemoryWrite {
  /// Logical address; X and Z bits can match either binary value.
  final LogicValue address;

  /// Bits made unknown at each matching word.
  final LogicValue affectedBits;

  /// Creates a symbolic write.
  const UncertainMemoryWrite(
      {required this.address, required this.affectedBits});
}

/// One address-selected, bitwise unary transformation of a pre-edge word.
///
/// The four tables specify the result for each old bit being 0, 1, X, or Z.
class MemoryWriteTransform {
  /// Addresses selected by this write; X/Z bits are wildcards.
  final LogicValue address;

  /// Result for an old zero bit.
  final LogicValue zero;

  /// Result for an old one bit.
  final LogicValue one;

  /// Result for an old unknown bit.
  final LogicValue unknown;

  /// Result for an old high-impedance bit.
  final LogicValue highImpedance;

  /// Freezes a transformation independent of configured memory depth.
  const MemoryWriteTransform(this.address,
      {required this.zero,
      required this.one,
      required this.unknown,
      required this.highImpedance});

  /// Applies the tables independently to each bit.
  LogicValue apply(LogicValue old) => [
        for (var bit = 0; bit < old.width; bit++)
          if (old[bit] == LogicValue.zero)
            zero[bit]
          else if (old[bit] == LogicValue.one)
            one[bit]
          else if (old[bit] == LogicValue.z)
            highImpedance[bit]
          else
            unknown[bit]
      ].rconcat();
}

/// Simultaneous ordered writes, all observing the same pre-edge word.
///
/// This typed symbolic effect retains the legacy snapshot write-list shape.
/// Its inherited poison fields are placeholders; consumers must apply the
/// batch rather than interpreting it as an independent OR-X write.
class SimultaneousMemoryWrite extends UncertainMemoryWrite {
  /// Ordered potentially selected writers.
  final List<MemoryWriteTransform> writes;

  /// Finite address bound.
  final int entryCount;

  /// Old value used when storage has neither an override nor a baseline.
  final LogicValue fallback;

  /// Creates an immutable simultaneous batch.
  SimultaneousMemoryWrite(
      {required int addrWidth,
      required this.entryCount,
      required this.fallback,
      required Iterable<MemoryWriteTransform> writes})
      : writes = List.unmodifiable(writes),
        super(
            address: LogicValue.filled(addrWidth, LogicValue.x),
            affectedBits: LogicValue.filled(fallback.width, LogicValue.zero));

  /// Rejects malformed batches before any storage mutation.
  void validate(int addrWidth, int dataWidth) {
    if (entryCount < 1 ||
        BigInt.from(entryCount) > BigInt.one << addrWidth ||
        fallback.width != dataWidth ||
        writes.any((write) =>
            write.address.width != addrWidth ||
            [write.zero, write.one, write.unknown, write.highImpedance]
                .any((table) => table.width != dataWidth))) {
      throw ArgumentError('Invalid simultaneous memory write.');
    }
  }
}

/// Counts addresses matching a four-state cube below [entryCount].
int matchingMemoryAddresses(LogicValue pattern, int entryCount) {
  if (entryCount <= 0) {
    return 0;
  }
  final capacity = BigInt.one << pattern.width;
  final requested = BigInt.from(entryCount);
  final limit = (requested < capacity ? requested : capacity) - BigInt.one;
  var below = 0;
  var equal = 1;
  for (var bit = pattern.width - 1; bit >= 0; bit--) {
    final zero = pattern[bit] != LogicValue.one;
    final one = pattern[bit] != LogicValue.zero;
    below *= (zero ? 1 : 0) + (one ? 1 : 0);
    if (((limit >> bit) & BigInt.one) != BigInt.zero) {
      if (zero) {
        below += equal;
      }
      if (!one) {
        equal = 0;
      }
    } else if (!zero) {
      equal = 0;
    }
  }
  return below + equal;
}

/// How storage handles a write with an unknown address or control.
enum MemoryStorageInvalidWritePolicy {
  /// Make potentially affected data bits unknown.
  setAffectedBitsToX,

  /// Clear all stored data.
  clearAll,

  /// Report the invalid write without changing stored data.
  ignore,
}

/// Storage capable of preserving uncertain-address writes in state images.
abstract interface class SymbolicMemoryStorage {
  /// Stable identity of the address mapping used by symbolic writes.
  String get symbolicAddressMappingId;

  /// Symbolic writes affecting potentially unallocated words.
  List<UncertainMemoryWrite> get uncertainWrites;

  /// Validates and atomically applies symbolic writes and explicit entries.
  void loadSymbolicState(
      Map<LogicValue, LogicValue> entries, List<UncertainMemoryWrite> writes,
      {bool replace = false});
}

/// A storage for memory models.
abstract class MemoryStorage {
  /// The width of addresses.
  final int addrWidth;

  /// The width of data.
  final int dataWidth;

  /// A function called when a write has uncertain control or address bits.
  ///
  /// By default, this logs a warning to the active ROHD-VF test, or prints a
  /// warning when no test is active. Unknown (X/Z) address, enable, or mask bits
  /// can make the write destination or affected bits uncertain. Storage follows
  /// its invalid-write policy; reporting does not stop simulation.
  final void Function() onInvalidWrite;

  /// Default behavior for [onInvalidWrite].
  static void _defaultOnInvalidWrite() {
    const message =
        'Memory write has unknown (X/Z) address or control bits (enable/mask). '
        'Storage follows its invalid-write policy. '
        'Check reset and write-control initialization before the first clock '
        'edge if this is unintended.';
    if (vf.Test.instance case final test?) {
      test.logger.warning(message);
    } else {
      // Keep the warning visible without a configured logger.
      // ignore: avoid_print
      print('WARNING: $message');
    }
  }

  /// A function called if a read is made to an address that has no data.
  ///
  /// By default, this will print a warning message and return `x`.
  ///
  /// This is *not* called when a read's valid or address has invalid bits; in
  /// those cases the memory will return `x` always.
  final LogicValue Function(LogicValue addr, int dataWidth) onInvalidRead;

  /// Default behavior for [onInvalidRead].
  static LogicValue _defaultOnInvalidRead(LogicValue addr, int dataWidth) {
    // The default callback must warn users without requiring a logging setup.
    // ignore: avoid_print
    print('WARNING: reading from address $addr that has no data!');
    return LogicValue.filled(dataWidth, LogicValue.x);
  }

  /// A function to align addresses when used for transactions.
  ///
  /// By default, this will perform no modification to the address.
  ///
  /// As an example, to align (mask) addresses to multiples of 4:
  /// ```dart
  /// (addr) => addr - (addr % 4)
  /// ```
  final LogicValue Function(LogicValue addr) alignAddress;

  /// Matcher required to interpret uncertain addresses with custom alignment.
  final UnknownAddressMatcher? unknownAddressMatcher;

  /// Stable identity for the custom symbolic address mapping.
  final String? unknownAddressMappingId;

  /// Whether address alignment was supplied by the caller.
  final bool hasCustomAddressAlignment;

  /// Configured invalid-write policy.
  final MemoryStorageInvalidWritePolicy invalidWritePolicy;

  /// Default behavior for [alignAddress].
  static LogicValue _defaultAlignAddress(LogicValue addr) => addr;

  /// Whether callbacks and address mapping have their built-in behavior.
  bool get hasDefaultPortableBehavior =>
      onInvalidWrite == _defaultOnInvalidWrite &&
      onInvalidRead == _defaultOnInvalidRead &&
      !hasCustomAddressAlignment &&
      unknownAddressMatcher == null &&
      unknownAddressMappingId == null;

  /// Constrcuts a [MemoryStorage] with specified [addrWidth] and [dataWidth].
  MemoryStorage({
    required this.addrWidth,
    required this.dataWidth,
    this.invalidWritePolicy = MemoryStorageInvalidWritePolicy.clearAll,
    void Function()? onInvalidWrite = _defaultOnInvalidWrite,
    LogicValue Function(LogicValue addr, int dataWidth)? onInvalidRead,
    LogicValue Function(LogicValue addr)? alignAddress,
    this.unknownAddressMatcher,
    this.unknownAddressMappingId,
  })  : onInvalidWrite = onInvalidWrite ?? _defaultOnInvalidWrite,
        onInvalidRead = onInvalidRead ?? _defaultOnInvalidRead,
        hasCustomAddressAlignment = alignAddress != null,
        alignAddress = alignAddress ?? _defaultAlignAddress;

  /// Reads a verilog-compliant mem file and preloads memory with it.
  ///
  /// The loaded address will increment each [dataWidth] bits of data between
  /// address `@` annotations.  Data is parsed according to the provided
  /// [radix], which must be a positive power of 2 up to 16. The address for
  /// data will increment by 1 for each [bitsPerAddress] bits of data, which
  /// must be a power of 2 less than [dataWidth].
  ///
  /// Line comments (`//`) are supported and any whitespace is supported as a
  /// separator between data.  Block comments (`/* */`) are not supported.
  ///
  /// Example input format:
  /// ```text
  /// @80000000
  /// B3 02 00 00 33 05 00 00 B3 05 00 00 13 05 F5 1F
  /// 6F 00 40 00 93 02 10 00 17 03 00 00 13 03 83 02
  /// 23 20 53 00 6F 00 00 00
  /// @80000040
  /// 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
  /// 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
  /// ```
  void loadMemString(String memContents,
      {int radix = 16, int bitsPerAddress = 8}) {
    if (radix <= 0 || (radix & (radix - 1) != 0) || radix > 16) {
      throw RohdHclException('Radix must be a positive power of 2 (max 16).');
    }

    if (dataWidth % bitsPerAddress != 0) {
      throw RohdHclException('dataWidth must be a multiple of bitsPerAddress.');
    }

    final bitsPerChar = radix.log2Ceil;
    final charsPerLine = dataWidth ~/ bitsPerChar;
    final addrIncrPerLine = dataWidth ~/ bitsPerAddress;
    final addressIncrement = BigInt.from(addrIncrPerLine);

    var address = BigInt.zero;
    final chunks = <String>[];
    var chunksLength = 0;

    void addChunk([String? chunk]) {
      if (chunk != null) {
        chunk = chunk.trim();

        chunks.add(chunk);
        chunksLength += chunk.length;
      }

      while (chunksLength >= charsPerLine) {
        final pendingData = chunks.reversed.join();
        final cutPoint = chunksLength - charsPerLine;
        final thisData = pendingData.substring(cutPoint);
        chunks.clear();

        final remaining = pendingData.substring(0, cutPoint);

        chunksLength = 0;

        if (remaining.isNotEmpty) {
          chunks.add(remaining);
          chunksLength = remaining.length;
        }

        final lvData = LogicValue.ofBigInt(
            BigInt.parse(thisData, radix: radix), dataWidth);
        final addr = LogicValue.ofBigInt(
            address - (address % addressIncrement), addrWidth);
        setData(addr, lvData);

        address += addressIncrement;
      }
    }

    void padToAlignment() {
      addChunk();
      while (chunksLength != 0) {
        addChunk('0');
      }
    }

    for (var line in memContents.split('\n')) {
      // if there's a `//` comment on this line, ditch everything after it
      final commentIdx = line.indexOf('//');
      if (commentIdx != -1) {
        line = line.substring(0, commentIdx);
      }

      line = line.trim();

      if (line.isEmpty) {
        continue;
      }

      if (line.startsWith('@')) {
        // pad out remaining bytes as 0
        padToAlignment();

        // if it doesn't match the format, throw
        if (!RegExp('@([0-9a-fA-F]+)').hasMatch(line)) {
          throw RohdHclException('Invalid address format: $line');
        }

        // check to see if this block already exists in memory
        final lineAddr = BigInt.parse(line.substring(1), radix: 16);
        final lineAddrLv = LogicValue.ofBigInt(
            lineAddr - lineAddr % addressIncrement, addrWidth);

        // if the address is not word-aligned, pre-fill the lower byte
        // positions so that new data lands at the correct byte offset within
        // the word.  When the word already has data (e.g. written by the
        // previous section), preserve those lower bytes; otherwise use zeros.
        final endOff = (lineAddr % addressIncrement).toInt();
        if (endOff != 0) {
          final lowerBytesCharsCount = endOff * bitsPerAddress ~/ bitsPerChar;
          final origData = getData(lineAddrLv);
          final lowerStr = origData != null
              ? origData
                  .getRange(0, endOff * bitsPerAddress)
                  .toBigInt()
                  .toRadixString(radix)
                  .padLeft(lowerBytesCharsCount, '0')
              : '0' * lowerBytesCharsCount;
          chunks.add(lowerStr);
          chunksLength += lowerStr.length;
        }

        address = lineAddrLv.toBigInt();
      } else {
        line.split(RegExp(r'\s')).forEach(addChunk);
      }
    }
    // pad out remaining bytes as 0
    padToAlignment();
  }

  /// Loads a Verilog-compliant hexadecimal memory file.
  ///
  /// Use [loadMemString] instead.
  // This was deprecated after v0.2.1 and remains supported in v0.3.1.
  @Deprecated('Use `loadMemString` instead.')
  void loadMemHex(String hexMemContents) {
    loadMemString(hexMemContents);
  }

  Iterable<LogicValue> get _dumpAddresses => addresses;

  /// Dumps the contents of memory to a verilog-compliant hex file.
  ///
  /// The address will increment each [bitsPerAddress] bits of data between
  /// address `@` annotations. Data is output according to the provided [radix],
  /// which must be a positive power of 2 up to 16.
  String dumpMemString({int radix = 16, int bitsPerAddress = 8}) {
    if (radix <= 0 || (radix & (radix - 1) != 0) || radix > 16) {
      throw RohdHclException('Radix must be a positive power of 2 (max 16).');
    }

    final addrs = _dumpAddresses.sorted();
    if (addrs.isEmpty) {
      return '';
    }

    final bitsPerChar = radix.log2Ceil;

    final memString = StringBuffer();

    LogicValue? currentAddr;

    for (final addr in addrs) {
      if (currentAddr != addr) {
        memString.writeln('@${addr.toBigInt().toRadixString(16)}');
        currentAddr = addr;
      }

      final data = getData(addr)!;
      memString.writeln(data
          .toBigInt()
          .toRadixString(radix)
          .padLeft(data.width ~/ bitsPerChar, '0'));
      currentAddr = currentAddr! +
          LogicValue.ofInt(dataWidth ~/ bitsPerAddress, addrWidth);
    }

    return memString.toString();
  }

  /// Resets all memory to initial state.
  void reset();

  /// Triggers behavior associated with an invalid write, including calling
  /// [onInvalidWrite]. Its effect is controlled by [invalidWritePolicy].
  void invalidWrite() {
    switch (invalidWritePolicy) {
      case MemoryStorageInvalidWritePolicy.setAffectedBitsToX:
        writeUncertainAddress(
          LogicValue.filled(addrWidth, LogicValue.x),
          LogicValue.filled(dataWidth, LogicValue.one),
        );
      case MemoryStorageInvalidWritePolicy.clearAll:
        _clearAfterInvalidWrite(this);
      case MemoryStorageInvalidWritePolicy.ignore:
        onInvalidWrite();
    }
  }

  /// Performs some validation on a write, aligns the address with
  /// [alignAddress], and then calls [setData].
  void writeData(LogicValue addr, LogicValue data) {
    if (!addr.isValid) {
      writeUncertainAddress(addr, LogicValue.filled(dataWidth, LogicValue.one));
      return;
    }

    setData(alignAddress(addr), normalizeStoredValue(data));
  }

  /// Records a write that may affect any word compatible with [address].
  ///
  /// Storage implementations that cannot represent symbolic writes must
  /// override this method or explicitly report unsupported operations.
  void writeUncertainAddress(LogicValue address, LogicValue affectedBits) {
    throw UnsupportedError(
        'This memory storage does not support uncertain-address writes.');
  }

  /// Loads [data] into [addr] directly into storage.
  void setData(LogicValue addr, LogicValue data);

  /// Aligns the address with [alignAddress], then returns either the [getData]
  /// result in storage or else [onInvalidRead]'s result.
  LogicValue readData(LogicValue addr) {
    final alignedAddr = alignAddress(addr);
    return getData(alignedAddr) ?? onInvalidRead(alignedAddr, dataWidth);
  }

  /// Returns the data at [addr], or `null` if it is not present.
  LogicValue? getData(LogicValue addr);

  /// Returns `true` if there is no data stored in this memory.
  bool get isEmpty;

  /// A list of [addresses] which have data stored in this memory.
  List<LogicValue> get addresses;
}

void _clearAfterInvalidWrite(MemoryStorage storage) {
  storage.onInvalidWrite();
  storage.reset();
}

/// A sparse storage for memory models.
class SparseMemoryStorage extends MemoryStorage
    implements SymbolicMemoryStorage {
  final Map<LogicValue, LogicValue> _memory = {};
  final List<UncertainMemoryWrite> _uncertainWrites = [];
  final bool _legacyDirectInvalidWrite;
  LogicValue? _defaultValue;
  List<LogicValue>? _defaultValues;
  int? _defaultEntryCount;

  /// Uniform baseline for absent words, when configured.
  LogicValue? get defaultValue => _defaultValue;

  /// Immutable nonuniform baseline, indexed by address.
  List<LogicValue>? get defaultValues => _defaultValues;

  /// Number of words covered by the baseline.
  int? get defaultEntryCount => _defaultEntryCount;

  /// Clears overrides and installs an immutable reset or power-on baseline.
  ///
  /// [values] must be immutable and already validated by its owner. Uniform
  /// resets need only [value] and [entryCount], independent of memory depth.
  void resetToDefault({
    required int entryCount,
    LogicValue? value,
    List<LogicValue>? values,
  }) {
    if (entryCount < 1 ||
        BigInt.from(entryCount) > BigInt.one << addrWidth ||
        (value == null) == (values == null) ||
        (value != null && value.width != dataWidth) ||
        (values != null && values.length != entryCount)) {
      throw ArgumentError('Invalid sparse memory baseline.');
    }
    reset();
    _defaultValue = value;
    _defaultValues = values;
    _defaultEntryCount = entryCount;
  }

  /// Whether raw [setData] and symbolic state loads preserve high-impedance.
  /// The inherited timed [writeData] API still normalizes high-impedance bits.
  final bool preserveHighImpedance;

  /// Symbolic writes affecting words not explicitly represented in storage.
  @override
  List<UncertainMemoryWrite> get uncertainWrites =>
      List.unmodifiable(_uncertainWrites);

  /// Constructs a new sparse memory storage with specified [addrWidth] for all
  /// addresses.
  ///
  /// When `invalidWritePolicy` is omitted, uncertain-address writes propagate
  /// X to affected bits, but direct calls to [invalidWrite] clear all storage.
  /// An explicit policy applies to both.
  SparseMemoryStorage({
    required super.addrWidth,
    required super.dataWidth,
    MemoryStorageInvalidWritePolicy? invalidWritePolicy,
    super.alignAddress,
    super.onInvalidRead,
    super.onInvalidWrite,
    super.unknownAddressMatcher,
    super.unknownAddressMappingId,
    this.preserveHighImpedance = false,
  })  : _legacyDirectInvalidWrite = invalidWritePolicy == null,
        super(
            invalidWritePolicy: invalidWritePolicy ??
                MemoryStorageInvalidWritePolicy.setAffectedBitsToX);

  @override
  String get symbolicAddressMappingId {
    if (!hasCustomAddressAlignment && unknownAddressMatcher == null) {
      return 'identity';
    }
    if (unknownAddressMatcher == null ||
        unknownAddressMappingId == null ||
        unknownAddressMappingId!.isEmpty ||
        unknownAddressMappingId == 'identity') {
      throw UnsupportedError('Custom symbolic address mapping requires a '
          'matcher and a nonempty, non-identity mapping ID.');
    }
    return unknownAddressMappingId!;
  }

  void _validateUncertainWrite(UncertainMemoryWrite write) {
    if (write is SimultaneousMemoryWrite) {
      write.validate(addrWidth, dataWidth);
    }
    if (write.address.width != addrWidth ||
        write.address.isValid ||
        write.affectedBits.width != dataWidth ||
        !write.affectedBits.isValid) {
      throw ArgumentError('Invalid uncertain memory write geometry or bits.');
    }
    symbolicAddressMappingId;
  }

  bool _matches(LogicValue pattern, LogicValue address) {
    if (unknownAddressMatcher case final matcher?) {
      return matcher(pattern, address);
    }
    for (var bit = 0; bit < addrWidth; bit++) {
      if (pattern[bit].isValid && pattern[bit] != address[bit]) {
        return false;
      }
    }
    return true;
  }

  LogicValue _applyUncertainty(LogicValue value, LogicValue affectedBits) {
    var result = value;
    for (var bit = 0; bit < dataWidth; bit++) {
      if (affectedBits[bit] == LogicValue.one) {
        result = result.withSet(bit, LogicValue.x);
      }
    }
    return result;
  }

  LogicValue? _applySymbolic(
      UncertainMemoryWrite write, LogicValue address, LogicValue? old) {
    if (write is SimultaneousMemoryWrite) {
      if (address.toBigInt() >= BigInt.from(write.entryCount)) {
        return old;
      }
      final before = old ?? write.fallback;
      var result = old;
      for (final transform in write.writes) {
        if (_matches(transform.address, address)) {
          result = transform.apply(before);
        }
      }
      return result == null || preserveHighImpedance
          ? result
          : normalizeStoredValue(result);
    }
    return old != null && _matches(write.address, address)
        ? _applyUncertainty(old, write.affectedBits)
        : old;
  }

  /// Applies a compact batch, eagerly updating only allocated overrides.
  void writeSimultaneous(SimultaneousMemoryWrite batch) =>
      loadSymbolicState({}, [batch]);

  /// Disjoint implicit word regions, excluding allocated overrides.
  ///
  /// Splitting follows symbolic address constraints, not configured depth.
  /// Nonuniform baselines should instead be traversed as supplied stored words.
  /// With [splitOverrides] false, counts still exclude overrides but patterns
  /// may include them; word-value reductions can avoid needless partitioning.
  /// [splitPatterns] also partition regions at pending write boundaries.
  Iterable<({LogicValue pattern, LogicValue value, int count})>
      implicitWordRegions(
          {required LogicValue pattern,
          required int entryCount,
          required LogicValue fallback,
          bool splitOverrides = true,
          Iterable<LogicValue> splitPatterns = const []}) sync* {
    if (pattern.width != addrWidth ||
        fallback.width != dataWidth ||
        entryCount < 1 ||
        BigInt.from(entryCount) > BigInt.one << addrWidth ||
        splitPatterns.any((pattern) => pattern.width != addrWidth)) {
      throw ArgumentError('Invalid implicit region geometry.');
    }
    if (_defaultValues != null) {
      throw StateError('Nonuniform baseline requires explicit traversal.');
    }
    final allocated = addresses;
    final constraints = [
      for (final write in _uncertainWrites)
        if (write is SimultaneousMemoryWrite)
          for (final transform in write.writes) transform.address
        else
          write.address,
      if (splitOverrides) ...allocated,
      ...splitPatterns,
    ];
    Iterable<({LogicValue pattern, LogicValue value, int count})> visit(
        LogicValue region) sync* {
      final total = matchingMemoryAddresses(region, entryCount);
      if (total == 0) {
        return;
      }
      final explicit = allocated
          .where((address) =>
              address.toBigInt() < BigInt.from(entryCount) &&
              _matches(region, address))
          .length;
      if (total == explicit) {
        return;
      }
      int? split;
      for (final constraint in constraints) {
        var overlaps = true;
        int? candidate;
        for (var bit = 0; bit < addrWidth; bit++) {
          if (region[bit].isValid &&
              constraint[bit].isValid &&
              region[bit] != constraint[bit]) {
            overlaps = false;
            break;
          }
          if (!region[bit].isValid && constraint[bit].isValid) {
            candidate = bit;
          }
        }
        if (overlaps && candidate != null) {
          split = candidate;
          break;
        }
      }
      if (split == null) {
        for (final bound in [
          if (_defaultEntryCount != null) _defaultEntryCount!,
          for (final write in _uncertainWrites)
            if (write is SimultaneousMemoryWrite) write.entryCount
        ]) {
          if (bound >= entryCount) {
            continue;
          }
          final inside = matchingMemoryAddresses(region, bound);
          if (inside > 0 && inside < total) {
            for (var bit = addrWidth - 1; bit >= 0; bit--) {
              if (!region[bit].isValid) {
                split = bit;
                break;
              }
            }
            break;
          }
        }
      }
      if (split != null) {
        yield* visit(region.withSet(split, LogicValue.zero));
        yield* visit(region.withSet(split, LogicValue.one));
        return;
      }
      final address = [
        for (var bit = 0; bit < addrWidth; bit++)
          if (region[bit] == LogicValue.one) LogicValue.one else LogicValue.zero
      ].rconcat();
      yield (
        pattern: region,
        value: _implicitData(address, fallback: fallback)!,
        count: total - explicit
      );
    }

    yield* visit(pattern);
  }

  /// Validates and atomically applies symbolic writes and explicit entries.
  ///
  /// Explicit entries in [entries] take precedence over [writes].
  @override
  void loadSymbolicState(
      Map<LogicValue, LogicValue> entries, List<UncertainMemoryWrite> writes,
      {bool replace = false}) {
    for (final entry in entries.entries) {
      if (!entry.key.isValid ||
          entry.key.width != addrWidth ||
          entry.value.width != dataWidth) {
        throw ArgumentError('Invalid memory state entry.');
      }
    }
    writes.forEach(_validateUncertainWrite);

    final nextMemory = replace
        ? <LogicValue, LogicValue>{}
        : Map<LogicValue, LogicValue>.of(_memory);
    final nextWrites = replace
        ? <UncertainMemoryWrite>[]
        : List<UncertainMemoryWrite>.of(_uncertainWrites);
    for (final write in writes) {
      for (final address in nextMemory.keys.toList()) {
        nextMemory[address] =
            _applySymbolic(write, address, nextMemory[address])!;
      }
      nextWrites.add(write);
    }
    for (final entry in entries.entries) {
      nextMemory[entry.key] = preserveHighImpedance
          ? entry.value
          : normalizeStoredValue(entry.value);
    }
    _memory
      ..clear()
      ..addAll(nextMemory);
    _uncertainWrites
      ..clear()
      ..addAll(nextWrites);
  }

  @override
  void invalidWrite() {
    if (_legacyDirectInvalidWrite) {
      _clearAfterInvalidWrite(this);
    } else {
      super.invalidWrite();
    }
  }

  @override
  void writeUncertainAddress(LogicValue address, LogicValue affectedBits) {
    switch (invalidWritePolicy) {
      case MemoryStorageInvalidWritePolicy.setAffectedBitsToX:
        final write =
            UncertainMemoryWrite(address: address, affectedBits: affectedBits);
        loadSymbolicState({}, [write]);
        onInvalidWrite();
      case MemoryStorageInvalidWritePolicy.clearAll:
        _clearAfterInvalidWrite(this);
      case MemoryStorageInvalidWritePolicy.ignore:
        onInvalidWrite();
    }
  }

  @override
  LogicValue readData(LogicValue addr) {
    final aligned = alignAddress(addr);
    final stored = getData(aligned);
    if (stored != null) {
      return stored;
    }
    var result = onInvalidRead(aligned, dataWidth);
    for (final write in _uncertainWrites) {
      result = _applySymbolic(write, aligned, result)!;
    }
    return result;
  }

  @override
  void setData(LogicValue addr, LogicValue data) {
    if (!addr.isValid) {
      throw RohdHclException('Can only write to valid addresses.');
    }

    if (addr.width != addrWidth) {
      throw RohdHclException('Address width must be $addrWidth.');
    }

    if (data.width != dataWidth) {
      throw RohdHclException('Data width must be $dataWidth.');
    }

    _memory[addr] = preserveHighImpedance ? data : normalizeStoredValue(data);
  }

  @override
  LogicValue? getData(LogicValue addr) {
    if (addr.width != addrWidth) {
      throw RohdHclException('Address width must be $addrWidth.');
    }

    final explicit = _memory[addr];
    if (explicit != null) {
      return explicit;
    }
    if (!addr.isValid) {
      return null;
    }
    return _implicitData(addr);
  }

  LogicValue? _implicitData(LogicValue addr, {LogicValue? fallback}) {
    var result = _defaultEntryCount != null &&
            addr.toBigInt() < BigInt.from(_defaultEntryCount!)
        ? _defaultValue ?? _defaultValues![addr.toBigInt().toInt()]
        : null;
    if (result == null) {
      for (final write in _uncertainWrites) {
        if (write is SimultaneousMemoryWrite &&
            addr.toBigInt() < BigInt.from(write.entryCount) &&
            write.writes
                .any((transform) => _matches(transform.address, addr))) {
          result = write.fallback;
          break;
        }
      }
    }
    result ??= fallback;
    for (final write in _uncertainWrites) {
      result = _applySymbolic(write, addr, result);
    }
    return result;
  }

  @override
  void reset() {
    _memory.clear();
    _uncertainWrites.clear();
    _defaultValue = null;
    _defaultValues = null;
    _defaultEntryCount = null;
  }

  /// Whether there are no allocated overrides or symbolic writes.
  ///
  /// An implicit reset baseline does not allocate entries.
  @override
  bool get isEmpty => _memory.isEmpty && _uncertainWrites.isEmpty;

  /// Addresses of allocated overrides, excluding an implicit reset baseline.
  @override
  List<LogicValue> get addresses => _memory.keys.toList();

  @override
  Iterable<LogicValue> get _dumpAddresses sync* {
    final count = _defaultEntryCount ?? 0;
    for (var index = 0; index < count; index++) {
      yield LogicValue.ofInt(index, addrWidth);
    }
    for (final address in _memory.keys) {
      if (address.toBigInt() >= BigInt.from(count)) {
        yield address;
      }
    }
  }
}

/// Sparse storage with a portable, constant value for unpopulated reads.
///
/// Unlike an arbitrary [MemoryStorage.onInvalidRead] callback, this behavior
/// can be reproduced by the behavioral SystemC exporter.
final class PortableSparseMemoryStorage extends SparseMemoryStorage {
  /// The value returned when an address is not populated.
  final LogicValue missingReadValue;

  /// Creates identity-addressed sparse storage with a fixed missing-read value.
  PortableSparseMemoryStorage({
    required super.addrWidth,
    required int dataWidth,
    required this.missingReadValue,
  }) : super(
            dataWidth: dataWidth,
            onInvalidRead: (_, width) => missingReadValue) {
    if (missingReadValue.width != dataWidth) {
      throw ArgumentError('Missing-read value width must match storage data.');
    }
  }
}
