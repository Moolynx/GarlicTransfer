import SwiftUI
import GarlicCore

enum PadPage: Hashable {
    case games, swap, activity, settings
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
            WorkBar(model: model, work: model.workProgress, look: look, show: showWork)
            TransferBar(model: model, counter: model.transferCounter, look: look, show: showTransfer)
        }
        .background(look.ground.ignoresSafeArea())
        .tint(look.accent)
        .onAppear { model.refreshLibrary() }
    }
}

/// The line along the bottom while the app decrypts, encrypts or re-signs, and
/// while such work waits. Tapping it shows every save.
struct WorkBar: View {
    @ObservedObject var model: Model
    @ObservedObject var work: WorkProgressStore
    let look: PadLook
    let show: () -> Void

    private func bar<Buttons: View>(_ title: String, _ detail: String, share: Double, @ViewBuilder _ buttons: () -> Buttons) -> some View {
        HStack(spacing: 20) {
            Button(action: show) {
                HStack(spacing: 12) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            Text(verbatim: title).font(.subheadline.weight(.medium))
                            Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: title).font(.subheadline.weight(.medium))
                            Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }.foregroundStyle(Color.primary).frame(minHeight: 52).contentShape(Rectangle())
            }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityHint(Text("Shows every save"))
            HStack(spacing: 24) { buttons() }.font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).buttonStyle(.plain).fixedSize()
        }
        .padding(.horizontal, 32).background(.bar, ignoresSafeAreaEdges: [.horizontal, .bottom])
        .overlay(alignment: .top) {
            GeometryReader { space in
                ZStack(alignment: .leading) {
                    Color.primary.opacity(0.1)
                    look.accent.frame(width: space.size.width * min(1, max(0, share)))
                }
            }.frame(height: 2)
        }
    }
    private func button(_ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
    }
    private func words(_ rest: Model.RestingWork) -> String {
        let count = rest.count == 1 ? "1 save" : "\(rest.count) saves"
        switch rest.operation {
        case .decrypt: return count + " to decrypt"
        case .encrypt: return count + " to encrypt"
        case .resign: return count + " to re-sign"
        }
    }

    var body: some View {
        if let display = work.display {
            bar(display.title, display.detail, share: display.current ?? display.overall) {
                button("Pause") { model.pause() }
                button("Show", show)
            }
        } else if let rest = model.restingWork {
            let waits = model.waitingForPS5.contains(rest.operation)
            bar(rest.paused ? "Paused" : "Waiting", waits ? "Starts when your PS5 is done" : words(rest), share: 0) {
                button("Cancel") { model.stop(rest.operation) }
                if !waits { button(rest.paused ? "Resume" : "Start") { model.start(rest.operation) }.disabled(!model.signedIn) }
            }
        }
    }
}
