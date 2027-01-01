import SwiftUI
import GarlicCore

/// Backups of a whole game: one card for everything that came here in one transfer, with the
/// backups of it. The way back is a backup, one save of it, or everything as it came.
struct BackupsWindow: View {
    @ObservedObject var model: Model
    @ObservedObject var library: SaveLibraryStore
    @ObservedObject var cloud: CloudStore
    let game: String
    let look: PadLook
    let showCloud: () -> Void
    let close: () -> Void
    private enum Question {
        case restore(GameBackup, GameVersion), one(GameBackup, GameBackup.Save, GameVersion), untouched(GameVersion), delete(GameBackup)
    }
    @Environment(\.ask) private var ask
    /// The backups that show what is in them. The newest one does from the start.
    @State private var open: Set<UUID>?
    /// Backed up since the window opened.
    @State private var kept = Set<String>()
    @State private var trouble: String?
    /// The backups on GarlicSaves are shown.
    @State private var away = false
    private var blocked: Bool { model.busy || model.shelving }

    // MARK: Words

    /// "Today" starts with a small letter in the middle of a sentence.
    private func inside(_ date: Date) -> String {
        let text = model.moment(date), calendar = Calendar.current
        return calendar.isDateInToday(date) || calendar.isDateInYesterday(date) ? text.prefix(1).lowercased() + text.dropFirst() : text
    }
    private func edited(_ version: GameVersion) -> Int { version.entries.filter { $0.edited != nil }.count }
    private func edits(_ count: Int) -> String { count == 0 ? "no edits" : "\(count) edited" }
    private func reason(_ backup: GameBackup) -> String {
        switch backup.reason {
        case .upload: return "Before an upload"
        case .person: return "Made by you"
        case .restore: return "Before a restore"
        }
    }
    private func fromPS5(_ version: GameVersion) -> Bool { version.source == .console }
    /// How a save was before anybody edited it.
    private func came(_ version: GameVersion, _ several: Bool) -> String {
        let who = several ? "they" : "it"
        return fromPS5(version) ? "\(who) came from your PS5" : "you added \(several ? "them" : "it")"
    }
    private func name(_ save: GameBackup.Save, _ version: GameVersion) -> String { version.entries.first { $0.id == save.id }?.title ?? save.name }

    // MARK: Cards

    private var line: some View { Rectangle().fill(look.line).frame(height: 1) }
    private func texts(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title).font(.callout.weight(.medium)).lineLimit(1)
            Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
    }
    private func head(_ version: GameVersion) -> some View {
        let count = version.entries.count, edited = edited(version), done = kept.contains(version.id)
        return HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: model.moment(version.date)).font(.body.weight(.semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Text(verbatim: [model.origin(of: version, user: false), count == 1 ? "1 save" : "\(count) saves", edits(edited)].compactMap { $0 }.joined(separator: ", "))
                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            PillButton(title: done ? "Backed Up" : edited == 0 ? "Nothing to Back Up" : "Back Up", look: look, style: .filled, height: ButtonHeight.row) {
                trouble = nil
                model.backUpNow(version) { problem in
                    trouble = problem
                    if problem == nil { kept.insert(version.id) }
                }
            }.fixedSize().disabled(blocked || done || edited == 0)
        }.padding(.trailing, 52).frame(minHeight: 64)
    }
    private func row(_ backup: GameBackup, _ version: GameVersion, _ unfolded: Set<UUID>) -> some View {
        let shown = unfolded.contains(backup.id)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    var next = unfolded
                    if next.remove(backup.id) == nil { next.insert(backup.id) }
                    withAnimation(Motion.glide) { open = next }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                            .rotationEffect(.degrees(shown ? 90 : 0)).frame(width: 14).accessibilityHidden(true)
                        texts(model.moment(backup.date), reason(backup) + ", " + edits(backup.saves.count))
                        Spacer(minLength: 0)
                    }.foregroundStyle(Color.primary).frame(minHeight: 56).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityValue(Text(shown ? "Open" : "Closed"))
                PillButton(title: "Restore", look: look, height: ButtonHeight.row) { put(.restore(backup, version)) }.fixedSize().disabled(blocked)
                Menu {
                    MenuLine("Show in Files", symbol: "folder") { model.show(backup) }
                    MenuLine("Delete", symbol: "trash", role: .destructive) { put(.delete(backup)) }.disabled(blocked)
                } label: { DotsLabel() }.accessibilityLabel(Text("More")).frame(width: 44)
            }
            if shown { inside(backup, version).padding(.leading, 26).padding(.bottom, 12) }
        }.overlay(alignment: .top) { line }
    }
    @ViewBuilder private func inside(_ backup: GameBackup, _ version: GameVersion) -> some View {
        let others = version.entries.filter { entry in !backup.saves.contains { $0.id == entry.id } }.count
        VStack(alignment: .leading, spacing: 0) {
            ForEach(backup.saves) { save in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: name(save, version)).font(.subheadline).lineLimit(1).truncationMode(.middle)
                        Text(verbatim: save.files == 1 ? "Edited, 1 file" : "Edited, \(save.files) files").font(.footnote).foregroundStyle(look.accent)
                    }
                    Spacer(minLength: 0)
                    if version.entries.count > 1, version.entries.contains(where: { $0.id == save.id }) {
                        PillButton(title: "Only This One", look: look, style: .plain) { put(.one(backup, save, version)) }.fixedSize().disabled(blocked).padding(.trailing, 12)
                    }
                }.frame(minHeight: 48)
            }
            if others > 0 {
                Text(verbatim: (others == 1 ? "The other save is as " : "The other saves are as ") + came(version, others > 1) + " " + inside(version.date) + ".")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }
        }
    }
    private func card(_ version: GameVersion, _ unfolded: Set<UUID>) -> some View {
        let backups = model.backups(of: version), edited = edited(version)
        return VStack(alignment: .leading, spacing: 0) {
            head(version)
            ForEach(backups) { row($0, version, unfolded) }
            // Without edits and backups it already is as it came.
            if edited > 0 || !backups.isEmpty {
                HStack(spacing: 8) {
                    texts(fromPS5(version) ? "Original from PS5" : "Original", "Without your edits").padding(.leading, 26)
                    Spacer(minLength: 0)
                    PillButton(title: "Restore", look: look, height: ButtonHeight.row) { put(.untouched(version)) }.fixedSize().disabled(blocked || edited == 0)
                    Color.clear.frame(width: 44, height: 1)
                }.frame(minHeight: 56).overlay(alignment: .top) { line }
            }
        }
        .padding(.leading, 20).padding(.trailing, 8).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: Corner.card).fill(look.soft.opacity(0.6)))
        .accessibilityElement(children: .contain).accessibilityLabel(Text(verbatim: model.moment(version.date)))
    }
    private func newest(_ versions: [GameVersion]) -> Set<UUID> { Set(versions.lazy.compactMap { model.backups(of: $0).first?.id }.prefix(1)) }
    private var versions: [GameVersion] { model.gameEntries().first { $0.id == game }?.versions ?? [] }

    private func tab(_ title: LocalizedStringKey, _ on: Bool, _ value: Bool) -> some View {
        Button { away = value } label: {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(on ? Color.primary : Color.secondary).frame(maxWidth: .infinity, minHeight: 38).background(Capsule().fill(on ? look.soft : Color.clear)).contentShape(Capsule())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var tabs: some View {
        HStack(spacing: 0) { tab("On This \(Here.device)", !away, false); tab("In the Cloud", away, true) }.padding(4).background(Capsule().fill(look.soft.opacity(0.6)))
    }

    // MARK: Questions

    private func title(_ asking: Question) -> String {
        switch asking {
        case .one: return "Restore Only This Save?"
        case .untouched: return "Remove Your Edits?"
        case .delete: return "Delete This Backup?"
        case .restore: return "Restore the Whole Game?"
        }
    }
    private func whole(_ version: GameVersion) -> String {
        let count = version.entries.count
        return (count == 1 ? "Your save goes" : "All \(count) saves go") + " back to "
    }
    private func detail(_ question: Question) -> String {
        switch question {
        case .restore(let backup, let version): return whole(version) + "the backup from \(inside(backup.date))."
        case .one(let backup, let save, let version): return "\(name(save, version)) goes back to the backup from \(inside(backup.date)). The other saves stay unchanged."
        case .untouched(let version): return whole(version) + (fromPS5(version) ? "the original\(version.entries.count == 1 ? "" : "s") from PS5." : "how \(came(version, version.entries.count > 1)).")
        case .delete(let backup): return model.moment(backup.date) + "."
        }
    }
    /// The window goes when the saves are back. If something went wrong, it says what.
    private func over(_ problem: String?) { if let problem { trouble = problem } else { close() } }
    private func put(_ asking: Question) {
        /// Your PS5 only changes when you upload, as the window says.
        let restore = { (version: GameVersion, action: @escaping () -> Void) in
            AppQuestion.Answer(title: "Restore", detail: edited(version) > 0 ? "Your current saves are backed up first." : "") { trouble = nil; action() }
        }
        let answer: AppQuestion.Answer
        switch asking {
        case .restore(let backup, let version): answer = restore(version) { model.restore(backup, to: version, then: over) }
        case .one(let backup, let save, let version): answer = restore(version) { model.restore(backup, to: version, only: save.id, then: over) }
        case .untouched(let version): answer = restore(version) { model.restoreUntouched(version, then: over) }
        case .delete(let backup): answer = .init(title: "Delete", detail: "This backup is deleted permanently. Your saves stay unchanged.", final: true) { model.delete([backup]) { trouble = $0 } }
        }
        ask(AppQuestion(title: title(asking), message: detail(asking), answers: [answer]))
    }

    var body: some View {
        let versions = versions, unfolded = open ?? newest(versions)
        VStack(spacing: 0) {
            WindowTitle(title: "Backup / Restore", close: close) { if model.busy { ProgressView().controlSize(.small).padding(.trailing, 10) } }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: GameTitles.name(game)).font(.body.weight(.medium))
                        Text(away ? "A copy of the whole game on GarlicSaves. It stays available if this \(Here.device) is lost or the app is deleted." : "A backup is always the whole game, with your edits. Your PS5 only changes when you upload.")
                            .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if cloud.allowed { tabs }
                    if away { CloudTab(model: model, cloud: cloud, game: game, look: look, showJob: showCloud) } else {
                    if let trouble { WindowNote(text: Text(verbatim: trouble), look: look) }
                    LazyVStack(spacing: 16) { ForEach(versions) { card($0, unfolded) } }
                    if versions.isEmpty { Text("This game has no saves here any more.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 160) }
                    }
                }.padding(.horizontal, 26).padding(.top, 8).padding(.bottom, 26)
            }
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize(wide: true))
        .task { await model.lookForBackups() }
    }
}
