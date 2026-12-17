// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// memory_backing_miter_test.dart
// Cross-validates model-backed composite memories against their RTL forms.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

@TestOn('vm')
library;

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

import '../backend_miter_utils.dart';

class _MultiPortDevice extends MiterDevice {
  _MultiPortDevice({required bool model}) : super('multi_port_miter') {
    final writes = [
      for (var i = 0; i < 2; i++)
        DataPortInterface(8, 2)
          ..en.gets(stimulate('we$i', 1))
          ..addr.gets(stimulate('wa$i', 2))
          ..data.gets(stimulate('wd$i', 8)),
    ];
    final reads = [
      for (var i = 0; i < 2; i++)
        SynchronousReadDataPortInterface(8, 2)
          ..en.gets(stimulate('re$i', 1))
          ..addr.gets(stimulate('ra$i', 2)),
    ];
    final memory = MultiPortSynchronousMemory(
      clk: clk,
      reset: reset,
      writePorts: writes,
      readPorts: reads,
      entryCount: 4,
      conflictPolicy: SynchronousMemoryBankConflictPolicy.lowestPortWins,
      storageImplementation: model ? registerFileModelFunctor : null,
    );
    for (var i = 0; i < 2; i++) {
      observe('rd$i', reads[i].data);
      observe('rv$i', reads[i].valid);
      observe('wg$i', memory.writeGrants[i]);
    }
  }
}

class _DualPortDevice extends MiterDevice {
  _DualPortDevice({required bool model}) : super('dual_port_miter') {
    final ports = [
      for (var i = 0; i < 2; i++)
        TrueDualPortMemoryPort(8, 2, maskWidth: 2)
          ..writeEn.gets(stimulate('we$i', 1))
          ..readEn.gets(stimulate('re$i', 1))
          ..addr.gets(stimulate('a$i', 2))
          ..writeData.gets(stimulate('wd$i', 8))
          ..writeMask!.gets(stimulate('wm$i', 2)),
    ];
    final memory = TrueDualPortSynchronousMemory(
      clk: clk,
      reset: reset,
      ports: ports,
      entryCount: 3,
      readLatency: 2,
      writeConflictPolicy: TrueDualPortWriteConflictPolicy.port1Wins,
      storageImplementation: model ? registerFileModelFunctor : null,
    );
    for (var i = 0; i < 2; i++) {
      observe('rd$i', ports[i].readData);
      observe('rv$i', ports[i].readValid);
      observe('wg$i', memory.writeGrants[i]);
    }
  }
}

class _BankedDevice extends MiterDevice {
  _BankedDevice({required bool model}) : super('banked_miter') {
    final write = DataPortInterface(8, 3)
      ..en.gets(stimulate('we', 1))
      ..addr.gets(stimulate('wa', 3))
      ..data.gets(stimulate('wd', 8));
    final reads = [
      for (var i = 0; i < 2; i++)
        SynchronousReadDataPortInterface(8, 3)
          ..en.gets(stimulate('re$i', 1))
          ..addr.gets(stimulate('ra$i', 3)),
    ];
    final memory = BankedSynchronousMemory(
      clk,
      reset,
      [write],
      reads,
      entryCount: 8,
      bankCount: 2,
      bankConflictPolicy: SynchronousMemoryBankConflictPolicy.lowestPortWins,
      memoryFunctor: model
          ? synchronousMemoryModelFunctor
          : synchronousRegisterFileFunctor,
      readLatency: 2,
    );
    for (var i = 0; i < 2; i++) {
      observe('rd$i', reads[i].data);
      observe('rv$i', reads[i].valid);
    }
    for (var i = 0; i < memory.admissionGrants.length; i++) {
      observe('grant$i', memory.admissionGrants[i]);
    }
  }
}

class _RomDevice extends MiterDevice {
  _RomDevice({required bool model}) : super('rom_miter') {
    final reads = [
      for (var i = 0; i < 2; i++)
        SynchronousReadDataPortInterface(8, 3)
          ..en.gets(stimulate('re$i', 1))
          ..addr.gets(stimulate('ra$i', 3)),
    ];
    SynchronousReadOnlyMemory(
      clk: clk,
      reset: reset,
      readPorts: reads,
      entryCount: 5,
      initialWords: const [0x11, 0xa5, 0x5a, 0xff],
      readLatency: 2,
      memoryConfiguration: model
          ? const MemoryConfiguration(backing: MemoryBacking.model)
          : null,
    );
    for (var i = 0; i < 2; i++) {
      observe('rd$i', reads[i].data);
      observe('rv$i', reads[i].valid);
    }
  }
}

class _HeadMetadataDevice extends MiterDevice {
  _HeadMetadataDevice() : super('head_metadata_miter') {
    final cache = HeadMetadataCache(
      clk: clk,
      reset: reset,
      lookupIndex: stimulate('li', 3),
      writeEnable: stimulate('we', 1),
      writeIndex: stimulate('wi', 3),
      writeEntry: stimulate('entry', 6),
      entryCount: 8,
    );
    observe('lookup', cache.lookupEntry);
  }
}

class _SidecarDevice extends MiterDevice {
  _SidecarDevice() : super('sidecar_miter') {
    final layout = SetAssociativeCacheLayout(
        addrWidth: 4, setCount: 2, wayCount: 2, lineWidth: 8);
    final update = SetAssociativeCacheUpdate<Logic>(layout, Logic(width: 8))
      ..gets(stimulate('update',
          SetAssociativeCacheUpdate<Logic>(layout, Logic(width: 8)).width));
    final lookup = SetAssociativeCacheLookup(layout)
      ..gets(stimulate('lookup', SetAssociativeCacheLookup(layout).width));
    final slot = SetAssociativeCacheSlot(layout)
      ..gets(stimulate('slot', SetAssociativeCacheSlot(layout).width));
    final sidecars = SetAssociativeCacheSidecars<Logic>(
      clk: clk,
      reset: reset,
      update: stimulate('ue', 1),
      updateRequest: update,
      lookup: stimulate('le', 1),
      lookupRequest: lookup,
      // Rare invalidations so lookups can hit.
      invalidateAll: [for (var i = 0; i < 5; i++) stimulate('ia$i', 1)]
          .reduce((a, b) => a & b),
      invalidate: stimulate('ie', 1) & stimulate('ie2', 1),
      invalidateRequest: slot,
      layout: layout,
    );
    observe('hit', sidecars.lookupResult.hit);
    observe('way', sidecars.lookupResult.way);
    observe('data', sidecars.lookupResult.data);
  }
}

class _KvTableDevice extends MiterDevice {
  _KvTableDevice() : super('kv_table_miter') {
    final binding = KvCacheBlockBinding(
      entryCount: 4,
      sequenceIdWidth: 2,
      logicalBlockWidth: 2,
      physicalBlockWidth: 3,
      referenceCountWidth: 2,
    );
    binding <= stimulate('binding', binding.width);
    final lookup = KvCacheBlockLookup(sequenceIdWidth: 2, logicalBlockWidth: 2);
    lookup <= stimulate('lookup', lookup.width);
    final invalidation = AssociativeInvalidationRequest(entryCount: 4);
    invalidation <= stimulate('invalidation', invalidation.width);
    final table = KvCacheBlockTable(
      clk: clk,
      reset: reset,
      install: stimulate('install', 1),
      binding: binding,
      lookup: stimulate('le', 1),
      lookupRequest: lookup,
      consumeResult: StaticOrRuntimeParameter.runtime(stimulate('consume', 1),
          name: 'consumeResult'),
      invalidate: stimulate('ie', 1) & stimulate('ie2', 1),
      invalidation: invalidation,
      consumeInvalidationCompletion: StaticOrRuntimeParameter.runtime(
          stimulate('ic', 1),
          name: 'consumeInvalidationCompletion'),
    );
    for (final (name, signal) in [
      ('canInstall', table.canInstall),
      ('canLookup', table.canLookup),
      ('resultValid', table.resultValid),
      ('busy', table.invalidationBusy),
      ('hit', table.result.hit),
      ('entry', table.result.entryIndex),
      ('physical', table.result.physicalBlock),
      ('references', table.result.referenceCount),
    ]) {
      observe(name, signal);
    }
  }
}

class _AllocatorDevice extends MiterDevice {
  _AllocatorDevice({required bool queue})
      : super(queue ? 'free_index_queue_miter' : 'index_allocator_miter') {
    final allocate = stimulate('allocate', 1);
    final release = stimulate('rel', 1);
    final index = stimulate('index', 3);
    // The two cores share only their action interface.
    // ignore: omit_local_variable_types
    final IndexAllocator core = queue
        ? FreeIndexQueue(
            clk: clk,
            reset: reset,
            allocate: allocate,
            release: release,
            releaseIndex: index,
            capacity: 6,
            prefetchDepth: 2,
          )
        : MemoryIndexAllocator(
            clk: clk,
            reset: reset,
            allocate: allocate,
            release: release,
            releaseIndex: index,
            capacity: 6,
          );
    for (final (name, signal) in [
      ('canAllocate', core.canAllocate),
      ('offered', core.allocatedIndex),
      ('canRelease', core.canRelease),
      ('available', core.availableCount),
      ('initializing', core.initializing),
    ]) {
      observe(name, signal);
    }
  }
}

void main() {
  tearDown(Simulator.reset);

  final devices = <String, MiterDevice Function({required bool model})>{
    'multi-port memory with register-file model storage': _MultiPortDevice.new,
    'true dual-port memory with register-file model storage':
        _DualPortDevice.new,
    'banked memory over the synchronous memory model': _BankedDevice.new,
    'software read-only memory': _RomDevice.new,
  };
  for (final MapEntry(key: label, value: create) in devices.entries) {
    test('$label matches RTL in Dart, Icarus, and SystemC',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      await checkBackendMiter(
        rtl: create(model: false),
        model: () => create(model: true),
        select: (module) => module is MemoryModel,
        verify: (device) =>
            expect(_descendants(device).whereType<MemoryModel>(), isNotEmpty),
      );
    });
  }

  // These components have no backing parameter in the comparison: the RTL
  // and model forms are elaborated under a flop-backed and a model-backed
  // MemoryConfigurationScope.
  final scoped = <String, MiterDevice Function()>{
    'multi-port memory': () => _MultiPortDevice(model: false),
    'true dual-port memory': () => _DualPortDevice(model: false),
    'read-only memory': () => _RomDevice(model: false),
    'head metadata cache': _HeadMetadataDevice.new,
    'set-associative cache sidecars': _SidecarDevice.new,
    'KV-cache block table': _KvTableDevice.new,
    'memory index allocator': () => _AllocatorDevice(queue: false),
    'free index queue': () => _AllocatorDevice(queue: true),
  };
  for (final MapEntry(key: label, value: create) in scoped.entries) {
    test(
        '$label under a model-backed scope matches RTL in Dart, Icarus, '
        'and SystemC',
        timeout: const Timeout(Duration(minutes: 3)), () async {
      await checkBackendMiter(
        rtl: MemoryConfigurationScope.run(
            const MemoryConfiguration(backing: MemoryBacking.flop), create),
        model: () => MemoryConfigurationScope.run(
            const MemoryConfiguration(backing: MemoryBacking.model), create),
        select: (module) => module is MemoryModel,
        verify: (device) =>
            expect(_descendants(device).whereType<MemoryModel>(), isNotEmpty),
        cycles: 80,
        expectations: _afterReset,
      );
    });
  }
}

/// Compares every output once reset has been applied; register-file models
/// hold Z rather than X before their first reset.
Map<String, Object> _afterReset(int step, Map<String, LogicValue> outputs) =>
    step < 4
        ? const {}
        : {
            for (final output in outputs.entries)
              output.key:
                  output.value.isValid ? output.value.toInt() : output.value,
          };

Iterable<Module> _descendants(Module module) =>
    [module, ...module.subModules.expand(_descendants)];
