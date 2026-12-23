import AppKit
import Observation
import SpotiSaverCore
import SwiftUI

// MARK: - System Icon Appearance (exact Halbinsel fidelity)

enum SystemIconAppearanceMode: Equatable {
    case regular
    case dark
    case clear(isDark: Bool)
    case tinted(isDark: Bool, tint: NSColor)
}

enum SystemIconStyleResolver {
    static func resolveMode(
        themePreference: String? = CFPreferencesCopyAppValue("AppleIconAppearanceTheme" as CFString, kCFPreferencesAnyApplication) as? String,
        tintName: String? = CFPreferencesCopyAppValue("AppleIconAppearanceTintColor" as CFString, kCFPreferencesAnyApplication) as? String,
        customTint: String? = CFPreferencesCopyAppValue("AppleIconAppearanceCustomTintColor" as CFString, kCFPreferencesAnyApplication) as? String,
        colorScheme: ColorScheme,
        accentColor: NSColor = .controlAccentColor
    ) -> SystemIconAppearanceMode {
        let darkScheme = colorScheme == .dark
        let trimmedTheme = themePreference?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let theme = trimmedTheme, !theme.isEmpty else { return .regular }

        if theme.hasPrefix("Clear") {
            let isDark = theme.hasSuffix("Dark") || (!theme.hasSuffix("Light") && darkScheme)
            return .clear(isDark: isDark)
        }
        if theme.hasPrefix("Tinted") {
            let isDark = theme.hasSuffix("Dark") || (!theme.hasSuffix("Light") && darkScheme)
            let resolved = resolveTintColor(tintName: tintName, customTint: customTint, accentColor: accentColor)
            return .tinted(isDark: isDark, tint: resolved)
        }
        if theme == "Dark" || theme == "DarkAlways" {
            return .dark
        }
        return .regular
    }

    static func resolveTintColor(tintName: String?, customTint: String?, accentColor: NSColor) -> NSColor {
        let normalizedName = tintName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalizedName == "Other", let customTint, let parsed = parseSRGB(customTint) {
            return parsed
        }
        if let normalizedName {
            switch normalizedName {
            case "Red": return .systemRed
            case "Orange": return .systemOrange
            case "Yellow": return .systemYellow
            case "Green": return .systemGreen
            case "Mint": return .systemMint
            case "Teal": return .systemTeal
            case "Cyan": return .systemCyan
            case "Blue": return .systemBlue
            case "Indigo": return .systemIndigo
            case "Purple": return .systemPurple
            case "Pink": return .systemPink
            case "Brown": return .systemBrown
            case "Graphite", "Gray": return .systemGray
            default: break
            }
        }
        if let customTint, let parsed = parseSRGB(customTint) {
            return parsed
        }
        return accentColor
    }

    static func subduedDarkColor(_ color: NSColor) -> Color {
        let srgb = color.usingColorSpace(.sRGB) ?? color
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        srgb.getRed(&r, green: &g, blue: &b, alpha: &a)
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        var h: CGFloat = 0, s: CGFloat = 0, bri: CGFloat = 0, alpha: CGFloat = 0
        srgb.getHue(&h, saturation: &s, brightness: &bri, alpha: &alpha)
        let targetSaturation = s < 0.06 ? s : min(1, s * 0.88)
        let luminanceScale = luminance > 0.55 ? 0.62 : 0.72
        let targetBrightness = (bri * luminanceScale).clamped(to: 0.24...0.64)
        return Color(nsColor: NSColor(hue: h, saturation: targetSaturation, brightness: targetBrightness, alpha: 1))
    }

    private static func parseSRGB(_ raw: String) -> NSColor? {
        let components = raw
            .replacingOccurrences(of: ",", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .compactMap { Double($0) }
        guard components.count >= 3 else { return nil }
        return NSColor(
            srgbRed: components[0].clamped(to: 0...1),
            green: components[1].clamped(to: 0...1),
            blue: components[2].clamped(to: 0...1),
            alpha: components.count >= 4 ? components[3].clamped(to: 0...1) : 1
        )
    }
}

@MainActor
@Observable
final class SystemIconAppearanceObserver {
    var revision = 0 {
        didSet { modes.removeAll() }
    }
    @ObservationIgnored private var modes: [ColorScheme: SystemIconAppearanceMode] = [:]
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    func mode(for scheme: ColorScheme) -> SystemIconAppearanceMode {
        _ = revision
        if let mode = modes[scheme] { return mode }
        let mode = SystemIconStyleResolver.resolveMode(colorScheme: scheme)
        modes[scheme] = mode
        return mode
    }

    init() {
        let center = NotificationCenter.default
        let distributed = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.revision &+= 1 }
        })
        observers.append(center.addObserver(forName: NSColor.systemColorsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.revision &+= 1 }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.revision &+= 1 }
        })
        for name in ["AppleInterfaceThemeChangedNotification", "AppleColorPreferencesChangedNotification"] {
            observers.append(distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.revision &+= 1 }
            })
        }
    }

    isolated deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }
}

private struct AppearanceContrastGlyph: View {
    let color: Color
    var size: CGFloat = 14.0

    var body: some View {
        Canvas { context, canvasSize in
            let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            let outerRadius = min(canvasSize.width, canvasSize.height) / 2
            let strokeWidth: CGFloat = 1.5
            let innerRadius = outerRadius * 0.37

            let ringPath = Path(ellipseIn: CGRect(
                x: center.x - (outerRadius - strokeWidth / 2),
                y: center.y - (outerRadius - strokeWidth / 2),
                width: 2 * (outerRadius - strokeWidth / 2),
                height: 2 * (outerRadius - strokeWidth / 2)
            ))
            context.stroke(ringPath, with: .color(color), lineWidth: strokeWidth)

            var leftArc = Path()
            leftArc.addArc(center: center, radius: outerRadius - strokeWidth / 2,
                           startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
            leftArc.addArc(center: center, radius: innerRadius,
                           startAngle: .degrees(270), endAngle: .degrees(90), clockwise: true)
            leftArc.closeSubpath()
            context.fill(leftArc, with: .color(color))

            var innerRight = Path()
            innerRight.move(to: center)
            innerRight.addArc(center: center, radius: innerRadius,
                              startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            innerRight.closeSubpath()
            context.fill(innerRight, with: .color(color))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct SettingsSidebarIcon: View {
    let page: SettingsPage
    let selected: Bool
    var appearanceObserver: SystemIconAppearanceObserver
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5.5, style: .continuous)
        let mode = appearanceObserver.mode(for: colorScheme)
        let darkSurface = isDarkSurface(mode)
        let highContrast = contrast == .increased

        ZStack {
            badgeBackground(shape: shape, mode: mode, highContrast: highContrast)
            glyphView(mode: mode, highContrast: highContrast)
        }
        .frame(width: 20, height: 20)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                borderGradient(mode: mode, highContrast: highContrast),
                lineWidth: highContrast ? 0.8 : 0.5
            )
        }
        .shadow(
            color: .black.opacity(shadowOpacity(mode: mode, darkSurface: darkSurface)),
            radius: 0.4,
            x: 0,
            y: 0.5
        )
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func glyphView(mode: SystemIconAppearanceMode, highContrast: Bool) -> some View {
        let color = glyphColor(mode: mode, highContrast: highContrast)
        if page == .appearance {
            AppearanceContrastGlyph(color: color, size: page.sidebarSymbolSize)
        } else {
            Image(systemName: page.symbol)
                .font(.system(size: page.sidebarSymbolSize, weight: page.sidebarSymbolWeight))
                .imageScale(.medium)
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(color)
        }
    }

    private func shadowOpacity(mode: SystemIconAppearanceMode, darkSurface: Bool) -> Double {
        switch mode {
        case .clear(let isDark): isDark ? 0.08 : 0.04
        case .dark: 0.14
        case .regular, .tinted: darkSurface ? 0.16 : 0.08
        }
    }

    private func isDarkSurface(_ mode: SystemIconAppearanceMode) -> Bool {
        switch mode {
        case .regular: colorScheme == .dark
        case .dark: true
        case .clear(let isDark): isDark
        case .tinted(let isDark, _): isDark
        }
    }

    @ViewBuilder
    private func badgeBackground(shape: RoundedRectangle, mode: SystemIconAppearanceMode, highContrast: Bool) -> some View {
        switch mode {
        case .regular:
            let gradient = page.sidebarBadgeGradient
            shape.fill(LinearGradient(
                colors: [Color(nsColor: gradient.top), Color(nsColor: gradient.bottom)],
                startPoint: .top,
                endPoint: .bottom
            ))
        case .dark:
            shape.fill(LinearGradient(
                colors: [Color(white: highContrast ? 0.23 : 0.20), Color(white: highContrast ? 0.15 : 0.155)],
                startPoint: .top,
                endPoint: .bottom
            ))
        case .clear(let isDark):
            let fill = isDark
                ? Color(nsColor: NSColor(srgbRed: 0.168, green: 0.168, blue: 0.168, alpha: 1))
                : Color(nsColor: NSColor(srgbRed: 0.96, green: 0.96, blue: 0.97, alpha: 1))
            shape.fill(fill)
        case .tinted(let isDark, let tint):
            let base: Color = isDark ? SystemIconStyleResolver.subduedDarkColor(tint) : Color(nsColor: tint)
            let top = isDark ? base.mix(with: .white, by: 0.08) : base.mix(with: .white, by: 0.14)
            let bottom = isDark ? base.mix(with: .black, by: 0.16) : base.mix(with: .black, by: 0.08)
            shape.fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
        }
    }

    private func glyphColor(mode: SystemIconAppearanceMode, highContrast: Bool) -> Color {
        switch mode {
        case .regular:
            return Color.white.opacity(colorScheme == .dark && !highContrast ? 0.95 : 1)
        case .dark:
            return Color(nsColor: page.sidebarTintColor).mix(with: .white, by: highContrast ? 0.42 : 0.22)
        case .clear(let isDark):
            return isDark
                ? Color.white.opacity(highContrast ? 1.0 : 0.91)
                : Color.black.opacity(highContrast ? 0.95 : 0.80)
        case .tinted(let isDark, _):
            return Color.white.opacity(isDark && !highContrast ? 0.95 : 1)
        }
    }

    private func borderGradient(mode: SystemIconAppearanceMode, highContrast: Bool) -> LinearGradient {
        if highContrast {
            let edge = Color.primary.opacity(0.40)
            return LinearGradient(colors: [edge, edge], startPoint: .top, endPoint: .bottom)
        }
        switch mode {
        case .dark:
            return LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom)
        case .clear(let isDark):
            return LinearGradient(
                colors: isDark
                    ? [Color.white.opacity(0.095), Color.white.opacity(0.095)]
                    : [Color.black.opacity(0.08), Color.black.opacity(0.14)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .regular, .tinted:
            return LinearGradient(colors: [Color.white.opacity(0.18), Color.black.opacity(0.12)], startPoint: .top, endPoint: .bottom)
        }
    }
}

// MARK: - Halbinsel Reusable Settings Rows & Controls

struct SettingsRow<Control: View, Leading: View>: View {
    let title: String
    let detail: String
    var titleDisabled: Bool = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var control: Control

    init(title: String, detail: String, titleDisabled: Bool = false, @ViewBuilder control: () -> Control) where Leading == EmptyView {
        self.title = title
        self.detail = detail
        self.titleDisabled = titleDisabled
        self.leading = EmptyView()
        self.control = control()
    }

    init(title: String, detail: String, titleDisabled: Bool = false, @ViewBuilder leading: () -> Leading, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.titleDisabled = titleDisabled
        self.leading = leading()
        self.control = control()
    }

    var body: some View {
        LabeledContent {
            control
        } label: {
            HStack(alignment: .center, spacing: 11) {
                leading
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(titleDisabled ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !detail.isEmpty {
                        Text(detail)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }
        }
    }
}

struct SettingsSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String
    var fractionDigits = 1
    var step: Double? = nil
    var defaultValue: Double? = nil
    var leadingLabel: String? = nil
    var trailingLabel: String? = nil

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 10) {
                sliderControl
                    .accessibilityLabel(title)
                    .accessibilityValue(formatted)
                    .frame(minWidth: 92, idealWidth: 148, maxWidth: 184)
                Text(formatted)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .frame(minWidth: 48, alignment: .trailing)
                    .layoutPriority(1)
                    .accessibilityHidden(true)
                if let defaultValue {
                    Button { value = defaultValue } label: {
                        Image(systemName: "arrow.counterclockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Reset \(title.lowercased()) to default")
                    .accessibilityLabel("Reset \(title.lowercased()) to default")
                    .disabled(abs(value - defaultValue) <= 1e-4)
                    .layoutPriority(1)
                }
            }
            if leadingLabel != nil || trailingLabel != nil {
                HStack(spacing: 0) {
                    Text(leadingLabel ?? "")
                    Spacer(minLength: 8)
                    Text(trailingLabel ?? "")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(minWidth: 92, idealWidth: 148, maxWidth: 184)
                .padding(.trailing, defaultValue == nil ? 58 : 84)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var sliderControl: some View {
        if let step {
            Slider(value: $value, in: range, step: step)
        } else {
            Slider(value: $value, in: range)
        }
    }

    private var formatted: String {
        value.formatted(.number.precision(.fractionLength(fractionDigits))) + unit
    }
}

enum StatusTone: Equatable {
    case granted
    case warning
    case denied
    case neutral

    var symbol: String {
        switch self {
        case .granted: "checkmark.circle.fill"
        case .warning: "exclamationmark.circle.fill"
        case .denied: "xmark.circle.fill"
        case .neutral: "circle.dashed"
        }
    }

    var color: Color {
        switch self {
        case .granted: .green
        case .warning: .orange
        case .denied: .red
        case .neutral: .secondary
        }
    }
}

struct StatusBadge: View {
    let tone: StatusTone
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: tone.symbol)
                .font(.callout)
                .foregroundStyle(tone.color)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .foregroundStyle(tone == .denied ? .primary : .secondary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}

struct OptionCardPicker<Option: Hashable & Identifiable>: View {
    let title: String
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    let symbol: (Option) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            HStack(spacing: 8) {
                ForEach(options) { option in
                    let selected = selection == option
                    Button {
                        selection = option
                    } label: {
                        VStack(spacing: 5) {
                            Image(systemName: symbol(option))
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(selected ? Color.accentColor : .primary)
                            Text(label(option))
                                .font(.caption)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .foregroundStyle(selected ? .primary : .secondary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(
                            selected ? Color.accentColor.opacity(0.13) : Color.primary.opacity(0.045),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.09))
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

struct SearchHighlightModifier: ViewModifier {
    let active: Bool
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .listRowBackground(
                active
                    ? RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.18 : 0.12))
                    : nil
            )
    }
}

/// Official-style minimal Spotify mark for attribution per Spotify Design Guidelines.
struct SpotifyGlyph: View {
    var size: CGFloat = 16
    var color: Color = Color(nsColor: NSColor(srgbRed: 0.114, green: 0.725, blue: 0.329, alpha: 1))

    var body: some View {
        Canvas { ctx, sz in
            let rect = CGRect(origin: .zero, size: sz)
            ctx.fill(Path(ellipseIn: rect), with: .color(color))

            let w = sz.width
            let h = sz.height
            let stroke = StrokeStyle(lineWidth: max(1.1, w * 0.085), lineCap: .round)

            func drawArc(yFrac: CGFloat, xInset: CGFloat, lift: CGFloat) {
                var p = Path()
                p.move(to: CGPoint(x: w * xInset, y: h * yFrac))
                p.addQuadCurve(
                    to: CGPoint(x: w * (1 - xInset), y: h * (yFrac + 0.05)),
                    control: CGPoint(x: w * 0.5, y: h * (yFrac - lift))
                )
                ctx.stroke(p, with: .color(.black.opacity(0.88)), style: stroke)
            }
            drawArc(yFrac: 0.38, xInset: 0.22, lift: 0.10)
            drawArc(yFrac: 0.54, xInset: 0.26, lift: 0.085)
            drawArc(yFrac: 0.69, xInset: 0.30, lift: 0.07)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
