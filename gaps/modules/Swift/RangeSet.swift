// RangeSet and DiscontiguousSlice of Swift 6, for iOS 16. This is the source of Swift's own standard library (swift-6.4.2-RELEASE:
// stdlib/public/core/RangeSet.swift, RangeSetRanges.swift and DiscontiguousSlice.swift) without its comments and version marks. Changed: what
// only the standard library itself can use (_partitioningIndex, _specialize, _precondition,
// _makeCollectionDescription).
//
// Copyright (c) 2020 - 2024 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
// See https://swift.org/LICENSE.txt for license information

extension Collection {
  /// The first index for which `inSecondHalf` is true; it has to be true for all that follow.
  internal func _partitioningIndex(where inSecondHalf: (Element) throws -> Bool) rethrows -> Index {
    var n = count, l = startIndex
    while n > 0 {
      let half = n / 2, middle = index(l, offsetBy: half)
      if try inSecondHalf(self[middle]) { n = half } else { l = index(after: middle); n -= half + 1 }
    }
    return l
  }
}

public struct RangeSet<Bound: Comparable> {
  @usableFromInline
  internal var _ranges: Ranges
  public var ranges: Ranges {
    return _ranges
  }
  public init() {
    _ranges = Ranges()
  }
  public init(_ range: Range<Bound>) {
    if !range.isEmpty {
      self._ranges = Ranges(_range: range)
    } else {
      self._ranges = Ranges()
    }
  }
  public init(_ ranges: some Sequence<Range<Bound>>) {
    if let ranges = ranges as? Ranges {
      self.init(_ranges: ranges)
      return
    }
    self.init(_ranges: Ranges(_unorderedRanges: Array(ranges)))
  }

  @usableFromInline
  internal init(_ranges: Ranges) {
    self._ranges = _ranges
  }
  @usableFromInline
  internal init(_orderedRanges ranges: [Range<Bound>]) {
    switch ranges.count {
    case 0: self._ranges = Ranges()
    case 1: self._ranges = Ranges(_range: ranges[0])
    default: self._ranges = Ranges(_ranges: ranges)
    }
  }
  public var isEmpty: Bool {
    _ranges.isEmpty
  }
  public func contains(_ value: Bound) -> Bool {
    _ranges._contains(value)
  }
  @inlinable
  public mutating func insert(contentsOf range: Range<Bound>) {
    if range.isEmpty { return }
    _ranges._insert(contentsOf: range)
  }
  public mutating func remove(contentsOf range: Range<Bound>) {
    if range.isEmpty { return }
    _ranges._remove(contentsOf: range)
  }
}
extension RangeSet: Equatable {
  public static func == (left: Self, right: Self) -> Bool {
    left._ranges == right._ranges
  }
}
extension RangeSet: Hashable where Bound: Hashable {
  public func hash(into hasher: inout Hasher) {
    hasher.combine(self._ranges)
  }
}
extension RangeSet: Sendable where Bound: Sendable {}

// MARK: - Collection APIs
extension RangeSet {
  @inlinable
  public init<S: Sequence, C: Collection>(
    _ indices: S, within collection: C
  ) where S.Element == C.Index, C.Index == Bound {
    self.init()
    for i in indices {
      self.insert(i, within: collection)
    }
  }
  @discardableResult
  public mutating func insert<C: Collection>(
    _ index: Bound, within collection: C
  ) -> Bool where C.Index == Bound {
    _ranges._insert(contentsOf: index ..< collection.index(after: index))
  }
  public mutating func remove<C: Collection>(
    _ index: Bound, within collection: C
  ) where C.Index == Bound {
    remove(contentsOf: index ..< collection.index(after: index))
  }
  @usableFromInline
  internal func _inverted<C: Collection>(
    within collection: C
  ) -> RangeSet where C: Collection, C.Index == Bound {
    return RangeSet(_ranges: _ranges._gaps(
      boundedBy: collection.startIndex ..< collection.endIndex))
  }
}

// MARK: - SetAlgebra

// These methods only depend on the ranges that comprise the range set, so
// we can provide them even when we can't provide `SetAlgebra` conformance.
extension RangeSet {
  public mutating func formUnion(_ other: __owned RangeSet<Bound>) {
    self = self.union(other)
  }
  public mutating func formIntersection(_ other: RangeSet<Bound>) {
    self = self.intersection(other)
  }
  public mutating func formSymmetricDifference(
    _ other: __owned RangeSet<Bound>
  ) {
    self = self.symmetricDifference(other)
  }
  public mutating func subtract(_ other: RangeSet<Bound>) {
    for range in other._ranges {
      remove(contentsOf: range)
    }
  }
  public __consuming func union(
    _ other: __owned RangeSet<Bound>
  ) -> RangeSet<Bound> {
    return RangeSet(_ranges: _ranges._union(other._ranges))
  }
  public __consuming func intersection(
    _ other: RangeSet<Bound>
  ) -> RangeSet<Bound> {
    return RangeSet(_ranges: _ranges._intersection(other._ranges))
  }
  public __consuming func symmetricDifference(
    _ other: __owned RangeSet<Bound>
  ) -> RangeSet<Bound> {
    return union(other).subtracting(intersection(other))
  }
  public __consuming func subtracting(
    _ other: RangeSet<Bound>
  ) -> RangeSet<Bound> {
    var result = self
    result.subtract(other)
    return result
  }
  public func isSubset(of other: RangeSet<Bound>) -> Bool {
    var remaining = other.ranges[...]
    for range in ranges {
      guard let containingIdx = remaining.firstIndex(where: {
        $0.contains(range.lowerBound)
      }) else {
        return false
      }

      if remaining[containingIdx].upperBound < range.upperBound {
        return false
      }

      remaining = other.ranges[containingIdx...]
    }
    return true
  }
  public func isSuperset(of other: RangeSet<Bound>) -> Bool {
    other.isSubset(of: self)
  }
  public func isStrictSubset(of other: RangeSet<Bound>) -> Bool {
    self != other && isSubset(of: other)
  }
  public func isStrictSuperset(of other: RangeSet<Bound>) -> Bool {
    other.isStrictSubset(of: self)
  }
  public func isDisjoint(_ other: RangeSet<Bound>) -> Bool {
    self.intersection(other).isEmpty
  }
}
extension RangeSet: CustomStringConvertible {
  public var description: String {
    return _ranges.description
  }
}

extension RangeSet {
  public struct Ranges {
    internal var _storage: ContiguousArray<Range<Bound>>

    @usableFromInline
    internal init() {
      _storage = []
    }
    
    @usableFromInline
    internal init(_range: Range<Bound>) {
      _storage = [_range]
    }
    
    @usableFromInline
    internal init(_ranges: [Range<Bound>]) {
      _storage = ContiguousArray(_ranges)
    }

    @usableFromInline
    internal init(_unorderedRanges: [Range<Bound>]) {
      _storage = ContiguousArray(_unorderedRanges)
      _storage.sort {
        $0.lowerBound < $1.lowerBound
      }
      
      // Find the index of the first non-empty range. If all ranges are empty,
      // the result is empty.
      guard let firstNonEmpty = _storage.firstIndex(where: { $0.isEmpty == false }) else {
        _storage = []
        return
      }
      
      // Swap that non-empty range to be first. (This and the swap in the loop
      // might be no-ops, if no empty or overlapping ranges have been found.)
      _storage.swapAt(0, firstNonEmpty)
      
      // That single range is now a valid range set, so we set up three sections 
      // of the storage array:
      //
      //    1: a processed, valid range set (0...lastValid)
      //    2: ranges to discard (lastValid + 1 ..< current)
      //    3: unprocessed ranges (current ..< _storage.count)
      //
      // Section 2 is made up of ranges that are either empty or that overlap
      // with the ranges in section 1. By waiting to remove these ranges until
      // we've processed the entire array, we avoid needing to constantly
      // reshuffle the elements during processing.
      var lastValid = 0
      var current = firstNonEmpty + 1
      
      while current < _storage.count {
        defer { current += 1 }
        
        // Skip over empty ranges.
        if _storage[current].isEmpty { continue }
        
        // If the last valid range overlaps with the current range, extend the
        // last valid range to cover the current.
        if _storage[lastValid].upperBound >= _storage[current].lowerBound {
          let newUpper = Swift.max(
            _storage[lastValid].upperBound,
            _storage[current].upperBound)
          _storage[lastValid] = Range(
            uncheckedBounds: (_storage[lastValid].lowerBound, newUpper))
        } else {
          // Otherwise, this is a valid new range to add to the range set: 
          // swap it into place at the end of the valid section.
          lastValid += 1
          _storage.swapAt(current, lastValid)
        }
      }
      
      // Now that we've processed the whole array, remove anything left after
      // the valid section.
      _storage.removeSubrange((lastValid + 1) ..< _storage.count)
    }
  }
}
extension RangeSet.Ranges {
  @usableFromInline
  internal func _contains(_ bound: Bound) -> Bool {
    let i = _storage._partitioningIndex { $0.upperBound > bound }
    return i == _storage.endIndex ? false : _storage[i].lowerBound <= bound
  }
  @usableFromInline
  internal func _indicesOfRange(
    _ range: Range<Bound>,
    in subranges: ContiguousArray<Range<Bound>>,
    includeAdjacent: Bool = true
  ) -> Range<Int> {
    guard subranges.count > 1 else {
      if subranges.isEmpty {
        return 0 ..< 0
      } else {
        let subrange = subranges[0]
        if range.upperBound < subrange.lowerBound {
          return 0 ..< 0
        } else if range.lowerBound > subrange.upperBound {
          return 1 ..< 1
        } else {
          return 0 ..< 1
        }
      }
    }

    // The beginning index for the position of `range` is the first range
    // with an upper bound larger than `range`'s lower bound. The range
    // at this position may or may not overlap `range`.
    let beginningIndex = subranges._partitioningIndex {
      if includeAdjacent {
        $0.upperBound >= range.lowerBound
      } else {
        $0.upperBound > range.lowerBound
      }
    }
    
    // The ending index for `range` is the first range with a lower bound
    // greater than `range`'s upper bound. If this is the same as
    // `beginningIndex`, than `range` doesn't overlap any of the existing
    // ranges. If this is `ranges.endIndex`, then `range` overlaps the
    // rest of the ranges. Otherwise, `range` overlaps one or
    // more ranges in the set.
    let endingIndex = subranges[beginningIndex...]._partitioningIndex {
      if includeAdjacent {
        $0.lowerBound > range.upperBound
      } else {
        $0.lowerBound >= range.upperBound
      }
    }
    
    return beginningIndex ..< endingIndex
  }

  // Insert a non-empty range into the storage
  @usableFromInline
  @discardableResult
  internal mutating func _insert(contentsOf range: Range<Bound>) -> Bool {
    let indices = _indicesOfRange(range, in: _storage)
    if indices.isEmpty {
      _storage.insert(range, at: indices.lowerBound)
      return true
    } else {
      let lower = Swift.min(
        _storage[indices.lowerBound].lowerBound, range.lowerBound)
      let upper = Swift.max(
        _storage[indices.upperBound - 1].upperBound, range.upperBound)
      let newRange = lower ..< upper
      if indices.count == 1 && newRange == _storage[indices.lowerBound] {
        return false
      }
      _storage.replaceSubrange(indices, with: CollectionOfOne(newRange))
      return true
    }
  }

  // Remove a non-empty range from the storage
  @usableFromInline
  internal mutating func _remove(contentsOf range: Range<Bound>) {
    let indices = _indicesOfRange(range, in: _storage, includeAdjacent: false)
    guard !indices.isEmpty else {
      return
    }
    
    let overlapsLowerBound =
      range.lowerBound > _storage[indices.lowerBound].lowerBound
    let overlapsUpperBound =
      range.upperBound < _storage[indices.upperBound - 1].upperBound

    switch (overlapsLowerBound, overlapsUpperBound) {
    case (false, false):
      _storage.removeSubrange(indices)
    case (false, true):
      let newRange =
        range.upperBound..<_storage[indices.upperBound - 1].upperBound
      _storage.replaceSubrange(indices, with: CollectionOfOne(newRange))
    case (true, false):
      let newRange =
        _storage[indices.lowerBound].lowerBound ..< range.lowerBound
      _storage.replaceSubrange(indices, with: CollectionOfOne(newRange))
    case (true, true):
      _storage.replaceSubrange(indices, with: _Pair(
        _storage[indices.lowerBound].lowerBound..<range.lowerBound,
        range.upperBound..<_storage[indices.upperBound - 1].upperBound
      ))
    }
  }
  @usableFromInline
  internal func _gaps(boundedBy bounds: Range<Bound>) -> Self {
    let indices = _indicesOfRange(bounds, in: _storage)
    guard !indices.isEmpty else {
      return Self(_range: bounds)
    }
    
    var result: [Range<Bound>] = []
    var low = bounds.lowerBound
    for range in _storage[indices] {
      let gapRange = low ..< range.lowerBound
      if !gapRange.isEmpty {
        result.append(gapRange)
      }
      low = range.upperBound
    }
    let finalRange = low ..< bounds.upperBound
    if !finalRange.isEmpty {
      result.append(finalRange)
    }
    let resultVal = Self(_ranges: result)
    return resultVal
  }

  @usableFromInline
  internal func _intersection(_ other: Self) -> Self {
    let left = self._storage
    let right = other._storage
    var otherRangeIndex = 0
    var result: [Range<Bound>] = []
    
    // Considering these two range sets:
    //
    //     self = [0..<5, 9..<14]
    //     other = [1..<3, 4..<6, 8..<12]
    //
    // `self.intersection(other)` looks like this, where x's cover the
    // ranges in `self`, y's cover the ranges in `other`, and z's cover the
    // resulting ranges:
    //
    //   0   1   2   3   4   5   6   7   8   9  10  11  12  13  14  15
    //   xxxxxxxxxxxxxxxxxxx__               xxxxxxxxxxxxxxxxxxx__
    //       yyyyyyy__   yyyyyyy__       yyyyyyyyyyyyyyy__
    //       zzzzzzz__   zzz__               zzzzzzzzzzz__
    //
    // The same, but for `other.intersection(self)`:
    //
    //   0   1   2   3   4   5   6   7   8   9  10  11  12  13  14  15
    //       xxxxxxx__   xxxxxxx__       xxxxxxxxxxxxxxx__
    //   yyyyyyyyyyyyyyyyyyy__               yyyyyyyyyyyyyyyyyyy__
    //       zzzzzzz__   zzz__               zzzzzzzzzzz__
    
    for currentRange in left {
      // Search forward in `right` until finding either an overlapping
      // range or one that is strictly higher than this range.
      while otherRangeIndex < right.endIndex &&
        right[otherRangeIndex].upperBound <= currentRange.lowerBound
      {
        otherRangeIndex += 1
      }
      
      // For each range in `right` that overlaps with the current range
      // in `left`, append the intersection to the result.
      while otherRangeIndex < right.endIndex &&
        right[otherRangeIndex].lowerBound < currentRange.upperBound
      {
        let overlap = right[otherRangeIndex].clamped(to: currentRange)
        result.append(overlap)
        
        // If the range in `right` continues past the current range in
        // `self`, it could overlap the next range in `self`, so break
        // out of examining the current range.
        guard
          currentRange.upperBound > right[otherRangeIndex].upperBound
        else {
          break
        }
        otherRangeIndex += 1
      }
    }
    
    return Self(_ranges: result)
  }
  
  @usableFromInline
  internal func _union(_ other: Self) -> Self {
    // Empty cases
    if other.isEmpty {
      return self
    } else if self.isEmpty {
      return other
    }
    
    // Instead of naively inserting the ranges of `other` into `self`,
    // which can cause reshuffling with every insertion, this approach
    // uses the guarantees that each array of ranges is non-overlapping and in
    // increasing order to directly derive the union.
    //
    // Each range in the resulting range set is found by:
    //
    //    1. Finding the current lowest bound of the two range sets.
    //    2. Searching for the first upper bound that is outside the merged
    //       boundaries of the two range sets.
    
    // Use temporaries so that we can swap a/b, to simplify the logic below
    var a = self._storage
    var b = other._storage
    var aIndex = a.startIndex
    var bIndex = b.startIndex
    
    var result: [Range<Bound>] = []
    while aIndex < a.endIndex, bIndex < b.endIndex {
      // Make sure that `a` is the source of the lower bound and `b` is the
      // potential source for the upper bound.
      if b[bIndex].lowerBound < a[aIndex].lowerBound {
        swap(&a, &b)
        swap(&aIndex, &bIndex)
      }
      
      var candidateRange = a[aIndex]
      aIndex += 1
      
      // Look for the correct upper bound, which is the first upper bound that
      // isn't contained in the next range of the "other" ranges array.
      while bIndex < b.endIndex, candidateRange.upperBound >= b[bIndex].lowerBound {
        if candidateRange.upperBound >= b[bIndex].upperBound {
          // The range `b[bIndex]` is entirely contained by `candidateRange`,
          // so we need to advance and look at the next range in `b`.
          bIndex += 1
        } else {
          // The range `b[bIndex]` extends past `candidateRange`, so:
          //
          //   1. We grow `candidateRange` to the upper bound of `b[bIndex]`
          //   2. We swap the two range arrays, so that we're looking for the
          //      new upper bound in the other array.
          candidateRange = candidateRange.lowerBound ..< b[bIndex].upperBound
          bIndex += 1
          swap(&a, &b)
          swap(&aIndex, &bIndex)
        }
      }
      
      result.append(candidateRange)
    }
    
    // Collect any remaining ranges without needing to merge.
    if aIndex < a.endIndex {
      result.append(contentsOf: a[aIndex...])
    } else if bIndex < b.endIndex {
      result.append(contentsOf: b[bIndex...])
    }

    return Self(_ranges: result)
  }
}
extension RangeSet.Ranges: Sequence {
  public typealias Element = Range<Bound>
  public typealias Iterator = IndexingIterator<Self>
}
extension RangeSet.Ranges: Collection {
  public typealias Index = Int
  public typealias Indices = Range<Index>
  public typealias SubSequence = Slice<Self>
  
  public var startIndex: Index {
    0
  }
  
  public var endIndex: Index {
    _storage.count
  }
  
  public var count: Int {
    self.endIndex
  }

  public subscript(i: Index) -> Element {
    _storage[i]
  }
}
extension RangeSet.Ranges: RandomAccessCollection {}
extension RangeSet.Ranges: Equatable {
  public static func == (left: Self, right: Self) -> Bool {
    left._storage == right._storage
  }
}
extension RangeSet.Ranges: Hashable where Bound: Hashable {
  public func hash(into hasher: inout Hasher) {
    hasher.combine(_storage)
  }
}
extension RangeSet.Ranges: Sendable where Bound: Sendable {}
extension RangeSet.Ranges: CustomStringConvertible {
  public var description: String {
    "[" + map { String(reflecting: $0) }.joined(separator: ", ") + "]"
  }
}
internal struct _Pair<Element>: RandomAccessCollection {
  internal var pair: (first: Element, second: Element)
  
  internal init(_ first: Element, _ second: Element) {
    self.pair = (first, second)
  }
  
  internal var startIndex: Int { 0 }
  internal var endIndex: Int { 2 }
  
  internal subscript(position: Int) -> Element {
    get {
      switch position {
      case 0: return pair.first
      case 1: return pair.second
      default: preconditionFailure("Index is out of range")
      }
    }
  }
}

public struct DiscontiguousSlice<Base: Collection> {
  internal var _base: Base
  public let subranges: RangeSet<Base.Index>
  public var base: Base {
    return _base
  }

  @usableFromInline
  internal init(_base: Base, subranges: RangeSet<Base.Index>) {
    self._base = _base
    self.subranges = subranges
  }
}
extension DiscontiguousSlice: Sendable
where Base: Sendable, Base.Index: Sendable {}
extension DiscontiguousSlice: Equatable where Base.Element: Equatable {
  public static func ==(lhs: Self, rhs: Self) -> Bool {
    lhs.elementsEqual(rhs)
  }
}
extension DiscontiguousSlice: Hashable where Base.Element: Hashable {
  public func hash(into hasher: inout Hasher) {
    hasher.combine(count) // delimiter; do not remove
    for element in self {
      hasher.combine(element)
    }
  }
}
extension DiscontiguousSlice: CustomStringConvertible {
  public var description: String {
    "[" + map { String(reflecting: $0) }.joined(separator: ", ") + "]"
  }
}
extension DiscontiguousSlice {
  public struct Index {
    internal let _rangeOffset: Int
    public let base: Base.Index

    internal init(_rangeOffset: Int, base: Base.Index) {
      self._rangeOffset = _rangeOffset
      self.base = base
    }
  }
}
extension DiscontiguousSlice.Index: Equatable {
  public static func == (left: Self, right: Self) -> Bool {
    left.base == right.base
  }
}
extension DiscontiguousSlice.Index: Hashable where Base.Index: Hashable {
  public func hash(into hasher: inout Hasher) {
    hasher.combine(base)
  }
}
extension DiscontiguousSlice.Index: Comparable {
  public static func < (left: Self, right: Self) -> Bool {
    left.base < right.base
  }
}
extension DiscontiguousSlice.Index: CustomStringConvertible {
  public var description: String {
    "<base: \(String(reflecting: base)), rangeOffset: \(_rangeOffset)>"
  }
}
extension DiscontiguousSlice.Index: Sendable where Base.Index: Sendable {}
extension DiscontiguousSlice: Sequence {
  public typealias Element = Base.Element
  public typealias Iterator = IndexingIterator<Self>

  public func _customContainsEquatableElement(_ element: Element) -> Bool? {
    _customIndexOfEquatableElement(element).map { $0 != nil }
  }

  public __consuming func _copyToContiguousArray() -> ContiguousArray<Element> {
    var result: ContiguousArray<Element> = []
    for range in subranges.ranges {
      result.append(contentsOf: base[range])
    }
    return result
  }
}
extension DiscontiguousSlice: Collection {
  public typealias SubSequence = Self
  public typealias Indices = DefaultIndices<Self>
  
  public var startIndex: Index {
    subranges.isEmpty
      ? endIndex
      : Index(_rangeOffset: 0, base: subranges.ranges[0].lowerBound)
  }
  
  public var endIndex: Index {
    Index(_rangeOffset: subranges.ranges.endIndex, base: _base.endIndex)
  }
  
  public var count: Int {
    var c = 0
    for range in subranges.ranges {
      c += base[range].count
    }
    return c
  }

  public var isEmpty: Bool {
    subranges.isEmpty
  }

  public func distance(from start: Index, to end: Index) -> Int {
    let ranges = subranges.ranges[start._rangeOffset ... end._rangeOffset]
    guard ranges.count > 1 else {
      return _base[ranges[0]].distance(from: start.base, to: end.base)
    }
    let firstRange = ranges.first!
    let lastRange = ranges.last!
    let head = _base[firstRange].distance(
      from: start.base, to: firstRange.upperBound)
    let tail = _base[lastRange].distance(
      from: lastRange.lowerBound, to: end.base)
    let middle = ranges[1 ..< (ranges.endIndex - 1)].reduce(0) {
      $0 + _base[$1].count
    }
    return head + middle + tail
  }
  
  public func index(after i: Index) -> Index {
    // Note: index validation performed by the underlying collections only
    let currentRange = subranges.ranges[i._rangeOffset]
    let nextIndex = _base[currentRange].index(after: i.base)
    if nextIndex < currentRange.upperBound {
      return Index(_rangeOffset: i._rangeOffset, base: nextIndex)
    }
    
    let nextOffset = i._rangeOffset + 1
    guard nextOffset < subranges.ranges.endIndex else {
      return endIndex
    }

    return Index(
      _rangeOffset: nextOffset, base: subranges.ranges[nextOffset].lowerBound)
  }

  public subscript(i: Index) -> Base.Element {
    // Note: index validation performed by the base collection only
    _base[subranges.ranges[i._rangeOffset]][i.base]
  }
  
  public subscript(bounds: Range<Index>) -> DiscontiguousSlice<Base> {
    let baseBounds = bounds.lowerBound.base ..< bounds.upperBound.base
    let baseSlice = base[baseBounds]
    let baseAdjustedBounds = baseSlice.startIndex ..< baseSlice.endIndex
    let subset = subranges.intersection(RangeSet(baseAdjustedBounds))
    return DiscontiguousSlice<Base>(_base: base, subranges: subset)
  }

  @usableFromInline
  internal func _index(of baseIndex: Base.Index) -> Index? {
    let rangeOffset = subranges.ranges
      ._partitioningIndex { $0.upperBound >= baseIndex }
    let subrange = subranges.ranges[rangeOffset]
    guard subrange.contains(baseIndex) else {
      return nil
    }
    return Index(_rangeOffset: rangeOffset, base: baseIndex)
  }

  public func _customIndexOfEquatableElement(_ element: Element) -> Index?? {
    var definite = true
    for (i, range) in subranges.ranges.enumerated() {
      guard let baseResult = _base[range]
        ._customIndexOfEquatableElement(element) else {
        definite = false
        continue
      }
      guard let baseIndex = baseResult else {
        continue
      }
      return Index(_rangeOffset: i, base: baseIndex)
    }
    if definite {
      return .some(nil)
    } else {
      return nil
    }
  }

  public func _customLastIndexOfEquatableElement(
    _ element: Element
  ) -> Index?? {
    var definite = true
    for (i, range) in subranges.ranges.enumerated().reversed() {
      guard let baseResult = _base[range]
        ._customLastIndexOfEquatableElement(element) else {
        definite = false
        continue
      }
      guard let baseIndex = baseResult else {
        continue
      }
      return Index(_rangeOffset: i, base: baseIndex)
    }
    if definite {
      return .some(nil)
    } else {
      return nil
    }
  }

  public func _failEarlyRangeCheck(
    _ index: Index, bounds: Range<Index>
  ) {
    let baseBounds = bounds.lowerBound.base ..< bounds.upperBound.base
    let offsetBounds = bounds.lowerBound._rangeOffset ..<
      bounds.upperBound._rangeOffset
    _base._failEarlyRangeCheck(index.base, bounds: baseBounds)
    precondition(offsetBounds.contains(index._rangeOffset))
    if index._rangeOffset == endIndex._rangeOffset {
      precondition(index.base == _base.endIndex)
    } else {
      precondition(subranges.ranges[index._rangeOffset].contains(index.base))
    }
  }

  public func _failEarlyRangeCheck(_ index: Index, bounds: ClosedRange<Index>) {
    let baseBounds = bounds.lowerBound.base ... bounds.upperBound.base
    let offsetBounds = bounds.lowerBound._rangeOffset ...
      bounds.upperBound._rangeOffset
    _base._failEarlyRangeCheck(index.base, bounds: baseBounds)
    precondition(offsetBounds.contains(index._rangeOffset))
    if index._rangeOffset == endIndex._rangeOffset {
      precondition(index.base == _base.endIndex)
    } else {
      precondition(subranges.ranges[index._rangeOffset].contains(index.base))
    }
  }

  public func _failEarlyRangeCheck(_ range: Range<Index>, bounds: Range<Index>) {
    let baseBounds = bounds.lowerBound.base ..< bounds.upperBound.base
    let baseRange = range.lowerBound.base ..< range.upperBound.base
    let offsetBounds = bounds.lowerBound._rangeOffset ..<
      bounds.upperBound._rangeOffset
    let offsetRange = range.lowerBound._rangeOffset ..<
      range.upperBound._rangeOffset

    _base._failEarlyRangeCheck(baseRange, bounds: baseBounds)
    precondition(offsetBounds.contains(offsetRange.lowerBound))
    precondition(offsetRange.upperBound <= offsetBounds.upperBound)

    if offsetRange.lowerBound == endIndex._rangeOffset {
      precondition(baseRange.lowerBound == _base.endIndex)
    } else {
      precondition(
        subranges.ranges[offsetRange.lowerBound].contains(baseRange.lowerBound))
    }

    if offsetRange.upperBound == endIndex._rangeOffset {
      precondition(baseRange.upperBound == _base.endIndex)
    } else {
      precondition(
        subranges.ranges[offsetRange.upperBound].contains(baseRange.upperBound))
    }
  }
}
extension DiscontiguousSlice: BidirectionalCollection
  where Base: BidirectionalCollection
{
  public func index(before i: Index) -> Index {
    precondition(i > startIndex, "Can't move index before startIndex")

    if i.base == base.endIndex ||
      i.base == subranges.ranges[i._rangeOffset].lowerBound {
      // Go to next subrange
      let nextOffset = i._rangeOffset - 1
      let nextRange = subranges.ranges[nextOffset]
      let nextBase = base[nextRange].index(before: nextRange.upperBound)
      return Index(_rangeOffset: nextOffset, base: nextBase)
    } else {
      // Move within current subrange
      let currentRange = subranges.ranges[i._rangeOffset]
      let nextBase = base[currentRange].index(before: i.base)
      return Index(_rangeOffset: i._rangeOffset, base: nextBase)
    }
  }
}
extension DiscontiguousSlice where Base: MutableCollection {
  public subscript(i: Index) -> Base.Element {
    get {
      _base[subranges.ranges[i._rangeOffset]][i.base]
    }
    set {
      _base[subranges.ranges[i._rangeOffset]][i.base] = newValue
    }
  }
}

// MARK: Accessing DiscontiguousSlices

extension Collection {
  public subscript(subranges: RangeSet<Index>) -> DiscontiguousSlice<Self> {
    DiscontiguousSlice(_base: self, subranges: subranges)
  }
}

extension Collection {
  public func removingSubranges(
    _ subranges: RangeSet<Index>
  ) -> DiscontiguousSlice<Self> {
    let inversion = subranges._inverted(within: self)
    return self[inversion]
  }
}

extension MutableCollection {
  /// Not Swift's source: that moves the elements in place, this takes them out and puts them back in order.
  @discardableResult
  public mutating func moveSubranges(_ subranges: RangeSet<Index>, to insertionPoint: Index) -> Range<Index> {
    var parts: [[Element]] = [[], [], []], bounds = [startIndex], place = startIndex
    for index in indices { parts[subranges.contains(index) ? 1 : index < insertionPoint ? 0 : 2].append(self[index]) }
    for part in parts {
      for element in part {
        self[place] = element
        formIndex(after: &place)
      }
      bounds.append(place)
    }
    return bounds[1]..<bounds[2]
  }
}
