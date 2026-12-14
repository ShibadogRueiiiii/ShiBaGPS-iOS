import SwiftUI

enum ShibaTheme {
    static let background = Color(red: 0xE8 / 255, green: 0xF1 / 255, blue: 0xFC / 255)
    static let card = Color.white
    static let navy = Color(red: 0x16 / 255, green: 0x32 / 255, blue: 0x4F / 255)
    static let blue = Color(red: 0x2B / 255, green: 0x7F / 255, blue: 0xFF / 255)
    static let blueSoft = Color(red: 0xD6 / 255, green: 0xE8 / 255, blue: 0xFF / 255)
    static let red = Color(red: 0xE5 / 255, green: 0x39 / 255, blue: 0x35 / 255)
    static let green = Color(red: 0x06 / 255, green: 0xC7 / 255, blue: 0x55 / 255)
    static let orange = Color(red: 0xF5 / 255, green: 0x8C / 255, blue: 0x1A / 255)
}

struct ShibaCard: ViewModifier {
    var radius: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .background(ShibaTheme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .shadow(color: ShibaTheme.navy.opacity(0.08), radius: 6, y: 2)
    }
}

extension View {
    func shibaCard(radius: CGFloat = 16) -> some View { modifier(ShibaCard(radius: radius)) }
}

struct ShibaPrimaryButton: View {
    var title: String
    var systemImage: String? = nil
    var color: Color = ShibaTheme.blue
    var enabled: Bool = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title).font(.headline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(enabled ? color : Color.gray.opacity(0.45)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

struct ShibaChip: View {
    var title: String
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .bold : .regular))
                .foregroundStyle(selected ? .white : ShibaTheme.navy)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(selected ? ShibaTheme.blue : ShibaTheme.card))
                .overlay(Capsule().stroke(ShibaTheme.blue.opacity(selected ? 0 : 0.35), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct ShibaIconButton: View {
    var systemImage: String
    var active: Bool = false
    var tint: Color = ShibaTheme.navy
    var size: CGFloat = 44
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(active ? .white : tint)
                .frame(width: size, height: size)
                .background(Circle().fill(active ? ShibaTheme.blue : ShibaTheme.card))
                .shadow(color: ShibaTheme.navy.opacity(0.18), radius: 4, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

func formatSpeed(_ kmh: Double) -> String {
    kmh == kmh.rounded() ? String(format: "%.0f", kmh) : String(format: "%.1f", kmh)
}

func formatCoordinate(_ lat: Double, _ lon: Double) -> String {
    String(format: "%.6f, %.6f", lat, lon)
}
