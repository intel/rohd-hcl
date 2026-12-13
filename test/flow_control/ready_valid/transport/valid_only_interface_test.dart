// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// valid_only_interface_test.dart
// Tests typed valid-only interface registration.
//
// 2026 November 15
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd/src/utilities/simcompare.dart';
import 'package:rohd_hcl/bit_operations/selection/priority_mux.dart' as general;
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_hcl/src/interfaces/payload_shape.dart';
import 'package:test/test.dart';

enum _State { first, second }

class _Payload extends LogicStructure {
  _Payload({String? name})
      : super([Logic(name: 'low', width: 4), Logic(name: 'high', width: 4)],
            name: name ?? 'data');

  @override
  _Payload clone({String? name}) => _Payload(name: name ?? this.name);
}

class _WrongWidthClone extends Logic {
  _WrongWidthClone({super.name, super.width = 8});

  @override
  _WrongWidthClone clone({String? name}) =>
      _WrongWidthClone(name: name ?? this.name, width: width + 1);
}

class _EmptyModule extends Module {}

class _PassThrough<T extends Logic> extends Module {
  _PassThrough(ValidOnlyInterface<T> input, ValidOnlyInterface<T> output) {
    final localInput = addPairInterfacePorts(input, PairRole.consumer,
        uniquify: (name) => 'input_$name');
    final localOutput = addPairInterfacePorts(output, PairRole.provider,
        uniquify: (name) => 'output_$name');
    localOutput.data <= localInput.data;
    localOutput.valid <= localInput.valid;
  }
}

class _PayloadRegistration extends Module {
  _PayloadRegistration(Logic source, Logic destination,
      {required bool shared}) {
    final input = _Payload(name: 'input_data');
    final output = _Payload(name: 'output_data');
    if (shared) {
      connectTypedPayloadPorts(this,
          name: 'input_data', local: input, source: source, input: true);
      connectTypedPayloadPorts(this,
          name: 'output_data',
          local: output,
          source: destination,
          output: true);
    } else {
      final bridge = input.cloneTyped(name: 'input_data_input_bridge')
        ..gets(source);
      input <= addTypedInput('input_data', bridge);
      final registered = addTypedPayloadOutput(this, 'output_data', output);
      registered <= output;
      destination <= registered;
    }
    output <= input;
  }
}

class _PayloadRegistrationTop extends Module {
  _PayloadRegistrationTop({required bool shared}) {
    final source = addInput('source', Logic(width: 8), width: 8);
    final destination = Logic(width: 8);
    _PayloadRegistration(source, destination, shared: shared);
    addOutput('result', width: 8) <= destination;
  }
}

class _Retyped<T extends Logic> extends Module {
  _Retyped(ValidOnlyInterface<T> target, ValidOnlyInterface<Logic> source) {
    addPairInterfaceFrom(target, source, PairRole.consumer);
  }
}

class _ReadyRetyped<T extends Logic> extends Module {
  _ReadyRetyped(
      ReadyAndValidInterface<T> target, ReadyAndValidInterface<Logic> source) {
    addPairInterfaceFrom(target, source, PairRole.consumer);
  }
}

class _RoleRegistration extends Module {
  _RoleRegistration(PairInterface target, PairInterface source, PairRole role) {
    addPairInterfaceFrom(target, source, role);
  }
}

FixedPoint _constantFixed() => FixedPoint.constant(
    FixedPointValue.withSignedness(
        integer: LogicValue.ofInt(3, 4), fraction: LogicValue.ofInt(1, 4)),
    name: 'data');

class _ConstantValidPort extends Module {
  _ConstantValidPort(ValidOnlyInterface<Logic> source) {
    final local = addPairInterfaceFrom(
        ValidOnlyInterface(
            FixedPoint(integerWidth: 3, fractionWidth: 4, name: 'data')),
        source,
        PairRole.consumer);
    addOutput('out', width: 8) <= local.data;
  }
}

class _ConstantReadyPort extends Module {
  _ConstantReadyPort(ReadyAndValidInterface<Logic> source) {
    final local = addPairInterfaceFrom(
        ReadyAndValidInterface(
            FixedPoint(integerWidth: 3, fractionWidth: 4, name: 'data')),
        source,
        PairRole.consumer);
    addOutput('out', width: 8) <= local.data;
  }
}

class _ConstantInterfaces extends Module {
  late final _ConstantValidPort validOnly;
  late final _ConstantReadyPort readyValid;

  _ConstantInterfaces() {
    final validSource = ValidOnlyInterface<Logic>(_constantFixed());
    validSource.valid <= addInput('validOnly', Logic());
    validOnly = _ConstantValidPort(validSource);
    final readySource = ReadyAndValidInterface<Logic>(_constantFixed());
    readySource.valid <= addInput('readyValid', Logic());
    readyValid = _ConstantReadyPort(readySource);
    addOutput('first', width: 8) <= validOnly.output('out');
    addOutput('second', width: 8) <= readyValid.output('out');
  }
}

class _ScalarValidConsumer extends Module {
  _ScalarValidConsumer(ValidOnlyInterface<Logic> source) {
    final local = addPairInterfacePorts(source, PairRole.consumer);
    addOutput('out', width: source.data.width) <= local.data;
  }
}

class _ScalarReadyConsumer extends Module {
  _ScalarReadyConsumer(ReadyValidInterface<Logic> source) {
    final local = addPairInterfacePorts(source, PairRole.consumer);
    local.ready <= Const(1);
    addOutput('out', width: source.data.width) <= local.data;
  }
}

class _ScalarConstantHarness extends Module {
  _ScalarConstantHarness(
      {ReadyValidInterface<Logic> Function(Logic)? readyValid}) {
    final valid = addInput('validIn', Logic());
    final constant = Const(LogicValue.ofString('10xz'));
    if (readyValid != null) {
      final source = readyValid(constant);
      source.valid <= valid;
      addOutput('out', width: 4) <= _ScalarReadyConsumer(source).output('out');
    } else {
      final source = ValidOnlyInterface<Logic>(constant);
      source.valid <= valid;
      addOutput('out', width: 4) <= _ScalarValidConsumer(source).output('out');
    }
  }
}

class _ScalarConstantAdapter extends Module {
  _ScalarConstantAdapter() {
    final source = ReadyThenValidInterface<Logic>(Const(0xa5, width: 8));
    source.valid <= addInput('validIn', Logic());
    final downstream = source.toDownstreamReadyAndValid(
        addInput('clk', Logic()), addInput('reset', Logic()));
    downstream.ready <= addInput('readyOut', Logic());
    addOutput('out', width: 8) <= downstream.data;
    addOutput('validOut') <= downstream.valid;
  }
}

class _InOutRegistration extends Module {
  _InOutRegistration(PairInterface source,
      {bool input = false, bool output = false}) {
    addInterfacePorts(source,
        inputTags: input ? [PairDirection.fromProvider] : null,
        outputTags: output ? [PairDirection.fromProvider] : null,
        inOutTags: [PairDirection.fromProvider]);
  }
}

class _FieldPayload extends LogicStructure {
  final BinaryExtensionField field;

  _FieldPayload(this.field, {String name = 'data'})
      : super([GfLogic(field, name: 'field')], name: name);

  @override
  _FieldPayload clone({String? name}) =>
      _FieldPayload(field, name: name ?? this.name);
}

class _DomainLogic extends Logic implements PayloadShapeMetadata {
  @override
  final String payloadShapeMetadata;

  _DomainLogic(this.payloadShapeMetadata, {super.name}) : super(width: 3);

  @override
  _DomainLogic clone({String? name}) =>
      _DomainLogic(payloadShapeMetadata, name: name ?? this.name);
}

class _MisclonedField extends GfLogic {
  final BinaryExtensionField cloneField;

  _MisclonedField(super.field, this.cloneField, {super.name});

  @override
  _MisclonedField clone({String? name}) =>
      _MisclonedField(cloneField, cloneField, name: name ?? this.name);
}

class _SecondCloneField extends GfLogic {
  final BinaryExtensionField replacement;
  final bool preserveNext;

  _SecondCloneField(super.field, this.replacement,
      {this.preserveNext = true, super.name});

  @override
  _SecondCloneField clone({String? name}) =>
      _SecondCloneField(preserveNext ? field : replacement, replacement,
          preserveNext: false, name: name ?? this.name);
}

class _FieldMuxHarness extends Module {
  _FieldMuxHarness(BinaryExtensionField first, BinaryExtensionField second) {
    final selector = addInput('selector', Logic());
    final input = addInput('inputData', Logic(width: 3), width: 3);
    final a = GfLogic.of(input, field: first);
    final b = GfLogic.of(input, field: second);
    final firstMux = general.PriorityMux<GfLogic>(selector, [a], a);
    final secondMux = general.PriorityMux<GfLogic>(selector, [b], b);
    addOutput('first', width: 3) <= firstMux.result;
    addOutput('second', width: 3) <= secondMux.result;
  }
}

enum _AdapterKind { readyOnly, validOnly, readyValid }

class _AdapterHarness extends Module {
  _AdapterHarness(_AdapterKind kind) {
    final data = _Payload()
      ..gets(addInput('dataIn', Logic(width: 8), width: 8));
    final ready = addInput('readyOut', Logic());
    if (kind == _AdapterKind.readyOnly) {
      final input = ReadyOnlyInterface<_Payload>(data);
      final output = ReadyAndValidInterface<_Payload>(_Payload());
      output.ready <= ready;
      ReadyOnlyToReadyValidAdapter(
          clk: addInput('clk', Logic()),
          reset: addInput('reset', Logic()),
          upstream: input,
          downstream: output);
      addOutput('readyIn') <= input.ready;
      addOutput('validOut') <= output.valid;
      addOutput('dataOut', width: 8) <= output.data;
    } else if (kind == _AdapterKind.validOnly) {
      final input = ValidOnlyInterface<_Payload>(data);
      input.valid <= addInput('validIn', Logic());
      final output = ReadyAndValidInterface<_Payload>(_Payload());
      output.ready <= ready;
      final adapter = ValidOnlyToReadyValidDropAdapter(
          clk: addInput('clk', Logic()),
          reset: addInput('reset', Logic()),
          upstream: input,
          downstream: output);
      addOutput('dropped') <= adapter.dropped;
      addOutput('validOut') <= output.valid;
      addOutput('dataOut', width: 8) <= output.data;
    } else {
      final input = ReadyAndValidInterface<_Payload>(data);
      input.valid <= addInput('validIn', Logic());
      final output = ValidOnlyInterface<_Payload>(_Payload());
      ReadyValidToValidOnlyAdapter(upstream: input, downstream: output);
      addOutput('readyIn') <= input.ready;
      addOutput('validOut') <= output.valid;
      addOutput('dataOut', width: 8) <= output.data;
    }
  }
}

class _CdcPair extends Module {
  late final ReadyValidAsyncFifo<_Payload> first;
  late final ReadyValidAsyncFifo<_Payload> second;
  late final ReadyValidAsyncFifo<Logic> scalar;

  _CdcPair() {
    final writeClk = addInput('writeClk', Logic());
    final readClk = addInput('readClk', Logic());
    final reset = addInput('reset', Logic());
    ReadyValidAsyncFifo<_Payload> make(int stages) {
      final source = ReadyAndValidInterface(_Payload());
      source.data <= addInput('data$stages', Logic(width: 8), width: 8);
      source.valid <= addInput('valid$stages', Logic());
      final destination = ReadyAndValidInterface(_Payload());
      destination.ready <= addInput('ready$stages', Logic());
      final fifo = ReadyValidAsyncFifo(
          writeClk: writeClk,
          readClk: readClk,
          writeReset: reset,
          readReset: reset,
          upstream: source,
          downstream: destination,
          depth: 4,
          syncStages: stages);
      addOutput('out$stages', width: 8) <= destination.data;
      addOutput('validOut$stages') <= destination.valid;
      addOutput('readyIn$stages') <= source.ready;
      return fifo;
    }

    first = make(2);
    second = make(3);
    final scalarSource = ReadyAndValidInterface(
        addInput('dataScalar', Logic(width: 8), width: 8));
    scalarSource.valid <= addInput('validScalar', Logic());
    final scalarDestination =
        ReadyAndValidInterface(Logic(name: 'data', width: 8));
    scalarDestination.ready <= addInput('readyScalar', Logic());
    scalar = ReadyValidAsyncFifo(
        writeClk: writeClk,
        readClk: readClk,
        writeReset: reset,
        readReset: reset,
        upstream: scalarSource,
        downstream: scalarDestination,
        depth: 4);
    addOutput('outScalar', width: 8) <= scalarDestination.data;
    addOutput('validOutScalar') <= scalarDestination.valid;
    addOutput('readyInScalar') <= scalarSource.ready;
  }
}

void main() {
  test('flow-control interface clones reject changed packed widths', () {
    expect(() => ValidOnlyInterface<Logic>(_WrongWidthClone()).clone(),
        throwsA(isA<RohdHclException>()));
    expect(() => ReadyValidInterface<Logic>(_WrongWidthClone()).clone(),
        throwsA(isA<RohdHclException>()));
    expect(
        () => ClockGateControlInterface(
            additionalPorts: [_WrongWidthClone(name: 'control')]).clone(),
        throwsA(isA<RohdHclException>()));
  });

  test('typed output registration rejects changed packed widths', () {
    expect(
        () => addTypedPayloadOutput<Logic>(
            _EmptyModule(), 'out', _WrongWidthClone()),
        throwsA(isA<RohdHclException>()));
    expect(
        () => addTypedPayloadOutput<Logic>(
            _EmptyModule(), 'out', Logic(width: 8),
            generator: ({name}) => Logic(name: name, width: 9)),
        throwsA(isA<RohdHclException>()));
    expect(
        addTypedPayloadOutput<Logic>(_EmptyModule(), 'out', Const(0, width: 8),
            generator: ({name}) => Logic(name: name, width: 8)).width,
        8);
  });
  tearDown(Simulator.reset);

  test('ready-only and valid-only adapters check payload schemas', () {
    Logic domain(String tag) => _DomainLogic(tag, name: 'data');
    Logic packed() => Logic(name: 'data', width: 3);
    Module create(_AdapterKind kind, Logic source, Logic destination) =>
        switch (kind) {
          _AdapterKind.readyOnly => ReadyOnlyToReadyValidAdapter<Logic>(
              clk: Logic(),
              reset: Logic(),
              upstream: ReadyOnlyInterface(source),
              downstream: ReadyAndValidInterface(destination)),
          _AdapterKind.validOnly => ValidOnlyToReadyValidDropAdapter<Logic>(
              clk: Logic(),
              reset: Logic(),
              upstream: ValidOnlyInterface(source),
              downstream: ReadyAndValidInterface(destination)),
          _AdapterKind.readyValid => ReadyValidToValidOnlyAdapter<Logic>(
              upstream: ReadyAndValidInterface(source),
              downstream: ValidOnlyInterface(destination)),
        };
    for (final kind in _AdapterKind.values) {
      expect(() => create(kind, domain('a'), domain('b')), throwsArgumentError);
      expect(() => create(kind, domain('a'), packed()), returnsNormally);
      expect(() => create(kind, packed(), domain('a')), returnsNormally);
      expect(create(kind, domain('a'), packed()).definitionName,
          equals(create(kind, domain('b'), packed()).definitionName));
    }
    final first =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(11)));
    final second =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(13)));
    expect(
        () => ReadyOnlyInterface<Logic>(
                _MisclonedField(first, second, name: 'data'))
            .clone(),
        throwsA(isA<LogicConstructionException>()));
    for (final role in [PairRole.consumer, PairRole.provider]) {
      expect(
          () => _RoleRegistration(ReadyOnlyInterface(domain('a')),
              ReadyOnlyInterface(domain('b')), role),
          throwsA(isA<PortTypeException>()));
      expect(
          () => _RoleRegistration(
              ReadyOnlyInterface<Logic>(
                  _MisclonedField(first, second, name: 'data')),
              ReadyOnlyInterface(packed()),
              role),
          throwsA(isA<LogicConstructionException>()));
    }
  });

  test('one-sided adapters preserve structured stalled values', () async {
    final first = LogicValue.ofString('10xz0101');
    final second = LogicValue.ofString('1z0x1100');
    final readyOnly = _AdapterHarness(_AdapterKind.readyOnly);
    await readyOnly.build();
    final readyVectors = [
      Vector({'clk': 0, 'reset': 1, 'readyOut': 0, 'dataIn': first}, {}),
      Vector({'clk': 1}, {}),
      Vector({'clk': 0, 'reset': 0}, {'dataOut': first, 'validOut': 1}),
      Vector({'clk': 1}, {'dataOut': first, 'validOut': 1, 'readyIn': 0}),
      Vector({'clk': 0, 'dataIn': second}, {'dataOut': first, 'readyIn': 0}),
      Vector({'readyOut': 1}, {'dataOut': first, 'readyIn': 1}),
      Vector({'clk': 1}, {'dataOut': second, 'validOut': 1}),
    ];
    await SimCompare.checkFunctionalVector(readyOnly, readyVectors);
    SimCompare.checkIverilogVector(readyOnly, readyVectors);

    await Simulator.reset();
    final validOnly = _AdapterHarness(_AdapterKind.validOnly);
    await validOnly.build();
    final validVectors = [
      Vector(
          {'clk': 0, 'reset': 1, 'validIn': 0, 'readyOut': 0, 'dataIn': first},
          {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({'clk': 0, 'reset': 0, 'validIn': 1}, {'dropped': 0}),
      Vector({'clk': 1}, {'dataOut': first, 'validOut': 1, 'dropped': 1}),
      Vector({'clk': 0, 'dataIn': second}, {'dataOut': first, 'dropped': 1}),
      Vector({'readyOut': 1}, {'dropped': 0}),
      Vector({'clk': 1}, {'dataOut': second, 'validOut': 1}),
    ];
    await SimCompare.checkFunctionalVector(validOnly, validVectors);
    SimCompare.checkIverilogVector(validOnly, validVectors);

    await Simulator.reset();
    final readyValid = _AdapterHarness(_AdapterKind.readyValid);
    await readyValid.build();
    final directVectors = [
      Vector({'readyOut': 0, 'validIn': 1, 'dataIn': first},
          {'readyIn': 1, 'validOut': 1, 'dataOut': first}),
      Vector({'validIn': 0, 'dataIn': second},
          {'readyIn': 1, 'validOut': 0, 'dataOut': second}),
    ];
    await SimCompare.checkFunctionalVector(readyValid, directVectors);
    SimCompare.checkIverilogVector(readyValid, directVectors);
  });

  test('CDC wrapper preserves schemas and synchronizer identities', () async {
    ReadyValidAsyncFifo<Logic> create(Logic source, Logic destination) =>
        ReadyValidAsyncFifo(
            writeClk: Logic(),
            readClk: Logic(),
            writeReset: Logic(),
            readReset: Logic(),
            upstream: ReadyAndValidInterface(source),
            downstream: ReadyAndValidInterface(destination),
            depth: 4);
    expect(
        () => create(
            _DomainLogic('a', name: 'data'), _DomainLogic('b', name: 'data')),
        throwsA(isA<PortTypeException>()));
    expect(
        () => create(
            _DomainLogic('a', name: 'data'), Logic(name: 'data', width: 3)),
        returnsNormally);
    expect(
        create(_DomainLogic('a', name: 'data'), Logic(name: 'data', width: 3))
            .definitionName,
        equals(create(
                _DomainLogic('b', name: 'data'), Logic(name: 'data', width: 3))
            .definitionName));
    final dut = _CdcPair();
    expect(dut.first.definitionName, isNot(dut.second.definitionName));
    expect(dut.first.definitionName, equals(dut.scalar.definitionName));
    await dut.build();
    final rtl = SynthBuilder(dut, SystemVerilogSynthesizer())
        .getSynthFileContents()
        .map((file) => file.contents)
        .join('\n');
    expect(rtl, contains('module ${dut.first.definitionName}'));
    expect(rtl, contains('module ${dut.second.definitionName}'));
    expect(rtl, contains('module AsyncFifo_D4_S2_'));
    expect(rtl, contains('module AsyncFifo_D4_S3_'));
    final first = LogicValue.ofString('10xz0101');
    final second = LogicValue.ofString('1z0x1100');
    final storedFirst = LogicValue.ofString('10xx0101');
    final storedSecond = LogicValue.ofString('1x0x1100');
    final vectors = [
      Vector({
        'writeClk': 0,
        'readClk': 0,
        'reset': 1,
        'valid2': 0,
        'valid3': 0,
        'ready2': 0,
        'ready3': 0,
        'readyScalar': 0,
        'validScalar': 0,
        'data2': first,
        'data3': second,
        'dataScalar': first,
      }, {}),
      Vector({'writeClk': 1, 'readClk': 1}, {}),
      Vector({
        'writeClk': 0,
        'readClk': 0,
        'reset': 0,
        'valid2': 1,
        'valid3': 1,
        'validScalar': 1,
      }, {
        'readyIn2': 1,
        'readyIn3': 1,
        'readyInScalar': 1,
      }),
      Vector({'writeClk': 1, 'readClk': 1}, {}),
      Vector({
        'writeClk': 0,
        'readClk': 0,
        'valid2': 0,
        'valid3': 0,
        'validScalar': 0,
      }, {}),
      for (var index = 0; index < 5; index++) ...[
        Vector({'writeClk': 1, 'readClk': 1}, {}),
        Vector({'writeClk': 0, 'readClk': 0}, {}),
      ],
      Vector({}, {
        'validOut2': 1,
        'validOut3': 1,
        'validOutScalar': 1,
        'out2': storedFirst,
        'out3': storedSecond,
        'outScalar': storedFirst,
      }),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  final readyValidTypes = <String, ReadyValidInterface<Logic> Function(Logic)?>{
    'valid-only': null,
    'ready/valid': ReadyValidInterface<Logic>.new,
    'ready-and-valid': ReadyAndValidInterface<Logic>.new,
    'ready-then-valid': ReadyThenValidInterface<Logic>.new,
    'valid-then-ready': ValidThenReadyInterface<Logic>.new,
    'irrevocable': IrrevocableReadyValidInterface<Logic>.new,
  };
  for (final entry in readyValidTypes.entries) {
    test('${entry.key} accepts scalar constants', () async {
      final dut = _ScalarConstantHarness(readyValid: entry.value);
      await dut.build();
      final vectors = [
        Vector({'validIn': 1}, {'out': LogicValue.ofString('10xz')})
      ];
      await SimCompare.checkFunctionalVector(dut, vectors);
      SimCompare.checkIverilogVector(dut, vectors);
    });
  }

  test('interface clones reject changed payload metadata', () {
    final first =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(11)));
    final second =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(13)));
    final validOnly =
        ValidOnlyInterface<Logic>(_MisclonedField(first, second, name: 'data'));
    expect(validOnly.clone, throwsA(isA<LogicConstructionException>()));
    for (final factory in readyValidTypes.values
        .whereType<ReadyValidInterface<Logic> Function(Logic)>()) {
      final channel = factory(_MisclonedField(first, second, name: 'data'));
      expect(channel.clone, throwsA(isA<LogicConstructionException>()));
    }
  });

  test('typed interface registration rejects changed bridge and output clones',
      () {
    final first =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(11)));
    final second =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(13)));
    for (final role in [PairRole.consumer, PairRole.provider]) {
      expect(
          () => _RoleRegistration(
              ValidOnlyInterface<Logic>(
                  _MisclonedField(first, second, name: 'data')),
              ValidOnlyInterface<Logic>(Logic(name: 'data', width: 3)),
              role),
          throwsA(isA<LogicConstructionException>()));
      expect(
          () => _RoleRegistration(
              ReadyValidInterface<Logic>(
                  _MisclonedField(first, second, name: 'data')),
              ReadyValidInterface<Logic>(Logic(name: 'data', width: 3)),
              role),
          throwsA(isA<LogicConstructionException>()));
    }
    expect(
        () => _Retyped(
            ValidOnlyInterface<Logic>(
                _SecondCloneField(first, second, name: 'data')),
            ValidOnlyInterface<Logic>(Logic(name: 'data', width: 3))),
        throwsA(anyOf(
            isA<LogicConstructionException>(), isA<PortTypeException>())));
    expect(
        () => _ReadyRetyped(
            ReadyAndValidInterface<Logic>(
                _SecondCloneField(first, second, name: 'data')),
            ReadyAndValidInterface<Logic>(Logic(name: 'data', width: 3))),
        throwsA(anyOf(
            isA<LogicConstructionException>(), isA<PortTypeException>())));
  });

  test('ready/valid storage rejects changed downstream payload clones', () {
    final first =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(11)));
    final second =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(13)));
    ReadyValidInterface<Logic> upstream() =>
        ReadyValidInterface<Logic>(Logic(name: 'data', width: 3));
    ReadyValidInterface<Logic> downstream() => ReadyValidInterface<Logic>(
        _MisclonedField(first, second, name: 'data'));

    expect(
        () => ReadyValidRegister<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: upstream(),
            downstream: downstream()),
        throwsA(isA<LogicConstructionException>()));
    expect(
        () => ReadyValidFallThroughBuffer<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: upstream(),
            downstream: downstream()),
        throwsA(isA<LogicConstructionException>()));
    expect(
        () => ReadyValidElasticPipeline<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: upstream(),
            downstream: downstream(),
            depth: 1),
        throwsA(isA<LogicConstructionException>()));
    expect(
        () => ReadyValidQueue<Logic>(
            clk: Logic(),
            reset: Logic(),
            upstream: upstream(),
            downstream: downstream(),
            depth: 1),
        throwsA(isA<LogicConstructionException>()));
  });

  test('ready-then-valid adapter accepts a scalar constant', () async {
    final dut = _ScalarConstantAdapter();
    await dut.build();
    final vectors = [
      Vector({'clk': 0, 'reset': 1, 'validIn': 0, 'readyOut': 0}, {}),
      Vector({'clk': 1}, {'validOut': 0}),
      Vector({'clk': 0, 'reset': 0, 'validIn': 1}, {}),
      Vector({'clk': 1}, {'validOut': 1, 'out': 0xa5}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });

  test('typed interfaces accept matching structured constant sources',
      () async {
    final dut = _ConstantInterfaces();
    expect(dut.validOnly.input('data'), isA<FixedPoint>());
    expect(dut.readyValid.input('data'), isA<FixedPoint>());
    await dut.build();
    final vectors = [
      Vector({'validOnly': 1, 'readyValid': 1}, {'first': 0x31, 'second': 0x31})
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
    final incompatible = FixedPoint(
        integerWidth: 4, fractionWidth: 4, signed: false, name: 'data');
    expect(
        () => _Retyped(ValidOnlyInterface(incompatible),
            ValidOnlyInterface<Logic>(_constantFixed())),
        throwsA(isA<PortTypeException>()));
    expect(
        () => _ReadyRetyped(ReadyAndValidInterface(incompatible.clone()),
            ReadyAndValidInterface<Logic>(_constantFixed())),
        throwsA(isA<PortTypeException>()));
  });

  test('registers structured payload ports in both directions', () async {
    final module = _PassThrough(
        ValidOnlyInterface(_Payload()), ValidOnlyInterface(_Payload()));
    await module.build();
    expect(module.input('input_data'), isA<_Payload>());
    expect(module.output('output_data'), isA<_Payload>());
    final vectors = [
      Vector({'input_data': 0xa5, 'input_valid': 1},
          {'output_data': 0xa5, 'output_valid': 1}),
      Vector({'input_data': 0x3c, 'input_valid': 0},
          {'output_data': 0x3c, 'output_valid': 0}),
    ];
    await SimCompare.checkFunctionalVector(module, vectors);
    SimCompare.checkIverilogVector(module, vectors);
  });

  test('shared payload registration preserves manual wiring RTL', () async {
    final shared = _PayloadRegistrationTop(shared: true);
    final manual = _PayloadRegistrationTop(shared: false);
    await shared.build();
    await manual.build();
    String withoutTimestamp(Module module) => module
        .dumpSystemVerilog()
        .replaceFirst(RegExp(r' \* Generation time:.*\n'), '');
    expect(withoutTimestamp(shared), withoutTimestamp(manual));
  });

  test('preserves unpacked typed array schemas', () async {
    TypedLogicArray<_Payload, LogicValue> array() =>
        TypedLogicArray<_Payload, LogicValue>(
          [2, 2],
          _Payload.new,
          numUnpackedDimensions: 1,
          name: 'data',
        );
    final module =
        _PassThrough(ValidOnlyInterface(array()), ValidOnlyInterface(array()));
    await module.build();
    final input =
        module.input('input_data') as TypedLogicArray<_Payload, LogicValue>;
    final output =
        module.output('output_data') as TypedLogicArray<_Payload, LogicValue>;
    expect(input.dimensions, [2, 2]);
    expect(output.numUnpackedDimensions, 1);
    expect(module.dumpSystemVerilog(), contains('module'));
  });

  test('allows packed bridges and rejects incompatible structured layouts',
      () async {
    final bridged = _Retyped(ValidOnlyInterface(_Payload()),
        ValidOnlyInterface(Logic(name: 'data', width: 8)));
    await bridged.build();
    expect(bridged.input('data'), isA<_Payload>());
    expect(
        () => _Retyped(
              ValidOnlyInterface(_Payload()),
              ValidOnlyInterface(LogicStructure([
                Logic(name: 'other', width: 4),
                Logic(name: 'high', width: 4),
              ], name: 'data')),
            ),
        throwsA(isA<PortTypeException>()));
  });

  test('valid-only ports preserve field domains and allow packed bridges', () {
    final first =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(11)));
    final second =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(13)));
    expect(
      () => _Retyped(ValidOnlyInterface(GfLogic(first, name: 'data')),
          ValidOnlyInterface<Logic>(GfLogic(second, name: 'data'))),
      throwsA(isA<PortTypeException>()),
    );
    expect(
      () => _Retyped(ValidOnlyInterface(_FieldPayload(first)),
          ValidOnlyInterface<Logic>(_FieldPayload(second))),
      throwsA(isA<PortTypeException>()),
    );
    expect(
      () => _ReadyRetyped(ReadyAndValidInterface(GfLogic(first, name: 'data')),
          ReadyAndValidInterface<Logic>(GfLogic(second, name: 'data'))),
      throwsA(isA<PortTypeException>()),
    );
    final compatible = _Retyped(
        ValidOnlyInterface(GfLogic(first, name: 'data')),
        ValidOnlyInterface<Logic>(GfLogic(first, name: 'data')));
    final packed = _Retyped(ValidOnlyInterface(GfLogic(first, name: 'data')),
        ValidOnlyInterface<Logic>(Logic(name: 'data', width: 3)));
    expect(compatible.input('data'), isA<GfLogic>());
    expect(packed.input('data'), isA<GfLogic>());
  });

  test('payload shapes and identities distinguish semantic formats', () {
    final first =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(11)));
    final second =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(13)));
    final fieldA = _FieldPayload(first);
    final fieldB = _FieldPayload(second);
    expect(sameRohdPayloadShape(fieldA, fieldA.clone()), isTrue);
    expect(sameRohdPayloadShape(fieldA, fieldB), isFalse);
    expect(payloadShapeIdentity(fieldA), isNot(payloadShapeIdentity(fieldB)));
    TypedLogicArray<GfLogic, LogicValue> array(BinaryExtensionField field) =>
        TypedLogicArray<GfLogic, LogicValue>(
            [2], ({name}) => GfLogic(field, name: name));
    expect(sameRohdPayloadShape(array(first), array(second)), isFalse);
    expect(payloadShapeIdentity(array(first)),
        isNot(payloadShapeIdentity(array(second))));

    final signed = FixedPoint(integerWidth: 2, fractionWidth: 2);
    final unsigned =
        FixedPoint(integerWidth: 3, fractionWidth: 2, signed: false);
    expect(sameRohdPayloadShape(signed, unsigned), isFalse);
    expect(payloadShapeIdentity(signed), isNot(payloadShapeIdentity(unsigned)));

    final normal = FloatingPoint(exponentWidth: 3, mantissaWidth: 2);
    final explicit =
        FloatingPoint(exponentWidth: 3, mantissaWidth: 2, explicitJBit: true);
    expect(sameRohdPayloadShape(normal, explicit), isFalse);
    expect(payloadShapeIdentity(normal), isNot(payloadShapeIdentity(explicit)));
  });

  test('typed operations reject incompatible same-width field operands', () {
    final first =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(11)));
    final second =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(13)));
    expect(
      () => general.PriorityMux<GfLogic>(
          Logic(), [GfLogic(second)], GfLogic(first)),
      throwsArgumentError,
    );
    expect(
      () => Ripple<GfLogic>(
          [GfLogic(first), GfLogic(second)], (left, right) => left + right),
      throwsA(isA<RohdHclException>()),
    );
  });

  test('typed arrays compare semantic formats at every element', () {
    final first =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(11)));
    final second =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(13)));
    TypedLogicArray<GfLogic, LogicValue> array({required bool mixed}) =>
        TypedLogicArray<GfLogic, LogicValue>(
          [2],
          ({name}) => GfLogic(mixed && name!.endsWith('1') ? second : first,
              name: name),
        );
    final uniform = array(mixed: false);
    final mixed = array(mixed: true);
    expect(sameRohdPayloadShape(uniform, mixed), isFalse);
    expect(payloadShapeIdentity(uniform), isNot(payloadShapeIdentity(mixed)));
    expect(
      () => general.PriorityMux<TypedLogicArray<GfLogic, LogicValue>>(
          Logic(), [mixed], uniform),
      throwsArgumentError,
    );
  });

  test('custom payload domains participate in typed connection checks', () {
    expect(
      () => _Retyped(
        ValidOnlyInterface(_DomainLogic('custom_a', name: 'data')),
        ValidOnlyInterface<Logic>(_DomainLogic('custom_b', name: 'data')),
      ),
      throwsA(isA<PortTypeException>()),
    );
    expect(
      () => _Retyped(
        ValidOnlyInterface(_DomainLogic('custom_a', name: 'data')),
        ValidOnlyInterface<Logic>(
            LogicEnum<_State>(_State.values, width: 3, name: 'data')),
      ),
      throwsA(isA<PortTypeException>()),
    );
    final compatible = _Retyped(
      ValidOnlyInterface(_DomainLogic('custom_a', name: 'data')),
      ValidOnlyInterface<Logic>(_DomainLogic('custom_a', name: 'data')),
    );
    expect(compatible.input('data'), isA<_DomainLogic>());
  });

  test('provider inOut registration rejects non-net payload ports', () {
    expect(() => _InOutRegistration(ValidOnlyInterface(_Payload())),
        throwsA(isA<PortTypeException>()));
    expect(() => _InOutRegistration(ReadyAndValidInterface(_Payload())),
        throwsA(isA<PortTypeException>()));
  });

  test('provider inOut cannot overlap input or output registration', () {
    for (final makeInterface in <PairInterface Function()>[
      () => ValidOnlyInterface(_Payload()),
      () => ReadyAndValidInterface(_Payload()),
    ]) {
      expect(() => _InOutRegistration(makeInterface(), input: true),
          throwsA(isA<PortTypeException>()));
      expect(() => _InOutRegistration(makeInterface(), output: true),
          throwsA(isA<PortTypeException>()));
    }
  });

  test('different field domains generate distinct compatible RTL', () async {
    final first =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(11)));
    final second =
        BinaryExtensionField(modulus: BinaryPolynomial(BigInt.from(13)));
    final dut = _FieldMuxHarness(first, second);
    await dut.build();
    final vectors = [
      Vector({'selector': 0, 'inputData': 5}, {'first': 5, 'second': 5}),
      Vector({'selector': 1, 'inputData': 3}, {'first': 3, 'second': 3}),
    ];
    await SimCompare.checkFunctionalVector(dut, vectors);
    SimCompare.checkIverilogVector(dut, vectors);
  });
}
