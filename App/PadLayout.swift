import SwiftUI
import GarlicCore

enum PadPage: Hashable {
    case games, community, activity, settings
    /// Two pages of the settings that other pages lead to.
    case console, storage
    case game(String)
}

/// One page at a time. What is running stands along the bottom.
struct PadRootView<Page: View>: View {
    @ObservedObject var model: Model
    let page: PadPage
    let look: PadLook
    let showWork: () -> Void
    let showTransfer: () -> Void
    @ViewBuilder let content: (PadPage) -> Page

    var body: some View {
        VStack(spacing: 0) {
            content(page).frame(maxWidth: .infinity, maxHeight: .infinity)
            BottomBar(model: model, work: model.workProgress, counter: model.transferCounter, look: look, showWork: showWork, showTransfer: showTransfer)
        }
        .background(look.ground.ignoresSafeArea())
        .tint(look.accent)
        .onAppear { model.refreshLibrary() }
    }
}
