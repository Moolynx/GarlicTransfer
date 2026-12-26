import SwiftUI

/// The buttons at the top right, the same on the page with all games and on the page of one game.
struct TopButtons<Lines: View>: View {
    @ObservedObject var model: Model
    let look: PadLook
    let actions: PadActions
    /// Icons without their words.
    var short = false
    /// Without room for the gear, Settings is behind the dots.
    var gear = true
    /// What the page itself puts behind the dots.
    @ViewBuilder let lines: Lines

    private func label(_ title: LocalizedStringKey, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: short ? 16 : 14, weight: .medium))
            if !short { Text(title).font(.subheadline.weight(.medium)).lineLimit(1) }
        }
        .foregroundStyle(Color.primary).padding(.horizontal, short ? 0 : 16).frame(minWidth: 44, minHeight: 44)
        .background(Capsule().fill(look.soft)).contentShape(Capsule())
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(title))
    }
    private var get: some View {
        Menu {
            MenuLine("Import from PS5", Text("Pick games and copy their saves here"), symbol: "gamecontroller", action: actions.library.download).disabled(!model.canDownload)
            MenuLine("Import from Files", Text("Add a save already on this iPad"), symbol: "folder", action: actions.pickFiles).disabled(model.busy)
            MenuLine("Add an Encrypted Save", Text("From Files, to send as it is"), symbol: "lock", action: actions.pickEncrypted).disabled(model.busy)
        } label: { label("Get Saves", "arrow.down.to.line") }.fixedSize()
    }
    private var swap: some View {
        Menu {
            MenuLine("Swap a Save", Text("Put a shared save in place of yours"), symbol: "arrow.left.arrow.right") { actions.go(.swap) }
            MenuLine("Change Region", Text("Such as American to European"), symbol: "globe", action: actions.region).disabled(model.busy)
            MenuLine("Re-sign a Save", Text("Move a save to another PSN account"), symbol: "person", action: actions.resign).disabled(model.busy)
        } label: { label("Swap / Region", "arrow.left.arrow.right") }.fixedSize()
    }
    private var settings: some View {
        Button { actions.go(.settings) } label: {
            Image(systemName: "gearshape").font(.system(size: 18, weight: .regular)).foregroundStyle(Color.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityLabel(Text("Settings"))
    }
    private var dots: some View {
        Menu {
            lines
            Section {
                Button { actions.go(.activity) } label: { Label("Activity", systemImage: "clock") }
                if !gear { Button { actions.go(.settings) } label: { Label("Settings", systemImage: "gearshape") } }
            }
        } label: { DotsLabel() }.accessibilityLabel(Text("More"))
    }
    var body: some View {
        HStack(spacing: gear ? 6 : 8) {
            get
            swap
            if gear { settings }
            dots
        }
    }
}
