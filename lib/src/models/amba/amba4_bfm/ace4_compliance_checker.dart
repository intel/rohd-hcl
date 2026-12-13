// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ace4_compliance_checker.dart
// ACE4 signal-level protocol checks.
//
// 2026 November 15
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';
import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';

typedef _CacheLine = (BigInt, bool);

typedef _Snoop = ({int cycle, int? opcode, _CacheLine? line});

class _OrderedRequest {
  final _CacheLine? line;
  bool responseStarted = false;

  _OrderedRequest(this.line);
}

bool _isDvm(int? opcode) => opcode == 14 || opcode == 15;

/// Checks ACE4 stalls, snoop lifetimes, and acknowledgements.
///
/// The legacy layout retains the stall and AC/CR checks. The ACE4 signal
/// layout also matches snoop data to responses in order, even when CD
/// arrives before CR. See Arm IHI 0022H.c D3.3, D3.5-D3.9, and D5.2.
///
/// This checker does not model cache states or system-wide coherency.
class Ace4ComplianceChecker extends Component {
  /// System clock and reset.
  final Axi4SystemInterface sIntf;

  /// ACE4 interface to check.
  final Ace4Cluster ace;

  /// Whether to log each violation at `SEVERE`.
  final bool reportViolations;

  /// Whether [check] must find no pending snoops or acknowledgements.
  final bool requireDrained;

  static const _snoopLengths = {1, 2, 4, 8, 16};
  final int? _cacheLineBytes;
  late final int? _lineBeats;
  final _snoops = Queue<_Snoop>();
  final _dataResponses = Queue<int>();
  final _earlyData = Queue<int>();
  final _reads = <BigInt, Queue<_OrderedRequest>>{};
  final _writes = <BigInt, Queue<_OrderedRequest>>{};
  final _readAcks = Queue<_CacheLine?>();
  final _writeAcks = Queue<_CacheLine?>();
  final _violations = <String>[];
  int? _dataStart;
  int _dataBeats = 0;
  int _cycle = -1;

  /// Diagnostics in observation order. Reset clears state, not diagnostics.
  List<String> get violations => UnmodifiableListView(_violations);

  /// Creates an ACE4 checker.
  ///
  /// Supply `cacheLineBytes` in ACE4 signal mode for exact CD lengths and
  /// same-line ordering of coherent and cache-maintenance requests (D6.2).
  /// Otherwise only the permitted CD burst lengths are checked.
  Ace4ComplianceChecker(this.sIntf, this.ace,
      {required Component parent,
      int? cacheLineBytes,
      this.requireDrained = false,
      this.reportViolations = true,
      String name = 'ace4ComplianceChecker'})
      : _cacheLineBytes = cacheLineBytes,
        super(name, parent) {
    final snoopBytes = ace.snoop.cdIntf.dataWidth ~/ 8;
    if (cacheLineBytes != null &&
        (ace.legacyMode ||
            cacheLineBytes < 16 ||
            cacheLineBytes > 2048 ||
            cacheLineBytes * 8 > 16 * ace.read.rIntf.dataWidth ||
            cacheLineBytes * 8 > 16 * ace.write.wIntf.dataWidth ||
            cacheLineBytes % snoopBytes != 0 ||
            !_snoopLengths.contains(cacheLineBytes ~/ snoopBytes))) {
      throw ArgumentError.value(cacheLineBytes, 'cacheLineBytes',
          'Use a legal ACE4 cache line composed of whole CD beats.');
    }
    _lineBeats = cacheLineBytes == null ? null : cacheLineBytes ~/ snoopBytes;
  }

  @override
  Future<void> run(Phase phase) async {
    unawaited(super.run(phase));

    final channels = <Axi4ChannelInterface>[
      ace.read.arIntf,
      ace.read.rIntf,
      ace.write.awIntf,
      ace.write.wIntf,
      ace.write.bIntf,
      ace.snoop.acIntf,
      ace.snoop.crIntf,
      ace.snoop.cdIntf,
    ];
    final stalled = <Axi4ChannelInterface, Map<String, LogicValue?>>{};
    while (!Simulator.simulationHasEnded) {
      await sIntf.clk.nextPosedge;
      if (Simulator.simulationHasEnded) {
        return;
      }
      _cycle++;
      if (sIntf.resetN.previousValue != LogicValue.one) {
        stalled.clear();
        _snoops.clear();
        _dataResponses.clear();
        _earlyData.clear();
        _clearBurst();
        _reads.clear();
        _writes.clear();
        _readAcks.clear();
        _writeAcks.clear();
        continue;
      }

      for (final channel in channels) {
        final valid = channel.valid.previousValue == LogicValue.one;
        final previous = stalled.remove(channel);
        if (previous != null) {
          if (!valid) {
            _report('${channel.prefix}VALID dropped while stalled.');
          } else {
            for (final entry in previous.entries) {
              if (channel.port(entry.key).previousValue != entry.value) {
                _report('${entry.key} changed while stalled.');
              }
            }
          }
        }
        if (valid && channel.ready.previousValue == LogicValue.zero) {
          stalled[channel] = {
            for (final entry in channel.ports.entries)
              if (entry.key != '${channel.prefix}VALID' &&
                  entry.key != '${channel.prefix}READY')
                entry.key: entry.value.previousValue,
          };
        }
      }

      final acLine = _offeredSnoopLine();
      _sampleAxiResponses(acLine);
      // Neither CR nor CD may use an address accepted on this edge.
      _sampleResponse();
      if (!ace.legacyMode) {
        _matchEarlyData();
        _sampleData();
        _matchEarlyData();
      }
      _sampleAddress(acLine);
      if (_cacheLineBytes != null) {
        _saveRequest(ace.read.arIntf, _reads);
        _saveRequest(ace.write.awIntf, _writes);
      }
    }
  }

  _CacheLine? _offeredSnoopLine() {
    final ac = ace.snoop.acIntf;
    if (ac.valid.previousValue != LogicValue.one ||
        _isDvm(_integer(ac.snoop))) {
      return null;
    }
    return _line(ac);
  }

  void _sampleAddress(_CacheLine? line) {
    final ac = ace.snoop.acIntf;
    if (ac.valid.previousValue != LogicValue.one) {
      return;
    }
    final snoop = ac.snoop?.previousValue;
    final opcode = (snoop?.isValid ?? false) ? snoop!.toInt() : null;
    if (ac.snoop != null &&
        !const {0, 1, 2, 3, 7, 8, 9, 13, 14, 15}.contains(opcode)) {
      _report('ACSNOOP is unknown or reserved.');
    }
    final address = ac.addr.previousValue;
    if (address == null || !address.isValid) {
      _report('ACADDR is unknown on an offered snoop.');
    } else if (!_isDvm(opcode) &&
        address.toBigInt() % BigInt.from(ace.snoop.cdIntf.dataWidth ~/ 8) !=
            BigInt.zero) {
      _report('ACADDR is not aligned to the snoop data width.');
    }
    if (_transferred(ac)) {
      _snoops.addLast((cycle: _cycle, opcode: opcode, line: line));
    }
  }

  void _sampleResponse() {
    final cr = ace.snoop.crIntf;
    if (cr.valid.previousValue != LogicValue.one) {
      return;
    }
    final snoop = _snoops.isEmpty ? null : _snoops.first;
    if (snoop == null) {
      _report('CR response has no accepted snoop address.');
    } else if (_transferred(cr)) {
      _snoops.removeFirst();
    }
    final response = cr.resp?.previousValue;
    if (response == null || !response.isValid) {
      _report('CRRESP is unknown on an offered snoop response.');
      return;
    }
    final flags = response.toInt();
    final sendsData = (flags & 1) != 0;
    if ((flags & 4) != 0 && !sendsData) {
      _report('CRRESP PassDirty requires DataTransfer.');
    }
    if (ace.legacyMode || snoop == null) {
      return;
    }
    if (_isDvm(snoop.opcode)) {
      if (flags != 0 && !(snoop.opcode == 15 && flags == 2)) {
        _report('Illegal CRRESP flags for DVM snoop ${snoop.opcode}.');
      }
      return;
    }
    if ((flags & 8) != 0 && const {7, 9, 13}.contains(snoop.opcode)) {
      _report('CRRESP IsShared is illegal for ACSNOOP ${snoop.opcode}.');
    }
    if (sendsData && _transferred(cr)) {
      _dataResponses.addLast(snoop.cycle);
    }
  }

  void _sampleData() {
    final cd = ace.snoop.cdIntf;
    if (cd.valid.previousValue != LogicValue.one) {
      return;
    }
    final start = _dataStart ?? _cycle;
    final possible = _dataResponses.where((cycle) => cycle < start).length +
        _snoops.where((s) => s.cycle < start && !_isDvm(s.opcode)).length;
    if (possible <= _earlyData.length) {
      _report('CD data has no earlier snoop that can return data.');
      _clearBurst();
      return;
    }
    _dataStart = start;
    final beat = _dataBeats + 1;
    final last = cd.last?.previousValue;
    final data = cd.data.previousValue;
    if (!(last?.isValid ?? false) || !(data?.isValid ?? false)) {
      _report('CDLAST and CDDATA must be known on an offered data beat.');
    } else if (_lineBeats case final expected?) {
      if (last == LogicValue.one ? beat != expected : beat >= expected) {
        _report('CDLAST is incorrect at beat $beat of $expected.');
      }
    } else if (beat > 16 ||
        (last == LogicValue.one &&
            (!_snoopLengths.contains(beat) || beat * cd.dataWidth < 128))) {
      _report('Illegal snoop data burst length $beat.');
    }
    if (_transferred(cd)) {
      if (last == LogicValue.one) {
        _earlyData.addLast(start);
        _clearBurst();
      } else {
        _dataBeats++;
      }
    }
  }

  void _clearBurst() {
    _dataStart = null;
    _dataBeats = 0;
  }

  void _matchEarlyData() {
    while (_earlyData.isNotEmpty && _dataResponses.isNotEmpty) {
      if (_dataResponses.removeFirst() >= _earlyData.removeFirst()) {
        _report('CD data started before its snoop address was accepted.');
      }
    }
    while (_earlyData.isNotEmpty &&
        !_snoops.any((s) => !_isDvm(s.opcode) && s.cycle < _earlyData.first)) {
      _earlyData.removeFirst();
      _report('CD burst has no matching snoop response with DataTransfer.');
    }
  }

  void _sampleAxiResponses(_CacheLine? acLine) {
    if (acLine != null &&
        (_readAcks.contains(acLine) ||
            _writeAcks.contains(acLine) ||
            _responseStarted(_reads, acLine) ||
            _responseStarted(_writes, acLine))) {
      _report('AC offered for a cache line before its response ACK.');
    }
    _acknowledge(ace.rack, _readAcks, 'read');
    _acknowledge(ace.wack, _writeAcks, 'write');

    final r = ace.read.rIntf;
    if (ace.rack != null) {
      _sampleAxiResponse(r, _reads, _readAcks, acLine,
          last: r.last?.previousValue == LogicValue.one);
    }
    if (ace.wack != null) {
      _sampleAxiResponse(ace.write.bIntf, _writes, _writeAcks, acLine);
    }
  }

  void _sampleAxiResponse(
    Axi4ChannelInterface channel,
    Map<BigInt, Queue<_OrderedRequest>> pending,
    Queue<_CacheLine?> acks,
    _CacheLine? acLine, {
    bool last = true,
  }) {
    if (channel.valid.previousValue != LogicValue.one) {
      return;
    }
    final id = _id(channel);
    final requests = pending[id];
    final request = requests?.first;
    final line = request?.line;
    if (line != null &&
        !request!.responseStarted &&
        (line == acLine || _snoops.any((s) => s.line == line))) {
      _report('${channel.prefix} offered for a cache line before its CR.');
    }
    if (request != null) {
      request.responseStarted = true;
    }
    if (last && _transferred(channel)) {
      acks.addLast(line);
      if (requests != null) {
        requests.removeFirst();
        if (requests.isEmpty) {
          pending.remove(id);
        }
      }
    }
  }

  bool _responseStarted(
          Map<BigInt, Queue<_OrderedRequest>> pending, _CacheLine line) =>
      pending.values.any((requests) =>
          requests.first.responseStarted && requests.first.line == line);

  void _saveRequest(Axi4RequestChannelInterface channel,
      Map<BigInt, Queue<_OrderedRequest>> pending) {
    if (!_transferred(channel)) {
      return;
    }
    final id = _id(channel);
    if (id == null) {
      return;
    }
    final prefix = channel.prefix;
    final domain = _integer(channel.tryPort('${prefix}DOMAIN'));
    final opcode = _integer(channel.tryPort('${prefix}SNOOP'));
    final bar = _integer(channel.tryPort('${prefix}BAR'));
    final shareable = domain == 1 || domain == 2;
    final coherent = prefix == 'AR'
        ? (shareable && const {0, 1, 2, 3, 7, 11, 12}.contains(opcode)) ||
            (domain != null && domain < 3 && const {8, 9, 13}.contains(opcode))
        : shareable && const {0, 1}.contains(opcode);
    final ordered = bar != null && (bar & 1) == 0 && coherent;
    final line = ordered ? _line(channel) : null;
    pending
        .putIfAbsent(id, Queue<_OrderedRequest>.new)
        .addLast(_OrderedRequest(line));
  }

  _CacheLine? _line(Axi4RequestChannelInterface channel) {
    final bytes = _cacheLineBytes;
    final address = channel.addr.previousValue;
    final prot = _integer(channel.prot);
    if (bytes == null || address == null || !address.isValid || prot == null) {
      return null;
    }
    return (address.toBigInt() ~/ BigInt.from(bytes), (prot & 2) != 0);
  }

  int? _integer(Logic? pin) {
    final value = pin?.previousValue;
    return (value?.isValid ?? false) ? value!.toInt() : null;
  }

  BigInt? _id(Axi4ChannelInterface channel) {
    final pin = channel.id;
    final id = pin?.previousValue;
    return pin == null
        ? BigInt.zero
        : (id?.isValid ?? false)
            ? id!.toBigInt()
            : null;
  }

  void _acknowledge(Logic? pin, Queue<_CacheLine?> pending, String kind) {
    if (pin == null) {
      return;
    }
    final value = pin.previousValue;
    if (value == LogicValue.one) {
      if (pending.isNotEmpty) {
        pending.removeFirst();
      } else {
        _report('${pin.name} has no previously completed $kind response.');
      }
    } else if (value != LogicValue.zero) {
      _report('${pin.name} is unknown outside reset.');
    }
  }

  @override
  void check() {
    super.check();
    if (requireDrained &&
        (_snoops.isNotEmpty ||
            _dataResponses.isNotEmpty ||
            _earlyData.isNotEmpty ||
            _dataStart != null ||
            _readAcks.isNotEmpty ||
            _writeAcks.isNotEmpty)) {
      _report('Undrained ACE traffic: ${_snoops.length} awaiting CR, '
          '${_dataResponses.length} awaiting CD, '
          '${_earlyData.length} unmatched CD bursts, '
          'partial CD ${_dataStart != null}, '
          'RACK ${_readAcks.length}, WACK ${_writeAcks.length}.');
    }
  }

  void _report(String message) {
    final diagnostic = 'Cycle $_cycle: $message';
    _violations.add(diagnostic);
    if (reportViolations) {
      logger.severe(diagnostic);
    }
  }

  bool _transferred(Axi4ChannelInterface channel) =>
      channel.valid.previousValue == LogicValue.one &&
      channel.ready.previousValue == LogicValue.one;
}
