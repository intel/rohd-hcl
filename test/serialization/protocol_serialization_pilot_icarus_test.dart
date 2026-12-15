// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// protocol_serialization_pilot_icarus_test.dart
// Tests for protocol serialization pilot Icarus.
//
// 2026 October 11
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/rohd_hcl_test.dart';
import 'package:test/test.dart';

TypedLogicArray<Logic, LogicValue> _frame(
  String name, {
  int numUnpackedDimensions = 0,
}) =>
    TypedLogicArray<Logic, LogicValue>(
      [2],
      ({name}) => Logic(name: name, width: 8),
      name: name,
      numUnpackedDimensions: numUnpackedDimensions,
    );

const _credit = CreditContract(initialCredits: 1, maximumCredits: 1);

class _StructuredBeat extends LogicStructure {
  _StructuredBeat({String? name})
      : super(
          [
            Logic(name: 'data', width: 8),
            Logic(name: 'tag', width: 2),
          ],
          name: name ?? 'structured_beat',
        );

  _StructuredBeat._clone(LogicStructure original, {String? name})
      : super(
          original.elements.map((element) => element.clone()).toList(),
          name: name ?? original.name,
        );

  @override
  _StructuredBeat clone({String? name}) =>
      _StructuredBeat._clone(this, name: name);
}

class _ProtocolSerializationHarness extends Module {
  _ProtocolSerializationHarness()
      : super(definitionName: 'ProtocolSerializationHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());

    final creditSerializerInput =
        CreditInterface<TypedLogicArray<Logic, LogicValue>>(
      _frame('credit_serializer_input'),
      contract: _credit,
    );
    final creditSerializerOutput = CreditInterface<Logic>(
        Logic(name: 'credit_serializer_output', width: 8),
        contract: _credit);
    CreditSerializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: creditSerializerInput,
      downstream: creditSerializerOutput,
    );

    final creditToReadyInput =
        CreditInterface<TypedLogicArray<Logic, LogicValue>>(
      _frame('credit_to_ready_input'),
      contract: _credit,
    );
    final creditToReadyOutput = ReadyAndValidInterface<Logic>(
        Logic(name: 'credit_to_ready_output', width: 8));
    CreditToReadyValidSerializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: creditToReadyInput,
      downstream: creditToReadyOutput,
      name: 'credit_to_ready_serializer',
    );

    final readyToCreditInput =
        ReadyAndValidInterface<TypedLogicArray<Logic, LogicValue>>(
      _frame('ready_to_credit_input'),
    );
    final readyToCreditOutput = CreditInterface<Logic>(
        Logic(name: 'ready_to_credit_output', width: 8),
        contract: _credit);
    ReadyValidToCreditSerializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: readyToCreditInput,
      downstream: readyToCreditOutput,
      name: 'ready_to_credit_serializer',
    );

    final creditDeserializerInput = CreditInterface<Logic>(
        Logic(name: 'credit_deserializer_input', width: 8),
        contract: _credit);
    final creditDeserializerOutput =
        CreditInterface<TypedLogicArray<Logic, LogicValue>>(
      _frame('credit_deserializer_output'),
      contract: _credit,
    );
    CreditDeserializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: creditDeserializerInput,
      downstream: creditDeserializerOutput,
      length: 2,
    );

    final creditToReadyDeserializerInput = CreditInterface<Logic>(
        Logic(name: 'credit_to_ready_deserializer_input', width: 8),
        contract: _credit);
    final creditToReadyDeserializerOutput =
        ReadyAndValidInterface<TypedLogicArray<Logic, LogicValue>>(
      _frame('credit_to_ready_deserializer_output'),
    );
    CreditToReadyValidDeserializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: creditToReadyDeserializerInput,
      downstream: creditToReadyDeserializerOutput,
      length: 2,
      name: 'credit_to_ready_deserializer',
    );

    final readyToCreditDeserializerInput = ReadyAndValidInterface<Logic>(
        Logic(name: 'ready_to_credit_deserializer_input', width: 8));
    final readyToCreditDeserializerOutput =
        CreditInterface<TypedLogicArray<Logic, LogicValue>>(
      _frame('ready_to_credit_deserializer_output'),
      contract: _credit,
    );
    ReadyValidToCreditDeserializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: readyToCreditDeserializerInput,
      downstream: readyToCreditDeserializerOutput,
      length: 2,
      name: 'ready_to_credit_deserializer',
    );
  }
}

class _UnpackedDeserializerHarness extends Module {
  _UnpackedDeserializerHarness()
      : super(definitionName: 'UnpackedDeserializerHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());

    final creditInput = CreditInterface<Logic>(
      Logic(name: 'credit_input', width: 8),
      contract: _credit,
    );
    final creditOutput = CreditInterface<TypedLogicArray<Logic, LogicValue>>(
      _frame('credit_output', numUnpackedDimensions: 1),
      contract: _credit,
    );
    CreditDeserializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: creditInput,
      downstream: creditOutput,
      length: 2,
      name: 'unpacked_credit_deserializer',
    );

    final creditToReadyInput = CreditInterface<Logic>(
      Logic(name: 'credit_to_ready_input', width: 8),
      contract: _credit,
    );
    final creditToReadyOutput =
        ReadyAndValidInterface<TypedLogicArray<Logic, LogicValue>>(
      _frame('credit_to_ready_output', numUnpackedDimensions: 1),
    );
    CreditToReadyValidDeserializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: creditToReadyInput,
      downstream: creditToReadyOutput,
      length: 2,
      name: 'unpacked_credit_to_ready_deserializer',
    );

    final readyToCreditInput = ReadyAndValidInterface<Logic>(
        Logic(name: 'ready_to_credit_input', width: 8));
    final readyToCreditOutput =
        CreditInterface<TypedLogicArray<Logic, LogicValue>>(
      _frame('ready_to_credit_output', numUnpackedDimensions: 1),
      contract: _credit,
    );
    ReadyValidToCreditDeserializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: readyToCreditInput,
      downstream: readyToCreditOutput,
      length: 2,
      name: 'unpacked_ready_to_credit_deserializer',
    );

    final readyValidInput = ReadyAndValidInterface<Logic>(
      Logic(name: 'ready_valid_input', width: 8),
    );
    final readyValidOutput =
        ReadyAndValidInterface<TypedLogicArray<Logic, LogicValue>>(
      _frame('ready_valid_output', numUnpackedDimensions: 1),
    );
    ReadyValidDeserializer<Logic>(
      clk: clk,
      reset: reset,
      upstream: readyValidInput,
      downstream: readyValidOutput,
      length: 2,
      name: 'unpacked_ready_valid_deserializer',
    );

    final structuredInput = CreditInterface<_StructuredBeat>(
      _StructuredBeat(name: 'structured_input'),
      contract: _credit,
    );
    final structuredOutput =
        ReadyAndValidInterface<TypedLogicArray<_StructuredBeat, LogicValue>>(
      TypedLogicArray<_StructuredBeat, LogicValue>(
        [2],
        _StructuredBeat.new,
        name: 'structured_output',
        numUnpackedDimensions: 1,
      ),
    );
    CreditToReadyValidDeserializer<_StructuredBeat>(
      clk: clk,
      reset: reset,
      upstream: structuredInput,
      downstream: structuredOutput,
      length: 2,
      name: 'unpacked_structured_credit_to_ready_deserializer',
    );

    final structuredReadyValidInput = ReadyAndValidInterface<_StructuredBeat>(
      _StructuredBeat(name: 'structured_ready_valid_input'),
    );
    final structuredReadyValidOutput =
        ReadyAndValidInterface<TypedLogicArray<_StructuredBeat, LogicValue>>(
      TypedLogicArray<_StructuredBeat, LogicValue>(
        [2],
        _StructuredBeat.new,
        name: 'structured_ready_valid_output',
        numUnpackedDimensions: 1,
      ),
    );
    ReadyValidDeserializer<_StructuredBeat>(
      clk: clk,
      reset: reset,
      upstream: structuredReadyValidInput,
      downstream: structuredReadyValidOutput,
      length: 2,
      name: 'unpacked_structured_ready_valid_deserializer',
    );
  }
}

class _CoreLayoutIdentityHarness extends Module {
  late final ScheduledSerializerCoreBinding<Logic> packedSerializer;
  late final ScheduledSerializerCoreBinding<Logic> unpackedSerializer;
  late final ScheduledDeserializerCoreBinding<Logic> packedDeserializer;
  late final ScheduledDeserializerCoreBinding<Logic> unpackedDeserializer;

  _CoreLayoutIdentityHarness()
      : super(definitionName: 'CoreLayoutIdentityHarness') {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    packedSerializer =
        ScheduledSerializerCoreFunctor<Logic>(length: 2).construct(
      ScheduledSerializerCoreRequest<Logic>(
        clk: clk,
        reset: reset,
        loadData: _frame('packed_serializer_frame'),
        load: Logic(),
        advance: Logic(),
        clear: Logic(),
      ),
      name: 'packed_serializer_core',
    );
    unpackedSerializer =
        ScheduledSerializerCoreFunctor<Logic>(length: 2).construct(
      ScheduledSerializerCoreRequest<Logic>(
        clk: clk,
        reset: reset,
        loadData: _frame(
          'unpacked_serializer_frame',
          numUnpackedDimensions: 1,
        ),
        load: Logic(),
        advance: Logic(),
        clear: Logic(),
      ),
      name: 'unpacked_serializer_core',
    );
    packedDeserializer = ScheduledDeserializerCoreFunctor<Logic>(
      length: 2,
    ).construct(
      ScheduledDeserializerCoreRequest<Logic>(
        clk: clk,
        reset: reset,
        element: Logic(width: 8),
        write: Logic(),
        last: Logic(),
        clear: Logic(),
        release: Logic(),
      ),
      name: 'packed_deserializer_core',
    );
    unpackedDeserializer = ScheduledDeserializerCoreFunctor<Logic>(
      length: 2,
      outputNumUnpackedDimensions: 1,
    ).construct(
      ScheduledDeserializerCoreRequest<Logic>(
        clk: clk,
        reset: reset,
        element: Logic(width: 8),
        write: Logic(),
        last: Logic(),
        clear: Logic(),
        release: Logic(),
      ),
      name: 'unpacked_deserializer_core',
    );
  }
}

Future<void> _compileIcarus(Module module, String directoryName) async {
  await module.build();
  final directory = Directory('build/$directoryName');
  if (directory.existsSync()) {
    directory.deleteSync(recursive: true);
  }
  directory.createSync(recursive: true);
  try {
    final source = File('${directory.path}/design.sv')
      ..writeAsStringSync(module.dumpSystemVerilog());
    if (!SimCompare.canRunIcarus(buildOnly: true)) {
      return;
    }
    final result = Process.runSync('iverilog', [
      '-g2012',
      '-tnull',
      source.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  } finally {
    directory.deleteSync(recursive: true);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('all protocol-composition wrappers generate Icarus-compatible SV',
      () async {
    await _compileIcarus(
      _ProtocolSerializationHarness(),
      'protocol_serialization_pilot_icarus',
    );
  });

  test('unpacked deserializer frames bridge through all egress protocols',
      () async {
    await _compileIcarus(
      _UnpackedDeserializerHarness(),
      'protocol_serialization_unpacked_icarus',
    );
  });

  test('packed and unpacked core layouts synthesize as distinct definitions',
      () async {
    final harness = _CoreLayoutIdentityHarness();
    expect(
      harness.packedSerializer.module.definitionName,
      isNot(harness.unpackedSerializer.module.definitionName),
    );
    expect(
      harness.packedDeserializer.module.definitionName,
      isNot(harness.unpackedDeserializer.module.definitionName),
    );
    await _compileIcarus(
      harness,
      'protocol_serialization_core_layout_icarus',
    );
  });
}
