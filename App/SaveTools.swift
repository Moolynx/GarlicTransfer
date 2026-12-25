import SwiftUI
import GarlicCore

/// Rename, What Changed and Undo My Edits, opened from any page.
struct SaveToolWindows:ViewModifier {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    /// Only the front window may present, or the system ignores it.
    let active:Bool
    @State private var name=""
    private func showing(_ tool:SaveToolRequest.Tool)->Binding<Bool> {
        Binding(get:{active && library.request?.tool==tool},set:{if active && !$0 && library.request?.tool==tool {library.request=nil}})
    }
    func body(content:Content)->some View {
        content
            .alert("Rename Save",isPresented:showing(.rename),presenting:library.request) {request in
                TextField("Name",text:$name)
                Button("Save") {library.setLabel(name,for:request.root)}
                if library.label(request.root) != nil {Button("Remove Name",role:.destructive) {library.setLabel("",for:request.root)}}
                Button("Cancel",role:.cancel) {}
            } message:{_ in Text("Only changes the name in this app. The save itself is not touched.")}
            .onChange(of:library.request) {_,request in
                if let request,request.tool == .rename {name=library.label(request.root) ?? library.gameName(request.root) ?? ""}
            }
            .confirmationDialog("Undo your edits?",isPresented:showing(.undo),titleVisibility:.visible,presenting:library.request) {request in
                Button("Undo My Edits",role:.destructive) {model.undoEdits(request.save)}
                Button("Cancel",role:.cancel) {}
            } message:{request in
                Text(verbatim:request.title+"\n"+"Your edited files will be replaced with the untouched save. This cannot be undone.")
            }
            .sheet(item:Binding<SaveToolRequest?>(get:{active && library.request?.tool == .changes ? library.request : nil},set:{if active && $0==nil {library.request=nil}})) {request in
                SaveChangesView(title:request.title,changes:library.changes[request.save] ?? [])
            }
    }
}
struct SaveChangesView:View {
    let title:String
    let changes:[SaveChange]
    @Environment(\.dismiss) private var dismiss
    private func size(_ bytes:Int)->String {ByteCountFormatter.string(fromByteCount:Int64(bytes),countStyle:.binary)}
    private func symbol(_ kind:SaveChange.Kind)->String {
        switch kind {
        case .added:return "plus.circle.fill"
        case .removed:return "minus.circle.fill"
        case .changed:return "pencil.circle.fill"
        }
    }
    private func color(_ kind:SaveChange.Kind)->Color {
        switch kind {
        case .added:return .green
        case .removed:return .red
        case .changed:return .orange
        }
    }
    private func name(_ kind:SaveChange.Kind)->LocalizedStringKey {
        switch kind {
        case .added:return "Added"
        case .removed:return "Removed"
        case .changed:return "Changed"
        }
    }
    private func detail(_ change:SaveChange)->String {
        switch change.kind {
        case .added:return size(change.after)
        case .removed:return size(change.before)
        case .changed:return change.before==change.after ? size(change.after) : size(change.before)+" → "+size(change.after)
        }
    }
    var body:some View {
        NavigationStack {
            List {
                Section {
                    ForEach(changes,id:\.path) {change in
                        HStack(spacing:12) {
                            Image(systemName:symbol(change.kind)).foregroundStyle(color(change.kind)).accessibilityHidden(true)
                            VStack(alignment:.leading,spacing:2) {
                                Text(verbatim:change.path).font(.subheadline).lineLimit(3)
                                HStack(spacing:4) {
                                    Text(name(change.kind));Text(verbatim:"· "+detail(change))
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                        }.accessibilityElement(children:.combine)
                    }
                } header:{Text(verbatim:title)} footer:{Text("Compared with the untouched save that GarlicSaves returned.")}
            }
            .overlay {if changes.isEmpty {ContentUnavailableView("No changes",systemImage:"checkmark.circle")}}
            .navigationTitle("What Changed").navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.confirmationAction) {Button("Done") {dismiss()}}}
        }
    }
}
/// A failure in plain words, with the original message one tap away.
struct ProblemCard:View {
    @AppStorage("privacyMode") private var privacyMode=false
    @ObservedObject var model:Model
    let style:LibraryStyle
    /// Leave the filled button to the page.
    var quiet=false
    @State private var showDetails=false
    private func detailed(_ problem:PlainProblem)->Bool {problem.advice==problem.technical}
    var body:some View {
        if let problem=model.problem {
            VStack(alignment:.leading,spacing:8) {
                HStack(alignment:.top,spacing:10) {
                    Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                    VStack(alignment:.leading,spacing:3) {
                        Text(verbatim:problem.title).font(.subheadline.weight(.semibold))
                        Text(model.shown(problem.advice, privacy: privacyMode && detailed(problem))).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength:4)
                    Button {model.dismissProblem()} label:{
                        Image(systemName:"xmark").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width:32,height:32).contentShape(Rectangle())
                    }.accessibilityLabel(Text("Dismiss"))
                }
                if showDetails {
                    Text(model.shown(problem.technical, privacy: privacyMode)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                HStack(spacing:16) {
                    if problem.canRetry && model.canRetryProblem {
                        if quiet {Button("Try Again") {model.retryProblem()}.foregroundStyle(Color.primary)}
                        else {Button("Try Again") {model.retryProblem()}.modifier(MainButton(color:style.button))}
                    }
                    if !detailed(problem) {
                        Button(LocalizedStringKey(showDetails ? "Hide Details" : "Show Details")) {showDetails.toggle()}.foregroundStyle(quiet ? Color.secondary : style.accent)
                    }
                }.font(.subheadline).padding(.leading,28)
            }.buttonStyle(.borderless).tint(quiet ? Color.primary : style.accent)
        }
    }
}
