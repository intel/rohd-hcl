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

/// AMBA APB revisions described by Arm IHI 0024E.
enum ApbVersion {
  /// Fixed-length transfers, without wait states or error signaling.
  apb2,

  /// Adds ready and optional error signaling.
  apb3,

  /// Adds optional protection and write strobes.
  apb4,

  /// Adds optional wake-up, user, realm-management, and parity-check signals.
  apb5,
}

/// A standard APB interface.
class ApbInterface extends Interface<ApbDirection> {
  /// The revision selected by a named constructor, or null for the legacy
  /// pin layout.
  final ApbVersion? version;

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

  /// Whether APB5 uses the `Odd_Parity_Byte_All` Check_Type.
  ///
  /// Every present payload signal has its specified check signal. Earlier
  /// revisions and the legacy layout do not include check signals.
  final bool includeParity;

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
  /// access. Use [protPort] if the pin may be absent.
  Logic get prot => port('PPROT');

  /// Protection pin, if present.
  Logic? get protPort => tryPort('PPROT');

  /// Extension to protection type.
  ///
  /// Use [nsePort] if the pin may be absent.
  Logic get nse => port('PNSE');

  /// Realm-management extension pin, if present.
  Logic? get nsePort => tryPort('PNSE');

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
  ///
  /// Use [strbPort] if the pin may be absent.
  Logic get strb => port('PSTRB');

  /// Write-strobe pin, if present. Its absence means whole-word writes.
  Logic? get strbPort => tryPort('PSTRB');

  /// Ready.
  ///
  /// Used to extend an APB transfer by the Completer.
  /// Use [readyPort] if the pin may be absent.
  Logic get ready => port('PREADY');

  /// Ready pin, if present. Its absence means no wait states.
  Logic? get readyPort => tryPort('PREADY');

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

  /// Whether [wakeup] is available. APB5 also uses this flag to elaborate
  /// the requester-driven PWAKEUP pin.
  final bool includeWakeup;

  /// Constructs the legacy pin layout without declaring a revision.
  ///
  /// Prefer a named constructor for a revision-specific interface. This
  /// constructor preserves the original port presence and directions.
  ApbInterface({
    int addrWidth = 32,
    int dataWidth = 32,
    int userReqWidth = 0,
    int userDataWidth = 0,
    int userRespWidth = 0,
    bool includeSlvErr = false,
    bool includeWakeup = false,
    int numSelects = 1,
  }) : this._(
          addrWidth: addrWidth,
          dataWidth: dataWidth,
          userReqWidth: userReqWidth,
          userDataWidth: userDataWidth,
          userRespWidth: userRespWidth,
          includeSlvErr: includeSlvErr,
          includeWakeup: includeWakeup,
          numSelects: numSelects,
          includeProt: true,
          includeStrb: true,
          rmeSupport: true,
        );

  /// Constructs an APB2 link with fixed-length, whole-word transfers.
  ApbInterface.apb2({
    int addrWidth = 32,
    int dataWidth = 32,
    int numSelects = 1,
  }) : this._(
          version: ApbVersion.apb2,
          addrWidth: addrWidth,
          dataWidth: dataWidth,
          numSelects: numSelects,
          includeReady: false,
        );

  /// Constructs an APB3 link with optional error signaling.
  ///
  /// Set [includeReady] to false only for a no-wait completer or a link
  /// whose requester treats missing ready as tied high.
  ApbInterface.apb3({
    int addrWidth = 32,
    int dataWidth = 32,
    int numSelects = 1,
    bool includeReady = true,
    bool includeSlvErr = false,
  }) : this._(
          version: ApbVersion.apb3,
          addrWidth: addrWidth,
          dataWidth: dataWidth,
          numSelects: numSelects,
          includeReady: includeReady,
          includeSlvErr: includeSlvErr,
        );

  /// Constructs an APB4 link with optional protection and write strobes.
  ApbInterface.apb4({
    int addrWidth = 32,
    int dataWidth = 32,
    int numSelects = 1,
    bool includeReady = true,
    bool includeSlvErr = false,
    bool includeProt = true,
    bool includeStrb = true,
  }) : this._(
          version: ApbVersion.apb4,
          addrWidth: addrWidth,
          dataWidth: dataWidth,
          numSelects: numSelects,
          includeReady: includeReady,
          includeSlvErr: includeSlvErr,
          includeProt: includeProt,
          includeStrb: includeStrb,
        );

  /// Constructs an APB5 link, with optional wake-up, user, and RME pins.
  ///
  /// [rmeSupport] requires [includeProt]. Set [includeParity] for
  /// `Odd_Parity_Byte_All` interface protection from Arm IHI 0024E chapter 5.
  ApbInterface.apb5({
    int addrWidth = 32,
    int dataWidth = 32,
    int numSelects = 1,
    bool includeReady = true,
    bool includeSlvErr = false,
    bool includeProt = true,
    bool includeStrb = true,
    bool includeWakeup = false,
    bool includeParity = false,
    bool rmeSupport = false,
    int userReqWidth = 0,
    int userDataWidth = 0,
    int userRespWidth = 0,
  }) : this._(
          version: ApbVersion.apb5,
          addrWidth: addrWidth,
          dataWidth: dataWidth,
          numSelects: numSelects,
          includeReady: includeReady,
          includeSlvErr: includeSlvErr,
          includeProt: includeProt,
          includeStrb: includeStrb,
          includeWakeup: includeWakeup,
          includeParity: includeParity,
          rmeSupport: rmeSupport,
          userReqWidth: userReqWidth,
          userDataWidth: userDataWidth,
          userRespWidth: userRespWidth,
        );

  ApbInterface._({
    this.version,
    this.addrWidth = 32,
    this.dataWidth = 32,
    this.userReqWidth = 0,
    this.userDataWidth = 0,
    this.userRespWidth = 0,
    this.includeSlvErr = false,
    this.includeWakeup = false,
    this.includeParity = false,
    this.numSelects = 1,
    bool includeReady = true,
    bool includeProt = false,
    bool includeStrb = false,
    bool rmeSupport = false,
  }) {
    _validateParameters();
    if (rmeSupport && !includeProt) {
      throw ArgumentError('APB5 RME requires the PPROT pin.');
    }

    setPorts([
      Logic.port('PCLK'),
      Logic.port('PRESETn'),
    ], [
      ApbDirection.misc
    ]);

    setPorts([
      Logic.port('PADDR', addrWidth),
      if (includeProt) Logic.port('PPROT', 3),
      if (rmeSupport) Logic.port('PNSE'),
      Logic.port('PENABLE'),
      Logic.port('PWRITE'),
      Logic.port('PWDATA', dataWidth),
      if (includeStrb) Logic.port('PSTRB', dataWidth ~/ 8),
      if (version != null && includeWakeup) Logic.port('PWAKEUP'),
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
      if (includeReady) Logic.port('PREADY'),
      Logic.port('PRDATA', dataWidth),
      if (includeSlvErr) Logic.port('PSLVERR'),
      if (version == null) Logic.port('PWAKEUP'),
      if (userDataWidth != 0) Logic.port('PRUSER', userDataWidth),
      if (userRespWidth != 0) Logic.port('PBUSER', userRespWidth),
    ], [
      ApbDirection.fromCompleter
    ]);

    for (final direction in [
      ApbDirection.fromRequester,
      ApbDirection.fromCompleter,
    ]) {
      final payloadPorts = getPorts([direction]);
      for (final entry in parityPayloads.entries) {
        if (!payloadPorts.containsKey(entry.value.first.name)) {
          continue;
        }
        setPorts([
          Logic.port(
            entry.key,
            (entry.value.fold(0, (width, pin) => width + pin.width) + 7) ~/ 8,
          ),
        ], [
          direction,
          if (direction == ApbDirection.fromRequester &&
              !entry.key.startsWith('PSEL'))
            ApbDirection.fromRequesterExceptSelect,
        ]);
      }
    }
  }

  /// Payload signals covered by each elaborated APB5 parity-check pin.
  ///
  /// Lists are in least-significant-first order. Absent optional signals in
  /// PCTRLCHK are implicitly zero. Each PSEL has its own check pin.
  Map<String, List<Logic>> get parityPayloads => UnmodifiableMapView({
        if (includeParity) ...{
          'PADDRCHK': [addr],
          'PCTRLCHK': [
            if (protPort != null) protPort!,
            write,
            if (nsePort != null) nsePort!,
          ],
          for (var i = 0; i < numSelects; i++) 'PSEL${i}CHK': [sel[i]],
          'PENABLECHK': [enable],
          'PWDATACHK': [wData],
          if (strbPort != null) 'PSTRBCHK': [strbPort!],
          if (readyPort != null) 'PREADYCHK': [readyPort!],
          'PRDATACHK': [rData],
          if (slvErr != null) 'PSLVERRCHK': [slvErr!],
          if (wakeup != null) 'PWAKEUPCHK': [wakeup!],
          if (aUser != null) 'PAUSERCHK': [aUser!],
          if (wUser != null) 'PWUSERCHK': [wUser!],
          if (rUser != null) 'PRUSERCHK': [rUser!],
          if (bUser != null) 'PBUSERCHK': [bUser!],
        },
      });

  /// Clone this [ApbInterface].
  @override
  ApbInterface clone() => ApbInterface._(
        version: version,
        addrWidth: addrWidth,
        dataWidth: dataWidth,
        userReqWidth: userReqWidth,
        userDataWidth: userDataWidth,
        userRespWidth: userRespWidth,
        includeSlvErr: includeSlvErr,
        includeWakeup: includeWakeup,
        includeParity: includeParity,
        numSelects: numSelects,
        includeReady: readyPort != null,
        includeProt: protPort != null,
        includeStrb: strbPort != null,
        rmeSupport: nsePort != null,
      );

  /// Checks that the values set for parameters follow the specification's
  /// restrictions.
  void _validateParameters() {
    if (addrWidth > 32 || addrWidth < (version == null ? 0 : 1)) {
      throw RohdHclException(
          'addrWidth must be a positive number no greater than 32.');
    }
    if (version != null && numSelects < 1) {
      throw ArgumentError.value(numSelects, 'numSelects', 'Must be positive.');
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
