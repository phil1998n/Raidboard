// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// Colours, type and building blocks from Android 1.3 (Theme.kt, Blocks.kt).
/// Every page of a connected server is made of these parts only.
extension Color {
    private static func pair(_ light: Int, _ dark: Int) -> Color {
        func color(_ rgb: Int) -> UIColor {
            UIColor(red: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                    blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        let day = color(light), night = color(dark)
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? night : day })
    }

    static let raidSoft = pair(0xEFEDEB, 0x2D2A29)
    static let raidText = pair(0x1C1B1B, 0xF6F4F3)
    static let raidMuted = pair(0x6A6461, 0xACA5A1)
    static let raidTrack = pair(0xDAD6D3, 0x45403E)
    static let raidOnAction = pair(0xFFFFFF, 0x1C1B1B)
    static let raidNavigation = pair(0x1C1B1B, 0x2D2A29)
    static let raidGood = pair(0x2F7038, 0x86CF8C)
    static let raidWarning = pair(0x8A4B00, 0xFFB36B)
    static let raidBad = pair(0xB81414, 0xFF8A80)
    static let raidDanger = Color(red: 214 / 255, green: 31 / 255, blue: 31 / 255)
}

extension Font {
    /// Instrument Sans in the sizes of the Android app, scaled by Dynamic Type.
    static func raid(_ size: CGFloat, _ weight: Font.Weight = .regular,
                     relativeTo style: Font.TextStyle = .body) -> Font {
        .custom("InstrumentSans-Regular", size: size, relativeTo: style).weight(weight)
    }

    static let raidScreen = raid(30, .semibold, relativeTo: .title)
    static let raidHeadline = raid(28, .semibold, relativeTo: .title)
    static let raidSection = raid(20, .semibold, relativeTo: .title3)
    static let raidTitle = raid(17, .semibold, relativeTo: .headline)
    static let raidBody = raid(16)
    static let raidAction = raid(17, .medium, relativeTo: .headline)
    static let raidLabel = raid(15, .medium, relativeTo: .subheadline)
    static let raidSmall = raid(14, relativeTo: .subheadline)
}

enum Gutter {
    static let page: CGFloat = 20
    static let gap: CGFloat = 16
    /// Height of the floating navigation above the home indicator.
    static let navigation: CGFloat = 84
}

extension View {
    func raidCard(padding: CGFloat = 20, radius: CGFloat = 28) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background {
                // On the shape only, otherwise everything on the card casts one too.
                RoundedRectangle(cornerRadius: radius).fill(Color.raidCard)
                    .shadow(color: .black.opacity(0.05), radius: 12, y: 5)
            }
            .contentShape(.rect(cornerRadius: radius))
    }

    /// The same look for the few native lists and forms that remain.
    func raidList() -> some View {
        scrollContentBackground(.hidden)
            .background(Color.raidBackground)
            .font(.raidBody)
    }
}

struct IconDisc: View {
    let symbol: String
    var fill = Color.raidSoft
    var tint = Color.raidText
    var size: CGFloat = 48

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.4, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(fill, in: Circle())
            .accessibilityHidden(true)
    }
}

/// A round button without its own text. The label is read by VoiceOver.
struct RoundLabel: View {
    let symbol: String
    var fill = Color.raidCard
    var tint = Color.raidText
    var size: CGFloat = 52
    var dot = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.38, weight: .medium))
            .foregroundStyle(tint)
            .overlay(alignment: .topTrailing) {
                if dot {
                    Circle().fill(Color.raidOrange).frame(width: 9, height: 9)
                        .overlay { Circle().strokeBorder(fill, lineWidth: 1.5) }
                        .offset(x: 3, y: -2)
                }
            }
            .frame(width: size, height: size)
            .background(fill, in: Circle())
            .contentShape(Circle())
    }
}

/// Main action: 60 points high, with a round knob at the end.
struct PillLabel: View {
    enum Look { case action, dark, glass, danger }
    let title: LocalizedStringKey
    var symbol = "arrow.right"
    var look = Look.action
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let fill: Color = switch look {
        case .action: .raidText
        case .dark: .ink
        case .glass: .white.opacity(0.2)
        case .danger: .raidDanger
        }
        let text: Color = look == .action ? .raidOnAction : .white
        // Locked means quiet, but still readable.
        let quiet = !enabled && look == .action
        HStack(spacing: 8) {
            Color.clear.frame(width: 50, height: 1)
            Text(title).font(.raidAction).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                .foregroundStyle(quiet ? Color.raidMuted : (look == .danger ? Color.raidDanger : Color.ink))
                .frame(width: 50, height: 50)
                .background(quiet ? Color.raidCard : (look == .action || look == .dark ? Color.raidOrange : .white), in: Circle())
        }
        .foregroundStyle(quiet ? Color.raidMuted : text)
        .padding(5).frame(minHeight: 60)
        .background(quiet ? Color.raidTrack : fill, in: Capsule())
        .contentShape(Capsule())
        .opacity(enabled || quiet ? 1 : 0.45)
    }
}

/// Secondary action on a soft surface.
struct SoftLabel: View {
    let title: LocalizedStringKey
    var symbol: String?
    var tint = Color.raidText
    var fill = Color.raidSoft
    var wide = true
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).font(.system(size: 16, weight: .medium)) }
            Text(title).font(.raidLabel).multilineTextAlignment(.center)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 20).padding(.vertical, 8)
        .frame(maxWidth: wide ? .infinity : nil, minHeight: 48)
        .background(fill, in: Capsule())
        .contentShape(Capsule())
        .opacity(enabled ? 1 : 0.45)
    }
}

struct Tabs<Choice: Hashable>: View {
    struct Item { let value: Choice; let title: LocalizedStringKey; let id: String }
    let items: [Item]
    @Binding var selection: Choice

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(items, id: \.value) { item in
                    let active = item.value == selection
                    Button { selection = item.value } label: {
                        Text(item.title).font(.raidLabel)
                            .foregroundStyle(active ? Color.raidOnAction : .raidText)
                            .padding(.horizontal, 20).frame(minHeight: 48)
                            .background(active ? Color.raidText : .raidCard, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .accessibilityIdentifier(item.id)
                }
            }
            .padding(.horizontal, Gutter.page)
        }
        .scrollIndicators(.hidden)
        .padding(.horizontal, -Gutter.page)
    }
}

/// Icon, title, one line of text and an optional end.
struct IconRow<Leading: View, Trailing: View>: View {
    let title: Text
    let text: Text?
    var tint = Color.raidText
    var textTint = Color.raidMuted
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            leading()
            VStack(alignment: .leading, spacing: 2) {
                title.font(.raidTitle).foregroundStyle(tint)
                if let text { text.font(.raidSmall).foregroundStyle(textTint) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .contentShape(Rectangle())
    }
}

extension IconRow where Trailing == Chevron {
    init(_ title: Text, _ text: Text?, @ViewBuilder leading: @escaping () -> Leading) {
        self.init(title: title, text: text, leading: leading, trailing: { Chevron() })
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.raidMuted).accessibilityHidden(true)
    }
}

/// Small label above a value.
struct Fact: View {
    let label: Text
    let value: Text
    var tint = Color.raidText

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            label.font(.raidSmall).foregroundStyle(Color.raidMuted)
            value.font(.raid(20, .semibold, relativeTo: .title3)).monospacedDigit().foregroundStyle(tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct SectionTitle: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View {
        Text(text).font(.raidSection).foregroundStyle(Color.raidText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

struct MessageCard: View {
    let symbol: String
    var title: LocalizedStringKey?
    let text: Text
    var fill = Color.raidSoft
    var tint = Color.raidText

    var body: some View {
        VStack(spacing: 8) {
            IconDisc(symbol: symbol, fill: fill, tint: tint, size: 72).padding(.bottom, 8)
            if let title { Text(title).font(.raid(22, .semibold, relativeTo: .title2)) }
            text.font(.raidBody).foregroundStyle(title == nil ? Color.raidText : .raidMuted)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .raidCard(padding: 24)
    }
}

enum Moment {
    /// Only the time today, otherwise with the date.
    static func text(_ date: Date) -> String {
        date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }
}

/// What the page header knows about the connection. One place for the whole
/// server, so no page needs its own status bar.
struct LiveStatus {
    /// Older readings are on screen while the server is being asked again.
    var updatingSince: Date?
    /// The readings this page leads with could not be confirmed.
    var failedSince: Date?
    var failed = false
    var retry: @MainActor () -> Void = {}
    var refresh: @MainActor () async -> Void = {}
}

extension EnvironmentValues {
    @Entry var liveStatus = LiveStatus()
}

struct LivePage<Buttons: View, Content: View>: View {
    let title: Text
    var titleID = "pageTitle"
    var subtitle: Text?
    var subtitleID = "pageSubtitle"
    var switchServer: (() -> Void)?
    @ViewBuilder let buttons: () -> Buttons
    @ViewBuilder let content: () -> Content
    @Environment(\.liveStatus) private var status

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Gutter.gap) {
                header
                if status.failed { StaleNote() }
                content()
            }
            .padding(.horizontal, Gutter.page)
            .padding(.top, 8).padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Color.raidBackground)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable { await status.refresh() }
        .aboveNavigation()
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    title.font(.raidScreen).tracking(-0.7).foregroundStyle(Color.raidText)
                        .lineLimit(2).minimumScaleFactor(0.7)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier(titleID)
                        .onTapGesture { switchServer?() }
                    if let switchServer {
                        Button(action: switchServer) {
                            Image(systemName: "chevron.down").font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.raidText)
                                .frame(width: 36, height: 40).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Switch server").accessibilityIdentifier("serverSwitcher")
                    }
                }
                if let since = status.updatingSince {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(.raidOrange)
                        Text("Updating, as of \(Moment.text(since))").accessibilityIdentifier("serverUpdatingSince")
                    }
                    .font(.raidBody).foregroundStyle(Color.raidMuted)
                } else if let subtitle {
                    subtitle.font(.raidBody).foregroundStyle(Color.raidMuted).accessibilityIdentifier(subtitleID)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons()
        }
        .buttonStyle(.plain)
        .padding(.bottom, 2)
    }
}

extension LivePage where Buttons == EmptyView {
    init(title: Text, subtitle: Text?, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, subtitle: subtitle, buttons: { EmptyView() }, content: content)
    }
}

/// The readings below are old. This has to come before them.
struct StaleNote: View {
    @Environment(\.liveStatus) private var status

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "wifi.slash").font(.system(size: 18, weight: .medium)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                if let since = status.failedSince {
                    Text("Not current. Last updated at \(Moment.text(since)).").accessibilityIdentifier("serverStale")
                } else {
                    Text("Not current.").accessibilityIdentifier("serverStale")
                }
                Text("The server did not answer. Raidboard keeps trying.").font(.raidSmall)
            }
            .font(.raid(15, .semibold, relativeTo: .subheadline))
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { status.retry() } label: {
                RoundLabel(symbol: "arrow.clockwise", fill: .ink, tint: .white, size: 48)
            }
            .buttonStyle(.plain).accessibilityLabel("Try again").accessibilityIdentifier("serverRetry")
        }
        .foregroundStyle(Color.ink)
        .padding(.leading, 18).padding(12)
        .background(Color.raidOrange, in: .rect(cornerRadius: 28))
    }
}

extension View {
    /// Keeps the end of a page reachable above the floating navigation.
    /// A NavigationStack does not pass an outer inset on to its pages.
    func aboveNavigation() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: Gutter.navigation).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// The main step inside a system list, such as the sign-in.
/// Like `.plain`, but leaves the look of a locked button to its label.
/// The system would fade it a second time until nobody can read it.
struct RaidButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.contentShape(Rectangle()).opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension ButtonStyle where Self == RaidButtonStyle {
    static var raid: RaidButtonStyle { RaidButtonStyle() }
}

private struct PillStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: 50, height: 1)
            configuration.label.font(.raidAction).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            Image(systemName: "arrow.right").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color.ink)
                .frame(width: 50, height: 50).background(Color.raidOrange, in: Circle()).accessibilityHidden(true)
        }
        .foregroundStyle(Color.raidOnAction)
        .padding(5).frame(minHeight: 60)
        .background(Color.raidText, in: Capsule()).contentShape(Capsule())
        .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

extension View {
    func mainStep() -> some View {
        buttonStyle(PillStyle())
            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            .listRowSeparator(.hidden)
    }
}
