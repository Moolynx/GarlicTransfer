import SwiftUI
import GarlicCore

/// What the app decrypts, encrypts or re-signs at the moment, or did last.
struct WorkRun: Equatable {
    let operation: GarlicCore.Operation
    let items: [UUID]
}

extension Model {
    /// Work that stands still and can go on: paused, interrupted or never started.
    struct RestingWork: Equatable {
        let operation: GarlicCore.Operation
        let count: Int
        /// It ran before, so it goes on instead of starting.
        let paused: Bool
    }
    var restingWork: RestingWork? {
        guard !busy else { return nil }
        for operation in [GarlicCore.Operation.decrypt, .encrypt, .resign] {
            let left = line.pending(operation).filter { $0.isOpen }
            if !left.isEmpty { return RestingWork(operation: operation, count: left.count, paused: workRun?.operation == operation || left.contains { $0.state == .accepted }) }
        }
        return nil
    }
    /// What the window shows: the work that runs or ran last, or else what is waiting.
    var shownWork: WorkRun? {
        workRun ?? restingWork.map { rest in WorkRun(operation: rest.operation, items: line.pending(rest.operation).map(\.id)) }
    }
    /// The save a job is about, by the name it has on the pages.
    func workTitle(_ item: WorkItem) -> String {
        let root = rootSave(item.id), file = item.slot
        if UserDefaults.standard.bool(forKey: "privacyMode") { return "Save" }
        let name = library.label(root) ?? library.gameName(root) ?? SaveInfo.tidy(file)
        return SaveInfo.isBackup(file) ? name + ", PS5 Backup" : name
    }
}

/// Every save of the work, how far each one is, and what was said about it.
struct WorkPage: View {
    @AppStorage("privacyMode") private var privacyMode = false
    @ObservedObject var model: Model
    @ObservedObject var work: WorkProgressStore
    let look: PadLook
    let hide: () -> Void
    /// Something the window around it wants to say first.
    var note: Text?
    @State private var asking = false

    private enum Stage { case waiting, running(WorkStep), done, failed(String) }
    private var items: [WorkItem] {
        let ids = model.shownWork?.items ?? [], known = Dictionary(model.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { known[$0] }
    }
    private func state(_ item: WorkItem) -> Stage {
        if item.isDone { return .done }
        if [.failed, .lost].contains(item.state) || (item.state == .sending && !model.busy) { return .failed(model.shown(item.trouble ?? model.words(for: item), privacy: privacyMode)) }
        if model.busy, let step = work.step(item.leader ?? item.id) { return .running(step) }
        return .waiting
    }
    private func words(_ item: WorkItem, _ state: Stage) -> String {
        switch state {
        case .waiting: return model.busy ? "Waiting" : "Paused"
        case .running: return work.words(item.leader ?? item.id) ?? "Working on it"
        case .done:
            switch item.operation {
            case .decrypt: return "Decrypted"
            case .encrypt: return "Encrypted"
            case .resign: return "Re-signed"
            }
        case .failed(let message): return message
        }
    }
    @ViewBuilder private func mark(_ state: Stage) -> some View {
        switch state {
        case .waiting: Circle().fill(Color.secondary.opacity(0.5)).frame(width: 7, height: 7)
        case .running: ProgressView().controlSize(.small)
        case .done: Image(systemName: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle").font(.system(size: 13, weight: .medium)).foregroundStyle(.orange)
        }
    }
    private func row(_ item: WorkItem) -> some View {
        let state = state(item)
        return HStack(alignment: .firstTextBaseline, spacing: 14) {
            StepMark { mark(state) }
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: model.workTitle(item)).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(verbatim: words(item, state)).font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(3)
                if case .running(let step) = state { ProgressView(value: min(1, max(0, step.jobShare))).tint(look.accent).padding(.top, 4) }
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if model.canSendAgain(item) {
                PillButton(title: item.state == .failed ? "Try Again" : "Send Again", look: look, style: .plain) { model.sendAgain(item.id) }.disabled(!model.signedIn)
            }
        }.padding(.vertical, 12).overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1) }
    }

    /// Nothing is left that could go on.
    private var over: Bool { !model.busy && !items.contains(where: \.isOpen) }
    private var question: LocalizedStringKey {
        switch model.shownWork?.operation {
        case .encrypt: return "Stop Encrypting?"
        case .resign: return "Stop Re-signing?"
        case .decrypt, nil: return "Stop Decrypting?"
        }
    }
    @ViewBuilder private var buttons: some View {
        if over {
            PillButton(title: "Done", look: look, style: .filled, height: 48, wide: true, action: hide)
        } else {
            HStack(spacing: 12) {
                RedButton(title: "Stop", height: 48) { asking = true }
                if model.busy { PillButton(title: "Hide", look: look, style: .soft, height: 48, wide: true, action: hide) } else {
                    PillButton(title: "Resume", look: look, style: .filled, height: 48, wide: true) { if let run = model.shownWork { model.start(run.operation) } }
                        .disabled(!model.signedIn || model.transferring)
                }
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let note { note.font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 2).padding(.bottom, 16) }
                    if let display = work.display {
                        VStack(alignment: .leading, spacing: 10) {
                            ProgressView(value: min(1, max(0, display.overall))).tint(look.accent)
                            Text(verbatim: display.title).font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(2)
                        }.padding(.top, 4).padding(.bottom, 16)
                    }
                    if let problem = model.problem, !model.busy { WindowNote(text: Text(verbatim: problem.title + ". " + problem.advice), look: look).padding(.bottom, 16) }
                    ForEach(items) { row($0) }
                    Rectangle().fill(look.line).frame(height: 1)
                    TransferDetails(model: model, look: look, work: true) {
                        Task { try? await Task.sleep(nanoseconds: 100_000_000); withAnimation { scroll.scrollTo("end", anchor: .bottom) } }
                    }
                    if model.busy, note == nil { Text("Your PS5 isn't needed for this. You can hide this window and go on.").font(.footnote).foregroundStyle(.secondary) }
                    Color.clear.frame(height: 1).id("end")
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 26).padding(.bottom, 12)
            } }
            buttons.padding(.horizontal, 26).padding(.top, 12).padding(.bottom, 22)
        }
        .alert(question, isPresented: $asking) {
            Button("Stop", role: .destructive) { if let run = model.shownWork { model.stop(run.operation) } else { model.pause() } }
            if model.busy { Button("Pause") { model.pause() } }
            Button("Keep Going", role: .cancel) {}
        } message: { Text("What is done stays. The other saves stay on this \(Here.device) as they were.") }
    }
}

/// The same in a window of its own, opened from the line at the bottom.
struct WorkWindow: View {
    @ObservedObject var model: Model
    let look: PadLook
    let close: () -> Void

    private var title: LocalizedStringKey {
        guard let run = model.shownWork else { return model.busy ? "Getting Your Saves Ready" : "Nothing Is Running" }
        let count = run.items.count, going = model.busy || model.restingWork?.operation == run.operation
        let failed = going ? 0 : model.items.filter { run.items.contains($0.id) && !$0.isDone }.count
        if failed > 0 { return failed == 1 ? "1 Save Did Not Work" : "\(failed) Saves Did Not Work" }
        switch run.operation {
        case .decrypt: return going ? (count == 1 ? "Decrypting Your Save" : "Decrypting \(count) Saves") : "Decrypting Is Done"
        case .encrypt: return going ? (count == 1 ? "Encrypting Your Save" : "Encrypting \(count) Saves") : "Encrypting Is Done"
        case .resign: return going ? (count == 1 ? "Re-signing Your Save" : "Re-signing \(count) Saves") : "Re-signing Is Done"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            WindowTitle(title: title, close: close) { EmptyView() }
            WorkPage(model: model, work: model.workProgress, look: look, hide: close)
        }.background(look.raised.ignoresSafeArea()).modifier(WindowSize(wide: false))
    }
}
