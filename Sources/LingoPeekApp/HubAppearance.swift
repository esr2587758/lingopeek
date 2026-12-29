import LingobarCore
import SwiftUI

/// Preserve the saved scheme IDs from older builds. The preference affects
/// learning-window accents, never the readability of the dark reading surface.
extension LingobarAppearanceScheme {
    var highlight: Color {
        switch self {
        case .glass: Color(red: 0.431, green: 0.545, blue: 1)
        case .tool: Color(red: 0.22, green: 0.77, blue: 0.66)
        case .reader: Color(red: 0.96, green: 0.69, blue: 0.26)
        case .brand: Color(red: 1, green: 0.52, blue: 0.46)
        }
    }

    var highlightText: Color {
        switch self {
        case .glass: Color(red: 0.70, green: 0.76, blue: 1)
        case .tool: Color(red: 0.50, green: 0.91, blue: 0.81)
        case .reader: Color(red: 1, green: 0.82, blue: 0.53)
        case .brand: Color(red: 1, green: 0.72, blue: 0.67)
        }
    }

    var actionFill: Color {
        switch self {
        case .glass: Color(red: 0.294, green: 0.365, blue: 0.717)
        case .tool: Color(red: 0.04, green: 0.42, blue: 0.37)
        case .reader: Color(red: 0.56, green: 0.32, blue: 0.07)
        case .brand: Color(red: 0.67, green: 0.24, blue: 0.24)
        }
    }

    var lessonBackground: Color {
        switch self {
        case .glass: Color(red: 0.12, green: 0.16, blue: 0.27)
        case .tool: Color(red: 0.07, green: 0.20, blue: 0.19)
        case .reader: Color(red: 0.23, green: 0.16, blue: 0.09)
        case .brand: Color(red: 0.23, green: 0.12, blue: 0.15)
        }
    }
}

struct HubAccentChoice: View {
    let scheme: LingobarAppearanceScheme
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 10) {
                Circle().fill(scheme.highlight).frame(width: 18, height: 18)
                Text(scheme.title).font(.body.weight(.medium)).foregroundStyle(HubColor.primaryText)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark").foregroundStyle(scheme.highlightText)
                }
            }
            .padding(12)
            .background(isSelected ? scheme.lessonBackground : HubColor.card, in: .rect(cornerRadius: 9))
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(isSelected ? scheme.highlight : HubColor.hairline)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("appearance." + scheme.rawValue)
    }
}
