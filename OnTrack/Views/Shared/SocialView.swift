import SwiftUI

struct SocialView: View {
    @EnvironmentObject private var themeManager: ThemeManager
    @State private var selectedSegment = 0

    var body: some View {
        ZStack(alignment: .top) {
            // Background
            AuroraBackground()

            VStack(spacing: 0) {
                // Segment picker
                AuroraSegmented(options: [("Groups", 0), ("Friends", 1)], selection: $selectedSegment)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                                // Both pages stay built; the switch cross-fades. The old paging TabView fell out of
                // step with the switch when a tap landed mid-swipe.
                ZStack {
                    GroupListView()
                        .auroraPage(isActive: selectedSegment == 0)
                    FriendsTabView()
                        .auroraPage(isActive: selectedSegment == 1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.2), value: selectedSegment)
            }
        }
    }
}
