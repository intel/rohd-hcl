// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// invalid_write_logging_test.dart
// Default and custom uncertain-write reporting.
//
// 2026 November
// Author: ROHD-HCL contributors

import 'package:logging/logging.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart' as vf;
import 'package:test/test.dart';

class _VerificationTest extends vf.Test {
  _VerificationTest()
      : super('memory_verification',
            printLevel: Level.OFF, failLevel: Level.WARNING);
}

const _expectedWarning =
    'Memory write has unknown (X/Z) address or control bits (enable/mask). '
    'Storage follows its invalid-write policy. '
    'Check reset and write-control initialization before the first clock '
    'edge if this is unintended.';

void main() {
  tearDown(vf.Test.reset);

  test('default warning prints without an active verification test', () {
    expect(vf.Test.instance, isNull);
    final storage = SparseMemoryStorage(addrWidth: 2, dataWidth: 8)
      ..setData(LogicValue.ofInt(0, 2), LogicValue.ofInt(0x5a, 8))
      ..setData(LogicValue.ofInt(2, 2), LogicValue.ofInt(0xa5, 8));
    expect(
      () => storage.writeUncertainAddress(
          LogicValue.ofString('0x'), LogicValue.ofInt(0xff, 8)),
      prints('WARNING: $_expectedWarning\n'),
    );
    expect(storage.readData(LogicValue.ofInt(0, 2)),
        LogicValue.filled(8, LogicValue.x));
    expect(storage.readData(LogicValue.ofInt(2, 2)), LogicValue.ofInt(0xa5, 8));
  });

  test('default warning uses the active verification test logger', () async {
    final verification = _VerificationTest();
    final records = <LogRecord>[];
    final subscription = Logger.root.onRecord.listen(records.add);
    try {
      SparseMemoryStorage(addrWidth: 2, dataWidth: 8).writeUncertainAddress(
          LogicValue.ofString('0x'), LogicValue.ofInt(0xff, 8));
      final warnings = records.where((record) => record.level == Level.WARNING);
      expect(warnings, hasLength(1));
      expect(warnings.single.message, _expectedWarning);
      expect(warnings.single.level, Level.WARNING);
      expect(warnings.single.loggerName, 'memory_verification');
      expect(verification.failureDetected, isTrue);
    } finally {
      verification
        ..failureDetected = false
        ..failLevel = Level.SEVERE;
      await verification.start();
      await subscription.cancel();
    }
    expect(vf.Test.instance, isNull);
  });

  test('custom invalid-write callback replaces the default warning', () {
    var calls = 0;
    final storage = SparseMemoryStorage(
      addrWidth: 2,
      dataWidth: 8,
      onInvalidWrite: () => calls++,
    );
    expect(
      () => storage.writeUncertainAddress(
          LogicValue.ofString('0x'), LogicValue.ofInt(0xff, 8)),
      prints(isEmpty),
    );
    expect(calls, 1);
  });

  test('custom invalid-write callback can throw without rolling back state',
      () {
    final storage = SparseMemoryStorage(
      addrWidth: 2,
      dataWidth: 8,
      onInvalidWrite: () => throw StateError('uncertain write'),
      onInvalidRead: (_, width) => LogicValue.ofInt(0, width),
    );
    expect(
        () => storage.writeUncertainAddress(
            LogicValue.ofString('0x'), LogicValue.ofInt(0xff, 8)),
        throwsStateError);
    expect(storage.readData(LogicValue.ofInt(0, 2)),
        LogicValue.filled(8, LogicValue.x));
  });

  test('sparse invalid-write policies affect direct and uncertain writes', () {
    final address = LogicValue.ofInt(0, 2);
    final value = LogicValue.ofInt(0x5a, 8);
    final unknown = LogicValue.filled(8, LogicValue.x);

    final affected = SparseMemoryStorage(
      addrWidth: 2,
      dataWidth: 8,
      invalidWritePolicy: MemoryStorageInvalidWritePolicy.setAffectedBitsToX,
      onInvalidWrite: () {},
      onInvalidRead: (_, width) => LogicValue.ofInt(0, width),
    )
      ..setData(address, value)
      ..invalidWrite();
    expect(affected.readData(address), unknown);
    expect(affected.readData(LogicValue.ofInt(1, 2)), unknown);

    final cleared = SparseMemoryStorage(
      addrWidth: 2,
      dataWidth: 8,
      invalidWritePolicy: MemoryStorageInvalidWritePolicy.clearAll,
      onInvalidWrite: () {},
    )
      ..setData(address, value)
      ..writeUncertainAddress(LogicValue.filled(2, LogicValue.x),
          LogicValue.filled(8, LogicValue.one));
    expect(cleared.isEmpty, isTrue);

    final ignored = SparseMemoryStorage(
      addrWidth: 2,
      dataWidth: 8,
      invalidWritePolicy: MemoryStorageInvalidWritePolicy.ignore,
      onInvalidWrite: () {},
    )
      ..setData(address, value)
      ..invalidWrite();
    expect(ignored.getData(address), value);
    expect(ignored.uncertainWrites, isEmpty);
  });

  test('default sparse storage clears on a direct invalid write', () {
    var reports = 0;
    final address = LogicValue.ofInt(0, 2);
    final storage = SparseMemoryStorage(
      addrWidth: 2,
      dataWidth: 8,
      onInvalidWrite: () => reports++,
    )
      ..setData(address, LogicValue.ofInt(0x5a, 8))
      ..invalidWrite();

    expect(reports, 1);
    expect(storage.isEmpty, isTrue);
    expect(storage.getData(address), isNull);
    expect(storage.uncertainWrites, isEmpty);
  });
}
