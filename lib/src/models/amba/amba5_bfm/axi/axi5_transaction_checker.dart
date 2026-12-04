// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi5_transaction_checker.dart
// Checks offered and accepted AXI5 memory-mapped transactions.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:collection';

import 'package:collection/collection.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';

class _BurstGeometry {
  final BigInt start;
  final int size;
  final int byteCount;
  final Axi5BurstField type;

  late final BigInt aligned = _alignDown(size);
  late final BigInt lowest =
      type == Axi5BurstField.wrap ? _alignDown(byteCount) : aligned;
  BigInt get highest {
    final span = type == Axi5BurstField.fixed ? size : byteCount;
    return lowest + BigInt.from(span - 1);
  }

  _BurstGeometry(this.start, this.size, this.byteCount, this.type);

  BigInt _alignDown(int bytes) => start - start % BigInt.from(bytes);

  BigInt laneMask(int beat, int busBytes) {
    final stride = BigInt.from(beat * size);
    final address = switch (type) {
      Axi5BurstField.fixed => start,
      Axi5BurstField.incr => beat == 0 ? start : aligned + stride,
      Axi5BurstField.wrap =>
        lowest + (start - lowest + stride) % BigInt.from(byteCount),
    };
    final lane = (address % BigInt.from(busBytes)).toInt();
    final bytes = size - (address % BigInt.from(size)).toInt();
    return ((BigInt.one << bytes) - BigInt.one) << lane;
  }
}

class _Burst {
  final BigInt id;
  final int plane;
  final int length;
  final bool uniqueId;
  final bool exclusive;
  final _BurstGeometry? geometry;
  int beats = 0;
  bool writeDataAccepted = false;
  bool? readExclusiveOkay;

  _Burst(this.id, this.plane, this.length, this.geometry,
      {required this.uniqueId, required this.exclusive});
}

typedef _WriteBeat = ({LogicValue? last, BigInt? strobes, int cycle});

/// Passively checks baseline AXI5 memory-mapped read and write transactions.
///
/// Checks offered fields and response dependencies, then tracks accepted beats
/// by ID and write resource plane. Based on public Arm IHI 0022L, sections
/// A2.3.2, A2.4, A3, A4.3, A5, and A6.3. Use [Axi5ChannelChecker] for
/// transport rules and a scoreboard for data, ordering, and completion.
///
/// This checker supports ordinary bursts and selected per-transaction
/// exclusive rules, not atomic, chunked, or other extended transactions.
class Axi5TransactionChecker extends Component {
  /// Rising-edge clock and active-low reset.
  final Axi5SystemInterface sys;

  /// Read channels to check, if supplied.
  final Axi5ReadCluster? read;

  /// Write channels to check, if supplied.
  final Axi5WriteCluster? write;

  /// Whether to log each violation at `SEVERE`.
  final bool reportViolations;

  /// Declared `Max_Transaction_Bytes` bound on burst size and boundaries.
  final int maxTransactionBytes;

  /// Whether this link prohibits interleaving read beats from different IDs.
  final bool readInterleavingDisabled;

  final _readsById = <BigInt, Queue<_Burst>>{};
  final _writesById = <BigInt, Queue<_Burst>>{};
  final _addressesByPlane = <int, Queue<_Burst>>{};
  final _dataByPlane = <int, Queue<_WriteBeat>>{};
  final _violations = <String>[];
  BigInt? _activeReadId;
  int _cycle = 0;

  /// Diagnostics in sampling order. Reset clears pending transactions, not
  /// diagnostics already recorded.
  List<String> get violations => UnmodifiableListView(_violations);

  /// Checks at least one read or write cluster without changing its agents.
  Axi5TransactionChecker({
    required this.sys,
    required Component? parent,
    this.read,
    this.write,
    this.reportViolations = true,
    this.maxTransactionBytes = 4096,
    this.readInterleavingDisabled = false,
    String name = 'axi5TransactionChecker',
  }) : super(name, parent) {
    final reads = read;
    final writes = write;
    if (reads == null && writes == null) {
      throw ArgumentError('Provide AXI5 read or write channels to check.');
    }
    if (!const {64, 128, 256, 512, 1024, 2048, 4096}
        .contains(maxTransactionBytes)) {
      throw ArgumentError.value(maxTransactionBytes, 'maxTransactionBytes',
          'Must be a power of two from 64 to 4096 bytes.');
    }
    if (reads != null && reads.ar.useCrediting != reads.r.useCrediting) {
      throw ArgumentError('AR and R must use the same transport.');
    }
    if (writes != null &&
        (writes.aw.useCrediting != writes.w.useCrediting ||
            writes.aw.useCrediting != writes.b.useCrediting ||
            (writes.aw.useCrediting && writes.aw.numRp != writes.w.numRp))) {
      throw ArgumentError(
          'AW, W, and B must use the same transport, and credited AW and W '
          'must have the same number of resource planes.');
    }
    for (final width in [
      if (reads != null) reads.r.data.width,
      if (writes != null) writes.w.data.width,
    ]) {
      Axi5SizeField.fromSize(width);
    }
    final w = writes?.w;
    if (w != null && w.strb != null && w.strb!.width != w.data.width ~/ 8) {
      throw ArgumentError('WSTRB must have one bit per WDATA byte.');
    }
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    var wasInReset = false;
    while (!Simulator.simulationHasEnded) {
      await sys.clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      final inReset = sys.resetN.previousValue != LogicValue.one;
      if (inReset) {
        _readsById.clear();
        _writesById.clear();
        _addressesByPlane.clear();
        _dataByPlane.clear();
        _activeReadId = null;
      } else if (!wasInReset) {
        final reads = read;
        if (reads != null) {
          _sampleRead(reads);
        }
        final writes = write;
        if (writes != null) {
          _sampleWrite(writes);
        }
      }
      wasInReset = inReset;
      _cycle++;
    }
  }

  LogicValue? _sample(Logic? signal) {
    if (signal == null) {
      return LogicValue.zero;
    }
    final value = signal.previousValue;
    if (value == null || !value.isValid) {
      _report('${signal.name} must be known (sampled $value).');
      return null;
    }
    return value;
  }

  // Null is no offer; false is a stalled offer.
  bool? _offered(Axi5TransportInterface channel) {
    if (_sample(channel.valid) != LogicValue.one) {
      return null;
    }
    return channel.useCrediting || _sample(channel.ready) == LogicValue.one;
  }

  int? _plane(Axi5TransportInterface channel) {
    final plane = _sample(channel.rp)?.toInt();
    if (plane != null && channel.useCrediting && plane >= channel.numRp) {
      _report('${channel.prefix} RP $plane is not configured.');
      return null;
    }
    return plane;
  }

  (Axi5RequestSignals, Axi5IdSignals, Logic?, Logic?) _requestFields(
          Axi5TransportInterface channel) =>
      switch (channel) {
        final Axi5ArChannelInterface ar => (ar, ar, ar.lock, ar.cache),
        final Axi5AwChannelInterface aw => (aw, aw, aw.lock, aw.cache),
        _ => throw ArgumentError('Expected an AXI5 AR or AW channel.'),
      };

  _Burst? _sampleRequest(Axi5TransportInterface channel, int busBytes,
      Map<BigInt, Queue<_Burst>> pending) {
    final accepted = _offered(channel);
    if (accepted == null) {
      return null;
    }
    final (pins, ids, lock, cache) = _requestFields(channel);
    for (final field in const ['ATOP', 'SNOOP', 'TAGOP']) {
      final value = _sample(channel.tryPort('${channel.prefix}$field'));
      if (value == null) {
        return null;
      }
      if (value.toBigInt() != BigInt.zero) {
        _report('${channel.prefix}$field uses an unsupported AXI5 profile.');
        return null;
      }
    }

    final id = _sample(ids.id)?.toBigInt();
    final plane = _plane(channel);
    final len = _sample(pins.len)?.toBigInt();
    final unique = _sample(ids.idUnq)?.toBool();
    final exclusive = _sample(lock)?.toBool();
    final memoryType = _sample(cache)?.toInt();
    if (memoryType != null &&
        (memoryType > 0xf || (memoryType > 3 && (memoryType & 2) == 0))) {
      _report('${channel.prefix}CACHE has reserved encoding $memoryType.');
    }
    if (id == null ||
        plane == null ||
        len == null ||
        unique == null ||
        exclusive == null) {
      return null;
    }
    if (len >= BigInt.from(256)) {
      _report('${channel.prefix}LEN $len exceeds 255.');
      return null;
    }
    final length = len.toInt() + 1;
    final geometry = _geometry(pins, busBytes, length, exclusive);
    final requests = pending[id];
    if (requests?.any((request) => request.plane != plane) ?? false) {
      _report('${channel.prefix} ID $id changes resource plane to $plane '
          'with a request still outstanding on a different plane.');
    }
    if (requests != null &&
        (unique || requests.any((request) => request.uniqueId))) {
      _report('${channel.prefix} ID $id overlaps an outstanding IDUNQ '
          'transaction or is marked unique while that ID is outstanding.');
    }
    if (!accepted) {
      return null;
    }
    final burst = _Burst(id, plane, length, geometry,
        uniqueId: unique, exclusive: exclusive);
    pending.putIfAbsent(id, Queue<_Burst>.new).addLast(burst);
    return burst;
  }

  _BurstGeometry? _geometry(
      Axi5RequestSignals pins, int busBytes, int length, bool exclusive) {
    final start = _sample(pins.addr)?.toBigInt();
    final sizeCode = _sample(pins.size)?.toInt();
    final burst = pins.burst;
    final typeCode =
        burst == null ? Axi5BurstField.incr.value : _sample(burst)?.toInt();
    if (start == null || sizeCode == null || typeCode == null) {
      return null;
    }
    final prefix = pins.prefix;
    final type = Axi5BurstField.values.firstWhereOrNull(
      (kind) => kind.value == typeCode,
    );
    if (type == null) {
      _report('${prefix}BURST has reserved encoding $typeCode.');
    }
    if (sizeCode < 0 || sizeCode > Axi5SizeField.bit1024.value) {
      _report('${prefix}SIZE has invalid encoding $sizeCode.');
      return null;
    }
    final size = pins.size == null ? busBytes : 1 << sizeCode;
    if (size > busBytes) {
      _report('${prefix}SIZE selects $size bytes, exceeding $busBytes lanes.');
      return null;
    }
    if (type == null) {
      return null;
    }
    final geometry = _BurstGeometry(start, size, size * length, type);
    if (type == Axi5BurstField.fixed && (length > 16 || exclusive)) {
      _report('${prefix}BURST FIXED requires an ordinary access of at most '
          '16 beats (got $length).');
    }
    if (type == Axi5BurstField.wrap) {
      if (!const {2, 4, 8, 16}.contains(length)) {
        _report('${prefix}BURST WRAP requires 2, 4, 8, or 16 beats '
            '(got $length).');
        return null;
      }
      if (start != geometry.aligned) {
        _report('${prefix}ADDR must be aligned to the $size-byte WRAP size.');
        return null;
      }
    }
    final bytes = geometry.byteCount;
    if (exclusive &&
        (length > 16 ||
            bytes > 128 ||
            (bytes & (bytes - 1)) != 0 ||
            start % BigInt.from(bytes) != BigInt.zero)) {
      _report('$prefix exclusive access requires an aligned power-of-two '
          'size of at most 128 bytes and up to 16 beats.');
    }
    if (bytes > maxTransactionBytes) {
      _report('$prefix burst size $bytes exceeds $maxTransactionBytes bytes.');
    }
    final boundary = BigInt.from(maxTransactionBytes);
    if (geometry.lowest ~/ boundary != geometry.highest ~/ boundary) {
      _report('$prefix burst crosses a $maxTransactionBytes-byte boundary.');
    }
    return geometry;
  }

  void _retire(Map<BigInt, Queue<_Burst>> pending, BigInt id) {
    final requests = pending[id]!..removeFirst();
    if (requests.isEmpty) {
      pending.remove(id);
    }
  }

  void _sampleRead(Axi5ReadCluster channels) {
    // A response cannot belong to a request first transferred on this edge.
    _sampleReadResponse(channels.r);
    _sampleRequest(channels.ar, channels.r.data.width ~/ 8, _readsById);
  }

  void _sampleReadResponse(Axi5RChannelInterface r) {
    final accepted = _offered(r);
    if (accepted == null) {
      return;
    }
    final id = _sample(r.id)?.toBigInt();
    final chunked = _sample(r.chunkV)?.toBool();
    if (id == null || chunked == null) {
      return;
    }
    if (chunked) {
      _report('RCHUNKV uses an unsupported AXI5 profile.');
      return;
    }
    final burst = _readsById[id]?.first;
    if (burst == null) {
      _report('R ID $id has no outstanding AR.');
      return;
    }
    final beat = burst.beats + 1;
    final expectedLast = beat == burst.length;
    final last = _sample(r.last)?.toBool();
    if (r.last != null && last != null && last != expectedLast) {
      _report('R ID $id has incorrect RLAST at beat $beat of ${burst.length}.');
    }
    final exOkay = _checkResponse('R', burst, r.idUnq, r.resp, r.busy);
    if (burst.exclusive &&
        exOkay != null &&
        burst.readExclusiveOkay != null &&
        burst.readExclusiveOkay != exOkay) {
      _report('R ID $id mixes EXOKAY with other read responses.');
    }
    if (readInterleavingDisabled &&
        _activeReadId != null &&
        _activeReadId != id) {
      _report('R ID $id interleaves read data with ID $_activeReadId.');
    }
    if (accepted) {
      burst
        ..beats = beat
        ..readExclusiveOkay ??= exOkay;
      if (expectedLast) {
        _retire(_readsById, id);
        if (_activeReadId == id) {
          _activeReadId = null;
        }
      } else if (readInterleavingDisabled) {
        _activeReadId ??= id;
      }
    }
  }

  void _sampleWrite(Axi5WriteCluster channels) {
    _sampleWriteResponse(channels.b);
    final w = channels.w;
    final busBytes = w.data.width ~/ 8;
    final burst = _sampleRequest(channels.aw, busBytes, _writesById);
    if (burst != null) {
      _addressesByPlane
          .putIfAbsent(burst.plane, Queue<_Burst>.new)
          .addLast(burst);
      _matchWriteData(w, burst.plane, busBytes);
    }
    final accepted = _offered(w);
    if (accepted == null) {
      return;
    }
    final plane = _plane(w);
    final last = _sample(w.last);
    final strobes = w.strb == null
        ? (BigInt.one << busBytes) - BigInt.one
        : _sample(w.strb)?.toBigInt();
    if (plane == null) {
      return;
    }
    final beat = (last: last, strobes: strobes, cycle: _cycle);
    if (accepted) {
      _dataByPlane.putIfAbsent(plane, Queue<_WriteBeat>.new).addLast(beat);
      _matchWriteData(w, plane, busBytes);
    } else {
      final address = _addressesByPlane[plane]?.firstOrNull;
      if (address != null) {
        _checkWriteBeat(w, address, beat, busBytes);
      }
    }
  }

  void _sampleWriteResponse(Axi5BChannelInterface b) {
    final accepted = _offered(b);
    if (accepted == null) {
      return;
    }
    final id = _sample(b.id)?.toBigInt();
    final complete = b.comp == null ? true : _sample(b.comp)?.toBool();
    final persist = _sample(b.persist)?.toBool();
    if (id == null || complete == null || persist == null) {
      return;
    }
    if (!complete || persist) {
      _report('B response uses an unsupported completion/persistence profile.');
      return;
    }
    final burst = _writesById[id]?.first;
    if (burst == null) {
      _report('B ID $id has no outstanding AW.');
      return;
    }
    _checkResponse('B', burst, b.idUnq, b.resp, b.busy);
    if (!burst.writeDataAccepted) {
      _report('B ID $id arrived before its write data on plane '
          '${burst.plane} was accepted.');
    } else if (accepted) {
      _retire(_writesById, id);
    }
  }

  bool? _checkResponse(
      String prefix, _Burst burst, Logic? idUnq, Logic? resp, Logic? busy) {
    _sample(busy);
    final unique = _sample(idUnq)?.toBool();
    if (unique != null && unique != burst.uniqueId) {
      _report('$prefix ID ${burst.id} has mismatched ${prefix}IDUNQ.');
    }
    final response = _sample(resp)?.toBigInt();
    if (response == null) {
      return null;
    }
    if (response > BigInt.from(Axi5RespField.decErr.value)) {
      _report('${prefix}RESP $response is not permitted for a baseline burst.');
      return null;
    }
    final exOkay = response == BigInt.from(Axi5RespField.exOkay.value);
    if (exOkay && !burst.exclusive) {
      _report('${prefix}RESP EXOKAY requires an exclusive request.');
    }
    return exOkay;
  }

  void _matchWriteData(Axi5WChannelInterface w, int plane, int busBytes) {
    final addresses = _addressesByPlane[plane];
    final data = _dataByPlane[plane];
    if (addresses == null || data == null) {
      return;
    }
    while (addresses.isNotEmpty && data.isNotEmpty) {
      final burst = addresses.first;
      final beat = data.removeFirst();
      _checkWriteBeat(w, burst, beat, busBytes);
      // LEN still determines framing after a malformed LAST.
      if (++burst.beats == burst.length) {
        addresses.removeFirst();
        burst.writeDataAccepted = w.last == null || beat.last == LogicValue.one;
      }
    }
  }

  void _checkWriteBeat(
      Axi5WChannelInterface w, _Burst burst, _WriteBeat beat, int busBytes) {
    final index = burst.beats + 1;
    final expectedLast = index == burst.length;
    if (w.last != null &&
        beat.last != null &&
        beat.last!.toBool() != expectedLast) {
      _report(
        'W ID ${burst.id} on plane ${burst.plane} has incorrect WLAST '
        'at beat $index of ${burst.length}.',
        cycle: beat.cycle,
      );
    }
    final allowed = burst.geometry?.laneMask(burst.beats, busBytes);
    final strobes = beat.strobes;
    if (allowed != null &&
        strobes != null &&
        (strobes & ~allowed) != BigInt.zero) {
      _report(
        'W ID ${burst.id} on plane ${burst.plane} beat $index has '
        'WSTRB 0x${strobes.toRadixString(16)} outside allowed byte lanes '
        '0x${allowed.toRadixString(16)}.',
        cycle: beat.cycle,
      );
    }
  }

  void _report(String message, {int? cycle}) {
    final diagnostic = 'Cycle ${cycle ?? _cycle}: $message';
    _violations.add(diagnostic);
    if (reportViolations) {
      logger.severe(diagnostic);
    }
  }
}
