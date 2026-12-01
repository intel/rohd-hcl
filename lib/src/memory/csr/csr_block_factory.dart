// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// csr_block_factory.dart
// Implementation-independent CSR block construction.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';

/// Legacy name for [CsrBlockModel].
@Deprecated('Use CsrBlockModel instead.')
typedef CsrSoftwareBlock = CsrBlockModel;

/// A CSR block and its implementation-independent backdoor access.
class CsrBlockBinding {
  /// The constructed RTL or software block.
  final CsrContainer module;

  /// Model state, or null for RTL.
  final CsrModel? model;

  /// Legacy name for [model].
  @Deprecated('Use model instead.')
  CsrModel? get softwareModel => model;

  final CsrBackdoorInterface Function(String) _byName;
  final CsrBackdoorInterface Function(BigInt) _byAddress;

  /// Constructs one block using an explicit or scoped implementation policy.
  ///
  /// Frontdoor and raw model addresses are relative to the block, irrespective
  /// of [config]'s base address. Software hardware selections use
  /// `block/register` names, as in [CsrTop].
  factory CsrBlockBinding({
    required CsrBlockConfig config,
    required Logic clk,
    required Logic reset,
    required DataPortInterface? frontWrite,
    required DataPortInterface? frontRead,
    bool allowLargerRegisters = false,
    int logicalRegisterIncrement = 1,
    BigInt? wideLogicalRegisterIncrement,
    BigInt? addressExtent,
    bool asyncReset = false,
    CsrImplementationConfiguration? implementationConfiguration,
    bool reserveName = false,
    bool reserveDefinitionName = false,
    String? definitionName,
  }) {
    final implementation =
        implementationConfiguration ?? CsrImplementationScope.current;
    if (implementation.implementation == CsrImplementation.rtl) {
      if (implementation.hardwareRegisters != null) {
        throw ArgumentError('Selective CSR hardware exposure requires '
            'software implementation.');
      }
      final block = CsrBlock(
        config: config,
        clk: clk,
        reset: reset,
        frontWrite: frontWrite,
        frontRead: frontRead,
        allowLargerRegisters: allowLargerRegisters,
        logicalRegisterIncrement: logicalRegisterIncrement,
        wideLogicalRegisterIncrement: wideLogicalRegisterIncrement,
        addressExtent: addressExtent,
        asyncReset: asyncReset,
        reserveName: reserveName,
        reserveDefinitionName: reserveDefinitionName,
        definitionName: definitionName,
      );
      return CsrBlockBinding._(block, null, block.getBackdoorPortsByName,
          block.getBackdoorPortsByBigIntAddr);
    }
    final block = CsrBlockModel(
      config: config,
      clk: clk,
      reset: reset,
      frontWrite: frontWrite,
      frontRead: frontRead,
      allowLargerRegisters: allowLargerRegisters,
      logicalRegisterIncrement: logicalRegisterIncrement,
      wideLogicalRegisterIncrement: wideLogicalRegisterIncrement,
      addressExtent: addressExtent,
      asyncReset: asyncReset,
      hardwareRegisters: implementation.hardwareRegisters,
      reserveName: reserveName,
      reserveDefinitionName: reserveDefinitionName,
      definitionName: definitionName,
    );
    return CsrBlockBinding._(block, block.model,
        block.getBackdoorPortsByName, block.getBackdoorPortsByBigIntAddr);
  }

  CsrBlockBinding._(
      this.module, this.model, this._byName, this._byAddress);

  /// Returns a live backdoor for an exposed register.
  CsrBackdoorInterface getBackdoorPortsByName(String register) =>
      _byName(register);

  /// Returns a live backdoor by relative register address.
  CsrBackdoorInterface getBackdoorPortsByAddr(int address) =>
      _byAddress(BigInt.from(address));

  /// Returns a live backdoor by arbitrary-width relative register address.
  CsrBackdoorInterface getBackdoorPortsByBigIntAddr(BigInt address) =>
      _byAddress(address);
}

/// Simulation-only CSR block with indexed software storage and live backdoors.
class CsrBlockModel extends CsrContainer
    with SystemVerilog
    implements BehavioralModelProvider {
  /// The block's state model and snapshot operations.
  late final CsrModel model;

  /// Legacy name for [model].
  @Deprecated('Use model instead.')
  CsrModel get softwareModel => model;

  @override
  CsrModel get behavioralModel => model;

  /// Exports the software block as a standalone behavioral SystemC class.
  String generateModelSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) =>
      model.generateSystemC(className: className, options: options);

  @override
  CsrBlockConfig get config => super.config as CsrBlockConfig;

  /// Hardware-connected backdoors in register order.
  final List<CsrBackdoorInterface> backdoorInterfaces = [];
  final Map<String, CsrBackdoorInterface> _byName = {};

  /// Constructs a software block without an enclosing [CsrTop].
  ///
  /// `hardwareRegisters` is null to expose all accessible backdoors, or a
  /// set of `block/register` names. An empty set exposes none.
  CsrBlockModel({
    required CsrBlockConfig super.config,
    required super.clk,
    required super.reset,
    required super.frontWrite,
    required super.frontRead,
    super.allowLargerRegisters,
    super.logicalRegisterIncrement,
    super.wideLogicalRegisterIncrement,
    BigInt? addressExtent,
    bool asyncReset = false,
    Set<String>? hardwareRegisters,
    super.reserveName,
    super.reserveDefinitionName,
    String? definitionName,
  }) : super(
            definitionName:
                definitionName ?? 'CsrSoftwareBlock_${config.name}_block') {
    final remaining = Set<String>.of(hardwareRegisters ?? const {});
    final hardware = <BigInt, CsrBackdoorInterface>{};
    for (final register in config.registers) {
      final key = '${config.name}/${register.name}';
      if (hardwareRegisters != null && !hardwareRegisters.contains(key)) {
        continue;
      }
      remaining.remove(key);
      if (!register.backdoorAccessible) {
        if (hardwareRegisters != null) {
          throw ArgumentError('CSR $key has no hardware backdoor access.');
        }
        continue;
      }
      final external = CsrBackdoorInterface(config: register);
      final internal = addInterfacePorts(external,
          outputTags: {CsrBackdoorPortGroup.read},
          inputTags: {CsrBackdoorPortGroup.write},
          uniquify: (original) =>
              '${name}_${register.name}_backdoor_$original');
      backdoorInterfaces.add(external);
      _byName[register.name] = external;
      hardware[register.addr] = internal;
    }
    if (remaining.isNotEmpty) {
      throw ArgumentError('Unknown hardware CSR selection: $remaining.');
    }
    model = CsrModel(
      description: CsrModelDescription.fromBlock(
        config,
        instanceName: name,
        frontRead: frontRead == null
            ? null
            : MemoryPortGeometry(
                addressWidth: frontRead!.addrWidth,
                dataWidth: frontRead!.dataWidth),
        frontWrite: frontWrite == null
            ? null
            : MemoryPortGeometry(
                addressWidth: frontWrite!.addrWidth,
                dataWidth: frontWrite!.dataWidth),
        hardwareRegisters: hardwareRegisters,
        wideLogicalRegisterIncrement: logicalRegisterIncrement,
        allowLargerRegisters: allowLargerRegisters,
        addressExtent: addressExtent,
        asyncReset: asyncReset,
      ),
      clk: clk,
      reset: reset,
      frontRead: frontRead,
      frontWrite: frontWrite,
      hardware: hardware,
    );
  }

  /// Returns a live backdoor for an exposed register.
  CsrBackdoorInterface getBackdoorPortsByName(String register) =>
      _byName[register] ??
      (throw ArgumentError(
          'Register $register is not exposed in ${config.name}.'));

  /// Returns a live backdoor by relative register address.
  CsrBackdoorInterface getBackdoorPortsByAddr(int address) =>
      getBackdoorPortsByBigIntAddr(BigInt.from(address));

  /// Returns a live backdoor by relative register address.
  CsrBackdoorInterface getBackdoorPortsByBigIntAddr(BigInt address) =>
      getBackdoorPortsByName(config.getRegisterByBigIntAddr(address).name);

  @override
  DefinitionGenerationType get generatedDefinitionType =>
      DefinitionGenerationType.custom;

  @override
  String? definitionVerilog(String definitionType) => throw UnsupportedError(
      'Software CSRs require a behavioral simulation backend; '
      'RTL export is not a software-model implementation.');
}
