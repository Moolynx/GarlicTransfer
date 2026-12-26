import SwiftUI
import GarlicCore

/// Making a backup of a save, and going back to one: to a backup, newest first, or to the
/// save as it was before anybody edited it.
struct BackupsWindow: View {
    @ObservedObject var model: Model
    /// The decrypted save they belong to.
    let copy: UUID
    let title: String
    /// Its first copy came from the PS5, not out of a file.
    let fromConsole: Bool
    let look: PadLook
    let close: () -> Void
    private enum Question { case untouched, restore(SaveBackup), delete(SaveBackup) }
    @State private var asking: Question?
    private var blocked: Bool { model.busy || model.shelving }

    private func words(_ date: Date) -> String {
        let text = model.moment(date), calendar = Calendar.current
        // "Today" starts with a small letter in the middle of a sentence.
        return calendar.isDateInToday(date) || calendar.isDateInYesterday(date) ? text.prefix(1).lowercased() + text.dropFirst() : text
    }
    private func row<Menu: View>(_ name: String, _ detail: String, restore: Bool, _ question: Question, @ViewBuilder _ menu: () -> Menu) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: name).font(.callout.weight(.medium)).lineLimit(1)
                Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer(minLength: 8)
            PillButton(title: "Restore", look: look) { asking = question }.disabled(blocked || !restore)
            menu().frame(width: 44)
        }.frame(minHeight: 66).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }

    // MARK: Questions

    private var question: String {
        switch asking {
        case .untouched: return "Remove All Your Edits?"
        case .delete: return "Delete This Backup?"
        case .restore, nil: return "Restore This Backup?"
        }
    }
    private func detail(_ question: Question, edited: Bool) -> String {
        let after = (edited ? " The edits you have now get a backup first." : "") + " Nothing on your PS5 changes."
        switch question {
        case .untouched: return (fromConsole ? "Your save goes back to how it came from your PS5." : "Your save goes back to how you added it.") + after
        case .restore(let backup): return "Your save goes back to \(words(backup.date))." + after
        case .delete(let backup): return "The backup from \(words(backup.date)) is gone for good. Your save stays as it is."
        }
    }
    @ViewBuilder private func answers(_ question: Question) -> some View {
        switch question {
        case .untouched: Button("Restore") { model.undoEdits(copy); close() }
        case .restore(let backup): Button("Restore") { model.restoreBackup(backup, to: copy); close() }
        case .delete(let backup): Button("Delete", role: .destructive) { model.deleteBackup(backup) }
        }
        Button("Cancel", role: .cancel) {}
    }

    var body: some View {
        let backups = model.backups(of: copy), edited = model.library.edited[copy] != nil
        VStack(spacing: 0) {
            WindowTitle(title: "Backup / Restore", close: close) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: title).font(.body.weight(.medium)).padding(.bottom, 6)
                    Text("Pick what this save should go back to. The edits you have now get a backup first. The last \(SaveBackups.most) backups stay, in the Files app too.")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 18)
                    ForEach(backups) { backup in
                        row(model.moment(backup.date), model.size(backup.bytes), restore: true, .restore(backup)) {
                            Menu {
                                MenuLine("Show in Files", symbol: "folder") { model.show(backup) }
                                MenuLine("Delete", symbol: "trash", role: .destructive) { asking = .delete(backup) }
                            } label: { DotsLabel() }.accessibilityLabel(Text("More"))
                        }
                    }
                    if backups.isEmpty {
                        Text("No backups yet").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
                    }
                }.padding(.horizontal, 26).padding(.top, 8)
            }
            // Stays in view, however many backups there are.
            row(fromConsole ? "As it came from your PS5" : "As you added it", edited ? "Without your edits" : "This is what you have now", restore: edited, .untouched) { Color.clear.frame(height: 1) }
                .padding(.horizontal, 26)
            VStack(spacing: 12) {
                PillButton(title: "Back Up Now", look: look, style: .filled, height: 48, wide: true) { model.backUpNow(copy) }.disabled(blocked || !edited)
                if !edited { Text("This save has no edits, so there is nothing to back up.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            }.frame(maxWidth: .infinity).padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize(wide: false))
        .task { await model.lookForBackups() }
        .alert(Text(verbatim: question), isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { answers($0) } message: { Text(verbatim: detail($0, edited: edited)) }
    }
}
