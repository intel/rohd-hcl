// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// transaction_predicates.dart
// Protocol-neutral predicates over accepted transaction beats.
//
// 2026 September 3
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// Identifies the first beat of a framed ready/valid transaction.
///
/// The predicate is interpreted only while no resource is owned. It must be a
/// pure projection of [data] and must not advance state while traffic stalls.
typedef TransactionStartPredicate<LogicType extends Logic> = Logic Function(
    LogicType data);

/// Identifies the final accepted beat of a transaction lifecycle.
///
/// The predicate is interpreted only when the channel carrying [data] is
/// accepted. It must not contain state that advances while the channel stalls.
/// {@category Flow Control}
typedef TransactionCompletionPredicate<LogicType extends Logic> = Logic
    Function(LogicType data);

/// Treats every accepted beat as the end of its transaction lifecycle.
Logic completesTransactionOnEveryBeat(Logic data) => Const(1);
