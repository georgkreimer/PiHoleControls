import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: PiHoleStore
    @State private var contentHeight: CGFloat = 600

    private var maximumHeight: CGFloat { max(300, (NSScreen.main?.visibleFrame.height ?? 800) - 120) }

    var body: some View {
        ScrollView {
            SettingsContentView(store: store)
                .fixedSize(horizontal: false, vertical: true)
                .background(HeightReader { contentHeight = $0 })
        }
        .frame(width: 360, height: min(max(contentHeight, 1), maximumHeight))
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(.easeOut(duration: 0.35), value: contentHeight)
    }
}
