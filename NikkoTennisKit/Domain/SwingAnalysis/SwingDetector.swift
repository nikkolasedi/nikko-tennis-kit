import Foundation

/// Finds swings in a stream of samples with fixed, explainable rules.
///
/// Movement is cut into segments wherever the racket is quiet. In each segment, peaks
/// in angular speed become swing candidates, close or backswing peaks are merged, and
/// what is left must pass the checks in `SwingDetectionConfiguration`.
///
/// Swings are reported after the movement ends, so the count trails by about
/// `quietDuration`.
struct SwingDetector: Sendable {
    let configuration: SwingDetectionConfiguration
    /// Best guess for right now. The phases stored in a `SwingEvent` are worked out
    /// afterwards from the whole movement and are more reliable.
    private(set) var livePhase: SwingPhase = .ready

    private struct Point: Sendable {
        let sample: MotionSample
        let speed: Double
        let clipped: Bool
        var time: TimeInterval { sample.timestamp }
    }

    private var filter: LowPassFilter
    private var segment: [Point] = []
    private var lastMovement: TimeInterval = 0
    private var runningPeak = 0.0
    private var recoveryLow = Double.infinity
    private var lastSwingPeak: TimeInterval?

    init(configuration: SwingDetectionConfiguration = .init()) {
        self.configuration = configuration
        filter = LowPassFilter(cutoff: configuration.filterCutoff)
    }

    /// - Parameter verdict: result of checking this sample's timestamp.
    mutating func process(_ sample: MotionSample, verdict: SampleClock.Verdict,
                          clipped: Bool = false) -> [SwingEvent] {
        var events: [SwingEvent] = []
        var dt = 0.0
        switch verdict {
        case .rejected: return []
        case .first: break
        case .gap: events = finish()
        case .step(let step): dt = step
        }

        let speed = filter.process(sample.angularSpeed, dt: dt)
        let moving = speed >= configuration.startAngularSpeed
        if moving { lastMovement = sample.timestamp }
        if moving || !segment.isEmpty {
            segment.append(Point(sample: sample, speed: speed, clipped: clipped))
        }
        updateLivePhase(speed)

        guard let first = segment.first else { return events }
        if sample.timestamp - lastMovement >= configuration.quietDuration {
            let quietStart = segment.lastIndex { $0.time <= lastMovement } ?? segment.count - 1
            events += analyze(Array(segment[...quietStart]), endedNaturally: true)
            endSegment()
        } else if sample.timestamp - first.time >= configuration.maximumSegmentDuration {
            events += splitLongSegment()
        }
        return events
    }

    /// Ends the current movement, for example when recording stops.
    mutating func finish() -> [SwingEvent] {
        let events = segment.isEmpty ? [] : analyze(segment, endedNaturally: false)
        endSegment()
        filter = LowPassFilter(cutoff: configuration.filterCutoff)
        return events
    }

    private mutating func endSegment() {
        segment.removeAll(keepingCapacity: true)
        runningPeak = 0
        recoveryLow = .infinity
        livePhase = .ready
    }

    private mutating func updateLivePhase(_ speed: Double) {
        guard !segment.isEmpty else { livePhase = .ready; return }
        let c = configuration
        // After recovery starts, a clear new rise begins a new swing.
        if livePhase == .recovery {
            recoveryLow = min(recoveryLow, speed)
            if speed > 2 * max(recoveryLow, c.startAngularSpeed) {
                runningPeak = 0
                recoveryLow = .infinity
            }
        }
        let rising = speed >= runningPeak
        runningPeak = max(runningPeak, speed)
        if runningPeak < c.minimumPeakAngularSpeed {
            livePhase = speed > 0.5 * c.minimumPeakAngularSpeed && rising ? .acceleration : .preparation
        } else if rising {
            livePhase = .acceleration
        } else if speed >= 0.9 * runningPeak && livePhase != .followThrough {
            livePhase = .estimatedContact
        } else if speed >= c.activeFraction * runningPeak && livePhase != .recovery {
            livePhase = .followThrough
        } else {
            livePhase = .recovery
        }
    }

    /// Non-stop movement: report what is certainly over and keep the rest.
    private mutating func splitLongSegment() -> [SwingEvent] {
        let peaks = findPeaks(segment)
        guard let lastPeak = peaks.last, let now = segment.last?.time else {
            // Movement without any swing in it. Keep only the recent part.
            let keepFrom = (segment.last?.time ?? 0) - configuration.backswingWindow
            segment.removeAll { $0.time < keepFrom }
            return []
        }
        let settled = now - segment[lastPeak].time > configuration.backswingWindow
        let cut: Int
        if settled {
            cut = slowest(in: lastPeak..<segment.count)
        } else if peaks.count > 1 {
            cut = slowest(in: peaks[peaks.count - 2]..<lastPeak)
        } else {
            cut = slowest(in: 0..<max(lastPeak, 1))
        }
        guard cut > 0 else { return [] }
        let events = analyze(Array(segment[...cut]), endedNaturally: true)
        segment.removeFirst(cut)
        return events
    }

    private func slowest(in range: Range<Int>) -> Int {
        range.min { segment[$0].speed < segment[$1].speed } ?? range.lowerBound
    }

    /// Indices of separate swing peaks in time order.
    private func findPeaks(_ points: [Point]) -> [Int] {
        let c = configuration
        let candidates = points.indices.filter { i in
            points[i].speed >= c.minimumPeakAngularSpeed
                && (i == 0 || points[i].speed >= points[i - 1].speed)
                && (i == points.count - 1 || points[i].speed > points[i + 1].speed)
        }
        // Strongest first; anything too close to a stronger peak is part of that swing.
        var kept: [Int] = []
        for i in candidates.sorted(by: { points[$0].speed > points[$1].speed })
        where kept.allSatisfy({ abs(points[$0].time - points[i].time) >= c.minimumPeakSeparation }) {
            kept.append(i)
        }
        kept.sort()
        return kept.enumerated().filter { position, i in
            guard position + 1 < kept.count else { return true }
            let next = kept[position + 1]
            let isBackswing = points[next].time - points[i].time <= c.backswingWindow
                && points[i].speed <= c.backswingPeakShare * points[next].speed
                && turnsOpposite(points[i].sample, points[next].sample)
            return !isBackswing
        }.map(\.element)
    }

    private func turnsOpposite(_ a: MotionSample, _ b: MotionSample) -> Bool {
        guard let first = a.attitude.act(a.rotationRate).normalized,
              let second = b.attitude.act(b.rotationRate).normalized else { return false }
        return first.dot(second) < -0.3
    }

    private mutating func analyze(_ points: [Point], endedNaturally: Bool) -> [SwingEvent] {
        let peaks = findPeaks(points)
        var events: [SwingEvent] = []
        var lower = 0
        for (position, peak) in peaks.enumerated() {
            let isLast = position == peaks.count - 1
            let upper = isLast ? points.count - 1
                : (peak..<peaks[position + 1]).min { points[$0].speed < points[$1].speed } ?? peak
            if let last = lastSwingPeak,
               points[peak].time - last < configuration.minimumPeakSeparation {
                // Tail of a swing that has already been reported.
            } else if let event = makeEvent(points, lower: lower, peak: peak, upper: upper,
                                            endedNaturally: endedNaturally || !isLast) {
                events.append(event)
                lastSwingPeak = points[peak].time
            }
            lower = upper
        }
        return events
    }

    private func makeEvent(_ points: [Point], lower: Int, peak: Int, upper: Int,
                           endedNaturally: Bool) -> SwingEvent? {
        let c = configuration
        let threshold = c.activeFraction * points[peak].speed
        var activeStart = peak
        while activeStart > lower, points[activeStart - 1].speed >= threshold { activeStart -= 1 }
        var activeEnd = peak
        while activeEnd < upper, points[activeEnd + 1].speed >= threshold { activeEnd += 1 }

        // The filter delays the peak slightly; take its time from the raw signal.
        let nearby = (activeStart...activeEnd).filter { abs(points[$0].time - points[peak].time) <= 0.06 }
        let rawPeak = nearby.max { points[$0].sample.angularSpeed < points[$1].sample.angularSpeed } ?? peak

        let active = points[activeStart...activeEnd].map(\.sample)
        let all = points[lower...upper].map(\.sample)
        let activeTime = points[activeEnd].time - points[activeStart].time
        guard c.activeDuration.contains(activeTime),
              SwingMath.orientationVariation(active) >= c.minimumOrientationChange,
              (active.map(\.accelerationMagnitude).max() ?? 0) >= c.minimumPeakAcceleration
        else { return nil }

        let start = points[lower].time
        let end = points[upper].time
        let peakTime = points[rawPeak].time
        let accelerationStart = points[activeStart].time
        let followEnd = points[activeEnd].time
        let contactStart = max(peakTime - c.contactHalfWidth, accelerationStart)
        let contactEnd = min(peakTime + c.contactHalfWidth, followEnd)
        let phases = [
            SwingPhaseInterval(phase: .preparation, start: start, end: accelerationStart),
            SwingPhaseInterval(phase: .acceleration, start: accelerationStart, end: contactStart),
            SwingPhaseInterval(phase: .estimatedContact, start: contactStart, end: contactEnd),
            SwingPhaseInterval(phase: .followThrough, start: contactEnd, end: followEnd),
            SwingPhaseInterval(phase: .recovery, start: followEnd, end: end)
        ]
        return SwingEvent(
            start: start, peak: peakTime, end: end, phases: phases,
            direction: SwingMath.direction(active),
            isComplete: endedNaturally || activeEnd < upper,
            metrics: SwingMetrics(
                duration: end - start,
                peakAngularSpeed: all.map(\.angularSpeed).max() ?? 0,
                averageAngularSpeed: SwingMath.timeWeightedMean(all, \.angularSpeed),
                peakAcceleration: all.map(\.accelerationMagnitude).max() ?? 0,
                preparationDuration: phases[0].duration,
                accelerationDuration: phases[1].duration,
                followThroughDuration: phases[3].duration,
                orientationVariation: SwingMath.orientationVariation(all),
                sensorMayHaveClipped: points[lower...upper].contains(where: \.clipped)))
    }
}
