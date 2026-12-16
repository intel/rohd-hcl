// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// apb_address_decoder.dart
// APB4 address-window decoder for one requester and multiple targets.
//
// 2026 December 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Routes one APB4 requester to disjoint byte-address windows.
class ApbAddressDecoder extends Module {
  /// Each target receives the original address, shared clock/reset and request
  /// pins, but its own select. An unmapped access completes with PSLVERR.
  ApbAddressDecoder(ApbInterface upstream,
      List<({int base, int size, ApbInterface bus})> targets,
      {super.name = 'apb_address_decoder'}) {
    if (upstream.version != ApbVersion.apb4 ||
        upstream.numSelects != 1 ||
        upstream.readyPort == null ||
        upstream.slvErr == null ||
        targets.isEmpty) {
      throw ArgumentError('Expected single-select APB4 with PREADY, PSLVERR '
          'and at least one target.');
    }
    final sizeLimit = 1 << upstream.addrWidth;
    for (final (i, target) in targets.indexed) {
      final (:base, :size, :bus) = target;
      if (base < 0 ||
          size <= 0 ||
          base + size > sizeLimit ||
          targets
              .take(i)
              .any((t) => base < t.base + t.size && t.base < base + size)) {
        throw ArgumentError('Invalid or overlapping APB window $i.');
      }
      if (bus.version != upstream.version ||
          bus.numSelects != 1 ||
          bus.addrWidth != upstream.addrWidth ||
          bus.dataWidth != upstream.dataWidth ||
          bus.readyPort == null ||
          bus.slvErr == null ||
          (bus.strbPort == null) != (upstream.strbPort == null) ||
          (bus.protPort == null) != (upstream.protPort == null)) {
        throw ArgumentError('Incompatible APB target $i.');
      }
    }
    final src = addInterface(upstream,
        inputTags: {ApbDirection.misc, ApbDirection.fromRequester},
        outputTags: {ApbDirection.fromCompleter});
    Logic ready = Const(1);
    Logic data = Const(0, width: src.dataWidth);
    Logic error = Const(1);
    for (final (i, target) in targets.indexed) {
      final dst = addInterface(target.bus,
          inputTags: {ApbDirection.fromCompleter},
          outputTags: {ApbDirection.misc, ApbDirection.fromRequester},
          uniquify: (pin) => 'target${i}_$pin');
      src.driveOther(
          dst, {ApbDirection.misc, ApbDirection.fromRequesterExceptSelect});
      final end = target.base + target.size;
      final hit = src.addr.gte(target.base) &
          (end == sizeLimit ? Const(1) : src.addr.lt(end));
      dst.sel.single <= src.sel.single & hit;
      ready = mux(hit, dst.ready, ready);
      data = mux(hit, dst.rData, data);
      error = mux(hit, dst.slvErr!, error);
    }
    final access = src.sel.single & src.enable;
    src.ready <= ready;
    src.rData <= data;
    src.slvErr! <= access & ready & error;
  }
}
