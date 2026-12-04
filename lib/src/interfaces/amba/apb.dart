// Copyright (C) 2023-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// apb.dart
// Definitions for the APB interface.
//
// 2023 May 19
// Author: Max Korbel <max.korbel@intel.com>

import 'dart:collection';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/exceptions.dart';

/// A grouping of signals on the [ApbInterface] interface based on direction.
enum ApbDirection {
  /// Miscellaneous system-level signals, common inputs to both sides.
  misc,

  /// Signals driven by the requester (including select signals).
  fromRequester,

  /// Signals driven by the requester except for select signals.
  ///
  /// This can be helpful if a completer needs to selectively listen to one
  /// bit of the select signals.
  fromRequesterExceptSelect,

  /// Signals driven by the completer.
  fromCompleter
}

/// A standard APB interface.
class ApbInterface extends Interface<ApbDirection> {
  /// The width of address port [addr].
  ///
  /// Equvalent to the `ADDR_WIDTH` parameter in the APB specification.
  ///
  /// Must be less than or equal to 32 bits.
  final int addrWidth;

  /// The width of data ports [wData] and [rData];
  ///
  /// Equvalent to the `DATA_WIDTH` parameter in the APB specification.
  ///
  /// Can be 8 bits, 16 bits, or 32 bits wide.
  final int dataWidth;

  /// The width of user request port [aUser].
  ///
  /// Equvalent to the `USER_REQ_WIDTH` parameter in the APB specification.
  ///
  /// Recommended to have a maximum width of 128 bits. If set to 0, then ports
  /// which use this width will not be created. Recommended to set to 0.
  final int userReqWidth;

  /// The width of user-defined data ports [wUser] and [rUser].
  ///
  /// Equvalent to the `USER_DATA_WIDTH` parameter in the APB specification.
  ///
  /// Recommended to have a maximum width of [dataWidth]/2. If set to 0, then
  /// ports which use this width will not be created. Recommended to set to 0.
  final int userDataWidth;

  /// The width of user response port [bUser].
  ///
  /// Equvalent to the `USER_RESP_WIDTH` parameter in the APB specification.
  ///
  /// Recommended to have a maximum width of 16. If set to 0, then ports which
  /// use this width will not be created. Recommended to set to 0.
  final int userRespWidth;

  /// If `true`, generates the [slvErr] port.
  final bool includeSlvErr;

  /// Clock for the interface.
  ///
  /// All APB signals are timed against the rising edge.
  Logic get clk => port('PCLK');

  /// Reset signal (active LOW).
  ///
  /// Normally connected directly to the system bus reset signal.
  Logic get resetN => port('PRESETn');

  /// Address bus.
  ///
  /// Width is equal to [addrWidth].
  Logic get addr => port('PADDR');

  /// Protection type.
  ///
  /// Indicates the normal, privileged, or secure protection level of the
  /// transaction and whether the transaction is a data access or an instruction
  /// access.
  Logic get prot => port('PPROT');

  /// Extension to protection type.
  ///
  /// Throws if the interface was built with `includeNse: false`.
  @Deprecated('Use `nseOrNull`, which is null when `PNSE` is not included. '
      'This getter keeps its non-null type until the next major release.')
  Logic get nse => port('PNSE');

  /// Extension to protection type.
  ///
  /// An optional signal in the APB specification (it is only needed when the
  /// Realm Management Extension is supported).
  ///
  /// Only generated if [includeNse] is `true`, otherwise this is `null`.
  Logic? get nseOrNull => includeNse ? port('PNSE') : null;

  /// Select.
  ///
  /// The Requester generates a select signal for each Completer. Select
  /// indicates that the Completer is selected and that a data transfer is
  /// required.
  late final List<Logic> sel = UnmodifiableListView(List.generate(
      numSelects, (index) => port('PSEL$index'),
      growable: false));

  /// Enable.
  ///
  /// Indicates the second and subsequent cycles of an APB transfer.
  Logic get enable => port('PENABLE');

  /// Direction.
  ///
  /// Indicates an APB write access when HIGH and an APB read access when LOW.
  Logic get write => port('PWRITE');

  /// Write data.
  ///
  /// The write data bus is driven by the APB bridge Requester during
  /// write cycles when [write] is HIGH.
  ///
  /// Width is equal to [dataWidth].
  Logic get wData => port('PWDATA');

  /// Write strobe.
  ///
  /// Indicates which byte lanes to update during a write transfer. There is one
  /// write strobe for each 8 bits of the write data bus. Width is equal to
  /// [dataWidth] divided by 8.
  ///
  /// The `n`th bit of [strb] corresponds to range `[(8n + 7):(8n)]` of [wData].
  ///
  /// Must not be active during a read transfer.
  Logic get strb => port('PSTRB');

  /// Ready.
  ///
  /// Used to extend an APB transfer by the Completer.
  Logic get ready => port('PREADY');

  /// Read data.
  ///
  /// Driven by the selected Completer during read cycles when [write] is LOW.
  ///
  /// Width is equal to [dataWidth].
  Logic get rData => port('PRDATA');

  /// Transfer error.
  ///
  /// An optional signal that can be asserted HIGH by the Completer to indicate
  /// an error condition on an APB transfer.
  ///
  /// Only generated if [includeSlvErr] is `true`.
  Logic? get slvErr => includeSlvErr ? port('PSLVERR') : null;

  /// Wake-up.
  ///
  /// Indicates any activity associated with an APB interface.
  ///
  /// Only generated if [includeWakeup] is `true`.
  Logic? get wakeup => includeWakeup ? port('PWAKEUP') : null;

  /// User request attribute.
  ///
  /// Width equal to [userReqWidth].  Only exists if [userReqWidth] > 0.
  Logic? get aUser => userReqWidth != 0 ? port('PAUSER') : null;

  /// User write data attribute.
  ///
  /// Width equal to [userDataWidth].  Only exists if [userDataWidth] > 0.
  Logic? get wUser => userDataWidth != 0 ? port('PWUSER') : null;

  /// User read data attribute.
  ///
  /// Width equal to [userDataWidth].  Only exists if [userDataWidth] > 0.
  Logic? get rUser => userDataWidth != 0 ? port('PRUSER') : null;

  /// User response attribute.
  ///
  /// Width equal to [userRespWidth].  Only exists if [userRespWidth] > 0.
  Logic? get bUser => userRespWidth != 0 ? port('PBUSER') : null;

  /// The number of select signals on this interface.
  ///
  /// A completer should always set this to `1`, but a requester may have more
  /// than `1`.
  final int numSelects;

  /// If `true`, indicates that this interface supports wake-up.
  ///
  /// The interface will only include [wakeup] if this is `true`.
  final bool includeWakeup;

  /// If `true`, generates the [nseOrNull] port.
  ///
  /// Defaults to `true` to keep the existing behavior of the interface.
  final bool includeNse;

  /// Construct a new instance of an APB interface.
  ApbInterface({
    this.addrWidth = 32,
    this.dataWidth = 32,
    this.userReqWidth = 0,
    this.userDataWidth = 0,
    this.userRespWidth = 0,
    this.includeSlvErr = false,
    this.includeWakeup = false,
    this.includeNse = true,
    this.numSelects = 1,
  }) {
    _validateParameters();

    setPorts([
      Logic.port('PCLK'),
      Logic.port('PRESETn'),
    ], [
      ApbDirection.misc
    ]);

    setPorts([
      Logic.port('PADDR', addrWidth),
      Logic.port('PPROT', 3),
      if (includeNse) Logic.port('PNSE'),
      Logic.port('PENABLE'),
      Logic.port('PWRITE'),
      Logic.port('PWDATA', dataWidth),
      Logic.port('PSTRB', dataWidth ~/ 8),
      if (userReqWidth != 0) Logic.port('PAUSER', userReqWidth),
      if (userDataWidth != 0) Logic.port('PWUSER', userDataWidth),
    ], [
      ApbDirection.fromRequester,
      ApbDirection.fromRequesterExceptSelect,
    ]);

    setPorts([
      for (var i = 0; i < numSelects; i++) Logic.port('PSEL$i'),
    ], [
      ApbDirection.fromRequester,
    ]);

    setPorts([
      Logic.port('PREADY'),
      Logic.port('PRDATA', dataWidth),
      if (includeSlvErr) Logic.port('PSLVERR'),
      Logic.port('PWAKEUP'),
      if (userDataWidth != 0) Logic.port('PRUSER', userDataWidth),
      if (userRespWidth != 0) Logic.port('PBUSER', userRespWidth),
    ], [
      ApbDirection.fromCompleter
    ]);
  }

  /// Clone this [ApbInterface].
  @override
  ApbInterface clone() => ApbInterface(
        addrWidth: addrWidth,
        dataWidth: dataWidth,
        userReqWidth: userReqWidth,
        userDataWidth: userDataWidth,
        userRespWidth: userRespWidth,
        includeSlvErr: includeSlvErr,
        includeWakeup: includeWakeup,
        includeNse: includeNse,
        numSelects: numSelects,
      );

  /// Checks that the values set for parameters follow the specification's
  /// restrictions.
  void _validateParameters() {
    if (addrWidth > 32 || addrWidth < 0) {
      throw RohdHclException(
          'addrWidth must be a positive number no greater than 32.');
    }

    const legalDataWidths = [8, 16, 32];
    if (!legalDataWidths.contains(dataWidth)) {
      throw RohdHclException('dataWidth must be one of $legalDataWidths');
    }

    if (userReqWidth < 0) {
      throw RohdHclException('userReqWidth must >= 0');
    }

    if (userDataWidth < 0) {
      throw RohdHclException('userDataWidth must >= 0');
    }

    if (userRespWidth < 0) {
      throw RohdHclException('userRespWidth must >= 0');
    }
  }
}
