import SwiftUI
import AppKit

// Shared by the panel and dock: AppStorage propagates palette changes immediately.
enum CodexTheme: String, CaseIterable, Identifiable {
    case astra = "Astra", luna = "Luna", sol = "Sol", terra = "Terra", goldenGate = "Golden Gate", rainbow = "Rainbow"
    case neonFold = "Neon Fold", citrus = "Citrus"
    static let storageKey = "widget.codex-project-tracker.modelTheme"
    static let opacityKey = "widget.codex-project-tracker.backgroundOpacity"
    static let glassKey = "widget.codex-project-tracker.frostedGlass"
    static func migrateSharedAppearance() {
        let defaults = UserDefaults.standard
        let migratedKey = "widget.codex-project-tracker.sharedAppearanceMigrated"
        guard !defaults.bool(forKey: migratedKey) else { return }
        if let saved = defaults.string(forKey: "widget.codex-project-tracker.v6.page-theme.overview"),
           let theme = named(saved) {
            defaults.set(theme.displayName, forKey: storageKey)
        }
        defaults.set(true, forKey: migratedKey)
    }
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .luna: return "Luna-6"
        case .sol: return "Sol-6"
        default: return rawValue
        }
    }

    // Keep saved page palettes stable while host settings display the new names.
    static func named(_ value: String) -> CodexTheme? {
        allCases.first { $0.rawValue == value || $0.displayName == value }
    }
    var symbol: String {
        switch self {
        case .astra: return "sparkles"
        case .luna: return "moon.fill"
        case .sol: return "sun.max.fill"
        case .terra: return "globe.americas.fill"
        case .goldenGate: return "sun.horizon.fill"
        case .neonFold: return "line.3.horizontal.decrease"
        case .citrus: return "capsule.portrait.fill"
        case .rainbow: return "rainbow"
        }
    }
    var usesWallpaper: Bool { self == .citrus || self == .neonFold }
    var secondaryText: Color {
        switch self {
        case .neonFold: return Color(red: 0.88, green: 0.85, blue: 0.93)
        case .citrus: return Color(red: 0.87, green: 0.92, blue: 0.83)
        default: return .secondary
        }
    }
    var accent: Color { colors[1] }
    // A shared interaction glow keeps model selection coherent while allowing
    // Golden Gate to stay inside its warm bronze palette.
    var sharedInteractionGlow: Color {
        if self == .citrus || self == .neonFold { return colors[0] }
        return self == .goldenGate
            ? Color(red: 0.78, green: 0.47, blue: 0.20)
            : Color(red: 0.54, green: 0.20, blue: 0.90)
    }
    var sparkleColor: Color {
        self == .goldenGate ? Color(red: 1.0, green: 0.84, blue: 0.58) : .white
    }
    var colors: [Color] {
        switch self {
        case .astra: return [Color(red: 0.38, green: 0.16, blue: 0.85), Color(red: 0.76, green: 0.48, blue: 1), Color(red: 0.98, green: 0.72, blue: 1)]
        case .luna: return [Color(red: 0.20, green: 0.36, blue: 0.90), Color(red: 0.40, green: 0.77, blue: 1), Color(red: 0.80, green: 0.91, blue: 1)]
        case .sol: return [Color(red: 0.85, green: 0.25, blue: 0.10), Color(red: 1, green: 0.61, blue: 0.20), Color(red: 1, green: 0.88, blue: 0.49)]
        case .terra: return [Color(red: 0.62, green: 0.36, blue: 0.19), Color(red: 0.30, green: 0.77, blue: 0.52), Color(red: 0.78, green: 0.87, blue: 0.56)]
        case .goldenGate: return [Color(red: 0.48, green: 0.23, blue: 0.09), Color(red: 0.88, green: 0.56, blue: 0.23), Color(red: 1.0, green: 0.83, blue: 0.54)]
        case .neonFold: return [Color(red: 0.44, green: 0.22, blue: 0.93), Color(red: 1, green: 0.53, blue: 0.81), Color(red: 1, green: 0.78, blue: 0.57), .cyan]
        case .citrus: return [Color(red: 0.52, green: 0.78, blue: 0.19), Color(red: 0.94, green: 0.94, blue: 0.39), Color(red: 0.52, green: 0.91, blue: 0.82)]
        case .rainbow: return [.pink, .orange, .yellow, .green, .cyan, .purple, .pink]
        }
    }
    var base: Color {
        switch self {
        case .astra: return Color(red: 0.055, green: 0.025, blue: 0.12)
        case .luna: return Color(red: 0.025, green: 0.055, blue: 0.12)
        case .sol: return Color(red: 0.13, green: 0.055, blue: 0.025)
        case .terra: return Color(red: 0.065, green: 0.08, blue: 0.045)
        case .goldenGate: return Color(red: 0.12, green: 0.055, blue: 0.028)
        case .neonFold: return Color(red: 0.055, green: 0.024, blue: 0.12)
        case .citrus: return Color(red: 0.08, green: 0.12, blue: 0.04)
        case .rainbow: return Color(red: 0.07, green: 0.055, blue: 0.10)
        }
    }
}

private struct CodexThemeKey: EnvironmentKey {
    static let defaultValue = CodexTheme.astra
}
extension EnvironmentValues {
    var codexTheme: CodexTheme {
        get { self[CodexThemeKey.self] }
        set { self[CodexThemeKey.self] = newValue }
    }
}

struct CodexThemeMenu: View {
    @Binding var selection: String
    @AppStorage(CodexTheme.opacityKey) private var opacity = 0.75
    @AppStorage(CodexTheme.glassKey) private var frosted = true
    @AppStorage(CodexHaptics.enabledKey) private var hapticsEnabled = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var isPresented = false
    private var theme: CodexTheme { CodexTheme.named(selection) ?? .astra }
    var body: some View {
        Button { isPresented.toggle() } label: {
            Image(systemName: "paintpalette.fill")
                .foregroundStyle(theme.accent)
                .frame(width: 24, height: 24)
                .background(theme.accent.opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Appearance").font(.headline)
                ForEach(CodexTheme.allCases) { option in
                    Button { selection = option.displayName } label: {
                        HStack {
                            Image(systemName: option.symbol).foregroundStyle(option.accent).frame(width: 18)
                            Text(option.displayName)
                            Spacer()
                            if theme == option { Image(systemName: "checkmark").foregroundStyle(option.accent) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(theme == option ? .isSelected : [])
                }
                Divider()
                HStack {
                    Text("Background opacity")
                    Spacer()
                    Text("\(Int((opacity * 100).rounded()))%")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                Slider(value: $opacity, in: 0.2...1, step: 0.05)
                    .accessibilityLabel("Background opacity")
                    .disabled(reduceTransparency)
                HStack {
                    Text("More transparent")
                    Spacer()
                    Text("Solid")
                }
                .font(.caption2).foregroundStyle(.secondary)
                Toggle("Frosted glass", isOn: $frosted)
                    .disabled(reduceTransparency)
                Toggle("Model selection haptics", isOn: $hapticsEnabled)
                if reduceTransparency {
                    Text("Reduce Transparency is enabled in macOS.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Text and controls stay fully visible.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(width: 250)
            .tint(theme.accent)
        }
        .help("Choose theme and transparency")
        .accessibilityLabel("Widget appearance")
        .accessibilityValue(theme.displayName)
    }
}

// Native behind-window material lets the desktop show through a transparent host.
private struct CodexFrostedBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .hudWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct CodexThemeBackground: View {
    let theme: CodexTheme
    @AppStorage(CodexTheme.opacityKey) private var opacity = 0.75
    @AppStorage(CodexTheme.glassKey) private var frosted = true
    @AppStorage("widget.codex-project-tracker.tintStrength") private var tint = 1.0
    @AppStorage("widget.codex-project-tracker.blurStrength") private var blur = 1.0
    @Environment(\.codexVisualTuning) private var tuning
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        ZStack {
            if frosted && !reduceTransparency {
                CodexFrostedBackdrop()
                    .opacity(min(max(blur, 0), 1))
            }
            theme.base.opacity(reduceTransparency ? 1 : min(max(opacity, tuning.highContrast ? 0.65 : 0.2), 1))
            if theme.usesWallpaper {
                theme.base.opacity(0.70)
            }
            RadialGradient(colors: [theme.accent.opacity(0.20), .clear], center: .topTrailing,
                           startRadius: 10, endRadius: 360)
                .opacity(min(max(tint, 0), 1.5))
            RadialGradient(colors: [theme.sharedInteractionGlow.opacity(0.13), .clear], center: .bottomLeading,
                           startRadius: 8, endRadius: 320)
                .opacity(min(max(tint, 0), 1.5))
            if theme.usesWallpaper {
                Canvas { context, size in
                    let motifHeight = theme == .citrus ? min(164, size.height) : size.height
                    drawWallpaper(&context, size: CGSize(width: size.width, height: motifHeight), theme: theme)
                }
                    .mask {
                        if theme == .neonFold {
                            LinearGradient(stops: [.init(color: .white.opacity(0.35), location: 0),
                                                   .init(color: .white.opacity(0.10), location: 0.24),
                                                   .init(color: .white.opacity(0.12), location: 0.67),
                                                   .init(color: .white, location: 1)],
                                           startPoint: .leading, endPoint: .trailing)
                            .mask(LinearGradient(stops: [.init(color: .white, location: 0),
                                                         .init(color: .white.opacity(0.7), location: 0.12),
                                                         .init(color: .clear, location: 0.25)],
                                                 startPoint: .top, endPoint: .bottom))
                        } else {
                            LinearGradient(stops: [.init(color: .white, location: 0),
                                                   .init(color: .white.opacity(0.55), location: 0.12),
                                                   .init(color: .clear, location: 0.25)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                    }
                    .opacity((tuning.highContrast ? 0.09 : 0.20) * min(max(tint, 0), 1.5))
            }
            CodexThemeAnimatedAtmosphere(theme: theme)
                .opacity(min(max(tint, 0), 1.5))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
