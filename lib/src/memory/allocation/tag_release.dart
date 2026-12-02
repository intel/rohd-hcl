// Copyright (C) 2026 Intel Corporation
// SPDX-License-Identifier: BSD-3-Clause
//
// tag_release.dart
// Release event for an allocated index or tag.
//
// 2026 November 29
// Author: Desmond A. Kirkpatrick <desmond.a.kirkpatrick@intel.com>

import 'package:rohd/rohd.dart';

/// Releases ownership of a live [tag].
///
/// A release changes state only when the surrounding channel accepts this
/// structure. Whether same-cycle release and reallocation is permitted is a
/// policy of the receiving allocator.
/// {@category Memory}
class TagRelease extends LogicStructure {
  /// Tag whose ownership is released.
  Logic get tag => elements[0];

  /// Width of [tag].
  final int tagWidth;

  /// Creates a tag-release event.
  TagRelease({required this.tagWidth, String name = 'tag_release'})
      : super([Logic(name: 'tag', width: tagWidth)], name: name) {
    if (tagWidth < 1) {
      throw ArgumentError.value(tagWidth, 'tagWidth', 'Must be positive.');
    }
  }

  TagRelease._clone(LogicStructure original, this.tagWidth, String? name)
      : super(original.elements.map((element) => element.clone()).toList(),
            name: name ?? original.name);

  @override
  TagRelease clone({String? name}) => TagRelease._clone(this, tagWidth, name);
}
