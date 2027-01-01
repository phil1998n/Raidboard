// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// A server's data can use the same presentation, but never a demo reader.
/// Only an explicit demo origin can create a synthetic detail or action.
enum DashboardOrigin: Equatable {
    case demo(DemoProfile)
    case server

    var sectionTitle: LocalizedStringKey { self == .server ? "Status" : "Demo · Read only" }
}

/// Floating navigation of Android 1.3. Only the selected tab shows its name.
/// VoiceOver and keyboard users still get one tab bar with every name.
struct FloatingNavigation: View {
    @Binding var area: DashboardArea
    let tabs: TabVisibility
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 0) {
            ForEach(DashboardArea.allCases.filter { tabs.visible($0, selected: area) }, id: \.self) { target in
                let active = target == area
                Button { area = target } label: {
                    HStack(spacing: 9) {
                        Image(systemName: target.symbol).font(.system(size: 19, weight: .medium))
                        if active, !textSize.isAccessibilitySize {
                            Text(target.title).font(.raidTitle).lineLimit(1).fixedSize()
                        }
                    }
                    .foregroundStyle(active ? Color.ink : .white)
                    .padding(.horizontal, active ? 16 : 0)
                    .frame(maxWidth: active ? nil : .infinity, minHeight: 54)
                    .background(active ? Color.raidOrange : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(target.title)
                .accessibilityIdentifier("tab-\(target)")
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityShowsLargeContentViewer { Label(target.title, systemImage: target.symbol) }
            }
        }
        .padding(7)
        .frame(maxWidth: 420)
        .background(Color.raidNavigation, in: Capsule())
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .padding(.horizontal, 16)
        .padding(.top, 30).padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(stops: [.init(color: .raidBackground.opacity(0), location: 0),
                                   .init(color: .raidBackground.opacity(0.94), location: 0.6)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom).allowsHitTesting(false)
        }
        .animation(.snappy(duration: 0.25), value: area)
    }
}

struct DashboardTabs<Content: View>: View {
    @Environment(ServerHome.self) private var home: ServerHome?
    @Binding var area: DashboardArea
    let tabs: TabVisibility
    @ViewBuilder let content: (DashboardArea) -> Content

    var body: some View {
        let floating = home != nil
        TabView(selection: $area) {
            ForEach(DashboardArea.allCases, id: \.self) { target in
                if tabs.visible(target, selected: area) {
                    Tab(target.title, systemImage: target.symbol, value: target) {
                        content(target)
                            .toolbarVisibility(floating ? .hidden : .automatic, for: .tabBar)
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if floating { FloatingNavigation(area: $area, tabs: tabs) }
        }
        .ignoresSafeArea(.keyboard, edges: floating ? .bottom : [])
    }
}
