import DashCore
import SwiftUI

enum Ink {
    private static func pair(_ dark: UInt32, _ light: UInt32) -> Color {
        Color(uiColor: UIColor { t in
            let v = t.userInterfaceStyle == .light ? light : dark
            return UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
    static let base = pair(0x07090A, 0xF1F4EE)
    static let card = pair(0x14181A, 0xFFFFFF)
    static let raised = pair(0x20262A, 0xE7ECE4)
    static let line = pair(0x2D353A, 0xD3DACF)
    static let text = pair(0xF6F8F5, 0x0C110E)
    static let soft = pair(0xA3AEA9, 0x4B5750)
    static let lime = pair(0xC6FF3D, 0x3E7D00)
    static let amber = pair(0xFFB84A, 0x9A5B00)
    static let red = pair(0xFF6A5E, 0xB3261E)
    static let sky = pair(0x7CCBFF, 0x0A5D94)
    static let onLime = pair(0x0B1400, 0xFFFFFF)
}

enum Appearance: String, CaseIterable { case dark = "Dark", sunlight = "Sunlight", system = "Match iPhone"
    var scheme: ColorScheme? { self == .dark ? .dark : self == .sunlight ? .light : nil }
}

extension Verdict {
    var tint: Color { [Ink.red, Ink.amber, Ink.lime, Ink.lime][rawValue] }
    /// Never colour alone: every verdict also has its own shape.
    var symbol: String { ["xmark", "equal", "checkmark", "checkmark.seal.fill"][rawValue] }
}
extension Reason.Tone { var tint: Color { self == .good ? Ink.lime : self == .bad ? Ink.red : Ink.soft } }

extension Font {
    static func figure(_ size: CGFloat, _ weight: Font.Weight = .heavy) -> Font { .system(size: size, weight: weight, design: .rounded).monospacedDigit() }
}

/// The main action on any card. 56 points tall so it can be hit with gloves on.
struct BigButton: View {
    enum Kind { case primary, quiet, danger }
    var title: String, symbol: String, kind = Kind.primary, action: () -> Void
    init(_ title: String, _ symbol: String, _ kind: Kind = .primary, action: @escaping () -> Void) { self.title = title; self.symbol = symbol; self.kind = kind; self.action = action }
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 56)
                .foregroundStyle(kind == .primary ? Ink.onLime : kind == .danger ? Ink.red : Ink.text)
                .background(kind == .primary ? Ink.lime : Ink.raised, in: .rect(cornerRadius: 18))
                .contentShape(.rect(cornerRadius: 18))
        }.buttonStyle(Press())
    }
}
struct Press: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1).opacity(enabled ? 1 : 0.4).animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

struct Panel<Content: View>: View {
    var title: String?, symbol: String?
    @ViewBuilder var content: Content
    init(_ title: String? = nil, _ symbol: String? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.symbol = symbol; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title { Label { Text(title).font(.headline) } icon: { if let symbol { Image(systemName: symbol).foregroundStyle(Ink.lime) } } }
            content
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.card, in: .rect(cornerRadius: 24))
    }
}

struct Metric: View {
    var label: String, value: String, tint = Ink.text, size: CGFloat = 22
    init(_ label: String, _ value: String, tint: Color = Ink.text, size: CGFloat = 22) { self.label = label; self.value = value; self.tint = tint; self.size = size }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.figure(size, .bold)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(Ink.soft).lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

struct Tag: View {
    var text: String, symbol: String?, tint = Ink.soft
    init(_ text: String, _ symbol: String? = nil, tint: Color = Ink.soft) { self.text = text; self.symbol = symbol; self.tint = tint }
    var body: some View {
        HStack(spacing: 5) { if let symbol { Image(systemName: symbol) }; Text(text) }
            .font(.footnote.weight(.semibold)).foregroundStyle(tint).lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 6).background(tint.opacity(0.14), in: .capsule)
    }
}
