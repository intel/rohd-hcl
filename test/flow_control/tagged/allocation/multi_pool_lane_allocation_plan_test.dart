// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// multi_pool_lane_allocation_plan_test.dart
// Tests for Multi Pool Lane Allocation Plan.
//
// 2026 September 5
// Author: Desmond Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';
import 'package:rohd_hcl/src/flow_control/tagged/allocation/multi_pool_lane_allocation_plan.dart';
import 'package:test/test.dart';

void main() {
  tearDown(Simulator.reset);

  test('maps mixed lane classes to compacted pool offers', () async {
    final validCount = Logic(width: 3);
    final lanePools = [Logic(), Logic(), Logic()];
    final offeredTags = [
      [Logic(width: 3), Logic(width: 3)],
      [Logic(width: 2), Logic(width: 2)],
    ];
    final offerValid = [Logic(width: 2), Logic(width: 2)];
    final plan = MultiPoolLaneAllocationPlan(
      validCount: validCount,
      lanePools: lanePools,
      offeredTags: offeredTags,
      offerValidMasks: offerValid,
    );
    await plan.build();

    validCount.inject(3);
    lanePools[0].inject(0);
    lanePools[1].inject(1);
    lanePools[2].inject(0);
    offeredTags[0][0].inject(1);
    offeredTags[0][1].inject(4);
    offeredTags[1][0].inject(2);
    offeredTags[1][1].inject(3);
    offerValid[0].inject(3);
    offerValid[1].inject(1);
    await Simulator.tick();

    expect(plan.enoughOffers.value, LogicValue.one);
    expect(plan.poolDemandCounts[0].value.toInt(), 2);
    expect(plan.poolDemandCounts[1].value.toInt(), 1);
    expect(plan.selectedOfferMasks[0].value.toInt(), 3);
    expect(plan.selectedOfferMasks[1].value.toInt(), 1);
    expect(plan.laneTags.map((tag) => tag.value.toInt()), [1, 2, 4]);
  });

  test('suppresses a partial plan when one pool is short', () async {
    final validCount = Logic(width: 2);
    final lanePools = [Logic(), Logic(), Logic()];
    final offeredTags = [
      [Logic(width: 2), Logic(width: 2)],
      [Logic(width: 2)],
    ];
    final offerValid = [Logic(width: 2), Logic()];
    final plan = MultiPoolLaneAllocationPlan(
      validCount: validCount,
      lanePools: lanePools,
      offeredTags: offeredTags,
      offerValidMasks: offerValid,
    );
    await plan.build();

    validCount.inject(3);
    lanePools[0].inject(0);
    lanePools[1].inject(1);
    lanePools[2].inject(0);
    offeredTags[0][0].inject(1);
    offeredTags[0][1].inject(2);
    offeredTags[1][0].inject(3);
    offerValid[0].inject(1);
    offerValid[1].inject(1);
    await Simulator.tick();

    expect(plan.enoughOffers.value, LogicValue.zero);
    expect(plan.selectedOfferMasks[0].value.toInt(), 0);
    expect(plan.selectedOfferMasks[1].value.toInt(), 0);
    expect(plan.laneTags.map((tag) => tag.value.toInt()), [0, 0, 0]);
  });

  test('ignores valid lanes whose demand mask is clear', () async {
    final validCount = Logic(width: 2);
    final lanePools = [Logic(), Logic(), Logic()];
    final laneDemandMask = Logic(width: 3);
    final offeredTags = [
      [Logic(width: 2)],
      [Logic(width: 2)],
    ];
    final offerValid = [Logic(), Logic()];
    final plan = MultiPoolLaneAllocationPlan(
      validCount: validCount,
      lanePools: lanePools,
      offeredTags: offeredTags,
      offerValidMasks: offerValid,
      laneDemandMask: laneDemandMask,
    );
    await plan.build();

    validCount.inject(3);
    lanePools[0].inject(0);
    lanePools[1].inject(1);
    lanePools[2].inject(0);
    laneDemandMask.inject(1);
    offeredTags[0][0].inject(2);
    offeredTags[1][0].inject(3);
    offerValid[0].inject(1);
    offerValid[1].inject(0);
    await Simulator.tick();

    expect(plan.enoughOffers.value, LogicValue.one);
    expect(plan.poolDemandCounts[0].value.toInt(), 1);
    expect(plan.poolDemandCounts[1].value.toInt(), 0);
    expect(plan.selectedOfferMasks[0].value.toInt(), 1);
    expect(plan.selectedOfferMasks[1].value.toInt(), 0);
    expect(plan.laneTags.map((tag) => tag.value.toInt()), [2, 0, 0]);
  });
}
