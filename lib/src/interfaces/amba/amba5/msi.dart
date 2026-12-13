// Copyright (C) 2024-2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// msi.dart
// Definitions for the MSI AXI-S interface.
//
// 2025 August
// Author: Josh Kimmel <joshua1.kimmel@intel.com>

import 'package:rohd_hcl/rohd_hcl.dart';

/// HCL's fixed 64-bit MSI profile over AXI5-Stream.
///
/// The payload is opaque to this interface. The endpoint supplies its
/// interrupt message encoding and delivery semantics.
class Axi5MsiInterface extends Axi5StreamInterface {
  /// Constructs the MSI stream with optional TWAKEUP.
  Axi5MsiInterface({
    super.useWakeup = false,
  }) : super(
            idWidth: 0,
            dataWidth: 64,
            userWidth: 0,
            destWidth: 0,
            useKeep: false,
            useStrb: false,
            useLast: false);

  /// Constructs a new [Axi5MsiInterface] with identical parameters.
  @override
  Axi5MsiInterface clone() => Axi5MsiInterface(useWakeup: useWakeup);
}
