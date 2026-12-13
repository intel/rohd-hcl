// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// ready_valid_multi_resource_allocation_boundary_test.dart
// Tests for Ready Valid Multi Resource Allocation Boundary.
//
// 2026 September 6
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/rohd_hcl.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('holds mixed resource offers until the complete bundle is accepted',
      () async {
    final dispatch = IrrevocableReadyValidInterface(
      CompactedLanes(
        TypedLogicArray<Logic, LogicValue>(
          [3],
          ({name}) => Logic(width: 4, name: name),
          name: 'dispatchLanes',
        ),
        countWidth: 2,
        name: 'dispatch',
      ),
    );
    final offers = [
      [
        IrrevocableReadyValidInterface(Logic(width: 3)),
        IrrevocableReadyValidInterface(Logic(width: 3)),
      ],
      [
        IrrevocableReadyValidInterface(Logic(width: 2)),
      ],
    ];
    final downstream = IrrevocableReadyValidInterface(
      CompactedLanes(
        TypedLogicArray<AllocatedLane<Logic>, LogicValue>(
          [3],
          ({name}) => AllocatedLane(
            Logic(width: 4, name: 'payload'),
            tagWidth: 3,
            name: name,
          ),
          name: 'allocatedLanes',
        ),
        countWidth: 2,
        name: 'allocatedDispatch',
      ),
    );
    final lanePools = [Logic(), Logic(), Logic()];
    final quiesce = Logic();
    final dut = ReadyValidMultiResourceAllocationBoundary<Logic>(
      quiesce: quiesce,
      dispatch: dispatch,
      lanePools: lanePools,
      allocationOffers: offers,
      downstream: downstream,
    );
    await dut.build();

    quiesce.inject(0);
    dispatch.valid.inject(1);
    dispatch.data.validCount.inject(3);
    dispatch.data.lanes.arrayElements[0].inject(10);
    dispatch.data.lanes.arrayElements[1].inject(11);
    dispatch.data.lanes.arrayElements[2].inject(12);
    lanePools[0].inject(0);
    lanePools[1].inject(1);
    lanePools[2].inject(0);
    offers[0][0].data.inject(1);
    offers[0][1].data.inject(4);
    offers[0][0].valid.inject(1);
    offers[0][1].valid.inject(1);
    offers[1][0].data.inject(2);
    offers[1][0].valid.inject(1);
    downstream.ready.inject(0);
    await Simulator.tick();

    expect(dut.enoughOffers.value, LogicValue.one);
    expect(dut.downstream.valid.value, LogicValue.one);
    expect(dispatch.ready.value, LogicValue.zero);
    expect(offers[0][0].ready.value, LogicValue.zero);
    expect(offers[0][1].ready.value, LogicValue.zero);
    expect(offers[1][0].ready.value, LogicValue.zero);

    final allocatedLanes = dut.downstream.data.lanes.arrayElements;
    expect(allocatedLanes.map((lane) => lane.tag.value.toInt()), [1, 2, 4]);
    expect(
        allocatedLanes.map((lane) => lane.allocated.value.toInt()), [1, 1, 1]);

    downstream.ready.inject(1);
    await Simulator.tick();

    expect(dispatch.ready.value, LogicValue.one);
    expect(dut.allocationAccepted.value, LogicValue.one);
    expect(dut.acceptedAllocationLanes.value.toInt(), 0x7);
    expect(offers[0][0].ready.value, LogicValue.one);
    expect(offers[0][1].ready.value, LogicValue.one);
    expect(offers[1][0].ready.value, LogicValue.one);
  });

  test('blocks an invalid or quiesced allocation without consuming offers',
      () async {
    final dispatch = IrrevocableReadyValidInterface(
      CompactedLanes(
        TypedLogicArray<Logic, LogicValue>(
          [2],
          ({name}) => Logic(width: 4, name: name),
          name: 'dispatchLanes',
        ),
        countWidth: 2,
        name: 'dispatch',
      ),
    );
    final offers = [
      [IrrevocableReadyValidInterface(Logic(width: 2))],
    ];
    final downstream = IrrevocableReadyValidInterface(
      CompactedLanes(
        TypedLogicArray<AllocatedLane<Logic>, LogicValue>(
          [2],
          ({name}) => AllocatedLane(
            Logic(width: 4, name: 'payload'),
            tagWidth: 2,
            name: name,
          ),
          name: 'allocatedLanes',
        ),
        countWidth: 2,
        name: 'allocatedDispatch',
      ),
    );
    final quiesce = Logic();
    final dut = ReadyValidMultiResourceAllocationBoundary<Logic>(
      quiesce: quiesce,
      dispatch: dispatch,
      lanePools: [Logic(), Logic()],
      allocationOffers: offers,
      downstream: downstream,
    );
    await dut.build();

    dispatch.valid.inject(1);
    dispatch.data.validCount.inject(0);
    downstream.ready.inject(1);
    offers[0][0].data.inject(0);
    offers[0][0].valid.inject(1);
    quiesce.inject(0);
    await Simulator.tick();

    expect(dut.invalidDispatchCount.value, LogicValue.one);
    expect(dispatch.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    expect(offers[0][0].ready.value, LogicValue.zero);

    dispatch.data.validCount.inject(1);
    quiesce.inject(1);
    await Simulator.tick();

    expect(dut.invalidDispatchCount.value, LogicValue.zero);
    expect(dispatch.ready.value, LogicValue.zero);
    expect(downstream.valid.value, LogicValue.zero);
    expect(offers[0][0].ready.value, LogicValue.zero);
  });
}
