import SwiftUI

extension ShotOutcome {
    var color: Color { self == .good ? Theme.success : Theme.error }
}

extension Shot {
    /// Peak height, if it is what makes the shot interesting.
    var highPeak: Double? { peakHeight.flatMap { $0 >= ScreenShot.highFrom ? $0 : nil } }
}

/// Short result of a hit, as on a golf simulator.
struct ShotBadge: View {
    let shot: Shot

    var body: some View {
        HStack(spacing: 12) {
            Text(shot.outcome.title.uppercased()).font(.headline.weight(.heavy)).foregroundStyle(shot.outcome.color)
            Text("\(Format.kilometresPerHour(shot.ballSpeed)) km/h")
            if let height = shot.highPeak {
                Text(String(format: "%.0f m high", height))
            } else if let distance = shot.distance {
                Text(String(format: "%.1f m", distance))
            }
        }
        .font(.callout.weight(.semibold)).monospacedDigit()
        .foregroundStyle(Theme.text)
        .padding(.horizontal, 16).padding(.vertical, 9)
        .background(Theme.background.opacity(0.8), in: Capsule())
        .accessibilityElement(children: .combine)
    }
}

struct ShotCard: View {
    let number: Int
    let shot: Shot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Shot \(number)").font(.headline).foregroundStyle(Theme.text)
                Text(shot.outcome.title).font(.subheadline.weight(.semibold)).foregroundStyle(shot.outcome.color)
                Spacer()
                OriginBadge(origin: .simulated)
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                row("Ball speed", "\(Format.kilometresPerHour(shot.ballSpeed)) km/h")
                row("Launch angle", Format.angle(shot.launchAngle))
                row("Power assist", shot.assist.map { $0 == .real ? "Off" : String(format: "%.1f×", $0.power) } ?? "Off")
                if let peak = shot.peakHeight { row("Highest point", String(format: "%.1f m", peak)) }
                row(shot.topspin >= 0 ? "Topspin" : "Backspin", "\(Int(abs(shot.topspin) * 60 / (2 * .pi))) rpm")
                if let clearance = shot.netClearance { row("Over the net", "\(Format.centimetres(clearance)) cm") }
                if let distance = shot.distance { row("Distance to bounce", String(format: "%.1f m", distance)) }
                row("Racket head speed (est.)", "\(shot.sensorMayHaveClipped ? "≥ " : "")\(Format.kilometresPerHour(shot.contact.headVelocity.magnitude)) km/h")
                if let offset = shot.timingOffset { row("Timing", Format.timing(offset)) }
            }
            .font(.footnote)
            if !shot.contact.isReliable {
                Text("The racket wasn't still shortly before this swing, so its speed is less certain.")
                    .font(.footnote).foregroundStyle(Theme.warning)
            }
        }
        .card()
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(Theme.secondaryText)
            Text(value).monospacedDigit().foregroundStyle(Theme.text).gridColumnAlignment(.trailing)
        }
    }
}
