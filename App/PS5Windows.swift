import SwiftUI
import GarlicCore

// The windows for everything the PS5 and this iPad do together. Closing one only
// hides it: the work goes on, and the line at the bottom brings it back.

/// Red, for what cannot be taken back.
struct RedButton: View {
    let title: LocalizedStringKey
    var height: CGFloat = 46
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    private static let red = Color(red: 0.69, green: 0.27, blue: 0.23)

    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).foregroundStyle(Color.white.opacity(enabled ? 1 : 0.6))
                .padding(.horizontal, 26).frame(minHeight: height)
                .background(Capsule().fill(Self.red.opacity(enabled ? 1 : 0.4))).contentShape(Capsule())
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
}

/// Stop on the left, Hide on the right, below every page of a running transfer.
struct TransferFooter: View {
    @ObservedObject var model: Model
    let look: PadLook
    let hide: () -> Void
    @State private var asking = false

    private var question: LocalizedStringKey {
        switch model.transferKind {
        case .send: return "Stop the Upload?"
        case .pair: return "Stop Pairing?"
        case .get, nil: return "Stop Getting Saves?"
        }
    }
    private var warning: LocalizedStringKey {
        switch model.transferKind {
        case .send: return model.sendPhase == .sending ? "Your PS5 may have only some of the saves then. Send them again before you play." : "Nothing has been sent yet."
        case .pair: return "You can pair again at any time."
        case .get, nil: return "Saves that already arrived are kept. If your PS5 stays on its Data Transfer screen, restart it yourself."
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            RedButton(title: "Stop", height: 48) { asking = true }.disabled(model.transferStopped)
            PillButton(title: "Hide", look: look, style: .soft, height: 48, wide: true, action: hide)
        }
        .padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
        .alert(question, isPresented: $asking) {
            Button("Stop", role: .destructive) { model.stopTransfer() }
            Button("Keep Going", role: .cancel) {}
        } message: { Text(warning) }
    }
}

/// Everything the app and the PS5 said, for when something goes wrong. For the app's
/// own work it is what GarlicSaves said.
struct TransferDetails: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook
    var work = false
    /// The box opens below what is on screen, so the page around it may want to scroll.
    var opened: () -> Void = {}
    @State private var open = false
    private var lines: [LogLine] { work ? model.workLines : model.transferLines }
    private var report: String { work ? model.workReport : model.transferReport }

    private func line(_ line: LogLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(line.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)).foregroundStyle(.secondary)
            Text(verbatim: line.words).frame(maxWidth: .infinity, alignment: .leading)
        }.font(.system(.caption, design: .monospaced)).id(line.id)
    }
    private var box: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) { ForEach(lines) { line($0) } }.padding(12)
            }
            .frame(height: 200).background(RoundedRectangle(cornerRadius: 12).fill(look.ground)).textSelection(.enabled)
            .onChange(of: lines.last?.id, initial: true) { _, last in if let last { scroll.scrollTo(last, anchor: .bottom) } }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle(); if open { opened() } } label: {
                HStack {
                    Text("Details").font(.subheadline)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                }.foregroundStyle(.secondary).frame(minHeight: 48).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(Text(LocalizedStringKey(open ? "Open" : "Closed")))
            if open {
                box
                HStack(spacing: 24) {
                    Button("Copy") { UIPasteboard.general.string = report }
                    ShareLink(item: report) { Text("Share") }
                }.font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).buttonStyle(.plain).frame(minHeight: 40)
            }
        }
    }
}

/// One line of a list of steps: done, going on, or still to come.
struct TransferStep: View {
    enum State { case done, now, next }
    let title: LocalizedStringKey
    var detail: Text?
    let state: State
    let look: PadLook

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Group {
                switch state {
                case .done: Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.green)
                case .now: ProgressView().controlSize(.small)
                case .next: Circle().fill(Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
                }
            }.frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout.weight(.medium)).foregroundStyle(state == .next ? Color.secondary : Color.primary)
                if let detail, state == .now { detail.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 13).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}

/// The thin line and the numbers of a running transfer.
struct CounterMeter: View {
    @ObservedObject var counter: TransferCounter
    let look: PadLook

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProgressView(value: counter.now?.fraction ?? 0).tint(look.accent)
            Text(verbatim: counter.now.map(TransferCounter.words) ?? " ").font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(2)
        }
    }
}

/// What went wrong last time, and what to do about it.
struct TransferTrouble: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook

    var body: some View {
        if let problem = model.transferProblem {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 15)).foregroundStyle(.orange).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: problem.title).font(.callout.weight(.medium))
                    Text(verbatim: model.shown(problem.advice, privacy: privacyMode)).font(.subheadline).foregroundStyle(.secondary)
                }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }.padding(16).background(RoundedRectangle(cornerRadius: 14).fill(look.soft))
        } else if model.transferStopped {
            WindowNote(text: Text("Stopped. If your PS5 still shows Data Transfer, restart it before you try again."), look: look)
        }
    }
}

/// The line along the bottom of every page while the PS5 is busy with this iPad.
struct TransferBar: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    @ObservedObject var counter: TransferCounter
    let look: PadLook
    let show: () -> Void

    private func detail(_ bar: TransferBarText) -> String {
        guard let now = counter.now, now.done > 0 else { return bar.detail }
        return [privacyMode ? "" : bar.detail, "\(now.percent)%", TransferCounter.left(now) ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    private func words(_ bar: TransferBarText) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text(verbatim: bar.title).font(.subheadline.weight(.medium))
                Text(verbatim: detail(bar)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }.lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: bar.title).font(.subheadline.weight(.medium))
                Text(verbatim: detail(bar)).font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }.lineLimit(1).truncationMode(.middle)
        }
    }

    var body: some View {
        if let bar = model.transferBar {
            HStack(spacing: 12) {
                Button(action: show) {
                    HStack(spacing: 12) {
                        if bar.calls { Circle().fill(look.accent).frame(width: 8, height: 8).accessibilityHidden(true) }
                        words(bar)
                        Spacer(minLength: 8)
                        Text("Show").font(.subheadline.weight(.medium))
                        Image(systemName: "chevron.up").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
                    }.foregroundStyle(Color.primary).frame(minHeight: 52).contentShape(Rectangle())
                }.buttonStyle(.plain).hoverEffect(.highlight)
                if bar.over { IconButton(symbol: "xmark", name: "Dismiss") { model.dismissTransfer() }.padding(.trailing, -12) }
            }
            .padding(.horizontal, 32).background(.bar, ignoresSafeAreaEdges: [.horizontal, .bottom])
            .overlay(alignment: .top) {
                GeometryReader { space in
                    ZStack(alignment: .leading) {
                        Color.primary.opacity(0.1)
                        look.accent.frame(width: space.size.width * (counter.now?.fraction ?? 0))
                    }
                }.frame(height: 2)
            }
        }
    }
}

/// Getting saves from the PS5, from connecting to picking what to decrypt.
struct GetWindow: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @AppStorage("pickGamesAsList") private var asList = true
    @ObservedObject var model: Model
    @ObservedObject var library: SaveLibraryStore
    let look: PadLook
    let close: () -> Void
    @State private var picked: Set<UInt32> = []
    @State private var search = ""
    @State private var user = ""
    @State private var askFinish = false
    @State private var showUsers = false
    @State private var ticked: Set<UUID> = []
    @State private var width: CGFloat = 800
    @FocusState private var searching: Bool
    private var narrow: Bool { width < 520 }

    private var title: LocalizedStringKey {
        switch model.getPhase {
        case .start, .connecting: return "Get Saves from PS5"
        case .choosing: return "Pick Your Games"
        case .copying: return "Getting Your Saves"
        case .closing: return "Your PS5 Is Restarting"
        case .arrived:
            let count = arrived.count
            return count == 1 ? "1 Save Arrived" : "\(count) Saves Arrived"
        case .ended: return "All Done"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: title, close: close) { extras }
            page.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(look.raised.ignoresSafeArea())
        .onGeometryChange(for: CGFloat.self) { space in space.size.width } action: { value in width = value }
        .alert("Restart Your PS5?", isPresented: $askFinish) {
            Button("Finish", role: .destructive) { model.finishGettingNow() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This ends the transfer. Your PS5 restarts by itself and is ready to play again.") }
        .sheet(isPresented: $showUsers) { ConsoleUsers(model: model, look: look) { showUsers = false } }
        .onChange(of: model.downloadEntries.map(\.id), initial: true) { _, ids in entriesChanged(ids) }
        .onChange(of: model.getPhase, initial: true) { _, phase in if phase == .arrived { tickFirst() } }
        .modifier(WindowSize(wide: model.getPhase == .choosing))
        .task { await model.refreshNumbers() }
    }

    @ViewBuilder private var page: some View {
        switch model.getPhase {
        case .start: startPage
        case .connecting: connectPage
        case .choosing: choosePage
        case .copying: copyPage
        case .closing, .ended: restartPage
        case .arrived: arrivedPage
        }
    }
    private func inside<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView { VStack(alignment: .leading, spacing: 0) { content() }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26).padding(.bottom, 12) }
    }

    // MARK: Connecting

    private var reason: LocalizedStringKey? {
        if !model.signedIn { return "Sign in to GarlicSaves first." }
        if model.selectedConsole == nil { return model.searching ? "Looking for your PS5…" : "Your PS5 was not found on this network." }
        if !model.isPaired { return "Pair your PS5 first." }
        if let obstacle = model.queueObstacle { return LocalizedStringKey(obstacle) }
        if model.busy { return "Wait until the other work is done." }
        return nil
    }
    private var startPage: some View {
        VStack(spacing: 0) {
            inside {
                Text("Nothing on your PS5 is changed.").font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 16)
                TransferTrouble(model: model, look: look).padding(.bottom, 16)
                Text("Close your game on the PS5 first. The PS5 restarts when you finish.").font(.callout).fixedSize(horizontal: false, vertical: true)
                if let reason { Text(reason).font(.subheadline).foregroundStyle(.orange).padding(.top, 14) }
                if !model.transferLines.isEmpty { TransferDetails(model: model, look: look).padding(.top, 12) }
            }
            PillButton(title: model.transferProblem == nil ? "Connect" : "Try Again", look: look, style: .filled, height: 48, wide: true) { model.startGetting() }
                .disabled(!model.canTransfer || model.queueObstacle != nil).padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
        }
    }
    private func state(_ step: Int) -> TransferStep.State { model.getStep > step ? .done : model.getStep == step ? .now : .next }
    /// While the PS5 waits, what the app itself is waiting for.
    private var waiting: Text? {
        let step = model.transferStep
        return step.isEmpty || step.hasPrefix("Connecting") ? nil : Text(verbatim: model.shown(step, privacy: privacyMode))
    }
    private var connectPage: some View {
        VStack(spacing: 0) {
            inside {
                Text("Nothing on your PS5 is changed.").font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 16)
                TransferStep(title: "Connect to your PS5", detail: waiting, state: state(0), look: look)
                TransferStep(title: model.getWantsPower ? "Press the power button on your PS5" : "Waiting for your PS5 to agree",
                             detail: model.getWantsPower ? Text("Hold it until it beeps, then let go.") : Text("If it asks, press its power button until it beeps, then let go."), state: state(1), look: look)
                TransferStep(title: "Read its list of saves", detail: waiting, state: state(2), look: look)
                Rectangle().fill(look.line).frame(height: 1)
                TransferDetails(model: model, look: look)
            }
            TransferFooter(model: model, look: look, hide: close)
        }
    }

    // MARK: Picking games

    private var owners: [String] { Array(Set(model.downloadEntries.map(\.user.id))).sorted() }
    private func name(of owner: String) -> String {
        if privacyMode { return "User \((owners.firstIndex(of: owner) ?? 0) + 1)" }
        return model.downloadEntries.first { $0.user.id == owner }?.user.name ?? owner
    }
    private var visible: [PS5Game] {
        model.downloadEntries.filter { entry in
            (user.isEmpty || entry.user.id == user) && WordSearch.finds(search, in: [entry.name, entry.game, entry.user.name, entry.user.id])
        }
    }
    private func entriesChanged(_ ids: [UInt32]) {
        picked.formIntersection(ids)
        if !owners.contains(user) { user = "" }
    }
    private var viewToggle: some View {
        HStack(spacing: 0) {
            half("Covers", "square.grid.2x2", false)
            half("List", "list.bullet", true)
        }.padding(3).background(RoundedRectangle(cornerRadius: 12).fill(look.ground.opacity(0.6))).fixedSize()
    }
    private func half(_ name: LocalizedStringKey, _ symbol: String, _ list: Bool) -> some View {
        Button { asList = list } label: {
            Image(systemName: symbol).font(.system(size: 14, weight: .medium)).foregroundStyle(asList == list ? Color.primary : Color.secondary)
                .frame(width: 42, height: 34).background { if asList == list { RoundedRectangle(cornerRadius: 9).fill(look.soft) } }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(Text(name)).accessibilityAddTraits(asList == list ? .isSelected : [])
    }
    private var userPicker: some View {
        Picker("PS5 user", selection: $user) {
            Text("All Users").tag("")
            ForEach(owners, id: \.self) { owner in Text(verbatim: name(of: owner)).tag(owner) }
        }
    }
    @ViewBuilder private var extras: some View {
        if model.getPhase == .choosing {
            if !narrow { viewToggle }
            if owners.count > 1 && !narrow {
                Menu { userPicker } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: user.isEmpty ? "All Users" : name(of: user)).font(.subheadline).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                    }.foregroundStyle(Color.secondary).frame(minHeight: 44).contentShape(Rectangle())
                }
            }
            Menu {
                if narrow {
                    Picker("View", selection: $asList) {
                        Label("Covers", systemImage: "square.grid.2x2").tag(false)
                        Label("List", systemImage: "list.bullet").tag(true)
                    }
                    if owners.count > 1 { userPicker }
                    Divider()
                }
                Button("Select All") { picked.formUnion(visible.filter { PS5Record.fits($0.size) }.map(\.id)) }
                Button("Select None") { picked = [] }.disabled(picked.isEmpty)
                Divider()
                Button("Users and Account IDs") { showUsers = true }
            } label: { DotsLabel() }.accessibilityLabel(Text("More"))
        }
    }
    private func toggle(_ entry: PS5Game) { if picked.remove(entry.id) == nil { picked.insert(entry.id) } }
    private var pickedText: Text {
        let games = model.downloadEntries.filter { picked.contains($0.id) }
        guard !games.isEmpty else { return model.getGames.isEmpty ? Text("Tick the games you want") : Text("Your saves are here") }
        let count = games.count == 1 ? Text("1 game") : Text("\(games.count) games")
        return count + Text(verbatim: ", " + model.size(games.reduce(0) { $0 + $1.size }))
    }
    private var choosePage: some View {
        let shown = visible
        return VStack(spacing: 0) {
            if model.downloadEntries.count > 12 {
                SearchField(text: $search, focus: $searching, look: PadLook(ground: look.ground, raised: look.soft, accent: look.accent, button: look.button, onButton: look.onButton, covers: look.covers))
                    .padding(.horizontal, 26).padding(.bottom, 10)
            }
            if model.downloadEntries.isEmpty {
                Text("That is everything on this PS5.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if asList {
                ConsoleGameList(model: model, library: library, entries: shown, user: owners.count > 1 && user.isEmpty ? { name(of: $0) } : nil, picked: picked, look: look, toggle: toggle)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 220), spacing: 20, alignment: .top)], alignment: .leading, spacing: 22) {
                        ForEach(shown) { entry in
                            ConsoleGameTile(model: model, entry: entry, user: owners.count > 1 && user.isEmpty ? name(of: entry.user.id) : nil, on: picked.contains(entry.id), look: look) { toggle(entry) }
                        }
                    }.padding(.horizontal, 26).padding(.vertical, 12)
                }
            }
            Rectangle().fill(look.line).frame(height: 1)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    pickedText.font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    if !narrow { Text("Finish restarts your PS5").font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
                }
                Spacer(minLength: 8)
                RedButton(title: "Finish") { askFinish = true }
                PillButton(title: "Get Saves", look: look, style: .filled, height: 46) { model.getGames(picked); picked = [] }.disabled(picked.isEmpty)
            }.padding(.horizontal, 26).padding(.vertical, 14)
        }
    }

    // MARK: Copying

    private func copyRow(_ game: GetGame) -> some View {
        HStack(spacing: 14) {
            CoverPicture(titleID: game.titleID, accent: look.accent, enabled: look.covers, width: 34, height: 43, corner: 6, picture: library.pictures[game.titleID])
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: GameTitles.name(game.titleID)).font(.callout.weight(.medium)).lineLimit(1)
                Text(verbatim: model.size(game.size)).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            switch game.state {
            case .done: Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(.green).accessibilityLabel(Text("Done"))
            case .copying: GamePercent(counter: model.transferCounter, before: model.gotBefore, size: game.size)
            case .next: Text("Next").font(.subheadline).foregroundStyle(.secondary)
            }
        }.frame(minHeight: 60).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }
    private var copyPage: some View {
        VStack(spacing: 0) {
            inside {
                CounterMeter(counter: model.transferCounter, look: look).padding(.top, 4).padding(.bottom, 16)
                ForEach(model.getGames) { copyRow($0) }
                Rectangle().fill(look.line).frame(height: 1)
                TransferDetails(model: model, look: look)
                Text("You can hide this and keep using the app.").font(.footnote).foregroundStyle(.secondary)
            }
            TransferFooter(model: model, look: look, hide: close)
        }
    }
    private var restartPage: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                if model.getPhase == .closing { ProgressView() }
                else { Image(systemName: "checkmark").font(.system(size: 30, weight: .medium)).foregroundStyle(.green).accessibilityHidden(true) }
                Text("Wait for the home screen of your PS5 before you connect again.").font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }.padding(.horizontal, 40).frame(maxHeight: .infinity)
            PillButton(title: model.getPhase == .closing ? "Hide" : "Done", look: look, style: .soft, height: 48, wide: true) {
                if model.getPhase == .ended { model.dismissTransfer() }
                close()
            }.padding(.horizontal, 26).padding(.bottom, 22)
        }
    }

    // MARK: What to decrypt

    private var arrived: [LibrarySave] {
        let ready = model.sessionDownloadsToDecrypt
        return model.librarySaves().filter { ready.contains($0.id) }
    }
    /// The save that was played last is most likely the one to work on.
    private func tickFirst() {
        guard ticked.isEmpty || ticked.isDisjoint(with: model.sessionDownloadsToDecrypt) else { return }
        ticked = Set(arrived.max { ($0.saved ?? .distantPast) < ($1.saved ?? .distantPast) }.map { [$0.id] } ?? [])
    }
    private func saveRow(_ save: LibrarySave) -> some View {
        let on = ticked.contains(save.id)
        return Button { if on { ticked.remove(save.id) } else { ticked.insert(save.id) } } label: {
            HStack(spacing: 12) {
                TickBox(on: on)
                Text(verbatim: model.title(of: save)).font(.callout).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(verbatim: model.size(save.bytes)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }.frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }.accessibilityAddTraits(on ? .isSelected : [])
    }
    private func arrivedGame(_ id: String, _ saves: [LibrarySave]) -> some View {
        let ids = Set(saves.map(\.id)), all = ids.isSubset(of: ticked)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                CoverPicture(titleID: id, accent: look.accent, enabled: look.covers, width: 34, height: 43, corner: 6, picture: library.pictures[id])
                Text(verbatim: GameTitles.name(id)).font(.callout.weight(.medium)).lineLimit(1)
                Spacer(minLength: 8)
                PillButton(title: all ? "None" : "All", look: look, style: .plain) { if all { ticked.subtract(ids) } else { ticked.formUnion(ids) } }
            }.frame(minHeight: 58)
            ForEach(saves) { saveRow($0) }
        }.padding(.bottom, 14)
    }
    private var arrivedPage: some View {
        let saves = arrived, games = Dictionary(grouping: saves, by: \.gameID).sorted { GameTitles.name($0.key) < GameTitles.name($1.key) }
        let chosen = ticked.intersection(saves.map(\.id))
        return VStack(spacing: 0) {
            inside {
                TransferTrouble(model: model, look: look).padding(.bottom, 14)
                Text("Pick what to decrypt now. The whole game stays here as your backup.").font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
                ForEach(games, id: \.key) { game in arrivedGame(game.key, game.value.sorted { model.title(of: $0).localizedStandardCompare(model.title(of: $1)) == .orderedAscending }) }
            }
            HStack(spacing: 12) {
                PillButton(title: "Later", look: look, style: .plain, height: 48) { model.dismissTransfer(); close() }.frame(minWidth: 90)
                PillButton(title: chosen.count == 1 ? "Decrypt 1 Save" : "Decrypt \(chosen.count) Saves", look: look, style: .filled, height: 48, wide: true) {
                    model.decrypt(chosen, start: true)
                    model.dismissTransfer()
                    close()
                }.disabled(chosen.isEmpty || !model.canDecrypt)
            }.padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
        }
    }
}

/// How far the game that is on its way right now is.
private struct GamePercent: View {
    @ObservedObject var counter: TransferCounter
    let before: Int64
    let size: Int64

    var body: some View {
        let done = max(0, (counter.now?.done ?? 0) - before), percent = size > 0 ? min(100, Int(done * 100 / size)) : 0
        Text(verbatim: "\(percent)%").font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
    }
}

struct TickBox: View {
    let on: Bool
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7).fill(on ? Color.primary : Color.clear)
            if on { Image(systemName: "checkmark").font(.system(size: 12, weight: .bold)).foregroundStyle(Color(uiColor: .systemBackground)) }
            else { RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary, lineWidth: 1.5) }
        }.frame(width: 24, height: 24).accessibilityHidden(true)
    }
}

/// The PS5's games as a list, with when each was last copied here.
private struct ConsoleGameList: View {
    private enum Order: String { case name, copied, size }
    @ObservedObject var model: Model
    @ObservedObject var library: SaveLibraryStore
    let entries: [PS5Game]
    /// Names the PS5 user, when games of several are shown.
    let user: ((String) -> String)?
    let picked: Set<UInt32>
    let look: PadLook
    let toggle: (PS5Game) -> Void
    @AppStorage("pickGamesOrder") private var order = Order.name
    @AppStorage("pickGamesTurned") private var turned = false
    @State private var width: CGFloat = 800

    private struct Row: Identifiable {
        let entry: PS5Game
        let copied: Date?
        var id: UInt32 { entry.id }
    }
    private var narrow: Bool { width < 560 }
    private var rows: [Row] {
        let rows = entries.map { Row(entry: $0, copied: model.lastCopied($0)) }
        func byName(_ a: Row, _ b: Row) -> Bool {
            let result = a.entry.name.localizedStandardCompare(b.entry.name)
            return result == .orderedSame ? a.id < b.id : result == .orderedAscending
        }
        let sorted = rows.sorted { (a: Row, b: Row) -> Bool in
            switch order {
            case .name: return byName(a, b)
            case .copied:
                let x = a.copied ?? .distantPast, y = b.copied ?? .distantPast
                return x == y ? byName(a, b) : x > y
            case .size: return a.entry.size == b.entry.size ? byName(a, b) : a.entry.size > b.entry.size
            }
        }
        return turned ? sorted.reversed() : sorted
    }
    private func head(_ title: LocalizedStringKey, _ value: Order) -> some View {
        Button { if order == value { turned.toggle() } else { order = value; turned = false } } label: {
            HStack(spacing: 5) {
                Text(title).font(.system(.footnote, weight: order == value ? .medium : .regular))
                if order == value { Image(systemName: turned ? "arrow.up" : "arrow.down").font(.system(size: 10, weight: .semibold)) }
            }.foregroundStyle(order == value ? Color.primary : Color.secondary).frame(minHeight: 36).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func copied(_ date: Date?) -> Text { date.map { Text(verbatim: model.when($0)) } ?? Text("Never") }
    private func row(_ row: Row) -> some View {
        let entry = row.entry, on = picked.contains(entry.id), fits = PS5Record.fits(entry.size)
        return Button { toggle(entry) } label: {
            HStack(spacing: 14) {
                TickBox(on: on)
                CoverPicture(titleID: entry.game, accent: look.accent, enabled: look.covers, width: 34, height: 43, corner: 6, picture: library.pictures[entry.game])
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: entry.name).font(.callout.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                    HStack(spacing: 8) {
                        GameBadge(id: entry.game).font(.footnote).foregroundStyle(.secondary).layoutPriority(1)
                        if let user { Text(verbatim: user(entry.user.id)).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                        if narrow, user == nil, row.copied != nil { copied(row.copied).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                    }
                }
                Spacer(minLength: 8)
                if !narrow { copied(row.copied).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).frame(width: 170, alignment: .leading) }
                (fits ? Text(verbatim: model.size(entry.size)) : Text("Too Big")).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().frame(width: 78, alignment: .trailing)
            }.frame(minHeight: 62).contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverEffect(.highlight).disabled(!fits).opacity(fits ? 1 : 0.45)
        .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }.accessibilityAddTraits(on ? .isSelected : [])
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                head("Name", .name).padding(.leading, 86)
                Spacer(minLength: 8)
                if !narrow { head("Last Copied", .copied).frame(width: 170, alignment: .leading) }
                head("Size", .size).frame(width: 78, alignment: .trailing)
            }.padding(.horizontal, 26)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row($0) }
                    if entries.isEmpty { Text("Nothing here.").font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120) }
                }.padding(.horizontal, 26).padding(.bottom, 12)
            }
        }.onGeometryChange(for: CGFloat.self) { space in space.size.width } action: { value in width = value }
    }
}

/// Who has saves on the PS5, with the ID each save needs to belong to them.
private struct ConsoleUsers: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    let look: PadLook
    let close: () -> Void
    @State private var problem: String?

    private func add(_ user: PS5User, _ id: String) {
        do { try model.saveAccount(id: nil, name: String(user.name.prefix(80)), accountID: id) } catch { problem = error.localizedDescription }
    }
    private func row(_ number: Int, _ user: PS5User) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: privacyMode ? "User \(number)" : user.name).font(.callout.weight(.medium))
                Group {
                    if privacyMode { Text("Hidden") }
                    else if let id = user.account { Text(verbatim: id).monospaced().textSelection(.enabled) }
                    else { Text("No account ID known") }
                }.font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !privacyMode, let id = user.account {
                IconButton(symbol: "doc.on.doc", name: "Copy Account ID") { UIPasteboard.general.string = id }
                if model.accounts.accounts.contains(where: { $0.accountID.lowercased() == id.lowercased() }) { Text("Added").font(.subheadline).foregroundStyle(.secondary) }
                else { PillButton(title: "Add", look: look, height: 36) { add(user, id) }.disabled(!model.canSaveAccounts) }
            }
        }.frame(minHeight: 64).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }

    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: "Users and Account IDs", close: close) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Add yours to PSN Accounts, so the app knows who your saves belong to.").font(.subheadline).foregroundStyle(.secondary).padding(.bottom, 14)
                    ForEach(Array(model.downloadProfiles.enumerated()), id: \.element.id) { index, user in row(index + 1, user) }
                    if let problem { Text(verbatim: problem).font(.footnote).foregroundStyle(.orange).padding(.top, 12) }
                }.padding(.horizontal, 26).padding(.bottom, 22)
            }
        }.background(look.raised.ignoresSafeArea()).modifier(WindowSize(wide: false))
    }
}
