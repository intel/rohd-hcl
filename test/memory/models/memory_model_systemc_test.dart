// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_model_systemc_test.dart
// Tests behavioral SystemC addressed-memory models.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'dart:io';
import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../../environment/systemc_test_utils.dart';
import 'memory_model_warnings.dart';

class _PackedWord extends LogicStructure {
  _PackedWord({String? name})
      : super([Logic(name: 'low', width: 8), Logic(name: 'high', width: 8)],
            name: name ?? 'word');

  @override
  _PackedWord clone({String? name}) => _PackedWord(name: name ?? this.name);
}

enum _PayloadEnum { first, second }

class _EnumWord extends LogicStructure {
  _EnumWord({String? name})
      : super([
          LogicEnum<_PayloadEnum>.withMapping(
              {_PayloadEnum.first: 0, _PayloadEnum.second: 2},
              width: 2, name: 'kind'),
          Logic(name: 'value', width: 2),
        ], name: name ?? 'word');

  @override
  _EnumWord clone({String? name}) => _EnumWord(name: name ?? this.name);
}

class _MemoryDevice extends Module {
  _MemoryDevice() {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final write = DataPortInterface<Logic>(8, 1);
    write.en <= addInput('we', Logic());
    write.addr <= Const(0);
    write.data <= addInput('wd', Logic(width: 8), width: 8);
    final read = DataPortInterface<Logic>(8, 1);
    read.en <= Const(1);
    read.addr <= Const(0);
    MemoryModel<Logic>.registerFile(clk, reset, [write], [read], entryCount: 2);
    addOutput('rd', width: 8) <= read.data;
  }
}

class _TypedMemoryDevice extends Module {
  _TypedMemoryDevice() {
    final clk = addInput('clk', Logic());
    final reset = addInput('reset', Logic());
    final schema = TypedLogicArray<_EnumWord, LogicValue>([2], _EnumWord.new,
        numUnpackedDimensions: 1);
    final write = DataPortInterface.typed(schema, 1);
    write.en <= addInput('we', Logic());
    write.addr <= Const(0);
    write.data <= addInput('wd', Logic(width: 8), width: 8);
    final read = DataPortInterface.typed(schema, 1);
    read.en <= Const(1);
    read.addr <= Const(0);
    MemoryModel.registerFile(clk, reset, [write], [read], entryCount: 1);
    addOutput('rd', width: 8) <= read.data;
  }
}

Future<void> _compileAndRun(String header, String source) async {
  await Directory('tmp_test').create(recursive: true);
  final directory = await Directory('tmp_test').createTemp('hcl_ram_systemc_');
  try {
    await File('${directory.path}/model.h').writeAsString(header);
    await File('${directory.path}/test.cpp').writeAsString(source);
    if (!canRunSystemC()) {
      return;
    }
    final compile = await Process.run('g++', [
      '-std=c++17',
      ...systemCHeaderArguments,
      '-O0',
      '${directory.path}/test.cpp',
      '-lsystemc',
      '-o',
      '${directory.path}/test',
    ]);
    expect(compile.exitCode, 0, reason: '${compile.stdout}\n${compile.stderr}');
    final run = await Process.run('${directory.path}/test', []);
    expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
  } finally {
    await directory.delete(recursive: true);
  }
}

void main() {
  tearDown(Simulator.reset);

  test('deep SystemC symbolic batches preserve pre-edge words and restore',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      List.generate(
          2, (_) => MaskedDataPortInterface<Logic>(8, 80, segmentWidth: 4)),
      [DataPortInterface<Logic>(8, 80)],
      entryCount: 1 << 30,
      resetValue: LogicValue.ofInt(0x5a, 8),
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    );
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we0,we1,re;
  sc_signal<sc_lv<80>> wa0,wa1,ra;
  sc_signal<sc_lv<8>> wd0,wd1,rd;
  sc_signal<sc_lv<2>> mask0,mask1;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset);
  dut.wr_en_0(we0); dut.wr_addr_0(wa0); dut.wr_data_0(wd0); dut.wr_mask_0(mask0);
  dut.wr_en_1(we1); dut.wr_addr_1(wa1); dut.wr_data_1(wd1); dut.wr_mask_1(mask1);
  dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we0=SC_LOGIC_0; we1=SC_LOGIC_0;
  re=SC_LOGIC_1; wa0=0; wa1=0; ra=0; wd0=0; wd1=0; mask0=1; mask1=2;
  sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  reset=SC_LOGIC_0; we0=SC_LOGIC_1; we1=SC_LOGIC_1;
  wa0=sc_lv<80>(SC_LOGIC_X); wa1="${'0' * 79}X";
  sc_start(1,SC_NS); pulse();
  we0=SC_LOGIC_0; we1=SC_LOGIC_0; sc_start(1,SC_NS);
  if(rd.read().to_string()!="XXXX1010") return 1;
  ra=2; sc_start(1,SC_NS);
  if(rd.read().to_string()!="0101XXXX") return 2;
  auto saved=dut.snapshot();
  if(!dut.data.words.snapshot().entries.empty() ||
      dut.data.words.snapshot().uncertain.size()!=1) return 3;
  wa0=2; we0=SC_LOGIC_1; mask0=3; wd0=0xc3; sc_start(1,SC_NS); pulse();
  we0=SC_LOGIC_0; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<8>(0xc3)) return 4;
  dut.restore(saved); sc_start(1,SC_NS);
  if(rd.read().to_string()!="0101XXXX") return 5;
  ra=sc_lv<80>(SC_LOGIC_X); sc_start(1,SC_NS);
  if(rd.read().to_string()!="XXXXXXXX") return 6;
  reset=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  if(!dut.data.words.snapshot().uncertain.empty()) return 7;
  ra=2; sc_start(1,SC_NS);
  return rd.read()==sc_lv<8>(0x5a) ? 0 : 8;
}
''');
  });

  test('hashed native storage preserves canonical SRAM snapshot ordering',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final sram = InferredSram<Logic>(
      Logic(),
      Logic(),
      [DataPortInterface<Logic>(8, 2)],
      [DataPortInterface<Logic>(8, 2)],
      entryCount: 3,
    );
    await _compileAndRun(sram.generateSystemC(className: 'Ram'), r'''
#include "model.h"
using namespace sc_dt;
int sc_main(int, char**) {
  Ram::storage_type first, second;
  first.write("10",sc_lv<8>(0x22));
  first.write("00",sc_lv<8>(0x00));
  first.write("01",sc_lv<8>(0x11));
  second.write("01",sc_lv<8>(0x11));
  second.write("10",sc_lv<8>(0x22));
  second.write("00",sc_lv<8>(0x00));
  const std::string expected="RHCL_SRAM_V1 2 8 3 3\n00000000\n"
      "00 00000000\n01 00010001\n10 00100010\n";
  auto encode=[](const Ram::storage_type& storage) {
    return Ram::encode_portable_state(
        Ram::image{storage.snapshot(),sc_lv<8>(0),false});
  };
  if(encode(first)!=expected || encode(second)!=expected) return 1;
  const auto saved=first.snapshot();
  first.clear();
  first.write_uncertain("0X",sc_lv<8>(0xff));
  first.restore(saved);
  if(encode(first)!=expected ||
      first.read("01",sc_lv<8>(0))!=sc_lv<8>(0x11)) return 2;
  auto invalid=saved;
  invalid.uncertain.push_back({"bad",sc_lv<8>(1)});
  try { first.restore(invalid); return 3; }
  catch(const std::invalid_argument&) {}
  return encode(first)==expected ? 0 : 4;
}
''');
  });

  test('large register-file reset keeps only sparse overrides and snapshots',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>.registerFile(
        Logic(),
        Logic(),
        [MaskedDataPortInterface<Logic>(16, 20)],
        [DataPortInterface<Logic>(16, 20)],
        entryCount: 1 << 20,
        resetValueSignal: Logic(width: 16),
        fourStatePolicy: RegisterFileFourStatePolicy.bitwise);
    final header = model.generateSystemC(className: 'Ram');
    expect(header.length, lessThan(20000));
    await _compileAndRun(header, '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we,re;
  sc_signal<sc_lv<20>> wa,ra;
  sc_signal<sc_lv<16>> wd,rd,resetValue;
  sc_signal<sc_lv<2>> mask;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.resetValue(resetValue);
  dut.wr_data_0(wd); dut.wr_mask_0(mask);
  dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we=SC_LOGIC_0; re=SC_LOGIC_1;
  wa=0xfffff; ra=0xfffff; wd=0xabcd; mask=3;
  resetValue=0x1234;
  sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  if(rd.read()!=sc_lv<16>(0x1234) ||
      !dut.data.words.snapshot().entries.empty()) return 1;
  ra="XXXXXXXXXXXXXXXXXXXX"; sc_start(1,SC_NS);
  if(rd.read()!=Ram::select_word(SC_LOGIC_X,sc_lv<16>(0x1234),sc_lv<16>(0)))
    return 8;
  ra=0xfffff; sc_start(1,SC_NS);
  reset=SC_LOGIC_0; we=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  we=SC_LOGIC_0; sc_start(1,SC_NS);
  auto saved=dut.snapshot();
  if(dut.peek("11111111111111111111")!=sc_lv<16>(0xabcd)) return 2;
  resetValue=0x5aa5; sc_start(1,SC_NS);
  if(dut.peek("00000000000000000000")!=sc_lv<16>(0x1234)) return 7;
  reset=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>(0x5aa5) ||
      !dut.data.words.snapshot().entries.empty()) return 3;
  if(!dut.contains("00000000000000000000") ||
      dut.peek("00000000000000000000")!=sc_lv<16>(0x5aa5)) return 4;
  dut.restore(saved); sc_start(1,SC_NS);
  if(dut.peek("11111111111111111111")!=sc_lv<16>(0xabcd)) return 5;
  if(dut.peek("00000000000000000000")!=sc_lv<16>(0x1234)) return 6;
  return 0;
}
''');
  });

  test('SystemC segmented bitwise masks preserve exact read decoding',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      [MaskedDataPortInterface<Logic>(16, 2, segmentWidth: 4)],
      [DataPortInterface<Logic>(16, 2)],
      entryCount: 3,
      caseRead: true,
      bitwiseWriteMask: true,
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
      readUnderWrite: RegisterFileReadUnderWrite.writeFirst,
    );
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we,re;
  sc_signal<sc_lv<2>> wa,ra;
  sc_signal<sc_lv<16>> wd,rd;
  sc_signal<sc_lv<4>> mask;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.wr_mask_0(mask);
  dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we=SC_LOGIC_0; re=SC_LOGIC_1;
  wa=0; ra=0; wd=0; mask=15;
  sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  reset=SC_LOGIC_0; we=SC_LOGIC_1;
  wd="ZZZZ101000000101"; mask="1101"; sc_start(1,SC_NS);
  if(rd.read().to_string()!="XXXX101000000101") return 1;
  pulse(); we=SC_LOGIC_0; sc_start(1,SC_NS);
  if(rd.read().to_string()!="XXXX101000000101") return 2;
  ra="0X"; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(0)) return 3;
  we=SC_LOGIC_1; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(0)) return 4;
  ra=3; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(0)) return 5;
  reset=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  ra=0; sc_start(1,SC_NS);
  return rd.read()==sc_lv<16>(0) ? 0 : 6;
}
''');
  });

  test('SystemC four-state nibble masks and exact reads',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      [MaskedDataPortInterface<Logic>(8, 2, segmentWidth: 4)],
      [DataPortInterface<Logic>(8, 2)],
      entryCount: 3,
      caseRead: true,
      bitwiseWriteMask: true,
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    );
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we,re;
  sc_signal<sc_lv<2>> wa,ra,mask;
  sc_signal<sc_lv<8>> wd,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.wr_mask_0(mask);
  dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we=SC_LOGIC_0; re=SC_LOGIC_1;
  wa=0; ra=0; wd=0; mask=3; sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  reset=SC_LOGIC_0; we=SC_LOGIC_1; wd="10XZ1001"; mask="X1";
  sc_start(1,SC_NS); pulse();
  if(rd.read().to_string()!="X0XX1001") return 1;
  wa="0X"; wd="0000XZZZ"; mask="10"; sc_start(1,SC_NS); pulse();
  we=SC_LOGIC_0; sc_start(1,SC_NS);
  if(rd.read().to_string()!="XXXX1001") return 2;
  ra="0Z"; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<8>(0)) return 3;
  ra=1; sc_start(1,SC_NS);
  if(rd.read().to_string()!="XXXX0000") return 4;
  reset=SC_LOGIC_X; sc_start(1,SC_NS); pulse();
  if(rd.read().to_string()!="XXXXXXXX") return 5;
  reset=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  return rd.read()==sc_lv<8>(0) ? 0 : 6;
}
''');
  });

  test('synchronous SystemC supports mixed and scalar mask widths',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>(
      Logic(),
      Logic(),
      [
        MaskedDataPortInterface<Logic>(16, 2, segmentWidth: 4),
        MaskedDataPortInterface<Logic>(16, 2, segmentWidth: 16),
      ],
      [SynchronousReadDataPortInterface(16, 2)],
      asyncReset: false,
      synchronousEntryCount: 3,
      synchronousReadValidity: true,
    );
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we0,we1,re,mask1,valid;
  sc_signal<sc_lv<2>> wa,ra;
  sc_signal<sc_lv<16>> wd0,wd1,rd;
  sc_signal<sc_lv<4>> mask0;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset);
  dut.wr_en_0(we0); dut.wr_addr_0(wa); dut.wr_data_0(wd0); dut.wr_mask_0(mask0);
  dut.wr_en_1(we1); dut.wr_addr_1(wa); dut.wr_data_1(wd1); dut.wr_mask_1(mask1);
  dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd); dut.rd_valid_0(valid);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we0=SC_LOGIC_0; we1=SC_LOGIC_0;
  re=SC_LOGIC_1; wa=0; ra=0; wd0=0xabcd; wd1=0x5678; mask0=9;
  mask1=SC_LOGIC_1; sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  reset=SC_LOGIC_0; we0=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>(0xa00d) || valid.read()!=SC_LOGIC_1) return 1;
  we1=SC_LOGIC_1; mask0=2; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>(0x5678)) return 2;
  we0=SC_LOGIC_0; mask1=SC_LOGIC_0; sc_start(1,SC_NS); pulse();
  return rd.read()==sc_lv<16>(0x5678) ? 0 : 3;
}
''');
  });

  test('compatible explicit storage exports and custom behavior is rejected',
      () {
    final read = DataPortInterface<Logic>(8, 3);
    final model = MemoryModel<Logic>(Logic(), Logic(), [], [read]);
    expect(generateModelSystemC(model, 'Ram'), contains('SC_MODULE(Ram)'));
    final compatible = MemoryModel<Logic>(
        Logic(), Logic(), [], [DataPortInterface<Logic>(8, 3)],
        storage: SparseMemoryStorage(addrWidth: 3, dataWidth: 8));
    expect(compatible.generateSystemC(className: 'Ram'),
        model.generateSystemC(className: 'Ram'));
    final custom = MemoryModel<Logic>(
        Logic(), Logic(), [], [DataPortInterface<Logic>(8, 3)],
        storage: SparseMemoryStorage(
            addrWidth: 3,
            dataWidth: 8,
            onInvalidRead: (_, width) => LogicValue.ofInt(0, width)));
    expect(
        () => custom.generateSystemC(className: 'Ram'), throwsUnsupportedError);
    final aligned = MemoryModel<Logic>(
        Logic(), Logic(), [], [DataPortInterface<Logic>(8, 3)],
        storage: SparseMemoryStorage(
            addrWidth: 3, dataWidth: 8, alignAddress: (addr) => addr));
    expect(() => aligned.generateSystemC(className: 'Ram'),
        throwsUnsupportedError);
    final synchronous = MemoryModel<Logic>(
        Logic(), Logic(), [], [SynchronousReadDataPortInterface(8, 3)]);
    expect(() => synchronous.generateSystemC(className: 'Ram'),
        throwsUnsupportedError);
  });

  for (final policy in [
    MemoryStorageInvalidWritePolicy.clearAll,
    MemoryStorageInvalidWritePolicy.ignore,
  ]) {
    test('register-file SystemC supports retained reset and ${policy.name}',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final model = MemoryModel<Logic>.registerFile(
        Logic(),
        Logic(),
        [DataPortInterface<Logic>(8, 1)],
        [DataPortInterface<Logic>(8, 1)],
        entryCount: 1,
        resetValues: [LogicValue.ofInt(0x10, 8)],
        initialValues: [LogicValue.ofInt(0x33, 8)],
        resetPolicy: MemoryModelResetPolicy.retain,
        invalidWritePolicy: policy,
        readUnderWrite: RegisterFileReadUnderWrite.writeFirst,
      );
      final finalRead = policy == MemoryStorageInvalidWritePolicy.clearAll
          ? 'rd.read().to_string()=="XXXXXXXX"'
          : 'rd.read().to_string()=="10100101"';
      await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_report_handler::set_actions(SC_WARNING,SC_DO_NOTHING);
  sc_signal<sc_logic> clk,reset,we,re,wa,ra;
  sc_signal<sc_lv<8>> wd,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; we=SC_LOGIC_0; re=SC_LOGIC_0;
  wa=SC_LOGIC_0; ra=SC_LOGIC_0; wd=0;
  sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  reset=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  reset=SC_LOGIC_0; we=SC_LOGIC_1; wd=0xa5; sc_start(1,SC_NS); pulse();
  we=SC_LOGIC_0; reset=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  reset=SC_LOGIC_0; re=SC_LOGIC_1; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<8>(0xa5)) return 1;
  we=SC_LOGIC_1; wa=SC_LOGIC_X; sc_start(1,SC_NS); pulse();
  we=SC_LOGIC_0; sc_start(1,SC_NS);
  return $finalRead ? 0 : 2;
}
''');
    });
  }

  for (final policy in [
    MemoryStorageInvalidWritePolicy.clearAll,
    MemoryStorageInvalidWritePolicy.ignore,
  ]) {
    test('synchronous SystemC supports ${policy.name} invalid writes',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final model = MemoryModel<Logic>(
        Logic(),
        Logic(),
        [DataPortInterface<Logic>(8, 1)],
        [SynchronousReadDataPortInterface(8, 1)],
        asyncReset: false,
        synchronousEntryCount: 1,
        synchronousReadValidity: true,
        resetPolicy: MemoryModelResetPolicy.retain,
        invalidWritePolicy: policy,
      );
      final finalRead = policy == MemoryStorageInvalidWritePolicy.clearAll
          ? 'rd.read().to_string()=="00000000"'
          : 'rd.read().to_string()=="10100101"';
      await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_report_handler::set_actions(SC_WARNING,SC_DO_NOTHING);
  sc_signal<sc_logic> clk,reset,we,wa,re,ra,valid;
  sc_signal<sc_lv<8>> wd,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra);
  dut.rd_data_0(rd); dut.rd_valid_0(valid);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; we=SC_LOGIC_0; re=SC_LOGIC_0;
  wa=SC_LOGIC_0; ra=SC_LOGIC_0; wd=0;
  sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  we=SC_LOGIC_1; wd=0xa5; sc_start(1,SC_NS); pulse();
  we=SC_LOGIC_0; reset=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  reset=SC_LOGIC_0; re=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  if(rd.read().to_string()!="10100101") return 1;
  re=SC_LOGIC_0; we=SC_LOGIC_1; wa=SC_LOGIC_X; sc_start(1,SC_NS); pulse();
  we=SC_LOGIC_0; re=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  return $finalRead ? 0 : 2;
}
''');
    });
  }

  for (final readFirst in [true, false]) {
    test('clocked ${readFirst ? 'read-first' : 'write-first'} SystemC reads',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final write = MaskedDataPortInterface<Logic>(16, 1);
      final read = SynchronousReadDataPortInterface(16, 1);
      final model = MemoryModel<Logic>(Logic(), Logic(), [write], [read],
          asyncReset: false,
          readLatency: 2,
          synchronousReadValidity: true,
          readBeforeWrites: readFirst,
          storage: PortableSparseMemoryStorage(
              addrWidth: 1,
              dataWidth: 16,
              missingReadValue: LogicValue.ofInt(0, 16)));
      final first = readFirst ? 0 : 0x5a55;
      final second = readFirst ? 0x5a55 : 0x5ab6;
      await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we,wa,re,ra,valid;
  sc_signal<sc_lv<2>> mask;
  sc_signal<sc_lv<16>> wd,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.wr_mask_0(mask); dut.rd_en_0(re);
  dut.rd_addr_0(ra); dut.rd_data_0(rd); dut.rd_valid_0(valid);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we=SC_LOGIC_0; wa=SC_LOGIC_0;
  mask=3; wd=0; re=SC_LOGIC_0; ra=SC_LOGIC_0;
  sc_start(1,SC_NS);
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; we=SC_LOGIC_1;
  re=SC_LOGIC_1; wd=0x5a55; sc_start(1,SC_NS);
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  clk=SC_LOGIC_0; mask=1; wd=0x00b6; sc_start(1,SC_NS);
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>($first) || valid.read()!=SC_LOGIC_1) return 1;
  clk=SC_LOGIC_0; we=SC_LOGIC_0; sc_start(1,SC_NS);
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  return rd.read()==sc_lv<16>($second) ? 0 : 2;
}
''');
    });
  }

  test('finite synchronous SystemC preserves multiwrite priority and X state',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>(
      Logic(),
      Logic(),
      [
        MaskedDataPortInterface<Logic>(16, 2),
        MaskedDataPortInterface<Logic>(16, 2)
      ],
      [SynchronousReadDataPortInterface(16, 2)],
      asyncReset: false,
      synchronousReadValidity: true,
      synchronousEntryCount: 3,
      readBeforeWrites: true,
    );
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_report_handler::set_actions(SC_WARNING,SC_DO_NOTHING);
  sc_signal<sc_logic> clk,reset,we0,we1,re,valid;
  sc_signal<sc_lv<2>> wa0,wa1,mask0,mask1,ra;
  sc_signal<sc_lv<16>> wd0,wd1,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset);
  dut.wr_en_0(we0); dut.wr_addr_0(wa0); dut.wr_data_0(wd0);
  dut.wr_mask_0(mask0);
  dut.wr_en_1(we1); dut.wr_addr_1(wa1); dut.wr_data_1(wd1);
  dut.wr_mask_1(mask1);
  dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  dut.rd_valid_0(valid);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we0=SC_LOGIC_0; we1=SC_LOGIC_0;
  wa0=0; wa1=0; wd0=0x1111; wd1=0x2200; mask0=1; mask1=2;
  re=SC_LOGIC_1; ra=0; sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  reset=SC_LOGIC_0; we0=SC_LOGIC_1; we1=SC_LOGIC_1;
  sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>(0)) return 1;
  we0=SC_LOGIC_0; we1=SC_LOGIC_0; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>(0x2200)) return 2;
  reset=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  reset=SC_LOGIC_0; we0=SC_LOGIC_1; wa0=sc_lv<2>("X0"); mask0=0;
  ra=1; sc_start(1,SC_NS); pulse();
  we0=SC_LOGIC_0; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>(0) || valid.read()!=SC_LOGIC_1) return 3;
  for(int address : {0, 2}) {
    ra=address; sc_start(1,SC_NS); pulse();
    if(rd.read()!=sc_lv<16>(SC_LOGIC_X) || valid.read()!=SC_LOGIC_1) return 4;
  }
  return 0;
}
''');
  });

  test('finite synchronous model exports at a two-state SystemC boundary',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>(
      Logic(),
      Logic(),
      [DataPortInterface<Logic>(8, 2)],
      [SynchronousReadDataPortInterface(8, 2)],
      asyncReset: false,
      synchronousReadValidity: true,
      synchronousEntryCount: 3,
      readBeforeWrites: true,
    );
    await _compileAndRun(
        model.generateSystemC(
          className: 'Ram',
          options: const SystemCModelOptions(
            portType: SystemCModelPortType.twoState,
            unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
          ),
        ),
        '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<bool> clk,reset,we,re,valid;
  sc_signal<sc_uint<2>> wa,ra;
  sc_signal<sc_uint<8>> wd,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra);
  dut.rd_data_0(rd); dut.rd_valid_0(valid);
  clk=false; reset=true; we=false; re=false; wa=0; ra=0; wd=0;
  sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=true; sc_start(1,SC_NS);
    clk=false; sc_start(1,SC_NS);
  };
  pulse();
  reset=false; we=true; wd=0x5a; re=true; sc_start(1,SC_NS); pulse();
  if(rd.read()!=0 || !valid.read()) return 1;
  we=false; sc_start(1,SC_NS); pulse();
  if(rd.read()!=0x5a || !valid.read()) return 2;
  re=false; sc_start(1,SC_NS); pulse();
  return rd.read()==0 && !valid.read() ? 0 : 3;
}
''');
  });

  for (final readFirst in [true, false]) {
    final mode = readFirst ? 'read-first' : 'write-first';
    test('finite synchronous $mode SystemC',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final write = MaskedDataPortInterface<Logic>(16, 2);
      final read = SynchronousReadDataPortInterface(16, 2);
      final model = MemoryModel<Logic>(Logic(), Logic(), [write], [read],
          asyncReset: false,
          readLatency: 2,
          synchronousReadValidity: true,
          synchronousEntryCount: 3,
          readBeforeWrites: readFirst);
      final first = readFirst ? 0 : 0x1234;
      await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we,re,valid;
  sc_signal<sc_lv<2>> wa,ra,mask;
  sc_signal<sc_lv<16>> wd,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.wr_mask_0(mask); dut.rd_en_0(re);
  dut.rd_addr_0(ra); dut.rd_data_0(rd); dut.rd_valid_0(valid);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we=SC_LOGIC_0; wa=0;
  mask=3; wd=0; re=SC_LOGIC_0; ra=0; sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  if(rd.read()!=sc_lv<16>(0) || valid.read()!=SC_LOGIC_0) return 1;
  reset=SC_LOGIC_0; we=SC_LOGIC_1; wd=0x1234; re=SC_LOGIC_1;
  sc_start(1,SC_NS); pulse();
  auto saved=dut.snapshot();
  we=SC_LOGIC_0; ra=3; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>($first) || valid.read()!=SC_LOGIC_1) return 2;
  re=SC_LOGIC_0; ra=0; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>(0) || valid.read()!=SC_LOGIC_1) return 3;
  dut.restore(saved); sc_start(1,SC_NS);
  ra=3; re=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>($first) || valid.read()!=SC_LOGIC_1) return 4;
  reset=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>(0) || valid.read()!=SC_LOGIC_0) return 5;
  reset=SC_LOGIC_X; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>(SC_LOGIC_X) || valid.read()!=SC_LOGIC_X) return 6;
  reset=SC_LOGIC_0; ra=0; re=SC_LOGIC_1; sc_start(1,SC_NS); pulse(); pulse();
  if(rd.read()!=sc_lv<16>(SC_LOGIC_X) || valid.read()!=SC_LOGIC_1) return 7;
  clk=SC_LOGIC_X; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(SC_LOGIC_X) || valid.read()!=SC_LOGIC_X) return 8;
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>(0) || valid.read()!=SC_LOGIC_0) return 9;
  reset=SC_LOGIC_0; we=SC_LOGIC_1; wa=sc_lv<2>("X0"); mask=0; ra=1;
  sc_start(1,SC_NS); pulse();
  we=SC_LOGIC_0; sc_start(1,SC_NS); pulse(); pulse();
  if(rd.read()!=sc_lv<16>(0) || valid.read()!=SC_LOGIC_1) return 10;
  return 0;
}
''');
    });
  }

  test('portable constant missing-read storage matches Dart and SystemC',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final write = MaskedDataPortInterface<Logic>(16, 1)
      ..en.put(0)
      ..addr.put(0)
      ..data.put(0x33)
      ..mask.put(1);
    final read = DataPortInterface<Logic>(16, 1)
      ..en.put(0)
      ..addr.put(0);
    final storage = PortableSparseMemoryStorage(
        addrWidth: 1,
        dataWidth: 16,
        missingReadValue: LogicValue.ofInt(0xa55a, 16));
    final model = MemoryModel<Logic>(clk, reset, [write], [read],
        readLatency: 0, asyncReset: false, storage: storage);
    await model.build();
    read.en.inject(1);
    await Simulator.tick();
    expect(read.data.value, LogicValue.ofInt(0xa55a, 16));
    write.en.inject(1);
    await Simulator.tick();
    clk.inject(1);
    await Simulator.tick();
    expect(read.data.value, LogicValue.ofInt(0xa533, 16));
    expect(
        () => PortableSparseMemoryStorage(
            addrWidth: 1, dataWidth: 8, missingReadValue: LogicValue.one),
        throwsArgumentError);
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we,wa,re,ra;
  sc_signal<sc_lv<2>> wm;
  sc_signal<sc_lv<16>> wd,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.wr_mask_0(wm); dut.rd_en_0(re);
  dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; we=SC_LOGIC_0; wa=SC_LOGIC_0;
  wm=1; wd=0x33; re=SC_LOGIC_1; ra=SC_LOGIC_0;
  sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(0xa55a)) return 1;
  we=SC_LOGIC_1; sc_start(1,SC_NS);
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  return rd.read()==sc_lv<16>(0xa533) ? 0 : 2;
}
''');
    final mixedValue = LogicValue.ofString('0xz00101');
    final mixedStorage = PortableSparseMemoryStorage(
        addrWidth: 1, dataWidth: 8, missingReadValue: mixedValue);
    expect(mixedStorage.readData(LogicValue.zero), mixedValue);
    final mixedModel = MemoryModel<Logic>(
        Logic(), Logic(), [], [DataPortInterface<Logic>(8, 1)],
        readLatency: 0, storage: mixedStorage);
    await _compileAndRun(mixedModel.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,en,addr;
  sc_signal<sc_lv<8>> data;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.rd_en_0(en); dut.rd_addr_0(addr);
  dut.rd_data_0(data);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; en=SC_LOGIC_1; addr=SC_LOGIC_0;
  sc_start(1,SC_NS);
  return data.read().to_string()=="0XZ00101" ? 0 : 1;
}
''');
  });

  test('unpacked enum payload SystemC matches Dart four-state behavior',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final schema = TypedLogicArray<_EnumWord, LogicValue>([2], _EnumWord.new,
        numUnpackedDimensions: 1);
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final source = Logic(width: 8)..put(0);
    final write = DataPortInterface.typed(schema, 1)
      ..en.put(0)
      ..addr.put(0);
    write.data <= source;
    final read = DataPortInterface.typed(schema, 1)
      ..en.put(1)
      ..addr.put(0);
    final model =
        MemoryModel.registerFile(clk, reset, [write], [read], entryCount: 1);
    await model.build();
    clk.inject(1);
    await Simulator.tick();
    clk.inject(0);
    await Simulator.tick();
    reset.inject(0);
    write.en.inject(1);
    final patterns = ['10110001', '11010010', '01ZZ10ZZ', '10X01101'];
    final cases = <String>[];
    for (final (index, pattern) in patterns.indexed) {
      source.inject(LogicValue.ofString(pattern.toLowerCase()));
      await Simulator.tick();
      clk.inject(1);
      await Simulator.tick();
      final expected = read.data.value
          .toRadixString(leadingZeros: true, includeWidth: false, sepChar: '')
          .toUpperCase();
      cases.add('wd=sc_lv<8>("$pattern"); sc_start(1,SC_NS); pulse(); '
          'if(rd.read()!=sc_lv<8>("$expected")) return ${index + 1};');
      clk.inject(0);
      await Simulator.tick();
    }
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we,wa,re,ra;
  sc_signal<sc_lv<8>> wd,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we=SC_LOGIC_0; wa=SC_LOGIC_0;
  wd=0; re=SC_LOGIC_1; ra=SC_LOGIC_0; sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse(); reset=SC_LOGIC_0; we=SC_LOGIC_1; sc_start(1,SC_NS);
  ${cases.join('\n  ')}
  return 0;
}
''');
  });

  test('unpacked enum memory substitutes in a two-state hierarchy',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final device = _TypedMemoryDevice();
    await device.build();
    final hierarchy = generateModelSystemCHierarchy(
      device,
      select: (module) => module is MemoryModel,
      unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
    );
    await _compileAndRun(hierarchy.source, '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_report_handler::set_actions(SC_ERROR, SC_THROW);
  sc_signal<bool> clk,reset,we;
  sc_signal<sc_uint<8>> wd,rd;
  ${hierarchy.topClassName} dut("dut");
  dut.clk(clk); dut.reset(reset); dut.we(we); dut.wd(wd); dut.rd(rd);
  clk=false; reset=true; we=false; wd=0; sc_start(1,SC_NS);
  clk=true; sc_start(1,SC_NS);
  clk=false; reset=false; we=true; wd=0xaa; sc_start(1,SC_NS);
  clk=true; sc_start(1,SC_NS);
  if(rd.read()!=0xaa) return 1;
  clk=false; wd=0xff; sc_start(1,SC_NS);
  clk=true;
  try { sc_start(1,SC_NS); } catch(const sc_report&) { return 0; }
  return 2;
}
''');
  });

  for (final latency in [0, 1, 2]) {
    test('SystemC synchronous read-valid latency $latency',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final model = MemoryModel<Logic>(
        Logic(),
        Logic(),
        [],
        [SynchronousReadDataPortInterface(8, 1)],
        readLatency: latency,
        synchronousReadValidity: true,
        asyncReset: false,
      );
      await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,en,addr,valid;
  sc_signal<sc_lv<8>> data;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.rd_en_0(en); dut.rd_addr_0(addr);
  dut.rd_data_0(data); dut.rd_valid_0(valid);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; en=SC_LOGIC_1; addr=SC_LOGIC_0;
  sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  if(valid.read()!=${latency == 0 ? 'SC_LOGIC_1' : 'SC_LOGIC_0'}) return 1;
  reset=SC_LOGIC_0; sc_start(1,SC_NS); pulse();
  if(valid.read()!=${latency < 2 ? 'SC_LOGIC_1' : 'SC_LOGIC_0'}) return 2;
  auto saved=dut.snapshot();
  en=SC_LOGIC_0; sc_start(1,SC_NS); pulse();
  if(valid.read()!=${latency == 2 ? 'SC_LOGIC_1' : 'SC_LOGIC_0'}) return 3;
  dut.restore(saved); sc_start(1,SC_NS);
  if(valid.read()!=${latency < 2 ? 'SC_LOGIC_1' : 'SC_LOGIC_0'}) return 4;
  return 0;
}
''');
    });
  }

  test('SystemC read-valid matches Dart for four-state control',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final read = SynchronousReadDataPortInterface(8, 1)
      ..en.put(0)
      ..addr.put(0);
    final model = MemoryModel<Logic>(clk, reset, [], [read],
        asyncReset: false, synchronousReadValidity: true);
    await model.build();
    MemoryStorageState(model.storage).poke(0, LogicValue.ofInt(0xa5, 8));
    final controls = [
      (LogicValue.x, LogicValue.zero),
      (LogicValue.x, LogicValue.one),
      (LogicValue.zero, LogicValue.z),
      (LogicValue.zero, LogicValue.one),
    ];
    final expected = <String>[];
    for (final (rst, en) in controls) {
      reset.inject(rst);
      read.en.inject(en);
      await Simulator.tick();
      clk.inject(1);
      await Simulator.tick();
      expected
          .add(read.valid.value.toString(includeWidth: false).toUpperCase());
      clk.inject(0);
      await Simulator.tick();
    }
    final cases = controls.indexed.map((entry) {
      final (index, (rst, en)) = entry;
      final resetBit = rst.toString(includeWidth: false).toUpperCase();
      final enableBit = en.toString(includeWidth: false).toUpperCase();
      return '''
  reset=SC_LOGIC_$resetBit; en=SC_LOGIC_$enableBit;
  sc_start(1,SC_NS); pulse();
  if(valid.read()!=SC_LOGIC_${expected[index]}) return ${index + 1};
''';
    }).join('\n');
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,en,addr,valid;
  sc_signal<sc_lv<8>> data;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.rd_en_0(en); dut.rd_addr_0(addr);
  dut.rd_data_0(data); dut.rd_valid_0(valid);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; en=SC_LOGIC_0; addr=SC_LOGIC_0;
  dut.poke("0",sc_lv<8>(0xa5));
  sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  $cases
  return 0;
}
''');
  });

  test('packed typed register-file SystemC retains four-state payload bits',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<_PackedWord>.registerFile(
      Logic(),
      Logic(),
      [DataPortInterface<_PackedWord>.typed(_PackedWord(), 1)],
      [DataPortInterface<_PackedWord>.typed(_PackedWord(), 1)],
      entryCount: 2,
    );
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we,wa,re,ra;
  sc_signal<sc_lv<16>> wd,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we=SC_LOGIC_0; wa=SC_LOGIC_0;
  wd=0; re=SC_LOGIC_1; ra=SC_LOGIC_0; sc_start(1,SC_NS);
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; we=SC_LOGIC_1;
  wd=sc_lv<16>("10101010XXXX0011"); sc_start(1,SC_NS);
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  return rd.read()==sc_lv<16>("10101010XXXX0011") ? 0 : 1;
}
''');
  });

  for (final width in [1, 8, 72]) {
    test('two-state register-file SystemC width $width and unknown policy',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final model = MemoryModel<Logic>.registerFile(
        Logic(),
        Logic(),
        [DataPortInterface<Logic>(width, 1)],
        [DataPortInterface<Logic>(width, 1)],
        entryCount: 2,
        resetValues: [LogicValue.ofInt(1, width), LogicValue.ofInt(0, width)],
      );
      final type = width == 1
          ? 'bool'
          : width <= 64
              ? 'sc_uint<$width>'
              : 'sc_biguint<$width>';
      await _compileAndRun(
          model.generateSystemC(
              className: 'Ram',
              options: const SystemCModelOptions(
                  portType: SystemCModelPortType.twoState,
                  unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset)),
          '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_report_handler::set_actions("Ram", SC_ERROR, SC_THROW);
  sc_signal<bool> clk,reset,we,wa,re,ra;
  sc_signal<$type> wd,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=false; reset=false; we=false; wa=false; wd=0; re=true; ra=false;
  sc_start(1,SC_NS);
  if(rd.read()!=0) return 1;
  reset=true; sc_start(1,SC_NS);
  clk=true; sc_start(1,SC_NS);
  if(rd.read()!=1) return 2;
  auto saved=dut.snapshot();
  clk=false; reset=false; we=true; wd=0; sc_start(1,SC_NS);
  clk=true; sc_start(1,SC_NS);
  if(rd.read()!=0) return 3;
  dut.restore(saved); sc_start(1,SC_NS);
  if(rd.read()!=1) return 4;
  dut.poke("0", Ram::word(SC_LOGIC_X));
  re=false; sc_start(1,SC_NS);
  re=true;
  try { sc_start(1,SC_NS); } catch(const sc_report&) { return 0; }
  return 5;
}
''');
    });
  }

  test('two-state known initial output does not report a transient unknown',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      [],
      [DataPortInterface<Logic>(8, 1)],
      entryCount: 1,
    );
    await _compileAndRun(
        model.generateSystemC(
            className: 'Ram',
            options: const SystemCModelOptions(
                portType: SystemCModelPortType.twoState)),
        '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_report_handler::set_actions("Ram", SC_ERROR, SC_THROW);
  sc_signal<bool> clk,reset,en,addr;
  sc_signal<sc_uint<8>> data;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.rd_en_0(en); dut.rd_addr_0(addr);
  dut.rd_data_0(data);
  clk=false; reset=false; en=false; addr=false;
  try { sc_start(1,SC_NS); } catch(const sc_report&) { return 1; }
  return data.read()==0 ? 0 : 2;
}
''');
  });

  test('two-state SystemC substitutes memory inside a structural hierarchy',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final device = _MemoryDevice();
    await device.build();
    final hierarchy = generateModelSystemCHierarchy(
      device,
      select: (module) => module is MemoryModel,
      unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset,
    );
    await _compileAndRun(hierarchy.source, '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<bool> clk,reset,we;
  sc_signal<sc_uint<8>> wd,rd;
  ${hierarchy.topClassName} dut("dut");
  dut.clk(clk); dut.reset(reset); dut.we(we); dut.wd(wd); dut.rd(rd);
  clk=false; reset=true; we=false; wd=0; sc_start(1,SC_NS);
  clk=true; sc_start(1,SC_NS);
  if(rd.read()!=0) return 1;
  clk=false; reset=false; we=true; wd=0xa7; sc_start(1,SC_NS);
  clk=true; sc_start(1,SC_NS);
  return rd.read()==0xa7 ? 0 : 2;
}
''');
  });

  test('two-state sparse memory reports unknowns after asynchronous reset',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>(
      Logic(),
      Logic(),
      [DataPortInterface<Logic>(8, 1)],
      [DataPortInterface<Logic>(8, 1)],
      readLatency: 0,
    );
    await _compileAndRun(
        model.generateSystemC(
            className: 'Ram',
            options: const SystemCModelOptions(
                portType: SystemCModelPortType.twoState,
                unknownOutputs: SystemCUnknownOutputPolicy.zeroUntilReset)),
        '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_report_handler::set_actions("Ram", SC_ERROR, SC_THROW);
  sc_signal<bool> clk,reset,we,wa,re,ra;
  sc_signal<sc_uint<8>> wd,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=false; reset=false; we=true; wa=false; wd=0x5a; re=true; ra=false;
  sc_start(1,SC_NS); clk=true; sc_start(1,SC_NS);
  if(rd.read()!=0x5a) return 1;
  clk=false; we=false; sc_start(1,SC_NS);
  reset=true; sc_start(1,SC_NS);
  ra=true;
  try { sc_start(1,SC_NS); } catch(const sc_report&) { return 0; }
  return 2;
}
''');
  });

  test('scalar register-file SystemC restores reset and output state',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      [DataPortInterface<Logic>(1, 1)],
      [DataPortInterface<Logic>(1, 1)],
      entryCount: 1,
      resetValues: [LogicValue.one],
    );
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we,wa,wd,re,ra,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we=SC_LOGIC_0; wa=SC_LOGIC_0;
  wd=SC_LOGIC_0; re=SC_LOGIC_1; ra=SC_LOGIC_0; sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  if(rd.read()!=SC_LOGIC_1) return 1;
  reset=SC_LOGIC_0; re=SC_LOGIC_0; sc_start(1,SC_NS);
  if(rd.read()!=SC_LOGIC_0) return 2;
  re=SC_LOGIC_1; ra=SC_LOGIC_1; sc_start(1,SC_NS);
  if(rd.read()!=SC_LOGIC_0) return 3;
  ra=SC_LOGIC_0; we=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  if(rd.read()!=SC_LOGIC_0) return 4;
  auto saved=dut.snapshot();
  wd=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  if(rd.read()!=SC_LOGIC_1) return 5;
  dut.restore(saved); sc_start(1,SC_NS);
  if(rd.read()!=SC_LOGIC_0 || dut.peek("0")[0]!=SC_LOGIC_0) return 6;
  return 0;
}
''');
  });

  test('register-file SystemC samples dynamic four-state reset inputs',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      [DataPortInterface<Logic>(8, 2)],
      [DataPortInterface<Logic>(8, 2)],
      entryCount: 3,
      resetValues: [
        LogicValue.ofInt(0, 8),
        LogicValue.ofInt(0x5a, 8),
        LogicValue.ofInt(0, 8)
      ],
      resetValueSignals: [Logic(width: 8), null, Logic(width: 8)],
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    );
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we,re;
  sc_signal<sc_lv<2>> wa,ra;
  sc_signal<sc_lv<8>> wd,rd,r0,r2;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  dut.resetValue_0(r0); dut.resetValue_2(r2);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; we=SC_LOGIC_0; wa=0; wd=0;
  re=SC_LOGIC_1; ra=0; r0=sc_lv<8>("10XZ0011"); r2=0xa5;
  sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  if(rd.read()!=sc_lv<8>("10XZ0011")) return 1;
  ra=1; sc_start(1,SC_NS); if(rd.read()!=sc_lv<8>(0x5a)) return 2;
  ra=2; sc_start(1,SC_NS); if(rd.read()!=sc_lv<8>(0xa5)) return 3;
  auto saved=dut.snapshot();
  r0=0x44; r2=0x77; reset=SC_LOGIC_0; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<8>(0xa5)) return 4;
  reset=SC_LOGIC_1; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<8>(0x77)) return 5;
  dut.restore(saved); sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<8>(0xa5)) return 6;
  r2=sc_lv<8>("ZZZZXXXX"); sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<8>("ZZZZXXXX")) return 7;
  return 0;
}
''');
  });

  test('scalar dynamic register-file reset exports correctly',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      [],
      [DataPortInterface<Logic>(1, 1)],
      entryCount: 1,
      resetValueSignals: [Logic()],
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    );
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,value,en,addr,out;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.resetValue_0(value);
  dut.rd_en_0(en); dut.rd_addr_0(addr); dut.rd_data_0(out);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; value=SC_LOGIC_Z;
  en=SC_LOGIC_1; addr=SC_LOGIC_0; sc_start(1,SC_NS);
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  return out.read()==SC_LOGIC_Z ? 0 : 1;
}
''');
  });

  for (final fourStatePolicy in RegisterFileFourStatePolicy.values) {
    test('register-file SystemC masked collisions ${fourStatePolicy.name}',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      final model = MemoryModel<Logic>.registerFile(
        Logic(),
        Logic(),
        List.generate(2, (_) => MaskedDataPortInterface<Logic>(16, 2)),
        [DataPortInterface<Logic>(16, 2)],
        entryCount: 4,
        fourStatePolicy: fourStatePolicy,
        resetValues: [
          LogicValue.ofInt(0x1234, 16),
          LogicValue.ofInt(0xabcd, 16),
          LogicValue.ofInt(0, 16),
          LogicValue.ofInt(0, 16),
        ],
      );
      final preserveBits =
          fourStatePolicy == RegisterFileFourStatePolicy.bitwise;
      final ambiguousRead =
          preserveBits ? '0000000000000000' : 'XXXXXXXXXXXXXXXX';
      final written = preserveBits ? 'ZZZZXXXX10XZ0011' : 'XXXXXXXX10XX0011';
      // A pessimistic register file ignores the write with an unknown enable
      // and address, as SystemVerilog does; a bitwise one poisons the bytes
      // it could have written.
      final afterUncertainWrite =
          preserveBits ? '00010010XXXXXXXX' : '0001001000110100';
      await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we[2],re;
  sc_signal<sc_lv<2>> wa[2],mask[2],ra;
  sc_signal<sc_lv<16>> wd[2],rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset);
  dut.wr_en_0(we[0]); dut.wr_addr_0(wa[0]); dut.wr_data_0(wd[0]); dut.wr_mask_0(mask[0]);
  dut.wr_en_1(we[1]); dut.wr_addr_1(wa[1]); dut.wr_data_1(wd[1]); dut.wr_mask_1(mask[1]);
  dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; re=SC_LOGIC_1; ra=0;
  for(int i=0;i<2;++i) { we[i]=SC_LOGIC_0; wa[i]=0; wd[i]=0; mask[i]=0; }
  sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  sc_lv<2> uncertain; uncertain[1]=SC_LOGIC_0; uncertain[0]=SC_LOGIC_X;
  reset=SC_LOGIC_0; we[0]=SC_LOGIC_X; wa[0]=uncertain; mask[0]=1; wd[0]=65535;
  we[1]=SC_LOGIC_1; wa[1]=1; mask[1]=0; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>("$afterUncertainWrite")) return 1;
  ra=1; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(0xabcd)) return 2;
  ra=2; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(0)) return 3;
  ra=sc_lv<2>("1X"); sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>("$ambiguousRead")) return 4;
  we[0]=SC_LOGIC_1; wa[0]=2; wd[0]=sc_lv<16>("ZZZZXXXX10XZ0011");
  mask[0]=3; we[1]=SC_LOGIC_0; ra=2; sc_start(1,SC_NS); pulse();
  if(rd.read()!=sc_lv<16>("$written")) return 5;
  re=SC_LOGIC_X; ra=3; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>("$ambiguousRead")) return 6;
  return 0;
}
''');
    });
  }

  test('write-first register-file SystemC updates before the clock',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>.registerFile(
      Logic(),
      Logic(),
      List.generate(2, (_) => MaskedDataPortInterface<Logic>(16, 2)),
      [DataPortInterface<Logic>(16, 2)],
      entryCount: 1,
      resetValues: [LogicValue.ofInt(0x1234, 16)],
      readUnderWrite: RegisterFileReadUnderWrite.writeFirst,
      fourStatePolicy: RegisterFileFourStatePolicy.bitwise,
    );
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_signal<sc_logic> clk,reset,we[2],re;
  sc_signal<sc_lv<2>> wa[2],mask[2],ra;
  sc_signal<sc_lv<16>> wd[2],rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset);
  dut.wr_en_0(we[0]); dut.wr_addr_0(wa[0]); dut.wr_data_0(wd[0]); dut.wr_mask_0(mask[0]);
  dut.wr_en_1(we[1]); dut.wr_addr_1(wa[1]); dut.wr_data_1(wd[1]); dut.wr_mask_1(mask[1]);
  dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_1; re=SC_LOGIC_1; ra=0;
  for(int i=0;i<2;++i) { we[i]=SC_LOGIC_0; wa[i]=0; wd[i]=0; mask[i]=0; }
  sc_start(1,SC_NS); clk=SC_LOGIC_1; sc_start(1,SC_NS);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0;
  we[0]=SC_LOGIC_1; wd[0]=0x00ef; mask[0]=1;
  we[1]=SC_LOGIC_1; wd[1]=0x5600; mask[1]=2;
  sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(0x5634)) return 1;
  we[1]=SC_LOGIC_0; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(0x12ef)) return 2;
  reset=SC_LOGIC_1; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(0x1234)) return 3;
  reset=SC_LOGIC_0; wd[0]=0x1234; mask[0]=3; we[0]=SC_LOGIC_X;
  sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(0x1234)) return 4;
  ra=3; re=SC_LOGIC_X; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>(0)) return 5;
  ra=0; re=SC_LOGIC_1; reset=SC_LOGIC_X; sc_start(1,SC_NS);
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  we[0]=SC_LOGIC_0; reset=SC_LOGIC_0; sc_start(1,SC_NS);
  if(rd.read()!=sc_lv<16>("XXXXXXXXXXXXXXXX")) return 6;
  const sc_lv<16> with_z("10ZZ000000110011");
  dut.poke("00",with_z);
  ra=1; sc_start(1,SC_NS); ra=0; sc_start(1,SC_NS);
  if(rd.read()!=with_z) return 7;
  auto saved=dut.snapshot();
  dut.poke("00",sc_lv<16>(0));
  dut.restore(saved); sc_start(1,SC_NS);
  if(dut.peek("00")!=with_z || rd.read()!=with_z) return 8;
  return 0;
}
''');
  });

  testWithMemoryWarnings(
      'masked symbolic writes and delayed reads replay in SystemC and Dart',
      warnings: [invalidWriteWarning, invalidWriteWarning],
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final write = MaskedDataPortInterface<Logic>(16, 4)
      ..en.put(1)
      ..addr.put(2)
      ..data.put(0x1234)
      ..mask.put(3);
    final read = DataPortInterface<Logic>(16, 4)
      ..en.put(1)
      ..addr.put(2);
    final model = MemoryModel<Logic>(clk, reset, [write], [read],
        readLatency: 2, asyncReset: false);
    final header = model.generateSystemC(className: 'Ram');
    await model.build();
    late MemoryModelImage image;
    Simulator.registerAction(2, () => clk.put(1));
    Simulator.registerAction(3, () => clk.put(0));
    Simulator.registerAction(4, () {
      image = model.snapshot();
      write
        ..addr.put(LogicValue.ofString('00x0'))
        ..mask.put(1);
    });
    Simulator.registerAction(6, () => clk.put(1));
    Simulator.registerAction(7, () {
      expect(read.data.value, LogicValue.ofInt(0x1234, 16));
      clk.put(0);
      write.en.put(0);
    });
    Simulator.registerAction(9, () => clk.put(1));
    Simulator.registerAction(10, () {
      expect(read.data.value, LogicValue.ofString('00010010xxxxxxxx'));
      clk.put(0);
    });
    Simulator.registerAction(11, () {
      model.restore(image);
      write
        ..en.put(1)
        ..addr.put(LogicValue.ofString('00x0'))
        ..mask.put(1);
    });
    Simulator.registerAction(13, () => clk.put(1));
    Simulator.registerAction(14, () {
      expect(read.data.value, LogicValue.ofInt(0x1234, 16));
      clk.put(0);
      write.en.put(0);
    });
    Simulator.registerAction(16, () => clk.put(1));
    Simulator.registerAction(17, () {
      expect(read.data.value, LogicValue.ofString('00010010xxxxxxxx'));
    });
    await Simulator.run();
    await _compileAndRun(header, r'''
#include "model.h"
#include <iostream>
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_report_handler::set_actions(SC_WARNING,SC_DO_NOTHING);
  sc_signal<sc_logic> clk,reset,we,re;
  sc_signal<sc_lv<4>> wa,ra;
  sc_signal<sc_lv<16>> wd,rd;
  sc_signal<sc_lv<2>> mask;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.wr_mask_0(mask); dut.rd_en_0(re);
  dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; we=SC_LOGIC_1; re=SC_LOGIC_1;
  wa=sc_lv<4>(2); ra=sc_lv<4>(2); wd=sc_lv<16>(0x1234); mask=sc_lv<2>(3);
  sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
  pulse();
  auto saved=dut.snapshot();
  for(int replay=0; replay<2; ++replay) {
    if(replay) { dut.restore(saved); sc_start(1,SC_NS); }
    we=SC_LOGIC_1; wa=sc_lv<4>("00X0"); mask=sc_lv<2>(1);
    sc_start(1,SC_NS); pulse();
    if(rd.read()!=sc_lv<16>(0x1234)) {
      std::cerr << "first: " << rd.read() << "\n"; return 1;
    }
    we=SC_LOGIC_0; sc_start(1,SC_NS); pulse();
    if(rd.read()!=sc_lv<16>("00010010XXXXXXXX")) {
      std::cerr << "second: " << rd.read() << "\n"; return 2;
    }
  }
  return 0;
}
''');
  });

  test('scalar combinational reads retain values over asynchronous reset',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final model = MemoryModel<Logic>(
      Logic(),
      Logic(),
      [DataPortInterface<Logic>(1, 1)],
      [DataPortInterface<Logic>(1, 1)],
      readLatency: 0,
    );
    await _compileAndRun(model.generateSystemC(className: 'Ram'), '''
#include "model.h"
using namespace sc_core;
using namespace sc_dt;
int sc_main(int, char**) {
  sc_report_handler::set_actions(SC_WARNING,SC_DO_NOTHING);
  sc_signal<sc_logic> clk,reset,we,wa,wd,re,ra,rd;
  Ram dut("dut");
  dut.clk(clk); dut.reset(reset); dut.wr_en_0(we); dut.wr_addr_0(wa);
  dut.wr_data_0(wd); dut.rd_en_0(re); dut.rd_addr_0(ra); dut.rd_data_0(rd);
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; we=SC_LOGIC_0; wa=SC_LOGIC_0;
  wd=SC_LOGIC_1; re=SC_LOGIC_0; ra=SC_LOGIC_0; sc_start(1,SC_NS);
  dut.poke("0",Ram::word("1"));
  re=SC_LOGIC_1; sc_start(1,SC_NS);
  if(rd.read()!=SC_LOGIC_1) return 1;
  reset=SC_LOGIC_1; sc_start(1,SC_NS);
  if(rd.read()!=SC_LOGIC_1 || dut.contains("0")) return 2;
  re=SC_LOGIC_0; sc_start(1,SC_NS);
  if(rd.read()!=SC_LOGIC_X) return 3;
  re=SC_LOGIC_1; reset=SC_LOGIC_0; we=SC_LOGIC_1; sc_start(1,SC_NS);
  clk=SC_LOGIC_1; sc_start(1,SC_NS);
  if(rd.read()!=SC_LOGIC_1) return 4;
  return 0;
}
''');
  });

  testWithMemoryWarnings(
      'multiport four-state pipeline matches Dart across resets',
      // The seeded trace includes uncertain writes and reads of absent words
      // (including the old word for a partial write following reset).
      warnings: [
        ...List.filled(21, invalidWriteWarning),
        for (final (address, count) in [2, 2, 4, 4].indexed)
          ...List.filled(count,
              "WARNING: reading from address 3'h$address that has no data!"),
      ],
      timeout: const Timeout(Duration(minutes: 3)), () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(0);
    final writes = List.generate(
        2,
        (_) => MaskedDataPortInterface<Logic>(16, 3)
          ..en.put(0)
          ..addr.put(0)
          ..data.put(0)
          ..mask.put(0));
    final reads = List.generate(
        2,
        (_) => DataPortInterface<Logic>(16, 3)
          ..en.put(0)
          ..addr.put(0));
    final model = MemoryModel<Logic>(clk, reset, writes, reads,
        readLatency: 3, asyncReset: false);
    final header = model.generateSystemC(className: 'Ram');
    await model.build();
    final random = Random(765);
    final enables = [LogicValue.zero, LogicValue.one, LogicValue.x];
    final addresses = [
      for (final text in ['000', '001', '010', '011', '0x0', 'z01'])
        LogicValue.ofString(text)
    ];
    final values = [
      for (final text in [
        '0001001000110100',
        '1010101010101010',
        '1010zzzz0000xxxx'
      ])
        LogicValue.ofString(text)
    ];
    final masks = [
      for (final text in ['00', '01', '10', '11', 'x1'])
        LogicValue.ofString(text)
    ];
    final scenarios = List.generate(35, (cycle) {
      final writeInputs = List.generate(
          2,
          (_) => (
                en: enables[random.nextInt(enables.length)],
                addr: addresses[random.nextInt(addresses.length)],
                data: values[random.nextInt(values.length)],
                mask: masks[random.nextInt(masks.length)]
              ));
      final readInputs = List.generate(
          2,
          (_) => (
                en: enables[random.nextInt(enables.length)],
                addr: addresses[random.nextInt(addresses.length)]
              ));
      return (
        reset: cycle == 8 || cycle == 20,
        writes: writeInputs,
        reads: readInputs
      );
    });
    final outputs = <List<LogicValue>>[];
    for (final (cycle, input) in scenarios.indexed) {
      final time = 2 + cycle * 4;
      Simulator.registerAction(time, () {
        reset.put(input.reset ? 1 : 0);
        for (var port = 0; port < 2; port++) {
          writes[port]
            ..en.put(input.writes[port].en)
            ..addr.put(input.writes[port].addr)
            ..data.put(input.writes[port].data)
            ..mask.put(input.writes[port].mask);
          reads[port]
            ..en.put(input.reads[port].en)
            ..addr.put(input.reads[port].addr);
        }
      });
      Simulator.registerAction(time + 1, () => clk.put(1));
      Simulator.registerAction(time + 2, () {
        outputs.add([for (final read in reads) read.data.value]);
      });
      Simulator.registerAction(time + 3, () => clk.put(0));
    }
    await Simulator.run();
    String bits(LogicValue value) =>
        MemoryValueCodec.binary(value).toUpperCase();
    final source = StringBuffer('''
#include "model.h"
#include <iostream>
using namespace sc_core;
using namespace sc_dt;
template<int W> sc_lv<W> lv(const char* bits) {
  sc_lv<W> value;
  for(int i=0;i<W;++i) value[i]=sc_logic(bits[W-i-1]);
  return value;
}
int sc_main(int, char**) {
  sc_report_handler::set_actions(SC_WARNING,SC_DO_NOTHING);
  sc_signal<sc_logic> clk,reset,we[2],re[2];
  sc_signal<sc_lv<3>> wa[2],ra[2];
  sc_signal<sc_lv<16>> wd[2],rd[2];
  sc_signal<sc_lv<2>> mask[2];
  Ram dut("dut"); dut.clk(clk); dut.reset(reset);
''');
    for (var port = 0; port < 2; port++) {
      source.writeln('''
  dut.wr_en_$port(we[$port]); dut.wr_addr_$port(wa[$port]);
  dut.wr_data_$port(wd[$port]); dut.wr_mask_$port(mask[$port]);
  dut.rd_en_$port(re[$port]); dut.rd_addr_$port(ra[$port]); dut.rd_data_$port(rd[$port]);
  we[$port]=SC_LOGIC_0; wa[$port]=sc_lv<3>(0); wd[$port]=sc_lv<16>(0);
  mask[$port]=sc_lv<2>(0); re[$port]=SC_LOGIC_0; ra[$port]=sc_lv<3>(0);
''');
    }
    source.writeln('''
  clk=SC_LOGIC_0; reset=SC_LOGIC_0; sc_start(1,SC_NS);
  auto pulse=[&]() {
    clk=SC_LOGIC_1; sc_start(1,SC_NS);
    clk=SC_LOGIC_0; sc_start(1,SC_NS);
  };
''');
    for (final (cycle, input) in scenarios.indexed) {
      source.writeln('  reset=SC_LOGIC_${input.reset ? '1' : '0'};');
      for (var port = 0; port < 2; port++) {
        final wr = input.writes[port];
        final rd = input.reads[port];
        source.writeln('''
  we[$port]=SC_LOGIC_${bits(wr.en)}; wa[$port]=lv<3>("${bits(wr.addr)}");
  wd[$port]=lv<16>("${bits(wr.data)}"); mask[$port]=lv<2>("${bits(wr.mask)}");
  re[$port]=SC_LOGIC_${bits(rd.en)}; ra[$port]=lv<3>("${bits(rd.addr)}");
''');
      }
      source.writeln('  sc_start(1,SC_NS); pulse();');
      for (var port = 0; port < 2; port++) {
        final sampled = scenarios[max(0, cycle - 2)];
        final details = 'sample reset=${sampled.reset}, '
            'read=${bits(sampled.reads[port].en)}/${bits(sampled.reads[port].addr)}, '
            'w0=${bits(sampled.writes[0].en)}/${bits(sampled.writes[0].addr)}/'
            '${bits(sampled.writes[0].data)}/${bits(sampled.writes[0].mask)}, '
            'w1=${bits(sampled.writes[1].en)}/${bits(sampled.writes[1].addr)}/'
            '${bits(sampled.writes[1].data)}/${bits(sampled.writes[1].mask)}';
        source.writeln('''
  if(rd[$port].read()!=lv<16>("${bits(outputs[cycle][port])}")) {
    std::cerr << "cycle $cycle port $port expected ${bits(outputs[cycle][port])}: "
      << rd[$port].read() << " $details\\n"; return 1;
  }
''');
      }
    }
    source.writeln('  return 0;\n}');
    await _compileAndRun(header, source.toString());
  });
}
