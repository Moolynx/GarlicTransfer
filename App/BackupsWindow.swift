import SwiftUI
import GarlicCore

/// The backups of one save, newest first.
struct BackupsWindow: View {
    @ObservedObject var model: Model
    /// The decrypted save they belong to.
    let copy: UUID
    let title: String
    let look: PadLook
    let close: () -> Void
    @State private var asking: SaveBackup?
    private var blocked: Bool { model.busy || model.shelving }

    private func row(_ backup: SaveBackup) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: model.when(backup.date)).font(.callout.weight(.medium)).lineLimit(1)
                Text(verbatim: model.size(backup.bytes)).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 8)
            PillButton(title: "Restore", look: look) { asking = backup }.disabled(blocked)
            Menu {
                MenuLine("Show in Files", symbol: "folder") { model.show(backup) }
                MenuLine("Delete", symbol: "trash", role: .destructive) { model.deleteBackup(backup) }
            } label: { DotsLabel() }.accessibilityLabel(Text("More"))
        }.frame(minHeight: 66).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }

    var body: some View {
        let backups = model.backups(of: copy), edited = model.library.edited[copy] != nil
        VStack(spacing: 0) {
            WindowTitle(title: "Backups", close: close) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: title).font(.body.weight(.medium)).padding(.bottom, 6)
                    Text("Your edits get a backup by themselves before they are encrypted. The last \(SaveBackups.most) stay. You find them in the Files app too, in the folder Backups.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 18)
                    ForEach(backups) { row($0) }
                    if backups.isEmpty {
                        Text("No backups yet").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
                    }
                    Rectangle().fill(look.line).frame(height: 1)
                }.padding(.horizontal, 26).padding(.vertical, 8)
            }
            VStack(spacing: 12) {
                PillButton(title: "Back Up Now", look: look, style: .filled, height: 48, wide: true) { model.backUpNow(copy) }.disabled(blocked || !edited)
                if !edited { Text("This save has no edits. The untouched copy from your PS5 is on this \(Here.device) already.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            }.frame(maxWidth: .infinity).padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize(wide: false))
        .task { await model.lookForBackups() }
        .alert("Go Back to This Backup?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { backup in
            Button("Restore") {
                model.restoreBackup(backup, to: copy)
                close()
            }
            Button("Cancel", role: .cancel) {}
        } message: { backup in
            Text("Your save becomes the backup from \(model.when(backup.date, inside: true)). If it has edits now, they get a backup first. Nothing on your PS5 changes.")
        }
    }
}
