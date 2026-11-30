import SwiftUI

private struct GLMReadout: View {
    let source: UsageSource
    let compact: Bool
    let dismiss: () -> Void
    @AppStorage(UsageSource.loginKey) private var login = GLMReport.all
    @AppStorage(CodexTheme.storageKey) private var themeName = CodexTheme.astra.rawValue
    @State private var report: GLMReport?
    @State private var loaded = false
    private var theme: CodexTheme { CodexTheme.named(themeName) ?? .astra }
    private var totals: GLMTotals? { report?.totals(source.model, login: login) }

    private var allowance: GLMAllowance? {
        guard let balance = report?.balance, login == GLMReport.all || login == balance.login,
              let allowance = balance.allowances[source.model], allowance.expires > Date() else { return nil }
        return allowance
    }
    private var remaining: Double? {
        if let allowance { return allowance.remaining / allowance.total }
        guard let totals, let budget = report?.budget, budget > 0 else { return nil }
        return max(0, 1 - Double(totals.windowTokens) / Double(budget))
    }
    private var ringTitle: String { allowance == nil ? "Local budget left" : "Plan allowance left" }
    private var ringDetail: String {
        if let balance = report?.balance, allowance != nil {
            return "Current ZCode login · as of " + balance.date.formatted(date: .omitted, time: .shortened)
        }
        guard let report else { return "Reading ZCode usage…" }
        return "\(report.budget.formatted(.number.notation(.compactName))) tokens · rolling \(report.hours.formatted()) hours"
    }
    private func ring(_ size: CGFloat) -> some View {
        UsageRingView(percentRemaining: remaining ?? 0, size: size, lineWidth: max(2, size * 0.085),
                      theme: theme, isAvailable: remaining != nil)
            .accessibilityLabel(source.rawValue + " " + ringTitle)
    }

    var body: some View {
        Group {
            if compact {
                GeometryReader { geo in
                    let size = geo.size
                    let shortSide = min(size.width, size.height)
                    let wide = size.width > size.height * 1.5
                    let tall = size.height > size.width * 1.5
                    let inset = min(8, max(3, shortSide * (wide ? 0.15 : 0.08)))
                    let diameter = min(38, shortSide * (wide ? 0.57 : 0.53))
                    let layout = wide ? AnyLayout(HStackLayout(spacing: 5)) : AnyLayout(VStackLayout(spacing: 2))
                    layout {
                        ring(diameter)
                            .padding(2) // The ring's centered stroke extends beyond its frame.
                        VStack(alignment: wide ? .leading : .center, spacing: 1) {
                            Text(source.rawValue)
                                .font(.system(size: wide ? 11 : 8, weight: .bold, design: .rounded))
                            if wide || tall {
                                ViewThatFits(in: .horizontal) {
                                    Text(ringTitle).fixedSize()
                                    Text(allowance == nil ? "Local budget" : "Plan left").fixedSize()
                                    Text(allowance == nil ? "Budget" : "Plan")
                                }
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.82))
                            }
                        }
                        .lineLimit(1).minimumScaleFactor(0.82)
                    }
                    .padding(.horizontal, inset)
                    .padding(.vertical, min(4, inset))
                    .frame(width: size.width, height: size.height)
                    .foregroundStyle(.white).shadow(color: .black, radius: 2)
                }
                .help(source.rawValue + " · " + ringTitle + " · " + ringDetail)
            } else {
                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("ZCode").font(.caption).foregroundStyle(theme.accent)
                            Text(source.rawValue).font(.title.bold())
                        }
                        Spacer()
                        CodexThemeMenu(selection: $themeName)
                        Button(action: dismiss) { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).accessibilityLabel("Close panel")
                    }
                    Picker("Login", selection: $login) {
                        Text("All logins").tag(GLMReport.all)
                        ForEach(Array(Set((report?.roster ?? []) + ([GLMReport.all, GLMReport.unknown].contains(login) ? [] : [login]))).sorted(), id: \.self) {
                            Text(GLMReport.name($0)).tag($0)
                        }
                        Text("Unattributed").tag(GLMReport.unknown)
                    }
                    HStack(spacing: 14) {
                        ring(46)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ringTitle).font(.headline)
                            Text(ringDetail).font(.caption).foregroundStyle(theme.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(theme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                    if let totals {
                        metric("Last 24 hours", totals.day)
                        metric("Last 7 days", totals.week)
                        if login == GLMReport.all, let report {
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Tokens by login · Last 7 days").font(.headline)
                                ForEach(report.roster + [GLMReport.unknown], id: \.self) { account in
                                    Button {
                                        login = account
                                    } label: {
                                        HStack {
                                            Text(GLMReport.name(account))
                                            Spacer()
                                            Text(report.totals(source.model, login: account).week.tokens.formatted())
                                                .monospacedDigit()
                                            Image(systemName: "chevron.right").font(.caption2)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(12)
                            .background(Color.black.opacity(theme.usesWallpaper ? 0.52 : 0.30), in: RoundedRectangle(cornerRadius: 12))
                        }
                        Text("Completed requests recorded on this Mac. Requests without a verified login appear under Unattributed.")
                            .font(.caption).foregroundStyle(theme.secondaryText)
                    } else if loaded {
                        Text("ZCode usage unavailable").font(.headline)
                        Text("The local ZCode usage database could not be read.").font(.caption)
                    } else { ProgressView("Reading ZCode usage…") }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .environment(\.colorScheme, .dark)
            }
        }
        .task {
            while !Task.isCancelled {
                report = await ZCodeUsageStore.shared.read()
                loaded = true
                try? await Task.sleep(for: .seconds(12))
            }
        }
    }

    private func metric(_ label: String, _ period: GLMPeriod) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.headline).foregroundStyle(theme.accent)
            Text("\(period.tokens.formatted()) tokens").font(.title2.bold()).monospacedDigit()
            Text("\(period.requests.formatted()) completed requests").font(.caption).foregroundStyle(theme.secondaryText)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(theme.usesWallpaper ? 0.52 : 0.30), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct UsageDock: View {
    let size: CGSize
    let isVertical: Bool
    @AppStorage(UsageSource.key) private var source = UsageSource.chatGPT
    var body: some View {
        Group {
            if source == .chatGPT { CodexTrackerCompactView(size: size, isVertical: isVertical) }
            else { GLMReadout(source: source, compact: true, dismiss: {}).frame(width: size.width, height: size.height) }
        }
        .contextMenu {
            Picker("Track usage", selection: $source) {
                ForEach(UsageSource.allCases) { Text($0.rawValue).tag($0) }
            }
        }
    }
}

struct UsagePanel: View {
    @AppStorage(CodexV6Preferences.sparkleIntensityKey) private var sparkle = 1.0
    @AppStorage(CodexV6Preferences.glowIntensityKey) private var glow = 1.0
    @AppStorage(CodexV6Preferences.animationsEnabledKey) private var animated = true
    @AppStorage(CodexV6Preferences.highContrastKey) private var highContrast = false
    let dismiss: () -> Void
    @AppStorage(UsageSource.key) private var source = UsageSource.chatGPT
    @AppStorage(CodexTheme.storageKey) private var themeName = CodexTheme.astra.rawValue
    private var theme: CodexTheme { CodexTheme.named(themeName) ?? .astra }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 3) {
                ForEach(UsageSource.allCases) { option in
                    let selected = option == source
                    Button {
                        source = option
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: option == .chatGPT ? "bubble.left.and.bubble.right" : "cpu")
                                .font(.system(size: 10, weight: .semibold))
                            Text(option.rawValue).font(.system(size: 12, weight: selected ? .bold : .medium))
                        }
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .foregroundStyle(selected ? theme.base : .white.opacity(0.85))
                        .background {
                            if selected {
                                Capsule().fill(LinearGradient(colors: [theme.accent, theme.colors[2]],
                                                              startPoint: .leading, endPoint: .trailing))
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Track " + option.rawValue)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(3)
            .background(.black.opacity(0.36), in: Capsule())
            .padding(.horizontal, 12).padding(.vertical, 4)
            if source == .chatGPT { CodexTrackerPanelView(dismiss: dismiss) }
            else { GLMReadout(source: source, compact: false, dismiss: dismiss) }
        }
        .frame(width: 350, height: 680)
        .background {
            CodexThemeBackground(theme: theme)
                .environment(\.codexVisualTuning, CodexV6VisualTuning(sparkleIntensity: sparkle, glowIntensity: glow,
                    animationsEnabled: animated, highContrast: highContrast))
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}
