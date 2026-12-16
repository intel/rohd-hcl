// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// synchronous_memory_model_miter_test.dart
// Compares synchronous memory models with synthesizable implementations.
//
// 2026 November 13
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:math';

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

class _MemorySide extends Module {
  _MemorySide({
    required Logic clk,
    required Logic reset,
    required List<Logic> writeEnables,
    required List<Logic> writeAddresses,
    required List<Logic> writeData,
    required List<Logic> writeMasks,
    required List<Logic> readEnables,
    required List<Logic> readAddresses,
    required int depth,
    required int latency,
    required SynchronousMemoryFunctor functor,
  }) {
    clk = addInput('clk', clk);
    reset = addInput('reset', reset);
    final localWriteEnables = [
      for (var i = 0; i < writeEnables.length; i++)
        addInput('we_$i', writeEnables[i])
    ];
    final localWriteAddresses = [
      for (var i = 0; i < writeAddresses.length; i++)
        addInput('wa_$i', writeAddresses[i], width: writeAddresses[i].width)
    ];
    final localWriteData = [
      for (var i = 0; i < writeData.length; i++)
        addInput('wd_$i', writeData[i], width: 16)
    ];
    final localWriteMasks = [
      for (var i = 0; i < writeMasks.length; i++)
        addInput('wm_$i', writeMasks[i], width: writeMasks[i].width)
    ];
    final localReadEnables = [
      for (var i = 0; i < readEnables.length; i++)
        addInput('re_$i', readEnables[i])
    ];
    final localReadAddresses = [
      for (var i = 0; i < readAddresses.length; i++)
        addInput('ra_$i', readAddresses[i], width: readAddresses[i].width)
    ];
    final writes = [
      for (var i = 0; i < writeEnables.length; i++)
        MaskedDataPortInterface<Logic>(16, writeAddresses[i].width,
            segmentWidth: 16 ~/ writeMasks[i].width)
          ..en.gets(localWriteEnables[i])
          ..addr.gets(localWriteAddresses[i])
          ..data.gets(localWriteData[i])
          ..mask.gets(localWriteMasks[i])
    ];
    final reads = [
      for (var i = 0; i < readEnables.length; i++)
        SynchronousReadDataPortInterface(16, readAddresses[i].width)
          ..en.gets(localReadEnables[i])
          ..addr.gets(localReadAddresses[i])
    ];
    functor(
      clk: clk,
      reset: reset,
      writePorts: writes,
      readPorts: reads,
      entryCount: depth,
      readLatency: latency,
      readUnderWrite: SynchronousRamReadUnderWrite.readFirst,
      requiredResetBehavior: SynchronousMemoryResetBehavior.clearToZero,
      name: 'memory',
    );
    for (var i = 0; i < reads.length; i++) {
      addOutput('data_$i', width: 16) <= reads[i].data;
      addOutput('valid_$i') <= reads[i].valid;
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  test('segmented masks preserve unselected nibbles', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final enable = Logic()..put(0);
    final data = Logic(width: 16)..put(0xabcd);
    final mask = Logic(width: 4)..put(15);
    final sides = [
      for (final functor in [
        synchronousRegisterFileFunctor,
        synchronousMemoryModelFunctor
      ])
        _MemorySide(
          clk: clk,
          reset: reset,
          writeEnables: [enable],
          writeAddresses: [Const(0, width: 2)],
          writeData: [data],
          writeMasks: [mask],
          readEnables: [Const(1)],
          readAddresses: [Const(0, width: 2)],
          depth: 3,
          latency: 1,
          functor: functor,
        ),
    ];
    for (final side in sides) {
      await side.build();
    }
    Future<void> cycle() async {
      await Simulator.tick();
      clk.inject(1);
      await Simulator.tick();
      clk.inject(0);
      await Simulator.tick();
    }

    await cycle();
    reset.inject(0);
    enable.inject(1);
    await cycle();
    data.inject(0x1234);
    mask.inject(10);
    await cycle();
    enable.inject(0);
    await cycle();
    for (final side in sides) {
      expect(side.output('data_0').value, LogicValue.ofInt(0x1b3d, 16));
    }
  });

  for (final latency in [1, 2, 3]) {
    Future<void> exerciseMemory() async {
      const addressWidth = 72;
      final clk = Logic()..put(0);
      final reset = Logic()..put(0);
      final we = List.generate(2, (_) => Logic()..put(0));
      final wa = List.generate(2, (_) => Logic(width: addressWidth)..put(0));
      final wd = List.generate(2, (_) => Logic(width: 16)..put(0));
      final wm = List.generate(2, (_) => Logic(width: 2)..put(3));
      final re = List.generate(2, (_) => Logic()..put(0));
      final ra = List.generate(2, (_) => Logic(width: addressWidth)..put(0));
      _MemorySide side(SynchronousMemoryFunctor functor) => _MemorySide(
            clk: clk,
            reset: reset,
            writeEnables: we,
            writeAddresses: wa,
            writeData: wd,
            writeMasks: wm,
            readEnables: re,
            readAddresses: ra,
            depth: 3,
            latency: latency,
            functor: functor,
          );
      final rtl = side(synchronousRegisterFileFunctor);
      final model = side(synchronousMemoryModelFunctor);
      await rtl.build();
      await model.build();

      final history = <String>[];
      void compare(String label) {
        for (var i = 0; i < 2; i++) {
          expect(model.output('data_$i').value, rtl.output('data_$i').value,
              reason: '$label port $i data en=${re[i].value} '
                  'addr=${ra[i].value} reset=${reset.value}\n'
                  '${history.join('\n')}');
          expect(model.output('valid_$i').value, rtl.output('valid_$i').value,
              reason: '$label port $i valid');
        }
      }

      Future<void> cycle(String label) async {
        await Simulator.tick();
        clk.inject(1);
        await Simulator.tick();
        compare(label);
        clk.inject(0);
        await Simulator.tick();
      }

      re[0].inject(1);
      await cycle('before reset');
      reset.inject(1);
      await cycle('reset');
      reset.inject(0);
      re[0].inject(1);
      re[1].inject(1);
      we[0].inject(1);
      wd[0].inject(0xa55a);
      await cycle('first write');
      wm[0].inject(1);
      wd[0].inject(0x0033);
      we[1].inject(1);
      wm[1].inject(2);
      wd[1].inject(0xbb00);
      await cycle('colliding masked writes');
      we[0].inject(0);
      we[1].inject(0);
      re[1].inject(0);
      ra[1].inject(BigInt.one << 70);
      await cycle('disabled and wide out-of-range');
      re[1].inject(1);
      ra[0].inject(3);
      await cycle('out-of-range reads');
      ra[0].inject(0);
      ra[1].inject(0);
      await cycle('pending request');
      reset.inject(1);
      await cycle('reset with in-flight reads');
      reset.inject(0);
      await cycle('post-reset');
      re[0].inject(LogicValue.x);
      ra[1].inject(LogicValue.filled(addressWidth, LogicValue.x));
      await cycle('invalid reads');
      re[0].inject(1);
      ra[1].inject(0);
      we[0].inject(LogicValue.x);
      wa[0].inject(0);
      wm[0].inject(0);
      await cycle('invalid write enable');
      we[0].inject(1);
      wa[0].inject(LogicValue.ofString('${'0' * (addressWidth - 2)}x0'));
      wm[0].inject(0);
      await cycle('invalid write address');
      we[0].inject(1);
      wa[0].inject(1);
      wd[0].inject(0x1234);
      wm[0].inject(LogicValue.ofString('x1'));
      await cycle('invalid write mask');
      we[0].inject(0);
      reset.inject(LogicValue.x);
      await cycle('invalid reset');
      reset.inject(0);
      for (var i = 0; i < latency + 1; i++) {
        await cycle('drain $i');
      }
      final random = Random(1977);
      final controls = [
        LogicValue.zero,
        LogicValue.one,
        LogicValue.x,
        LogicValue.z
      ];
      final addresses = [
        for (final value in [0, 1, 2, 3]) LogicValue.ofInt(value, addressWidth),
        LogicValue.ofString('${'0' * (addressWidth - 2)}x0'),
        LogicValue.ofBigInt(BigInt.one << 70, addressWidth),
      ];
      final masks = [
        for (final value in ['00', '01', '10', '11', 'x1', '0z'])
          LogicValue.ofString(value)
      ];
      final values = [
        for (final value in [
          '0001001000110100',
          '1010101010101010',
          '1010zzzz0000xxxx'
        ])
          LogicValue.ofString(value)
      ];
      for (var step = 0; step < 60; step++) {
        reset.inject(step % 17 == 0 ? LogicValue.one : LogicValue.zero);
        for (var port = 0; port < 2; port++) {
          we[port].inject(controls[random.nextInt(controls.length)]);
          wa[port].inject(addresses[random.nextInt(addresses.length)]);
          wd[port].inject(values[random.nextInt(values.length)]);
          wm[port].inject(masks[random.nextInt(masks.length)]);
          re[port].inject(controls[random.nextInt(controls.length)]);
          ra[port].inject(addresses[random.nextInt(addresses.length)]);
        }
        await Simulator.tick();
        final writes = List.generate(
            2,
            (i) => '${we[i].value}/${wa[i].value}/'
                '${wd[i].value}/${wm[i].value}');
        final reads = List.generate(2, (i) => '${re[i].value}/${ra[i].value}');
        history.add('$step reset=${reset.value} '
            'writes=$writes reads=$reads');
        if (history.length > 6) {
          history.removeAt(0);
        }
        await cycle('random $step');
      }
      Simulator.injectAction(() {
        clk
          ..put(1)
          ..put(0);
      });
      await Simulator.tick();
      compare('clock glitch');
      clk.inject(LogicValue.x);
      await Simulator.tick();
      compare('invalid clock');
      clk.inject(0);
      await Simulator.tick();
      compare('clock recovery');
      reset.inject(1);
      await cycle('recover reset');
      reset.inject(0);
      re[0].inject(1);
      await Simulator.tick();
      Simulator.injectAction(() {
        re[0].put(0);
        clk.put(1);
      });
      await Simulator.tick();
      compare('same-tick control and clock');
      clk.inject(0);
      await Simulator.tick();
      reset.inject(1);
      await cycle('reset before write race');
      reset.inject(0);
      we[0].inject(0);
      we[1].inject(0);
      wa[0].inject(0);
      wd[0].inject(0);
      wm[0].inject(3);
      re[0].inject(1);
      ra[0].inject(1);
      await Simulator.tick();
      Simulator.injectAction(() {
        we[0].put(1);
        wa[0].put(1);
        wd[0].put(0xa55a);
        clk.put(1);
      });
      await Simulator.tick();
      compare('same-tick write and clock');
      clk.inject(0);
      await Simulator.tick();
      we[0].inject(0);
      for (var i = 0; i < latency + 1; i++) {
        await cycle('write race result $i');
      }
      for (var step = 0; step < 60; step++) {
        final nextWe =
            List.generate(2, (_) => controls[random.nextInt(controls.length)]);
        final nextWa = List.generate(
            2, (_) => addresses[random.nextInt(addresses.length)]);
        final nextWd =
            List.generate(2, (_) => values[random.nextInt(values.length)]);
        final nextWm =
            List.generate(2, (_) => masks[random.nextInt(masks.length)]);
        final nextRe =
            List.generate(2, (_) => controls[random.nextInt(controls.length)]);
        final nextRa = List.generate(
            2, (_) => addresses[random.nextInt(addresses.length)]);
        Simulator.injectAction(() {
          for (var port = 0; port < 2; port++) {
            we[port].put(nextWe[port]);
            wa[port].put(nextWa[port]);
            wd[port].put(nextWd[port]);
            wm[port].put(nextWm[port]);
            re[port].put(nextRe[port]);
            ra[port].put(nextRa[port]);
          }
          clk.put(1);
        });
        await Simulator.tick();
        compare('random same-tick race $step');
        clk.inject(0);
        await Simulator.tick();
      }
    }

    test('sparse synchronous memory matches RTL at latency $latency', () async {
      const warning =
          'WARNING: Memory write has unknown (X/Z) address or control bits '
          '(enable/mask). Storage follows its invalid-write policy. '
          'Check reset and write-control initialization before the first clock '
          'edge if this is unintended.\n';
      await expectLater(
          exerciseMemory, prints(List.filled(32, warning).join()));
    });
  }

  test('synchronous memory samples a derived clock like RTL', () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final derivedClock = Logic();
    final address = Logic(width: 2);
    Sequential(clk, reset: reset, resetValues: {
      derivedClock: 0,
      address: 0,
    }, [
      derivedClock < 1,
      address < 1,
    ]);
    final we = [Logic()..put(0)];
    final wa = [Logic(width: 2)..put(0)];
    final wd = [Logic(width: 16)..put(0)];
    final wm = [Logic(width: 2)..put(3)];
    final re = [Logic()..put(1)];
    _MemorySide side(SynchronousMemoryFunctor functor) => _MemorySide(
          clk: derivedClock,
          reset: reset,
          writeEnables: we,
          writeAddresses: wa,
          writeData: wd,
          writeMasks: wm,
          readEnables: re,
          readAddresses: [address],
          depth: 2,
          latency: 1,
          functor: functor,
        );
    final rtl = side(synchronousRegisterFileFunctor);
    final model = side(synchronousMemoryModelFunctor);
    await rtl.build();
    await model.build();
    Simulator.registerAction(1, () => clk.put(1));
    Simulator.registerAction(2, () {
      clk.put(0);
      reset.put(0);
    });
    Simulator.registerAction(3, () => clk.put(1));
    Simulator.registerAction(4, () {
      expect(model.output('data_0').value, rtl.output('data_0').value,
          reason: 'derived=${derivedClock.value} address=${address.value} '
              'reset=${reset.value}');
      expect(model.output('valid_0').value, rtl.output('valid_0').value);
    });
    await Simulator.run();
  });

  for (final latency in [1, 2, 3]) {
    test('synchronous memory samples derived edge inputs at latency $latency',
        () async {
      final clk = Logic()..put(0);
      final reset = Logic()..put(1);
      final derivedClock = Logic()..put(0);
      final nextClock = Logic()..put(0);
      final address = Logic(width: 2)..put(0);
      final nextAddress = Logic(width: 2)..put(0);
      Sequential(clk, [
        derivedClock < nextClock,
        address < nextAddress,
      ]);
      final we = [Logic()..put(0)];
      final wa = [Logic(width: 2)..put(3)];
      final wd = [Logic(width: 16)..put(0xa55a)];
      final wm = [Logic(width: 2)..put(3)];
      final re = [Logic()..put(1)];
      _MemorySide side(SynchronousMemoryFunctor functor) => _MemorySide(
            clk: derivedClock,
            reset: reset,
            writeEnables: we,
            writeAddresses: wa,
            writeData: wd,
            writeMasks: wm,
            readEnables: re,
            readAddresses: [address],
            depth: 4,
            latency: latency,
            functor: functor,
          );
      final rtl = side(synchronousRegisterFileFunctor);
      final model = side(synchronousMemoryModelFunctor);
      await rtl.build();
      await model.build();
      Simulator.registerAction(1, () => clk.put(1));
      Simulator.registerAction(2, () {
        clk.put(0);
        nextClock.put(1);
      });
      Simulator.registerAction(3, () => clk.put(1));
      Simulator.registerAction(4, () {
        clk.put(0);
        reset.put(0);
        nextClock.put(0);
      });
      Simulator.registerAction(5, () => clk.put(1));
      Simulator.registerAction(6, () {
        clk.put(0);
        nextAddress.put(3);
        nextClock.put(1);
        we[0].put(1);
      });
      Simulator.registerAction(7, () => clk.put(1));
      Simulator.registerAction(8, () {
        expect(address.value, LogicValue.ofInt(3, 2));
        expect(model.output('data_0').value, rtl.output('data_0').value);
        expect(model.output('valid_0').value, rtl.output('valid_0').value);
        expect(model.output('data_0').value, LogicValue.ofInt(0xa55a, 16));
      });
      await Simulator.run();
    });
  }

  test('synchronous snapshots restore storage and in-flight pipeline',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final write = DataPortInterface<Logic>(8, 2)
      ..en.put(0)
      ..addr.put(0)
      ..data.put(0);
    final read = SynchronousReadDataPortInterface(8, 2)
      ..en.put(1)
      ..addr.put(0);
    final model = MemoryModel<Logic>(clk, reset, [write], [read],
        readLatency: 3,
        asyncReset: false,
        synchronousReadValidity: true,
        synchronousEntryCount: 3,
        readBeforeWrites: true);
    await model.build();
    expect(model.dumpSystemVerilog(), contains('initial begin'));
    Future<void> cycle() async {
      await Simulator.tick();
      clk.inject(1);
      await Simulator.tick();
      clk.inject(0);
      await Simulator.tick();
    }

    await cycle();
    reset.inject(0);
    write.en.inject(1);
    write.data.inject(0xa5);
    await cycle();
    write.en.inject(0);
    await cycle();
    final saved = model.snapshot();
    expect(saved.pendingReadCount, 2);
    await cycle();
    final first = (read.data.value, read.valid.value);
    await cycle();
    final second = (read.data.value, read.valid.value);
    reset.inject(1);
    await cycle();
    model.restore(saved);
    reset.inject(0);
    await cycle();
    expect((read.data.value, read.valid.value), first);
    await cycle();
    expect((read.data.value, read.valid.value), second);
    expect(model.storage.readData(LogicValue.ofInt(0, 2)),
        LogicValue.ofInt(0xa5, 8));
  });

  test('write-first synchronous memory observes the final masked write',
      () async {
    final clk = Logic()..put(0);
    final reset = Logic()..put(1);
    final writes = [
      MaskedDataPortInterface<Logic>(16, 2)
        ..en.put(0)
        ..addr.put(0)
        ..data.put(0x1111)
        ..mask.put(1),
      MaskedDataPortInterface<Logic>(16, 2)
        ..en.put(0)
        ..addr.put(0)
        ..data.put(0x2200)
        ..mask.put(2),
    ];
    final read = SynchronousReadDataPortInterface(16, 2)
      ..en.put(1)
      ..addr.put(0);
    final model = MemoryModel<Logic>(clk, reset, writes, [read],
        asyncReset: false,
        synchronousReadValidity: true,
        synchronousEntryCount: 3);
    await model.build();
    Future<void> cycle() async {
      await Simulator.tick();
      clk.inject(1);
      await Simulator.tick();
      clk.inject(0);
      await Simulator.tick();
    }

    await cycle();
    reset.inject(0);
    for (final write in writes) {
      write.en.inject(1);
    }
    await cycle();
    expect(read.data.value, LogicValue.ofInt(0x2200, 16));
    expect(read.valid.value, LogicValue.one);
  });
}
