// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// axi5_pin_configuration.dart
// Validates the elaborated pin shapes of baseline AXI5 links.
//
// 2026 December 4
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Memory-mapped AXI pin profiles covered by [checkAxi5PinConfiguration].
enum Axi5PinProfile {
  /// Ordinary AXI5 with ready or credited transport.
  axi5,

  /// Single-beat AXI5-Lite with ready transport.
  axi5Lite,
}

/// Checks the actual pins of an ordinary AXI5 or AXI5-Lite link.
///
/// Supply at least one of [read] and [write]. When both are supplied, they
/// must describe the same link. Checks cover widths, directions, companion
/// pins, and shared interface properties from public Arm IHI 0022L, sections
/// A2 through A6, A12, and B2. Pins outside this baseline are reported
/// separately from malformed pins. This does not inspect signal activity
/// or connections.
///
/// Returns immutable diagnostics; an empty list means the checked shape
/// passed. No simulation, VF component, or change to the interface is needed.
List<String> checkAxi5PinConfiguration({
  required Axi5SystemInterface sys,
  Axi5ReadCluster? read,
  Axi5WriteCluster? write,
  Axi5PinProfile profile = Axi5PinProfile.axi5,
}) {
  final channels = <Axi5TransportInterface>[
    if (read != null) ...[read.ar, read.r],
    if (write != null) ...[write.aw, write.w, write.b],
  ];
  if (channels.isEmpty) {
    throw ArgumentError('Provide AXI5 read or write channels to check.');
  }
  final diagnostics = <String>[];
  _PinAudit(sys, '', PairDirection.sharedInputs, PairDirection.sharedInputs,
      diagnostics)
    ..width('ACLK', 1, mandatory: true)
    ..width('ARESETn', 1, mandatory: true)
    ..checkRemaining();

  final lite = profile == Axi5PinProfile.axi5Lite;
  final credited = channels.where((channel) => channel.useCrediting).length;
  if (credited != 0 && credited != channels.length) {
    diagnostics.add('AXI_Transport must match across the supplied channels.');
  }
  if (lite && credited != 0) {
    diagnostics.add('AXI5-Lite does not support credited transport.');
  }
  for (final channel in channels) {
    _checkChannel(channel, profile, diagnostics);
  }

  void match(String property, String field, Axi5TransportInterface first,
      Axi5TransportInterface second) {
    final firstName = '${first.prefix}$field';
    final secondName = '${second.prefix}$field';
    final firstWidth = first.tryPort(firstName)?.width ?? 0;
    final secondWidth = second.tryPort(secondName)?.width ?? 0;
    if (firstWidth != secondWidth) {
      diagnostics.add('$property mismatch: $firstName width $firstWidth '
          'differs from $secondName width $secondWidth (0 means absent).');
    }
  }

  if (read != null) {
    match('ID_R_WIDTH', 'ID', read.ar, read.r);
    match('Unique_ID_Support', 'IDUNQ', read.ar, read.r);
    match('LOOP_R_WIDTH', 'LOOP', read.ar, read.r);
  }
  if (write != null) {
    match('ID_W_WIDTH', 'ID', write.aw, write.b);
    match('Unique_ID_Support', 'IDUNQ', write.aw, write.b);
    match('LOOP_W_WIDTH', 'LOOP', write.aw, write.b);
    if (write.aw.useCrediting &&
        write.w.useCrediting &&
        write.aw.numRp != write.w.numRp) {
      diagnostics.add('Num_RP_AWW mismatch: AW has ${write.aw.numRp} planes '
          'and W has ${write.w.numRp} planes.');
    }
  }
  if (read != null && write != null) {
    match('ADDR_WIDTH', 'ADDR', read.ar, write.aw);
    match('DATA_WIDTH', 'DATA', read.r, write.w);
    match('Unique_ID_Support', 'IDUNQ', read.ar, write.aw);
    match('Busy_Support', 'BUSY', read.r, write.b);
    match('USER_REQ_WIDTH', 'USER', read.ar, write.aw);
    for (final field in ['SIZE', 'PROT', ..._fullAddressWidths.keys]) {
      match('Ax$field', field, read.ar, write.aw);
    }
    final wUser = write.w.tryPort('WUSER')?.width ?? 0;
    final bUser = write.b.tryPort('BUSER')?.width ?? 0;
    final rUser = read.r.tryPort('RUSER')?.width ?? 0;
    if (rUser != wUser + bUser) {
      diagnostics.add('RUSER width $rUser must equal WUSER width $wUser '
          'plus BUSER width $bUser (0 means absent).');
    }
  }
  final missingTrace = [
    for (final channel in channels)
      if (channel.tryPort('${channel.prefix}TRACE') == null)
        '${channel.prefix}TRACE',
  ];
  if (missingTrace.isNotEmpty && missingTrace.length != channels.length) {
    diagnostics.add('Trace_Signals requires ${missingTrace.join(', ')}.');
  }
  return List.unmodifiable(diagnostics);
}

/// Checks two ordinary AXI5 or AXI5-Lite endpoints for a direct connection.
///
/// Both endpoints must describe the same profile and have matching channel
/// and pin presence and widths, including optional sidebands and credits.
/// Each endpoint is also audited independently for legal directions and
/// pin shapes. An empty result means the checked configurations match.
///
/// This does not inspect wiring, tie-offs, capacity declarations, timing,
/// or adapters that translate between different pin layouts.
List<String> checkAxi5EndpointCompatibility({
  required Axi5SystemInterface managerSys,
  required Axi5SystemInterface subordinateSys,
  Axi5ReadCluster? managerRead,
  Axi5ReadCluster? subordinateRead,
  Axi5WriteCluster? managerWrite,
  Axi5WriteCluster? subordinateWrite,
  Axi5PinProfile profile = Axi5PinProfile.axi5,
}) {
  final diagnostics = <String>[];
  for (final (role, sys, read, write) in [
    ('Manager', managerSys, managerRead, managerWrite),
    ('Subordinate', subordinateSys, subordinateRead, subordinateWrite),
  ]) {
    if (read == null && write == null) {
      diagnostics.add('$role has no read or write channels to check.');
      continue;
    }
    diagnostics.addAll(checkAxi5PinConfiguration(
            sys: sys, read: read, write: write, profile: profile)
        .map((issue) => '$role: $issue'));
  }

  void matchPins(PairInterface manager, PairInterface subordinate) {
    final mgr = manager.ports;
    final sub = subordinate.ports;
    for (final name in {...mgr.keys, ...sub.keys}) {
      final managerWidth = mgr[name]?.width;
      final subordinateWidth = sub[name]?.width;
      if (managerWidth != subordinateWidth) {
        diagnostics.add('$name differs across endpoints: '
            'manager ${managerWidth ?? 'absent'}, '
            'subordinate ${subordinateWidth ?? 'absent'} (width in bits).');
      }
    }
  }

  matchPins(managerSys, subordinateSys);
  if (managerRead == null || subordinateRead == null) {
    if (managerRead != subordinateRead) {
      diagnostics.add('Read channels must be present on both endpoints.');
    }
  } else {
    matchPins(managerRead.ar, subordinateRead.ar);
    matchPins(managerRead.r, subordinateRead.r);
  }
  if (managerWrite == null || subordinateWrite == null) {
    if (managerWrite != subordinateWrite) {
      diagnostics.add('Write channels must be present on both endpoints.');
    }
  } else {
    matchPins(managerWrite.aw, subordinateWrite.aw);
    matchPins(managerWrite.w, subordinateWrite.w);
    matchPins(managerWrite.b, subordinateWrite.b);
  }
  return List.unmodifiable(diagnostics);
}

void _checkChannel(Axi5TransportInterface channel, Axi5PinProfile profile,
    List<String> diagnostics) {
  if (channel is Ace5LiteArChannelInterface ||
      channel is Ace5LiteAwChannelInterface ||
      channel is Ace5LiteWChannelInterface ||
      channel is Ace5LiteRChannelInterface ||
      channel is Ace5LiteBChannelInterface) {
    diagnostics.add('${channel.prefix} is ACE5-Lite, not checked here.');
    return;
  }

  final prefix = channel.prefix;
  final response = prefix == 'R' || prefix == 'B';
  final pins = _PinAudit(
    channel,
    prefix,
    response ? PairDirection.fromConsumer : PairDirection.fromProvider,
    response ? PairDirection.fromProvider : PairDirection.fromConsumer,
    diagnostics,
  );
  final lite = profile == Axi5PinProfile.axi5Lite;
  final credited = channel.useCrediting;
  final planes = channel.numRp;
  final shared = channel.sharedCredits;
  pins.width('VALID', 1, mandatory: true);
  for (final (name, width, receiver) in [
    ('READY', credited ? null : 1, true),
    ('PENDING', credited ? 1 : null, false),
    ('CRDT', credited ? planes : null, true),
    ('RP', credited && planes > 1 ? widthFor(planes) : null, false),
    ('SHAREDCRD', shared ? 1 : null, false),
    ('CRDTSH', shared ? 1 : null, true),
  ]) {
    if (width == null) {
      pins.absent(name, 'for this transport configuration');
    } else {
      pins.width(name, width, mandatory: true, fromReceiver: receiver);
    }
  }

  pins.width('TRACE', 1);
  if (prefix != 'W') {
    pins
      ..range('ID', 32)
      ..width('IDUNQ', 1);
    if (lite) {
      pins.absent('LOOP', 'in AXI5-Lite');
    } else {
      pins.range('LOOP', 8);
    }
  }
  if (prefix == 'AR' || prefix == 'AW') {
    pins
      ..range('ADDR', 64, mandatory: true)
      ..width('SIZE', 3)
      ..width('PROT', 3)
      ..range('USER', 128);
    for (final entry in _fullAddressWidths.entries) {
      if (lite) {
        pins.absent(entry.key, 'in AXI5-Lite');
      } else {
        pins.width(entry.key, entry.value);
      }
    }
  }
  if (prefix == 'R' || prefix == 'W') {
    pins.choices('DATA', _dataWidths, mandatory: true);
    final width = channel.tryPort('${prefix}DATA')?.width ?? 0;
    pins.width('POISON', (width + 63) ~/ 64);
    if (lite) {
      pins.absent('LAST', 'in AXI5-Lite');
    } else {
      pins.width('LAST', 1);
    }
  }
  if (prefix == 'W') {
    pins
      ..width('STRB', (channel.tryPort('WDATA')?.width ?? 0) ~/ 8)
      ..range('USER', 512);
  }
  if (response) {
    pins
      ..choices('RESP', const [2, 3])
      ..range('USER', prefix == 'R' ? 528 : 16);
    if (lite) {
      pins.absent('BUSY', 'in AXI5-Lite');
    } else {
      pins.width('BUSY', 2);
    }
  }
  pins.checkRemaining();
}

final _dataWidths = Axi5SizeField.values.map(Axi5SizeField.getImpliedSize);

const _fullAddressWidths = {
  'LEN': 8,
  'BURST': 2,
  'CACHE': 4,
  'LOCK': 1,
  'REGION': 4,
  'QOS': 4,
};

class _PinAudit {
  final PairInterface interface;
  final String prefix;
  final PairDirection transmitter;
  final PairDirection receiver;
  final List<String> diagnostics;
  final _checked = <String>{};

  late final _byDirection = {
    for (final direction in PairDirection.values)
      direction: interface.getPorts([direction]),
  };

  _PinAudit(this.interface, this.prefix, this.transmitter, this.receiver,
      this.diagnostics);

  void width(String suffix, int width,
          {bool mandatory = false, bool fromReceiver = false}) =>
      _expect(
        suffix,
        '$width bits',
        (actual) => actual == width,
        mandatory: mandatory,
        direction: fromReceiver ? receiver : transmitter,
      );

  void range(String suffix, int maximum, {bool mandatory = false}) => _expect(
        suffix,
        '1 to $maximum bits',
        (width) => width >= 1 && width <= maximum,
        mandatory: mandatory,
        direction: transmitter,
      );

  void choices(String suffix, Iterable<int> widths, {bool mandatory = false}) =>
      _expect(suffix, '${widths.join(', ')} bits', widths.contains,
          mandatory: mandatory, direction: transmitter);

  void absent(String suffix, String reason) {
    final name = '$prefix$suffix';
    _checked.add(name);
    if (interface.tryPort(name) != null) {
      diagnostics.add('$name must be absent $reason.');
    }
  }

  void _expect(String suffix, String expectedWidth, bool Function(int) accepts,
      {required bool mandatory, required PairDirection direction}) {
    final name = '$prefix$suffix';
    _checked.add(name);
    final pin = interface.tryPort(name);
    if (pin == null) {
      if (mandatory) {
        diagnostics.add('$name is required.');
      }
      return;
    }
    if (!accepts(pin.width)) {
      diagnostics.add('$name has width ${pin.width}; expected $expectedWidth.');
    }
    final directions = [
      for (final entry in _byDirection.entries)
        if (entry.value.containsKey(name)) entry.key,
    ];
    if (directions.length != 1 || directions.single != direction) {
      final actual = directions.map((tag) => tag.name).join(', ');
      diagnostics.add('$name must be tagged ${direction.name}; '
          'found ${actual.isEmpty ? 'no direction' : actual}.');
    }
  }

  void checkRemaining() {
    for (final name in interface.ports.keys) {
      if (!_checked.contains(name)) {
        diagnostics.add('$name is outside the checked AXI5 pin profile.');
      }
    }
  }
}
