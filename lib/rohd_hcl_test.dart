// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// rohd_hcl_test.dart
// Temporary ROHD test compatibility exports.
//
// 2026 December 14
// Author: Desmond A. Kirkpatrick and Copilot

/// Temporary VM-only test compatibility APIs for supported ROHD releases.
library;

export 'package:rohd/src/utilities/simcompare.dart'
    show
        SimCompareBackend,
        SimCompareBackendResult,
        SimCompareBackendStatus,
        SimCompareReport,
        SystemCVectorExecutable,
        Vector;
export 'src/test/simcompare.dart';
