import SwiftUI

enum Theme {
    static let background = Color(hex: 0x0B0D12)
    static let surface = Color(hex: 0x151923)
    static let secondarySurface = Color(hex: 0x202633)
    static let accent = Color(hex: 0xD7B45A)
    static let secondaryAccent = Color(hex: 0xF2D58A)
    static let text = Color(hex: 0xF5F5F5)
    static let secondaryText = Color(hex: 0x9BA3B2)
    static let success = Color(hex: 0x4FB286)
    static let warning = Color(hex: 0xE5A94B)
    static let error = Color(hex: 0xE35D6A)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

enum Format {
    /// Angular speed is stored in rad/s and shown in °/s.
    static func angularSpeed(_ radiansPerSecond: Double) -> String { "\(Int(radiansPerSecond.degrees.rounded()))" }
    static func angle(_ radians: Double) -> String { "\(Int(radians.degrees.rounded()))°" }
    static func acceleration(_ g: Double) -> String { String(format: "%.1f", g) }
    static func seconds(_ value: Double) -> String { String(format: "%.2f s", value) }
    static func kilometresPerHour(_ metresPerSecond: Double) -> String { "\(Int((metresPerSecond * 3.6).rounded()))" }
    static func centimetres(_ metres: Double) -> String { "\(Int((metres * 100).rounded()))" }
    /// Offset from the beat in thousandths of a second.
    static func timing(_ seconds: Double) -> String {
        let ms = Int((abs(seconds) * 1000).rounded())
        return ms < 30 ? "On time" : "\(ms) ms \(seconds < 0 ? "early" : "late")"
    }
    static func clock(_ seconds: Double) -> String {
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

extension View {
    func card() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
    }
}

struct MetricTile: View {
    let title: String
    let value: String
    var unit = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(Theme.text)
                    .lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(Theme.secondaryText) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }
}

/// Says whether a value is measured, estimated or simulated.
struct OriginBadge: View {
    let origin: DataOrigin

    var body: some View {
        Text(origin.rawValue.capitalized)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(origin == .measured ? Theme.success : Theme.warning)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Theme.background.opacity(0.75), in: Capsule())
    }
}

struct NoticeBanner: View {
    let text: String
    var color = Theme.warning
    var icon = "exclamationmark.triangle.fill"

    var body: some View {
        Label(text, systemImage: icon)
            .font(.footnote)
            .foregroundStyle(color)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.background)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.accent.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 14))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.secondarySurface.opacity(configuration.isPressed ? 0.7 : 1),
                        in: RoundedRectangle(cornerRadius: 14))
    }
}
