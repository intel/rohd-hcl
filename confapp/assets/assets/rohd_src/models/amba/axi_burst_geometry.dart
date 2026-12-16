// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi_burst_geometry.dart
// Computes AXI4 and AXI5 burst addresses and byte lanes.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

/// Burst types in wire-encoding order, shared by AXI4 and AXI5.
enum AxiBurstType {
  /// Every beat uses the starting address.
  fixed,

  /// Beat addresses increment after the first beat.
  incr,

  /// Beat addresses increment within the aligned burst container.
  wrap;

  /// Returns null for a reserved encoding.
  static AxiBurstType? decode(int code) =>
      code >= 0 && code < values.length ? values[code] : null;
}

/// Address and lane arithmetic for a decoded AXI burst.
///
/// The caller checks which lengths and sizes its profile permits.
class AxiBurstGeometry {
  /// Starting byte address.
  final BigInt start;

  /// Number of bytes per beat before truncating an unaligned first beat.
  final int size;

  /// Beat count times [size].
  final int byteCount;

  /// The decoded address progression.
  final AxiBurstType type;

  /// Starting address rounded down to the beat size.
  late final BigInt aligned = _alignDown(size);

  late final BigInt _lowest =
      type == AxiBurstType.wrap ? _alignDown(byteCount) : aligned;

  /// Creates a burst with the supplied decoded geometry.
  AxiBurstGeometry(this.start, this.size, this.byteCount, this.type);

  BigInt _alignDown(int bytes) => start - start % BigInt.from(bytes);

  /// Whether any byte in the burst is in a different [bytes]-sized region.
  bool crossesBoundary(int bytes) {
    final span = type == AxiBurstType.fixed ? size : byteCount;
    final highest = _lowest + BigInt.from(span - 1);
    final boundary = BigInt.from(bytes);
    return _lowest ~/ boundary != highest ~/ boundary;
  }

  /// The permitted byte lanes for zero-based [beat] on a [busBytes]-byte bus.
  BigInt laneMask(int beat, int busBytes) {
    final stride = BigInt.from(beat * size);
    final address = switch (type) {
      AxiBurstType.fixed => start,
      AxiBurstType.incr => beat == 0 ? start : aligned + stride,
      AxiBurstType.wrap =>
        _lowest + (start - _lowest + stride) % BigInt.from(byteCount),
    };
    final lane = (address % BigInt.from(busBytes)).toInt();
    final bytes = size - (address % BigInt.from(size)).toInt();
    return ((BigInt.one << bytes) - BigInt.one) << lane;
  }
}
