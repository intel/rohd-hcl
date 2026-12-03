// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// replacement_policy_model.dart
// Clock-stepped software replacement policies.
//
// 2026 November 7
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/memory/behavioral/behavioral_model.dart';
import 'package:rohd_hcl/src/memory/replacement/replacement_policy.dart';
import 'package:rohd_hcl/src/memory/replacement/replacement_policy_model_systemc.dart';
import 'package:rohd_hcl/src/memory/replacement/tree_pseudo_lru.dart';
import 'package:rohd_hcl/src/memory/state/state_transactions.dart';
import 'package:rohd_hcl/src/memory/state/stored_value.dart';

/// Legacy name for [ReplacementPolicyModelKind].
@Deprecated('Use ReplacementPolicyModelKind instead.')
typedef BehavioralReplacementKind = ReplacementPolicyModelKind;

/// Legacy name for [ReplacementPolicyModelImage].
@Deprecated('Use ReplacementPolicyModelImage instead.')
typedef BehavioralReplacementImage = ReplacementPolicyModelImage;

/// Legacy name for [ReplacementPolicyModel].
@Deprecated('Use ReplacementPolicyModel instead.')
typedef BehavioralReplacementPolicy = ReplacementPolicyModel;

/// Built-in replacement algorithms available in the software policy.
enum ReplacementPolicyModelKind {
  /// Cyclic selection, advanced by committed allocations.
  roundRobin,

  /// Binary-tree pseudo-LRU, updated by accesses and allocations.
  treePseudoLru,
}

typedef _Selection = ({LogicValue valid, LogicValue index});
typedef _Allocation = ({LogicValue valid, LogicValue index, LogicValue evict});
typedef _Evaluation = ({
  LogicValue nextState,
  LogicValue invalidAccess,
  LogicValue invalidCommit,
  List<_Allocation> allocations,
});
typedef _FastAllocation = ({bool valid, int index, bool evict});
typedef _FastEvaluation = ({
  int nextState,
  bool invalidAccess,
  bool invalidCommit,
  List<_FastAllocation> allocations,
});

/// Detached state for a behavioral replacement policy.
class ReplacementPolicyModelImage {
  final ReplacementPolicyModelKind _kind;
  final int _entryCount;
  final LogicValue _state;

  const ReplacementPolicyModelImage._(
      this._kind, this._entryCount, this._state);
}

/// Software replacement policy using the same ports as [ReplacementPolicy].
///
/// Allocation results are combinational. Accesses, deferred commits, and
/// committed allocations update state at the rising edge, in that order.
/// State starts unknown and is synchronously cleared by reset, as in RTL.
///
/// SystemVerilog generation emits an equivalent simulation-only behavioral
/// module, so enclosing designs simulate this model in place of RTL.
///
/// When the state and every input are known and masks fit in a native
/// integer, the policy is evaluated with integer operations, using
/// [TreePseudoLru] for tree pseudo-LRU. Otherwise it falls back to four-state
/// evaluation with identical results.
class ReplacementPolicyModel extends ReplacementPolicy
    with
        SystemVerilog
    implements
        ComponentModel,
        ComponentModelVerilog,
        ComponentModelProvider,
        ComponentModelVerilogProvider,
        // Preserve compatibility with released model providers.
        // ignore: deprecated_member_use_from_same_package
        BehavioralModelProvider,
        StateTransactionProvider<ReplacementPolicyModelImage>,
        StateTransactionCapabilityProvider {
  /// Selection and state-update algorithm.
  final ReplacementPolicyModelKind kind;

  @override
  late final ReplacementPolicyModelDescription description;

  @override
  ComponentModel get componentModel => this;

  @override
  ComponentModelVerilog get componentModelVerilog => description;

  @override
  @Deprecated('Use componentModel instead.')
  ComponentModel get behavioralModel => componentModel;

  @override
  StateTransactionCapabilities get stateTransactionCapabilities =>
      StateTransactionCapabilities.software;

  @override
  late final StateTransactionEndpoint<ReplacementPolicyModelImage>
      stateTransactions =
      SoftwareStateTransactionAdapter(snapshot: snapshot, restore: restore);

  late LogicValue _state;
  late final void Function() _refresh;

  /// [_state] as an integer when it is known and fits a native mask.
  int? _stateBits;

  /// Whether masks and state fit native integers.
  late final bool _fastCapable = entryCount <= TreePseudoLru.nativeMaskBits;

  late final TreePseudoLru? _tree =
      kind == ReplacementPolicyModelKind.treePseudoLru && _fastCapable
          ? TreePseudoLru(entryCount)
          : null;

  void _setState(LogicValue state) {
    _state = state;
    _stateBits = _fastCapable && state.isValid ? state.toInt() : null;
  }

  /// Creates a software implementation of the replacement port protocol.
  ReplacementPolicyModel({
    required super.clk,
    required super.reset,
    required super.validMask,
    required super.eligibleMask,
    required super.accesses,
    required super.allocations,
    required super.entryCount,
    required this.kind,
    super.commits,
    super.name = 'replacement_policy_model',
  }) : super(
            definitionName: 'BehavioralReplacement_${kind.name}_E${entryCount}_'
                'H${accesses.length}_A${allocations.length}_'
                'C${commits.length}') {
    if (kind == ReplacementPolicyModelKind.treePseudoLru &&
        (entryCount & (entryCount - 1)) != 0) {
      throw ArgumentError.value(
          entryCount, 'entryCount', 'Tree pseudo-LRU requires a power of two.');
    }
    description = ReplacementPolicyModelDescription(
        replacementKind: kind,
        entryCount: entryCount,
        accessCount: localAccesses.length,
        commitCount: localCommits.length,
        allocationCount: localAllocations.length);
    final stateWidth = kind == ReplacementPolicyModelKind.roundRobin
        ? indexWidth
        : entryCount == 1
            ? 1
            : entryCount - 1;
    _setState(LogicValue.filled(stateWidth, LogicValue.x));

    LogicValue value(Logic signal, {required bool previous}) =>
        previous ? signal.previousValue! : signal.value;

    _FastEvaluation? evaluateFast({required bool previous}) {
      var pending = _stateBits;
      if (pending == null) {
        return null;
      }
      int? known(Logic signal) {
        final current = value(signal, previous: previous);
        return current.isValid ? current.toInt() : null;
      }

      final valid = known(validMask);
      final eligible = known(eligibleMask);
      if (valid == null || eligible == null) {
        return null;
      }
      var invalidHit = false;
      var badCommit = false;
      for (final access in localAccesses) {
        final enable = known(access.en);
        final index = known(access.index);
        if (enable == null || index == null) {
          return null;
        }
        if (enable == 1) {
          if (index < entryCount) {
            pending = _onAccessBits(pending!, index);
          } else {
            invalidHit = true;
          }
        }
      }
      for (final commit in localCommits) {
        final enable = known(commit.en);
        final index = known(commit.index);
        if (enable == null || index == null) {
          return null;
        }
        if (enable == 1) {
          if (index < entryCount) {
            pending = _onAllocationBits(pending!, index);
          } else {
            badCommit = true;
          }
        }
      }
      var reserved = 0;
      final results = <_FastAllocation>[];
      for (final allocation in localAllocations) {
        final enable = known(allocation.en);
        final commit = known(allocation.commit);
        if (enable == null || commit == null) {
          return null;
        }
        final available = eligible & ~reserved;
        final unused = available & ~valid;
        final choice = _selectBits(pending!, unused != 0 ? unused : available);
        final granted = enable == 1 && choice != null;
        badCommit |= commit == 1 && !granted;
        results.add((
          valid: granted,
          index: granted ? choice : 0,
          evict: granted && (valid >> choice) & 1 == 1,
        ));
        if (granted) {
          reserved |= 1 << choice;
          if (commit == 1) {
            pending = _onAllocationBits(pending, choice);
          }
        }
      }
      return (
        nextState: pending!,
        invalidAccess: invalidHit,
        invalidCommit: badCommit,
        allocations: results,
      );
    }

    _Evaluation evaluate({required bool previous}) {
      var pending = _state;
      var invalidHit = LogicValue.zero;
      var badCommit = LogicValue.zero;
      final valid = value(validMask, previous: previous);
      final eligible = value(eligibleMask, previous: previous);
      final limit = LogicValue.ofInt(entryCount, indexWidth + 1);
      for (final access in localAccesses) {
        final index = value(access.index, previous: previous);
        final enable = value(access.en, previous: previous);
        final inRange = index.zeroExtend(indexWidth + 1) < limit;
        invalidHit |= enable & ~inRange;
        pending = selectLogicValue(
            enable & inRange, _onAccess(pending, index), pending);
      }
      for (final commit in localCommits) {
        final index = value(commit.index, previous: previous);
        final enable = value(commit.en, previous: previous);
        final inRange = index.zeroExtend(indexWidth + 1) < limit;
        badCommit |= enable & ~inRange;
        pending = selectLogicValue(
            enable & inRange, _onAllocation(pending, index), pending);
      }
      var reserved = LogicValue.filled(entryCount, LogicValue.zero);
      final results = <_Allocation>[];
      for (final allocation in localAllocations) {
        final enable = value(allocation.en, previous: previous);
        final commit = value(allocation.commit, previous: previous);
        final available = eligible & ~reserved;
        final unused = available & ~valid;
        final candidates = selectLogicValue(unused.or(), unused, available);
        final choice = _select(pending, candidates);
        final granted = enable & choice.valid;
        final committed = granted & commit;
        badCommit |= commit & ~granted;
        var selectedValid = LogicValue.zero;
        final reservationBits = <LogicValue>[];
        for (var index = 0; index < entryCount; index++) {
          final matches = storedValueIndexMatches(choice.index, index);
          selectedValid |= valid[index] & matches;
          reservationBits.add(granted & matches);
        }
        results.add((
          valid: granted,
          index: selectLogicValue(granted, choice.index,
              LogicValue.filled(indexWidth, LogicValue.zero)),
          evict: granted & selectedValid,
        ));
        reserved |= LogicValue.of(reservationBits);
        pending = selectLogicValue(
            committed, _onAllocation(pending, choice.index), pending);
      }
      return (
        nextState: pending,
        invalidAccess: invalidHit,
        invalidCommit: badCommit,
        allocations: results,
      );
    }

    final driven = <Logic, LogicValue>{};
    void drive(Logic port, LogicValue value) {
      if (driven[port] != value) {
        driven[port] = value;
        port.put(value);
      }
    }

    void refresh() {
      final fast = evaluateFast(previous: false);
      if (fast != null) {
        drive(invalidAccess, LogicValue.ofBool(fast.invalidAccess));
        drive(invalidCommit, LogicValue.ofBool(fast.invalidCommit));
        for (final (index, port) in localAllocations.indexed) {
          final choice = fast.allocations[index];
          drive(port.valid, LogicValue.ofBool(choice.valid));
          drive(port.index, LogicValue.ofInt(choice.index, indexWidth));
          drive(port.evict, LogicValue.ofBool(choice.evict));
        }
        return;
      }
      final result = evaluate(previous: false);
      drive(invalidAccess, result.invalidAccess);
      drive(invalidCommit, result.invalidCommit);
      for (final (index, port) in localAllocations.indexed) {
        final choice = result.allocations[index];
        drive(port.valid, choice.valid);
        drive(port.index, choice.index);
        drive(port.evict, choice.evict);
      }
    }

    _refresh = refresh;
    for (final signal in [
      validMask,
      eligibleMask,
      for (final port in localAccesses) ...[port.en, port.index],
      for (final port in localCommits) ...[port.en, port.index],
      for (final port in localAllocations) ...[port.en, port.commit],
    ]) {
      signal.glitch.listen((_) => refresh());
    }
    clk.posedge.listen((_) {
      final resetValue = reset.previousValue!;
      if (resetValue == LogicValue.one) {
        _setState(LogicValue.filled(stateWidth, LogicValue.zero));
      } else {
        final fast =
            resetValue == LogicValue.zero ? evaluateFast(previous: true) : null;
        _setState(fast != null
            ? LogicValue.ofInt(fast.nextState, stateWidth)
            : selectLogicValue(
                resetValue,
                LogicValue.filled(stateWidth, LogicValue.zero),
                evaluate(previous: true).nextState));
      }
      refresh();
    });
    Simulator.injectAction(refresh);
  }

  int _onAccessBits(int state, int index) =>
      _tree == null ? state : _tree.touch(state, index);

  int _onAllocationBits(int state, int index) {
    final tree = _tree;
    if (tree != null) {
      return tree.touch(state, index);
    }
    return index == entryCount - 1 ? 0 : (index + 1) & ((1 << indexWidth) - 1);
  }

  /// Selects among [candidates], or returns `null` if there are none.
  int? _selectBits(int state, int candidates) {
    final tree = _tree;
    if (tree != null) {
      return tree.select(state, candidates);
    }
    // Round robin ranks entries by distance from the pointer, computed in the
    // same width as the four-state formulation.
    final rankMask = (1 << entryCount.bitLength) - 1;
    int? selected;
    var selectedRank = 0;
    for (var index = 0; index < entryCount; index++) {
      if ((candidates >> index) & 1 == 0) {
        continue;
      }
      final rank = index >= state
          ? index - state
          : (entryCount - state + index) & rankMask;
      if (selected == null || rank < selectedRank) {
        selected = index;
        selectedRank = rank;
      }
    }
    return selected;
  }

  LogicValue _onAccess(LogicValue state, LogicValue index) =>
      kind == ReplacementPolicyModelKind.roundRobin
          ? state
          : _updateTree(state, index);

  LogicValue _onAllocation(LogicValue state, LogicValue index) {
    if (kind == ReplacementPolicyModelKind.treePseudoLru) {
      return _updateTree(state, index);
    }
    return selectLogicValue(
        storedValueIndexMatches(index, entryCount - 1),
        LogicValue.filled(indexWidth, LogicValue.zero),
        index + LogicValue.ofInt(1, indexWidth));
  }

  LogicValue _updateTree(LogicValue state, LogicValue index) {
    if (entryCount == 1) {
      return state;
    }
    final nodes = List<({int start, int end})?>.filled(entryCount - 1, null);
    void visit(int node, int start, int end) {
      if (end - start == 1) {
        return;
      }
      nodes[node] = (start: start, end: end);
      final middle = (start + end) ~/ 2;
      visit(node * 2 + 1, start, middle);
      visit(node * 2 + 2, middle, end);
    }

    visit(0, 0, entryCount);
    final extended = index.zeroExtend(indexWidth + 1);
    LogicValue number(int value) => LogicValue.ofInt(value, indexWidth + 1);
    return LogicValue.of([
      for (var node = 0; node < nodes.length; node++)
        selectLogicValue(
            (extended >= number(nodes[node]!.start)) &
                (extended < number(nodes[node]!.end)),
            selectLogicValue(
                extended < number((nodes[node]!.start + nodes[node]!.end) ~/ 2),
                LogicValue.one,
                LogicValue.zero),
            state[node])
    ]);
  }

  _Selection _select(LogicValue state, LogicValue candidates) {
    if (kind == ReplacementPolicyModelKind.treePseudoLru) {
      _Selection visit(int node, int start, int end) {
        if (end - start == 1) {
          return (
            valid: candidates[start],
            index: LogicValue.ofInt(start, indexWidth)
          );
        }
        final middle = (start + end) ~/ 2;
        final left = visit(node * 2 + 1, start, middle);
        final right = visit(node * 2 + 2, middle, end);
        final chooseRight = selectLogicValue(
            state[node], right.valid, ~left.valid & right.valid);
        return (
          valid: left.valid | right.valid,
          index: selectLogicValue(chooseRight, right.index, left.index)
        );
      }

      return visit(0, 0, entryCount);
    }
    final width = entryCount.bitLength;
    final pointer = state.zeroExtend(width);
    var found = LogicValue.zero;
    var selected = LogicValue.filled(indexWidth, LogicValue.zero);
    var selectedValue = LogicValue.filled(width, LogicValue.zero);
    for (var index = 0; index < entryCount; index++) {
      final current = LogicValue.ofInt(index, width);
      final rank = selectLogicValue(current >= pointer, current - pointer,
          LogicValue.ofInt(entryCount, width) - pointer + current);
      final choose = candidates[index] & (~found | (rank < selectedValue));
      selected = selectLogicValue(
          choose, LogicValue.ofInt(index, indexWidth), selected);
      selectedValue = selectLogicValue(choose, rank, selectedValue);
      found |= candidates[index];
    }
    return (valid: found, index: selected);
  }

  /// Captures the detached internal policy state, including X/Z bits.
  ReplacementPolicyModelImage snapshot() =>
      ReplacementPolicyModelImage._(kind, entryCount, _state);

  /// Restores an image from the same algorithm and geometry.
  void restore(ReplacementPolicyModelImage image) {
    if (image._kind != kind || image._entryCount != entryCount) {
      throw ArgumentError.value(image, 'image', 'Invalid replacement state.');
    }
    _setState(image._state);
    _refresh();
  }

  @override
  String generateSystemC({
    required String className,
    SystemCModelOptions options = const SystemCModelOptions(),
  }) =>
      description.generateSystemC(className: className, options: options);

  @override
  String generateModelSystemVerilog({required String moduleName}) =>
      description.generateModelSystemVerilog(moduleName: moduleName);

  @override
  DefinitionGenerationType get generatedDefinitionType =>
      DefinitionGenerationType.custom;

  /// Emits the behavioral Verilog, so enclosing designs simulate this model.
  @override
  String? definitionVerilog(String definitionType) =>
      modelVerilogDefinition(this, definitionType);
}
