import SwiftUI
import GarlicCore

/// Asked before the PS5 is let go, wherever the button is.
struct DisconnectQuestion: ViewModifier {
    @ObservedObject var model: Model
    @Binding var asking: Bool

    func body(content: Content) -> some View {
        content.alert("Disconnect from PS5?", isPresented: $asking) {
            Button("Disconnect", role: .destructive) { model.disconnect() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your PS5 restarts by itself and is ready to play again.") }
    }
}

/// The one line along the bottom of every page: what the PS5 does with this iPad, and what
/// the app decrypts or encrypts. Tapping it shows more.
struct BottomBar: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    @ObservedObject var work: WorkProgressStore
    @ObservedObject var counter: TransferCounter
    let look: PadLook
    let showWork: () -> Void
    let showTransfer: () -> Void
    @State private var asking = false

    // MARK: Words

    /// "Decrypting 1 save, 62%"
    private var going: String? {
        guard let display = work.display, let operation = model.running ?? model.workRun?.operation else { return nil }
        let what: String
        switch operation {
        case .decrypt: what = "Decrypting"
        case .encrypt: what = "Encrypting"
        case .resign: what = "Re-signing"
        }
        return "\(what) \(display.count == 1 ? "1 save" : "\(display.count) saves"), \(Int((display.overall * 100).rounded(.down)))%"
    }
    private func detail(_ bar: TransferBarText) -> String {
        if model.transferKind == .get, model.consoleWaits || model.getPhase == .closing, let going { return going }
        guard let now = counter.now, now.done > 0 else { return bar.detail }
        return [privacyMode ? "" : bar.detail, "\(now.percent)%", TransferCounter.left(now) ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    private func words(_ rest: Model.RestingWork) -> String {
        let count = rest.count == 1 ? "1 save" : "\(rest.count) saves"
        switch rest.operation {
        case .decrypt: return count + " to decrypt"
        case .encrypt: return count + " to encrypt"
        case .resign: return count + " to re-sign"
        }
    }

    // MARK: Parts

    private func text(_ title: String, _ detail: String, calls: Bool = false) -> some View {
        HStack(spacing: 12) {
            if calls { Circle().fill(look.accent).frame(width: 8, height: 8).accessibilityHidden(true) }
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
        }
    }
    private func line<Content: View>(share: Double, @ViewBuilder _ content: () -> Content) -> some View {
        content().foregroundStyle(Color.primary).padding(.horizontal, 32).frame(maxWidth: .infinity)
            .background(.bar, ignoresSafeAreaEdges: [.horizontal, .bottom])
            .overlay(alignment: .top) {
                GeometryReader { space in
                    ZStack(alignment: .leading) {
                        Color.primary.opacity(0.1)
                        look.accent.frame(width: space.size.width * min(1, max(0, share)))
                    }
                }.frame(height: 2)
            }
    }
    private func tapped(_ action: @escaping () -> Void, @ViewBuilder _ label: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: 12) { label(); Spacer(minLength: 0) }.frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
    private func button(_ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.subheadline.weight(.medium)).lineLimit(1).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).hoverEffect(.highlight).fixedSize()
    }

    // MARK: The three kinds

    /// The PS5 waits, so it can get more games or be let go.
    private func connected(_ bar: TransferBarText) -> some View {
        let more = button(model.getGames.isEmpty ? "Pick Games" : "More Games", showTransfer)
        let leave = RedButton(title: "Disconnect from PS5", height: 44, sides: 20) { asking = true }.fixedSize()
        let show = work.display == nil ? showTransfer : showWork
        return line(share: work.display?.overall ?? 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) {
                    tapped(show) { text(bar.title, detail(bar), calls: true) }
                    more
                    leave
                }.padding(.vertical, 6)
                VStack(alignment: .leading, spacing: 0) {
                    tapped(show) { text(bar.title, detail(bar), calls: true) }
                    HStack(spacing: 24) { more; Spacer(minLength: 0); leave }.padding(.bottom, 10)
                }
            }
        }
    }
    private func transfer(_ bar: TransferBarText) -> some View {
        line(share: model.getPhase == .closing && model.transferKind == .get ? work.display?.overall ?? 0 : counter.now?.fraction ?? 0) {
            HStack(spacing: 12) {
                Button(action: showTransfer) {
                    HStack(spacing: 12) {
                        text(bar.title, detail(bar), calls: bar.calls)
                        Spacer(minLength: 8)
                        Text("Show").font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.up").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
                    }.frame(minHeight: 52).contentShape(Rectangle())
                }.buttonStyle(.plain).hoverEffect(.highlight)
                if bar.over { IconButton(symbol: "xmark", name: "Dismiss") { model.dismissTransfer() }.padding(.trailing, -12) }
            }
        }
    }
    private func own<Buttons: View>(_ title: String, _ detail: String, share: Double, @ViewBuilder _ buttons: () -> Buttons) -> some View {
        line(share: share) {
            HStack(spacing: 20) {
                tapped(showWork) { text(title, detail) }.accessibilityHint(Text("Shows every save"))
                HStack(spacing: 24) { buttons() }.fixedSize()
            }
        }
    }

    var body: some View {
        Group {
            if let bar = model.transferBar {
                if model.consoleWaits, model.transferProblem == nil { connected(bar) } else { transfer(bar) }
            } else if let display = work.display {
                own(display.title, display.detail, share: display.current ?? display.overall) {
                    button("Pause") { model.pause() }
                    button("Show", showWork)
                }
            } else if let rest = model.restingWork {
                let waits = model.waitingForPS5.contains(rest.operation)
                own(rest.paused ? "Paused" : "Waiting", waits ? "Starts when your PS5 is done" : words(rest), share: 0) {
                    button("Cancel") { model.stop(rest.operation) }
                    if !waits { button(rest.paused ? "Resume" : "Start") { model.start(rest.operation) }.disabled(!model.signedIn) }
                }
            }
        }.modifier(DisconnectQuestion(model: model, asking: $asking))
    }
}
