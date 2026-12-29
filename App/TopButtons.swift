import SwiftUI
import GarlicCore

/// The buttons at the top right, the same on the page with all games and on the page of one game.
struct TopButtons<Lines: View>: View {
    enum Console { case words, icon, none }
    @ObservedObject var model: Model
    let look: PadLook
    let actions: PadActions
    var console = Console.words
    /// Icons without their words.
    var short = false
    /// In the narrowest windows Activity and Settings are behind dots, with `lines` above them.
    var packed = false
    @ViewBuilder let lines: Lines

    private func label(_ title: LocalizedStringKey, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: short ? 16 : 14, weight: .medium))
            if !short { Text(title).font(.subheadline.weight(.medium)).lineLimit(1) }
        }
        .foregroundStyle(Color.primary).padding(.horizontal, short ? 0 : 16).frame(minWidth: 46, minHeight: ButtonHeight.normal)
        .background(Capsule().fill(look.soft)).contentShape(Capsule())
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(title))
    }
    private var get: some View {
        Menu {
            MenuLine("Import from PS5", Text("Pick games and copy their saves here"), symbol: "gamecontroller", action: actions.library.download).disabled(!model.canDownload)
            MenuLine("Import from Files", Text("Add a save already on this \(Here.device)"), symbol: "folder", action: actions.pickFiles).disabled(model.busy)
            if model.cloud.allowed { MenuLine("Import from Cloud", Text("Your backups on GarlicSaves"), symbol: "cloud", action: actions.showCloud) }
            MenuLine("Import from Community", Text("Saves other players shared"), symbol: "person.2") { actions.go(.community) }
        } label: { label("Get Saves", "arrow.down.to.line") }.fixedSize()
    }
    private var region: some View {
        Menu {
            MenuLine("Change Region", Text("Such as American to European"), symbol: "globe", action: actions.region).disabled(model.busy)
            MenuLine("Re-sign a Save", Text("Move a save to another PSN account"), symbol: "person", action: actions.resign).disabled(model.busy)
        } label: { label("Region / Re-sign", "arrow.left.arrow.right") }.fixedSize()
    }
    private var dots: some View {
        Menu {
            lines
            Section {
                Button(action: actions.showActivity) { Label("Activity", systemImage: "clock") }
                Button { actions.go(.settings) } label: { Label("Settings", systemImage: "gearshape") }
            }
        } label: { DotsLabel() }.accessibilityLabel(Text("More"))
    }
    var body: some View {
        HStack(spacing: 6) {
            if console != .none { DashboardButton(model: model, look: look, short: console == .icon, actions: actions) }
            get
            region
            if packed { dots } else {
                HStack(spacing: 0) {
                    ActivityButton(model: model, look: look, actions: actions)
                    IconButton(symbol: "gearshape", name: "Settings") { actions.go(.settings) }
                }
            }
        }
    }
}
extension TopButtons where Lines == EmptyView {
    init(model: Model, look: PadLook, actions: PadActions, console: Console = .words, short: Bool = false, packed: Bool = false) {
        self.init(model: model, look: look, actions: actions, console: console, short: short, packed: packed) { EmptyView() }
    }
}
