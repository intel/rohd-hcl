// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// shared_storage_queue.dart
// A multi-channel queue sharing one pool of entry storage.
//
// 2026 December 2
// Author: Max Korbel <max.korbel@intel.com>
// Behavioral model: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'dart:async';

import 'package:meta/meta.dart';
import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:rohd_vf/rohd_vf.dart';

/// Receives an occupancy signal and the capacity it counts up to.
///
/// Used by performance monitors; the signal is owned by the module that
/// computes it and must only be observed, never connected.
typedef SharedStorageOccupancyObserver = void Function(
    Logic occupancy, int capacity);

/// A queue that allows multiple independent channels to share storage space
/// while still tracking which channel each entry belongs to.
///
/// Free entry indices are handed out in FIFO order, starting from ascending
/// order after reset. Each channel keeps a linked list of its entries, so
/// entries are popped in push order within a channel. A round-robin arbiter
/// selects among occupied channels whose [channelEnable] bit is set; its
/// priority advances on every clock edge with a grant, even without a pop.
///
/// With a [MemoryBacking.model] [MemoryConfiguration], explicit or scoped,
/// ports and timing are unchanged but the behavior is computed by a
/// [SharedStorageQueueModel], as with [Fifo]'s behavioral control.
/// That form is simulation-only: [definitionVerilog] emits a behavioral
/// SystemVerilog model, [componentModel] provides a SystemC model, and both
/// follow the Dart model cycle for cycle. These backends support only the
/// base queue; a subclass that overrides the model or its hooks
/// ([additionalReadDataPorts], [popFromDataQueue],
/// [modelCombinationalInputs]) or changes the ports is rejected with an
/// [UnsupportedError]. An [occupancyObserver] is driven only in Dart
/// simulation.
class SharedStorageQueue<LogicType extends Logic> extends Module
    with SystemVerilog
    implements ComponentModelProvider, ComponentModelVerilogProvider {
  /// The next index to be used when something is added to the queue.
  Logic get pushIndex => output('pushIndex');

  /// Indicates that a valid selection is availble to be popped.
  Logic get popValid => output('popValid');

  /// Indicates whether the queue is full.
  late final Logic full = addOutput('full')..gets(_availableIndicesFifoEmpty);

  /// Indicates whether the queue is empty.
  late final Logic empty = addOutput('empty')..gets(~occupiedChannels.or());

  /// The data that can be popped currently.
  late final LogicType popData;

  /// The channel that is being offered to be popped.
  Logic get popChannel => output('popChannel');

  /// Number of independent queuing channels in this queue.
  final int numChannels;

  /// The number of entries shared in the queue.
  final int entryCount;

  /// The width of the index.
  final int indexWidth;

  /// The current index of what's being popped.
  Logic get popIndex => output('popIndex');

  /// A bit-vector where each bit indicates whether a channel has any elements.
  Logic get occupiedChannels => output('occupiedChannels');

  /// A bit-vector indicating which channels are allowed to be selected from.
  @protected
  Logic get arbitable => (occupiedChannels & channelEnable).named('arbitable');

  /// Channel trackers.
  @protected
  late final List<SharedStorageChannelTracking> channelTrackers;

  /// The clock signal.
  @protected
  @visibleForTesting
  late final Logic clk;

  /// The reset signal (synchronous).
  @protected
  @visibleForTesting
  late final Logic reset;

  /// Which channel is being pushed to.
  @protected
  @visibleForTesting
  late final Logic pushChannel;

  /// The data being pushed.
  @visibleForTesting
  @protected
  late final LogicType pushData;

  /// Enabled channels to be arbitrated from.
  @visibleForTesting
  late final Logic channelEnable;

  /// Pushes an entry into the queue.
  @protected
  @visibleForTesting
  late final Logic push;

  /// Pops the next selected entry from the queue.
  @protected
  @visibleForTesting
  late final Logic pop;

  /// Additional read data ports on the main storage, if any.
  @protected
  @visibleForOverriding
  List<DataPortInterface>? get additionalReadDataPorts => null;

  /// A command to pop from the data queue, by default the same as [pop].
  ///
  /// This may be overridden in subclasses to add additional conditions (e.g.
  /// popping from a response queue only when a "last" response is received).
  @visibleForOverriding
  @protected
  @visibleForTesting
  Logic get popFromDataQueue => pop;

  /// Observes each channel's occupancy, if provided.
  ///
  /// Channel occupancies are reported in channel order while the queue is
  /// built, owned by children named `ch<i>_tracking` in both
  /// implementations.
  final SharedStorageOccupancyObserver? occupancyObserver;

  /// The [channelEnable] should be a [numChannels]-wide bit-vector where
  /// each bit indicates whether that channel is allowed to be selected from.
  ///
  /// [memoryConfiguration] selects the storage backing, defaulting to
  /// [MemoryConfigurationScope.current]. [behavioralControl] replaces the
  /// control and storage with the cycle-equivalent model; it defaults to
  /// `true` with a [MemoryBacking.model] backing. Pass `false` to keep the
  /// structural control around model-backed register files.
  SharedStorageQueue({
    required Logic clk,
    required Logic reset,
    required Logic push,
    required Logic pushChannel,
    required LogicType pushData,
    required Logic pop,
    required Logic channelEnable,
    this.entryCount = 32,
    this.memoryConfiguration,
    bool? behavioralControl,
    this.occupancyObserver,
    super.name = 'shared_storage_queue',
  })  : numChannels = channelEnable.width,
        indexWidth = entryCount.log2Ceil,
        behavioralControl = behavioralControl ??
            resolveMemoryConfiguration(memoryConfiguration).backing ==
                MemoryBacking.model {
    if (entryCount < 2) {
      throw ArgumentError.value(
        entryCount,
        'entryCount',
        'Must be at least 2.',
      );
    }
    this.clk = addInput('clk', clk);
    this.reset = addInput('reset', reset);
    this.push = addInput('push', push);
    this.pushChannel = addInput(
      'pushChannel',
      pushChannel,
      width: pushChannel.width,
    );
    this.pushData = addTypedInput('pushData', pushData);
    addOutput('pushIndex', width: indexWidth);

    this.pop = addInput('pop', pop);
    addOutput('popChannel', width: pushChannel.width);
    popData = addTypedOutput(
      'popData',
      pushData.clone as LogicType Function({String name}),
    );
    addOutput('popIndex', width: indexWidth);
    addOutput('popValid');

    addOutput('occupiedChannels', width: numChannels);

    this.channelEnable = addInput(
      'channelEnable',
      channelEnable,
      width: numChannels,
    );

    buildLogic();
  }

  /// Indicates that there are no available indices.
  final Logic _availableIndicesFifoEmpty = Logic(
    name: 'availableIndicesFifoEmpty',
  );

  /// The index that should be used as the new head of the queue when an
  /// entry is popped from the data queue.
  @protected
  late final popReplacementIndex = Logic(
    name: 'popReplacementIndex',
    width: indexWidth,
  );

  /// Builds a [SharedStorageChannelTracking] for a given channel index.
  @protected
  @visibleForOverriding
  SharedStorageChannelTracking buildChannelTracking(
    int channelIndex, {
    required Logic push,
    required Logic pop,
  }) =>
      SharedStorageChannelTracking(
        channelIndex,
        indexWidth: indexWidth,
        clk: clk,
        reset: reset,
        push: push,
        pushIndex: pushIndex,
        pop: pop,
        popReplacementIndex: popReplacementIndex,
        occupancyObserver: occupancyObserver,
      );

  /// Explicit storage backing, or null to follow the active
  /// [MemoryConfigurationScope].
  final MemoryConfiguration? memoryConfiguration;

  /// Whether a [SharedStorageQueueModel] computes the control and storage.
  final bool behavioralControl;

  /// Whether this queue is backed by a [SharedStorageQueueModel].
  bool get isModel => behavioralControl;

  @override
  DefinitionGenerationType get generatedDefinitionType => isModel
      ? DefinitionGenerationType.custom
      : DefinitionGenerationType.standard;

  @override
  String? definitionVerilog(String definitionType) {
    if (!isModel) {
      return null;
    }
    return modelVerilogDefinition(componentModelVerilog!, definitionType);
  }

  @override
  ComponentModel? get componentModel {
    final description = _modelDescription;
    return description == null
        ? null
        : SharedStorageQueueModelSystemC(description);
  }

  @override
  ComponentModelVerilog? get componentModelVerilog {
    final description = _modelDescription;
    return description == null
        ? null
        : SharedStorageQueueModelVerilog(description);
  }

  /// The base queue's model ports, or null for the RTL implementation.
  ///
  /// Throws if this queue's model differs from the base configuration that
  /// the SystemC and SystemVerilog backends implement.
  SharedStorageQueueModelDescription? get _modelDescription {
    if (!isModel) {
      return null;
    }
    final description = SharedStorageQueueModelDescription(
      numChannels: numChannels,
      entryCount: entryCount,
      indexWidth: indexWidth,
      channelWidth: pushChannel.width,
      dataWidth: pushData.width,
      generateFull: outputs.containsKey('full'),
      generateEmpty: outputs.containsKey('empty'),
    );
    bool matches(Map<String, int> expected, Map<String, Logic> actual) =>
        expected.length == actual.length &&
        expected.entries
            .every((entry) => actual[entry.key]?.width == entry.value);
    final combinational = modelCombinationalInputs;
    if (_builtModel.runtimeType != SharedStorageQueueModel ||
        additionalReadDataPorts != null ||
        !identical(popFromDataQueue, pop) ||
        combinational.length != 2 ||
        !identical(combinational[0], pop) ||
        !identical(combinational[1], channelEnable) ||
        inOuts.isNotEmpty ||
        !matches(description.inputPorts, inputs) ||
        !matches(description.outputPorts, outputs)) {
      throw UnsupportedError(
        '$name customizes the SharedStorageQueue model; its SystemC and '
        'SystemVerilog backends support only the base queue.',
      );
    }
    return description;
  }

  SharedStorageQueueModel? _builtModel;

  /// Creates the model mirroring this module class.
  @protected
  @visibleForOverriding
  SharedStorageQueueModel createModel(void Function(String) onError) =>
      SharedStorageQueueModel(
        numChannels: numChannels,
        entryCount: entryCount,
        indexWidth: indexWidth,
        channelWidth: pushChannel.width,
        dataWidth: pushData.width,
        onError: onError,
      );

  /// Inputs that affect model outputs between clock edges.
  @protected
  @visibleForOverriding
  List<Logic> get modelCombinationalInputs => [pop, channelEnable];

  /// Loads inputs that affect model outputs between clock edges.
  @protected
  @mustCallSuper
  void loadModelCombinationalInputs(
    SharedStorageQueueModel model,
    LogicValue Function(Logic) read,
  ) {
    model
      ..pop = read(pop)
      ..channelEnable = read(channelEnable);
  }

  /// Loads every input sampled at a clock edge.
  @protected
  @mustCallSuper
  void loadModelEdgeInputs(
    SharedStorageQueueModel model,
    LogicValue Function(Logic) read,
  ) {
    loadModelCombinationalInputs(model, read);
    model
      ..reset = read(reset)
      ..push = read(push)
      ..pushChannel = read(pushChannel)
      ..pushData = read(pushData);
  }

  /// Drives module outputs from [model].
  @protected
  @mustCallSuper
  void driveModelOutputs(
    SharedStorageQueueModel model,
    void Function(Logic, LogicValue) drive,
  ) {
    LogicValue unknown(int width) => LogicValue.filled(width, LogicValue.x);
    final known = model.known;
    final grantKnown = model.grantKnown;
    drive(
      popValid,
      grantKnown ? LogicValue.ofBool(model.grant != null) : LogicValue.x,
    );
    drive(
      popChannel,
      grantKnown
          ? LogicValue.ofInt(model.popChannelIndex, popChannel.width)
          : unknown(popChannel.width),
    );
    final index = grantKnown ? model.popIndex : null;
    drive(
      popIndex,
      index == null ? unknown(indexWidth) : LogicValue.ofInt(index, indexWidth),
    );
    drive(popData, known ? model.popData : unknown(popData.width));
    if (model.stateVersion == _drivenStateVersion) {
      return;
    }
    _drivenStateVersion = model.stateVersion;
    drive(
      pushIndex,
      known
          ? LogicValue.ofInt(model.pushIndex, indexWidth)
          : unknown(indexWidth),
    );
    drive(
      _availableIndicesFifoEmpty,
      known ? LogicValue.ofBool(model.full) : LogicValue.x,
    );
    drive(
      occupiedChannels,
      known
          ? LogicValue.ofIterable([
              for (final channel in model.channels)
                LogicValue.ofBool(!channel.empty),
            ])
          : unknown(numChannels),
    );
    final occupancySignals = _modelOccupancySignals;
    if (occupancySignals != null) {
      for (final (i, signal) in occupancySignals.indexed) {
        drive(
          signal,
          known
              ? LogicValue.ofInt(model.channels[i].occupancy, signal.width)
              : unknown(signal.width),
        );
      }
    }
  }

  List<Logic>? _modelOccupancySignals;
  int? _drivenStateVersion;

  /// Creates a model-driven occupancy for [occupancyObserver], if any.
  ///
  /// The signal is owned by a child named [instanceName], which should match
  /// the RTL child whose occupancy it replaces so observers see the same
  /// hierarchy in both implementations.
  @protected
  Logic? createModelOccupancy(String instanceName, int capacity) {
    final observer = occupancyObserver;
    if (observer == null) {
      return null;
    }
    final signal = _ModelOccupancy(
      clk,
      width: capacity.bitLength,
      name: instanceName,
    ).occupancy;
    observer(signal, capacity);
    return signal;
  }

  /// Builds the model and the simulator adapter that drives the ports.
  void _buildModel() {
    // Create hook signals before simulation, as the RTL build does, so
    // monitors can sample their previous values.
    popFromDataQueue;
    final model = createModel(
      (message) => Test.instance?.logger.severe('$name: $message'),
    );
    _builtModel = model;
    final occupancySignals = [
      for (var i = 0; i < numChannels; i++)
        createModelOccupancy('ch${i}_tracking', 1 << indexWidth),
    ].nonNulls.toList();
    _modelOccupancySignals = occupancySignals.isEmpty ? null : occupancySignals;

    final driven = <Logic, LogicValue>{};
    void drive(Logic target, LogicValue value) {
      if (driven[target] != value) {
        driven[target] = value;
        target.put(value);
      }
    }

    void refresh() {
      model.evaluate();
      driveModelOutputs(model, drive);
    }

    for (final input in modelCombinationalInputs) {
      input.glitch.listen((_) {
        loadModelCombinationalInputs(model, (signal) => signal.value);
        refresh();
      });
    }

    var pendingClock = false;
    LogicValue? clockBefore;
    clk.glitch.listen((event) {
      clockBefore ??= event.previousValue;
      if (pendingClock) {
        return;
      }
      pendingClock = true;
      final derivedClock = Simulator.phase == SimulatorPhase.clkStable;
      void update() {
        final before = clockBefore!;
        clockBefore = null;
        pendingClock = false;
        final after = clk.value;
        if (!before.isValid || !after.isValid) {
          model.invalidate();
        } else if (LogicValue.isPosedge(before, after, ignoreInvalid: true)) {
          loadModelEdgeInputs(
            model,
            derivedClock
                ? (signal) => signal.value
                : (signal) => signal.previousValue ?? signal.value,
          );
          model.clockEdge();
        } else {
          return;
        }
        loadModelEdgeInputs(model, (signal) => signal.value);
        refresh();
      }

      if (derivedClock) {
        Simulator.registerClkStableAction(update);
      } else {
        unawaited(
          Simulator.clkStable.first.then<void>(
            (_) => update(),
            onError: (Object error, StackTrace stackTrace) {
              if (error is StateError) {
                pendingClock = false;
                clockBefore = null;
                return;
              }
              Error.throwWithStackTrace(error, stackTrace);
            },
          ),
        );
      }
    });
    driveModelOutputs(model, drive);
  }

  /// Builds the internal logic of the queue.
  @protected
  @visibleForOverriding
  void buildLogic() {
    if (isModel) {
      _buildModel();
      return;
    }
    final availableIndicesFifo = Fifo(
      clk,
      reset,
      readEnable: push,
      writeEnable: popFromDataQueue,
      writeData: popIndex,
      depth: entryCount,
      initialValues: List.generate(entryCount, (i) => i),
      memoryConfiguration: memoryConfiguration,
      name: 'available_indices_fifo',
    );
    if (Test.instance != null) {
      FifoChecker(
        availableIndicesFifo,
        name: '${name}_availableIndicesFifoChecker',
        enableEndOfTestEmptyCheck: false, // since it should be FULL at the end
        // TODO(mkorbel1): add a check that this is FULL at the end of a test
      );
    }

    _availableIndicesFifoEmpty <= availableIndicesFifo.empty;

    channelTrackers = [
      for (var i = 0; i < numChannels; i++)
        buildChannelTracking(
          i,
          push: push & pushChannel.eq(i),
          pop: popFromDataQueue & popChannel.eq(i),
        ),
    ];

    final pointerWritePort = DataPortInterface(indexWidth, indexWidth);
    final pointerReadPort = DataPortInterface(indexWidth, indexWidth);

    // whenever a push comes, update the last pointer for that channel
    //  - the channel tracking needs to update lastIndex
    //  - the old lastIndex needs to be updated with nextIndex

    Combinational([
      If(
        push,
        then: [
          Case(pushChannel, conditionalType: ConditionalType.unique, [
            for (final channelTracker in channelTrackers)
              CaseItem(
                Const(channelTracker.channelId, width: pushChannel.width),
                [
                  pointerWritePort.en < push & ~channelTracker.empty,
                  pointerWritePort.addr < channelTracker.lastIndex,
                  pointerWritePort.data < pushIndex,
                ],
              ),
          ]),
        ],
        orElse: [
          pointerWritePort.en < 0,
          pointerWritePort.addr < 0,
          pointerWritePort.data < 0,
        ],
      ),
    ]);

    pointerReadPort.en <= popFromDataQueue;
    pointerReadPort.addr <= popIndex;

    configuredRegisterFile(
      clk,
      reset,
      [pointerWritePort],
      [pointerReadPort],
      entryCount: entryCount,
      memoryConfiguration: memoryConfiguration,
      name: 'pointer_storage',
    );

    occupiedChannels <= channelTrackers.map((e) => ~e.empty).toList().rconcat();

    final popSelectArbiter = RoundRobinArbiter(
      arbitable.elements,
      clk: clk,
      reset: reset,
      name: 'popSelectArbiter',
    );

    popValid <= popSelectArbiter.grants.concat().or();

    // An explicit unknown default keeps popIndex unknown without a grant in
    // generated SystemVerilog too, rather than an unmatched unique case.
    popIndex <=
        cases(
          Const(1),
          conditionalType: ConditionalType.unique,
          {
            for (final (i, grant) in popSelectArbiter.grants.indexed)
              grant: channelTrackers[i].firstIndex,
          },
          defaultValue: Const(LogicValue.filled(indexWidth, LogicValue.x)),
        );

    popChannel <=
        OneHotToBinary(
          popSelectArbiter.grants.rconcat(),
        ).binary.zeroExtend(popChannel.width);

    pushIndex <= availableIndicesFifo.readData;

    final pushWritePort = DataPortInterface(pushData.width, indexWidth);
    pushWritePort.data <= pushData;
    pushWritePort.addr <= pushIndex;
    pushWritePort.en <= push;

    final popReadPort = DataPortInterface(pushData.width, indexWidth);
    popReadPort.addr <= popIndex;
    popReadPort.en <= popFromDataQueue;

    popReplacementIndex <= pointerReadPort.data;
    popData <= popReadPort.data;

    configuredRegisterFile(
      clk,
      reset,
      [pushWritePort],
      [popReadPort, ...?additionalReadDataPorts],
      entryCount: entryCount,
      name: 'main_storage',
    );
  }
}

/// Owns a model-driven occupancy port in place of an RTL child.
///
/// The clock input places this module in the hierarchy; its output is put by
/// the queue model adapter.
class _ModelOccupancy extends Module {
  /// The occupancy driven by the model.
  Logic get occupancy => output('occupancy');

  _ModelOccupancy(Logic clk, {required int width, required super.name})
      : super(definitionName: 'ModelOccupancy_W$width') {
    addInput('clk', clk);
    addOutput('occupancy', width: width);
  }
}
