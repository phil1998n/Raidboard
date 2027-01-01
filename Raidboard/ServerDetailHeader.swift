// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// A nested navigation bar asserted in UIKit when backgrounding removed
/// both a server route and its sheet together. These sheets need no stack.
struct ServerDetailHeader: View {
    let title: LocalizedStringKey
    let closeID: String
    let close: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: close) {
                Label("Close", systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
                    .background(.background, in: Circle())
            }.accessibilityIdentifier(closeID)
            Spacer(minLength: 0)
            Text(title).font(.headline).multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("serverDetailHeading")
            Spacer(minLength: 44)
        }.padding(.horizontal, 16).padding(.top, 12)
    }
}
