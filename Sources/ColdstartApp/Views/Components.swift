import SwiftUI
import ColdstartCore

extension Color {
    static let signalRed = Color(red: 0.91, green: 0.20, blue: 0.15)
    static let bgCanvas = Color(red: 0.085, green: 0.09, blue: 0.10)
    static let cardSurface = Color(red: 0.135, green: 0.14, blue: 0.155)
    static let cardBorder = Color.white.opacity(0.09)
}

struct PresetCard: View {
    let preset: Preset
    let isSelected: Bool
    let isHovered: Bool
    let onHoverChange: (Bool) -> Void
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(preset.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    ZStack {
                        Circle()
                            .strokeBorder(isSelected ? Color.signalRed : Color.white.opacity(0.25), lineWidth: 1.5)
                            .frame(width: 14, height: 14)
                        if isSelected {
                            Circle()
                                .fill(Color.signalRed)
                                .frame(width: 7.5, height: 7.5)
                        }
                    }
                }
                Text(preset.spec)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundColor(isSelected ? Color.signalRed.opacity(0.95) : .white.opacity(0.55))
                    .lineLimit(1)
                Text(preset.subtitle)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.signalRed.opacity(0.14) : (isHovered ? Color.white.opacity(0.08) : Color.cardSurface))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Color.signalRed : (isHovered ? Color.white.opacity(0.22) : Color.cardBorder), lineWidth: isSelected ? 1.8 : 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { onHoverChange($0) }
    }
}

struct WorkspacePill: View {
    let path: String
    let isSelected: Bool
    let canRemove: Bool
    let onSelect: () -> Void
    let onRemove: () -> Void

    var label: String {
        if path == NSHomeDirectory() { return "~" }
        return URL(fileURLWithPath: path).lastPathComponent
    }

    var body: some View {
        HStack(spacing: 5) {
            Button(action: onSelect) {
                Text(label)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundColor(isSelected ? .white : .white.opacity(0.8))
                    .lineLimit(1)
            }
            .buttonStyle(.plain)

            if canRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(.white.opacity(isSelected ? 0.85 : 0.45))
                }
                .buttonStyle(.plain)
                .help("Unpin \(label)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Color.signalRed : Color.cardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(isSelected ? Color.signalRed : Color.cardBorder, lineWidth: 1)
        )
    }
}

struct MetricTile: View {
    let label: String
    let value: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.white.opacity(0.45))
                .tracking(0.6)
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .foregroundColor(accent)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.cardSurface))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.cardBorder, lineWidth: 1))
    }
}

struct CheckRow: View {
    let check: PreflightCheck

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(check.name)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.white.opacity(0.9))
                .frame(width: 122, alignment: .leading)
            Text(check.detail)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.6))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
        }
    }

    private var color: Color {
        switch check.severity {
        case .ok: return .green
        case .warn: return .orange
        case .fail: return Color.signalRed
        }
    }
}
