// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// The original project illustrations are bundled verbatim. Keep a legible
/// background even if an image cannot be decoded.
struct ServerArt: View {
    enum Motif: String {
        case welcome = "hero_welcome"
        case tower = "hero_server"
        case studio = "hero_server_alt"
    }

    let motif: Motif

    var body: some View {
        GeometryReader { proxy in
            if let path = Bundle.main.path(forResource: motif.rawValue, ofType: "webp"),
               let image = UIImage(contentsOfFile: path) {
                Image(uiImage: image)
                    .resizable().scaledToFill()
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                    .clipped()
            } else {
                LinearGradient(colors: [.raidOrange, .ink], startPoint: .top, endPoint: .bottom)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct WelcomeScreen: View {
    let open: () -> Void
    let credits: () -> Void
    let server: () -> Void
    private let night = Color(red: 18 / 255, green: 10 / 255, blue: 7 / 255)

    var body: some View {
        GeometryReader { bounds in
            let wide = bounds.size.width > bounds.size.height
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Your server in your pocket")
                        .font(.raid(40, .semibold, relativeTo: .largeTitle)).tracking(-1.2)
                        .accessibilityAddTraits(.isHeader)
                    Text("Status, storage, containers and VMs of your Unraid server. View and control.")
                        .font(.raidBody).foregroundStyle(Color(red: 0.89, green: 0.83, blue: 0.79))
                        .padding(.bottom, 8)
                    Button(action: server) { WelcomePill(title: "Connect to server", main: true) }
                        .accessibilityIdentifier("openServer")
                    Button(action: open) { WelcomePill(title: "Open demo", main: false) }
                        .accessibilityIdentifier("openDemo")
                    Text("Free project, not made by Lime Technology.")
                        .font(.raidSmall).foregroundStyle(.white.opacity(0.75)).padding(.top, 4)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .padding(24)
                .frame(maxWidth: 480, alignment: .leading)
                .background {
                    if !wide {
                        LinearGradient(stops: [
                            .init(color: night.opacity(0), location: 0),
                            .init(color: night.opacity(0.93), location: 0.31),
                            .init(color: night, location: 0.58)
                        ], startPoint: .top, endPoint: .bottom)
                        .padding(.top, -130)
                    }
                }
                .padding(.top, wide ? 0 : bounds.size.height * 0.35)
                .frame(maxWidth: .infinity, minHeight: bounds.size.height, alignment: wide ? .center : .bottom)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: bounds.size.width * (wide ? 0.55 : 1))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .background {
                GeometryReader { canvas in
                    ZStack(alignment: .topLeading) {
                        night
                        ServerArt(motif: .welcome)
                            .frame(width: canvas.size.width * (wide ? 0.45 : 1),
                                   height: canvas.size.height * (wide ? 1 : 0.62))
                            .mask {
                                LinearGradient(stops: [
                                    .init(color: .black, location: wide ? 0.8 : 0.61),
                                    .init(color: .clear, location: 1)
                                ], startPoint: wide ? .leading : .top, endPoint: wide ? .trailing : .bottom)
                            }
                    }
                }.ignoresSafeArea()
            }
            .overlay(alignment: .topLeading) {
                Button(action: credits) {
                    Label("Credits", systemImage: "info.circle")
                        .labelStyle(.iconOnly).font(.title2)
                        .frame(width: 44, height: 44)
                        .foregroundStyle(.white)
                        .background(night.opacity(0.7), in: Circle())
                }
                .accessibilityIdentifier("credits")
                .padding(.horizontal, 20).padding(.top, 4)
            }
        }
    }
}

/// On the dark picture in both appearances, so the colours are fixed.
private struct WelcomePill: View {
    let title: LocalizedStringKey
    let main: Bool

    var body: some View {
        HStack(spacing: 8) {
            Color.clear.frame(width: 50, height: 1)
            Text(title).font(.raidAction).multilineTextAlignment(.center).frame(maxWidth: .infinity)
            Image(systemName: main ? "arrow.right" : "play.fill").font(.system(size: 18, weight: .semibold))
                .foregroundStyle(main ? Color.white : .ink)
                .frame(width: 50, height: 50).background(main ? Color.ink : .white, in: Circle())
        }
        .foregroundStyle(main ? Color.ink : .white)
        .padding(5).frame(minHeight: 60)
        .background(main ? Color.raidOrange : .white.opacity(0.16), in: Capsule())
        .contentShape(Capsule())
    }
}
