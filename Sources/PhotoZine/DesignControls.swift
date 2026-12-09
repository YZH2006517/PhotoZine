import SwiftUI
import UIKit

extension BookColor {
    var color: Color { Color(cgColor: cgColor) }
    var contrastInk: Color { usesLightInk ? .white : .black }

    init?(color: Color) {
        let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let components = resolved.cgColor.converted(to: space, intent: .defaultIntent, options: nil)?.components,
              components.count >= 3 else { return nil }
        self.init(red: min(1, max(0, components[0])),
                  green: min(1, max(0, components[1])),
                  blue: min(1, max(0, components[2])))
    }
}

extension View {
    func placed(_ placement: ArtworkPlacement, on pageSize: CGSize) -> some View {
        scaleEffect(placement.scale)
            .rotationEffect(.degrees(placement.rotation))
            .offset(x: placement.horizontal * pageSize.width * 0.8,
                    y: placement.vertical * pageSize.height * 0.8)
    }
}

extension ArtworkTextAlignment {
    var frameAlignment: Alignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

struct ArtworkColorPicker: View {
    let title: String
    @Binding var value: BookColor?
    let defaultColor: Color

    var body: some View {
        HStack(spacing: AppSpacing.small) {
            ColorPicker(title, selection: Binding(
                get: { value?.color ?? defaultColor },
                set: { if let color = BookColor(color: $0) { value = color } }
            ), supportsOpacity: false)
            if value != nil {
                Button {
                    value = nil
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .frame(width: AppInterface.minimumTouchSize, height: AppInterface.minimumTouchSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("恢复默认\(title)")
            }
        }
    }
}

struct DesignSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var unit = "%"

    private var formattedValue: String {
        let number = unit == "°" ? value : value * 100
        return "\(Int(number.rounded()))\(unit)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title)
                Spacer()
                Text(formattedValue)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .accessibilityHidden(true)
            Slider(value: $value, in: range) { Text(title) }
                .accessibilityValue(formattedValue)
        }
    }
}

struct ArtworkPlacementControls: View {
    @Binding var placement: ArtworkPlacement

    var body: some View {
        VStack(spacing: AppSpacing.extraSmall) {
            DesignSlider(title: "大小", value: $placement.scale, range: 0.25...2.5)
            DesignSlider(title: "水平位置", value: $placement.horizontal, range: -1...1)
            DesignSlider(title: "垂直位置", value: $placement.vertical, range: -1...1)
            DesignSlider(title: "旋转", value: $placement.rotation, range: -180...180, unit: "°")
            Button("重置大小、位置与旋转") { placement = ArtworkPlacement() }
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(placement == ArtworkPlacement())
        }
    }
}

struct ArtworkTextControls: View {
    @Binding var appearance: ArtworkTextStyle
    let defaultInk: Color

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.small) {
            ArtworkColorPicker(title: "文字颜色", value: $appearance.color, defaultColor: defaultInk)
            Picker("对齐", selection: $appearance.alignment) {
                ForEach(ArtworkTextAlignment.allCases) { item in
                    Label(item.title, systemImage: item.icon)
                        .labelStyle(.iconOnly)
                        .tag(item)
                }
            }
            .pickerStyle(.segmented)
            Toggle("粗体", isOn: $appearance.bold)
            ArtworkPlacementControls(placement: $appearance.placement)
        }
        .font(.subheadline)
    }
}
