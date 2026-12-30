//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift Metrics API open source project
//
// Copyright (c) 2021 Apple Inc. and the Swift Metrics API project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See CONTRIBUTORS.txt for the list of Swift Metrics API project authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//
//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift Cluster Membership open source project
//
// Copyright (c) 2020 Apple Inc. and the Swift Cluster Membership project authors
// Licensed under Apache License v2.0
//
// See LICENSE.txt for license information
// See CONTRIBUTORS.md for the list of Swift Cluster Membership project authors
//
// SPDX-License-Identifier: Apache-2.0
//
//===----------------------------------------------------------------------===//

import CoreMetrics
import Metrics

#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif

/// A metrics factory which records all reported values in memory and lets you inspect them programmatically.
///
/// Use this in tests to assert that a piece of code reports the metrics you expect — the various
/// `expect*` helpers retrieve a typed handler so you can check its recorded values.
///
/// To observe metric activity as it happens (in examples, demos, or local debugging), use
/// ``StreamMetricsFactory`` instead, optionally combined with this type via `MultiplexMetricsHandler`.
///
/// Created handlers store all reported values until they are explicitly destroyed via the corresponding
/// `destroy*` method, or cleared in bulk via ``reset()``.
public final class TestMetrics: MetricsFactory {
    private let lock = Lock()

    public typealias Label = String
    public typealias Dimensions = String

    public struct FullKey: Sendable {
        let label: Label
        let dimensions: [(String, String)]
    }

    private var _counters = [FullKey: TestCounter]()
    private var _meters = [FullKey: TestMeter]()
    private var _recorders = [FullKey: TestRecorder]()
    private var _timers = [FullKey: TestTimer]()

    public init() {
        // nothing to do
    }

    /// Reset method to destroy all created ``TestCounter``, ``TestMeter``, ``TestRecorder`` and ``TestTimer``.
    /// Invoke this method in between test runs to verify that Counters are created as needed.
    /// Destroying an old metric after a reset leaves any new metric with the same label and dimensions intact.
    public func reset() {
        self.lock.withLock {
            self._counters = [:]
            self._recorders = [:]
            self._meters = [:]
            self._timers = [:]
        }
    }

    public func makeCounter(label: String, dimensions: [(String, String)]) -> CounterHandler {
        self.lock.withLock { () -> CounterHandler in
            if let existing = self._counters[.init(label: label, dimensions: dimensions)] {
                return existing
            }
            let item = TestCounter(label: label, dimensions: dimensions)
            self._counters[.init(label: label, dimensions: dimensions)] = item
            return item
        }
    }

    public func makeMeter(label: String, dimensions: [(String, String)]) -> MeterHandler {
        self.lock.withLock { () -> MeterHandler in
            if let existing = self._meters[.init(label: label, dimensions: dimensions)] {
                return existing
            }
            let item = TestMeter(label: label, dimensions: dimensions)
            self._meters[.init(label: label, dimensions: dimensions)] = item
            return item
        }
    }

    public func makeRecorder(label: String, dimensions: [(String, String)], aggregate: Bool) -> RecorderHandler {
        self.lock.withLock { () -> RecorderHandler in
            if let existing = self._recorders[.init(label: label, dimensions: dimensions)] {
                return existing
            }
            let item = TestRecorder(label: label, dimensions: dimensions, aggregate: aggregate)
            self._recorders[.init(label: label, dimensions: dimensions)] = item
            return item
        }
    }

    public func makeTimer(label: String, dimensions: [(String, String)]) -> TimerHandler {
        self.lock.withLock { () -> TimerHandler in
            if let existing = self._timers[.init(label: label, dimensions: dimensions)] {
                return existing
            }
            let item = TestTimer(label: label, dimensions: dimensions)
            self._timers[.init(label: label, dimensions: dimensions)] = item
            return item
        }
    }

    public func destroyCounter(_ handler: CounterHandler) {
        if let testCounter = handler as? TestCounter {
            self.lock.withLockVoid {
                self._counters.removeIfCurrent(testCounter)
            }
        }
    }

    public func destroyMeter(_ handler: MeterHandler) {
        if let testMeter = handler as? TestMeter {
            self.lock.withLockVoid { () in
                self._meters.removeIfCurrent(testMeter)
            }
        }
    }

    public func destroyRecorder(_ handler: RecorderHandler) {
        if let testRecorder = handler as? TestRecorder {
            self.lock.withLockVoid {
                self._recorders.removeIfCurrent(testRecorder)
            }
        }
    }

    public func destroyTimer(_ handler: TimerHandler) {
        if let testTimer = handler as? TestTimer {
            self.lock.withLockVoid {
                self._timers.removeIfCurrent(testTimer)
            }
        }
    }
}

extension Dictionary where Key == TestMetrics.FullKey, Value: TestMetric & AnyObject {
    fileprivate mutating func removeIfCurrent(_ metric: Value) {
        if let index = self.index(forKey: metric.key), self[index].value === metric {
            self.remove(at: index)
        }
    }
}

extension TestMetrics.FullKey: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(self.label)
        for (name, value) in Self.sortedDimensions(self.dimensions) {
            hasher.combine(name)
            hasher.combine(value)
        }
    }

    public static func == (lhs: TestMetrics.FullKey, rhs: TestMetrics.FullKey) -> Bool {
        lhs.label == rhs.label
            && Self.sortedDimensions(lhs.dimensions).elementsEqual(Self.sortedDimensions(rhs.dimensions)) {
                $0.0 == $1.0 && $0.1 == $1.1
            }
    }

    private static func sortedDimensions(_ dimensions: [(String, String)]) -> [(String, String)] {
        dimensions.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
    }
}

// MARK: - Assertions

extension TestMetrics {
    // MARK: - Counter

    public func expectCounter(_ metric: Counter) throws -> TestCounter {
        guard let counter = metric._handler as? TestCounter else {
            throw TestMetricsError.illegalMetricType(metric: metric._handler, expected: "\(TestCounter.self)")
        }
        return counter
    }

    public func expectCounter(_ label: String, _ dimensions: [(String, String)] = []) throws -> TestCounter {
        let maybeItem = self.lock.withLock {
            self._counters[.init(label: label, dimensions: dimensions)]
        }
        guard let testCounter = maybeItem else {
            throw TestMetricsError.missingMetric(label: label, dimensions: dimensions)
        }
        return testCounter
    }

    /// All the counters which have been created and not destroyed
    public var counters: [TestCounter] {
        let counters = self.lock.withLock {
            self._counters
        }
        return Array(counters.values)
    }

    /// All counters with the given label, regardless of their dimensions.
    ///
    /// Useful when a metric is emitted with varying dimension sets and you only care about the label.
    public func counters(label: String) -> [TestCounter] {
        self.lock.withLock { self._counters }.values.filter { $0.label == label }
    }

    /// All counters with the given label whose dimensions include every specified key-value pair.
    ///
    /// Counters that carry additional dimensions beyond those requested are still returned; pass an empty
    /// array to retrieve all counters for a label regardless of dimensions.
    public func counters(label: String, dimensions: [(String, String)]) -> [TestCounter] {
        self.counters(label: label).filter { counter in
            dimensions.allSatisfy { req in
                counter.dimensions.contains { $0.0 == req.0 && $0.1 == req.1 }
            }
        }
    }

    /// The sum of `totalValue` across all counters with the given label.
    ///
    /// Equivalent to `counters(label:).map(\.totalValue).reduce(0, +)`.
    public func counterTotal(label: String) -> Int64 {
        self.counters(label: label).map(\.totalValue).reduce(0, +)
    }

    /// The sum of `totalValue` across all counters with the given label
    /// whose dimensions include every specified key-value pair.
    ///
    /// Equivalent to `counters(label:dimensions:).map(\.totalValue).reduce(0, +)`.
    public func counterTotal(label: String, dimensions: [(String, String)]) -> Int64 {
        self.counters(label: label, dimensions: dimensions).map(\.totalValue).reduce(0, +)
    }

    // MARK: - Gauge

    public func expectGauge(_ metric: Gauge) throws -> TestRecorder {
        try self.expectRecorder(metric)
    }

    public func expectGauge(_ label: String, _ dimensions: [(String, String)] = []) throws -> TestRecorder {
        try self.expectRecorder(label, dimensions)
    }

    // MARK: - Meter

    public func expectMeter(_ metric: Meter) throws -> TestMeter {
        guard let meter = metric._handler as? TestMeter else {
            throw TestMetricsError.illegalMetricType(metric: metric._handler, expected: "\(TestMeter.self)")
        }
        return meter
    }

    public func expectMeter(_ label: String, _ dimensions: [(String, String)] = []) throws -> TestMeter {
        let maybeItem = self.lock.withLock {
            self._meters[.init(label: label, dimensions: dimensions)]
        }
        guard let testMeter = maybeItem else {
            throw TestMetricsError.missingMetric(label: label, dimensions: dimensions)
        }
        return testMeter
    }

    /// All the meters which have been created and not destroyed
    public var meters: [TestMeter] {
        let meters = self.lock.withLock {
            self._meters
        }
        return Array(meters.values)
    }

    /// All meters with the given label, regardless of their dimensions.
    public func meters(label: String) -> [TestMeter] {
        self.lock.withLock { self._meters }.values.filter { $0.label == label }
    }

    /// All meters with the given label whose dimensions include every specified key-value pair.
    ///
    /// Meters that carry additional dimensions beyond those requested are still returned.
    public func meters(label: String, dimensions: [(String, String)]) -> [TestMeter] {
        self.meters(label: label).filter { meter in
            dimensions.allSatisfy { req in
                meter.dimensions.contains { $0.0 == req.0 && $0.1 == req.1 }
            }
        }
    }

    // MARK: - Recorder

    public func expectRecorder(_ metric: Recorder) throws -> TestRecorder {
        guard let recorder = metric._handler as? TestRecorder else {
            throw TestMetricsError.illegalMetricType(metric: metric._handler, expected: "\(TestRecorder.self)")
        }
        return recorder
    }

    public func expectRecorder(_ label: String, _ dimensions: [(String, String)] = []) throws -> TestRecorder {
        let maybeItem = self.lock.withLock {
            self._recorders[.init(label: label, dimensions: dimensions)]
        }
        guard let testRecorder = maybeItem else {
            throw TestMetricsError.missingMetric(label: label, dimensions: dimensions)
        }
        return testRecorder
    }

    /// All the recorders which have been created and not destroyed
    public var recorders: [TestRecorder] {
        let recorders = self.lock.withLock {
            self._recorders
        }
        return Array(recorders.values)
    }

    /// All recorders with the given label, regardless of their dimensions.
    public func recorders(label: String) -> [TestRecorder] {
        self.lock.withLock { self._recorders }.values.filter { $0.label == label }
    }

    /// All recorders with the given label whose dimensions include every specified key-value pair.
    ///
    /// Recorders that carry additional dimensions beyond those requested are still returned.
    public func recorders(label: String, dimensions: [(String, String)]) -> [TestRecorder] {
        self.recorders(label: label).filter { recorder in
            dimensions.allSatisfy { req in
                recorder.dimensions.contains { $0.0 == req.0 && $0.1 == req.1 }
            }
        }
    }

    // MARK: - Timer

    public func expectTimer(_ metric: CoreMetrics.Timer) throws -> TestTimer {
        guard let timer = metric._handler as? TestTimer else {
            throw TestMetricsError.illegalMetricType(metric: metric._handler, expected: "\(TestTimer.self)")
        }
        return timer
    }

    public func expectTimer(_ label: String, _ dimensions: [(String, String)] = []) throws -> TestTimer {
        let maybeItem = self.lock.withLock {
            self._timers[.init(label: label, dimensions: dimensions)]
        }
        guard let testTimer = maybeItem else {
            throw TestMetricsError.missingMetric(label: label, dimensions: dimensions)
        }
        return testTimer
    }

    /// All the timers which have been created and not destroyed
    public var timers: [TestTimer] {
        let timers = self.lock.withLock {
            self._timers
        }
        return Array(timers.values)
    }

    /// All timers with the given label, regardless of their dimensions.
    public func timers(label: String) -> [TestTimer] {
        self.lock.withLock { self._timers }.values.filter { $0.label == label }
    }

    /// All timers with the given label whose dimensions include every specified key-value pair.
    ///
    /// Timers that carry additional dimensions beyond those requested are still returned.
    public func timers(label: String, dimensions: [(String, String)]) -> [TestTimer] {
        self.timers(label: label).filter { timer in
            dimensions.allSatisfy { req in
                timer.dimensions.contains { $0.0 == req.0 && $0.1 == req.1 }
            }
        }
    }
}

// MARK: - Metric type implementations

/// A type that represents a test metric key and value.
public protocol TestMetric {
    associatedtype Value

    var key: TestMetrics.FullKey { get }

    var lastValue: Value? { get }
    var last: (Date, Value)? { get }
}

/// A test counter that you can inspect.
public final class TestCounter: TestMetric, CounterHandler, Equatable {
    public let id: String
    public let label: String
    public let dimensions: [(String, String)]

    public var key: TestMetrics.FullKey {
        TestMetrics.FullKey(label: self.label, dimensions: self.dimensions)
    }

    let lock = Lock()
    private var _values = [(Date, Int64)]()

    init(label: String, dimensions: [(String, String)]) {
        self.id = UUID().uuidString
        self.label = label
        self.dimensions = dimensions
    }

    public func increment(by amount: Int64) {
        self.lock.withLock {
            self._values.append((Date(), amount))
        }
    }

    public func reset() {
        self.lock.withLock {
            self._values = []
        }
    }

    public var lastValue: Int64? {
        self.last?.1
    }

    public var totalValue: Int64 {
        self.values.reduce(0, +)
    }

    public var last: (Date, Int64)? {
        self.lock.withLock {
            self._values.last
        }
    }

    public var values: [Int64] {
        self.lock.withLock {
            self._values.map { $0.1 }
        }
    }

    public static func == (lhs: TestCounter, rhs: TestCounter) -> Bool {
        lhs.id == rhs.id
    }
}

/// A test meter that you can inspect.
public final class TestMeter: TestMetric, MeterHandler, Equatable {
    public let id: String
    public let label: String
    public let dimensions: [(String, String)]

    public var key: TestMetrics.FullKey {
        TestMetrics.FullKey(label: self.label, dimensions: self.dimensions)
    }

    let lock = Lock()
    private var _values = [(Date, Double)]()

    init(label: String, dimensions: [(String, String)]) {
        self.id = UUID().uuidString
        self.label = label
        self.dimensions = dimensions
    }

    public func set(_ value: Int64) {
        self.set(Double(value))
    }

    public func set(_ value: Double) {
        self.lock.withLock {
            // this may lose precision but good enough as an example
            _values.append((Date(), Double(value)))
        }
    }

    public func increment(by amount: Double) {
        // Drop illegal values
        // - cannot increment by NaN
        guard !amount.isNaN else {
            return
        }
        // - cannot increment by infinite quantities
        guard !amount.isInfinite else {
            return
        }
        // - cannot increment by negative values
        guard amount.sign == .plus else {
            return
        }
        // - cannot increment by zero
        guard !amount.isZero else {
            return
        }

        self.lock.withLock {
            let lastValue: Double = self._values.last?.1 ?? 0
            let newValue = lastValue + amount
            _values.append((Date(), newValue))
        }
    }

    public func decrement(by amount: Double) {
        // Drop illegal values
        // - cannot decrement by NaN
        guard !amount.isNaN else {
            return
        }
        // - cannot decrement by infinite quantities
        guard !amount.isInfinite else {
            return
        }
        // - cannot decrement by negative values
        guard amount.sign == .plus else {
            return
        }
        // - cannot decrement by zero
        guard !amount.isZero else {
            return
        }

        self.lock.withLock {
            let lastValue: Double = self._values.last?.1 ?? 0
            let newValue = lastValue - amount
            _values.append((Date(), newValue))
        }
    }

    public var lastValue: Double? {
        self.last?.1
    }

    public var last: (Date, Double)? {
        self.lock.withLock {
            self._values.last
        }
    }

    public var values: [Double] {
        self.lock.withLock {
            self._values.map { $0.1 }
        }
    }

    public static func == (lhs: TestMeter, rhs: TestMeter) -> Bool {
        lhs.id == rhs.id
    }
}

/// A test recorder that you can inspect.
public final class TestRecorder: TestMetric, RecorderHandler, Equatable {
    public let id: String
    public let label: String
    public let dimensions: [(String, String)]
    public let aggregate: Bool

    public var key: TestMetrics.FullKey {
        TestMetrics.FullKey(label: self.label, dimensions: self.dimensions)
    }

    let lock = Lock()
    private var _values = [(Date, Double)]()

    init(label: String, dimensions: [(String, String)], aggregate: Bool) {
        self.id = UUID().uuidString
        self.label = label
        self.dimensions = dimensions
        self.aggregate = aggregate
    }

    public func record(_ value: Int64) {
        self.record(Double(value))
    }

    public func record(_ value: Double) {
        self.lock.withLock {
            // this may lose precision but good enough as an example
            _values.append((Date(), Double(value)))
        }
    }

    public var lastValue: Double? {
        self.last?.1
    }

    public var last: (Date, Double)? {
        self.lock.withLock {
            self._values.last
        }
    }

    public var values: [Double] {
        self.lock.withLock {
            self._values.map { $0.1 }
        }
    }

    public static func == (lhs: TestRecorder, rhs: TestRecorder) -> Bool {
        lhs.id == rhs.id
    }
}

/// A test timer that you can inspect.
public final class TestTimer: TestMetric, TimerHandler, Equatable {
    public let id: String
    public let label: String
    public var displayUnit: TimeUnit?
    public let dimensions: [(String, String)]

    public var key: TestMetrics.FullKey {
        TestMetrics.FullKey(label: self.label, dimensions: self.dimensions)
    }

    let lock = Lock()
    private var _values = [(Date, Int64)]()

    init(label: String, dimensions: [(String, String)]) {
        self.id = UUID().uuidString
        self.label = label
        self.displayUnit = nil
        self.dimensions = dimensions
    }

    public func preferDisplayUnit(_ unit: TimeUnit) {
        self.lock.withLock {
            self.displayUnit = unit
        }
    }

    public func valueInPreferredUnit(atIndex i: Int) -> Double {
        let value = self.values[i]
        guard let displayUnit = self.displayUnit else {
            return Double(value)
        }
        return Double(value) / Double(displayUnit.scaleFromNanoseconds)
    }

    public func recordNanoseconds(_ duration: Int64) {
        self.lock.withLock {
            _values.append((Date(), duration))
        }
    }

    public var lastValue: Int64? {
        self.last?.1
    }

    public var values: [Int64] {
        self.lock.withLock {
            self._values.map { $0.1 }
        }
    }

    public var last: (Date, Int64)? {
        self.lock.withLock {
            self._values.last
        }
    }

    public static func == (lhs: TestTimer, rhs: TestTimer) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Errors

/// Metric testing errors
public enum TestMetricsError: Error {
    case missingMetric(label: String, dimensions: [(String, String)])
    case illegalMetricType(metric: Sendable, expected: String)
}

// MARK: - Sendable support

// ideally we would not be using @unchecked here, but concurrency-safety checks do not recognize locks
extension TestMetrics: @unchecked Sendable {}
extension TestCounter: @unchecked Sendable {}
extension TestMeter: @unchecked Sendable {}
extension TestRecorder: @unchecked Sendable {}
extension TestTimer: @unchecked Sendable {}

// MARK: - CustomStringConvertible support

extension TestMetrics: CustomStringConvertible {
    /// A human-readable dump of every live instrument and the values recorded into it.
    ///
    /// Instruments are grouped by kind and, within each group, sorted by label and then by dimensions, so
    /// the output is deterministic across runs. Use this while debugging a test to see what a piece of code
    /// reported; it is intended for humans to read, not for machine parsing.
    public var description: String {
        // Snapshot all instruments under a single factory-lock acquisition, so the dump is a consistent
        // point-in-time view across kinds, then render outside the lock. Each instrument's own `description`
        // takes that instrument's lock.
        let (counters, meters, recorders, timers) = self.lock.withLock {
            (
                Array(self._counters.values),
                Array(self._meters.values),
                Array(self._recorders.values),
                Array(self._timers.values)
            )
        }

        var lines: [String] = []
        func appendGroup<Metric: TestMetric & CustomStringConvertible>(_ title: String, _ items: [Metric]) {
            guard !items.isEmpty else { return }
            lines.append("\(title):")
            for item in items.sorted(by: { Self.isOrderedBefore($0, $1) }) {
                lines.append("  \(item.description)")
            }
        }

        appendGroup("Counters", counters)
        appendGroup("Meters", meters)
        appendGroup("Recorders", recorders)
        appendGroup("Timers", timers)

        return lines.isEmpty ? "TestMetrics(empty)" : "TestMetrics:\n" + lines.joined(separator: "\n")
    }

    /// Orders two instruments by label, then by their dimensions rendered as a `key=value` list, so that
    /// instruments stored in an unordered dictionary print in a stable, deterministic order.
    private static func isOrderedBefore(_ lhs: some TestMetric, _ rhs: some TestMetric) -> Bool {
        let lhsKey = lhs.key
        let rhsKey = rhs.key
        if lhsKey.label != rhsKey.label {
            return lhsKey.label < rhsKey.label
        }
        let lhsDimensions = lhsKey.dimensions.map { "\($0.0)=\($0.1)" }
        let rhsDimensions = rhsKey.dimensions.map { "\($0.0)=\($0.1)" }
        return lhsDimensions.lexicographicallyPrecedes(rhsDimensions)
    }
}

extension TestCounter: CustomStringConvertible {
    /// Shows the label, dimensions, every recorded increment, and their running total.
    public var description: String {
        let values = self.values
        return "TestCounter(\(self.label), dimensions: \(self.dimensions), "
            + "values: \(values), total: \(values.reduce(0, +)))"
    }
}

extension TestMeter: CustomStringConvertible {
    /// Shows the label, dimensions, and recorded values in observation order.
    public var description: String {
        "TestMeter(\(self.label), dimensions: \(self.dimensions), values: \(self.values))"
    }
}

extension TestRecorder: CustomStringConvertible {
    /// Shows the label, dimensions, aggregate flag, and recorded values.
    public var description: String {
        "TestRecorder(\(self.label), dimensions: \(self.dimensions), "
            + "aggregate: \(self.aggregate), values: \(self.values))"
    }
}

extension TestTimer: CustomStringConvertible {
    /// Shows the label, dimensions, unit, and recorded durations.
    ///
    /// Durations are always rendered in nanoseconds — the unit they are stored in, as called out by the
    /// `unit: nanoseconds` field — regardless of any preferred unit set via ``preferDisplayUnit(_:)``. Use
    /// ``valueInPreferredUnit(atIndex:)`` to read a converted value.
    public var description: String {
        "TestTimer(\(self.label), dimensions: \(self.dimensions), unit: nanoseconds, values: \(self.values))"
    }
}
