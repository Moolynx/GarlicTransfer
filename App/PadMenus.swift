import SwiftUI
import GarlicCore

/// One line of a menu, with a few words about what it does.
struct MenuLine:View {
    let title:LocalizedStringKey
    var detail:Text?
    let symbol:String
    var role:ButtonRole?
    let action:()->Void
    init(_ title:LocalizedStringKey,_ detail:Text?=nil,symbol:String,role:ButtonRole?=nil,action:@escaping ()->Void) {
        self.title=title;self.detail=detail;self.symbol=symbol;self.role=role;self.action=action
    }
    var body:some View {
        Button(role:role,action:action) {
            Text(title)
            if let detail {detail}
            Image(systemName:symbol)
        }.tint(role == .destructive ? Color.red : Color.primary)
    }
}
/// A question before something is deleted. Every answer says what stays.
struct DeleteQuestion:Identifiable {
    struct Answer:Identifiable {
        let id=UUID()
        let title:String
        let detail:String
        let final:Bool
        let action:()->Void
    }
    let id=UUID()
    let title:String
    let message:String
    let answers:[Answer]
}
struct DeleteQuestionWindow:View {
    let question:DeleteQuestion
    let look:PadLook
    let close:()->Void
    var body:some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea().onTapGesture(perform:close).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:0) {
                Text(verbatim:question.title).font(.title3.weight(.semibold)).fixedSize(horizontal:false,vertical:true).accessibilityAddTraits(.isHeader)
                Text(verbatim:question.message).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true).padding(.top,8).padding(.bottom,18)
                VStack(spacing:8) {
                    ForEach(question.answers) {answer in
                        Button {close();answer.action()} label:{
                            VStack(alignment:.leading,spacing:4) {
                                Text(verbatim:answer.title).font(.callout.weight(.medium)).foregroundStyle(answer.final ? Color.red : Color.primary)
                                Text(verbatim:answer.detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            }.padding(.horizontal,16).padding(.vertical,12).frame(maxWidth:.infinity,alignment:.leading)
                                .background(RoundedRectangle(cornerRadius:14).fill(look.soft)).contentShape(Rectangle())
                        }.buttonStyle(.plain).hoverEffect(.highlight)
                    }
                }
                PillButton(title:"Cancel",look:look,style:.plain,height:48,wide:true,action:close).keyboardShortcut(.cancelAction).padding(.top,6)
            }
            .padding(.horizontal,22).padding(.top,22).padding(.bottom,8).frame(maxWidth:400)
            .background(RoundedRectangle(cornerRadius:24).fill(look.raised)).padding(20)
            .accessibilityAddTraits(.isModal)
        }
    }
}
extension Model {
    private func remove(_ ids:Set<UUID>,_ backups:[GameBackup]=[]) {Task {await delete(ids,and:backups)}}
    private var kept:String {"Nothing on your PS5 is touched."}
    func canDelete(_ entries:[SaveEntry])->Bool {
        let ids=deletable(entries)
        return canManageSaves && !ids.isEmpty && ids.isSubset(of:deletable)
    }
    func question(deleting entry:SaveEntry)->DeleteQuestion {
        let made=Set(entry.copies.filter{$0.kind != .original}.map(\.id)),all=deletable([entry]),lost=backups(goingWith:[entry])
        // Something for another account or region was made from this one.
        let also=librarySaves().contains{$0.origin==entry.id && $0.root != entry.id}
        let message=also ? kept+" "+"What you made from it for another account or region goes too." : kept
        var answers:[DeleteQuestion.Answer]=[]
        if entry.original != nil && !made.isEmpty {
            answers.append(.init(title:(entry.edited==nil ? "Delete the Decrypted Copy" : "Delete My Edits"),detail:"Keeps the untouched copy from your PS5",final:false) {[weak self] in self?.remove(made)})
        }
        answers.append(.init(title:(answers.isEmpty ? "Delete" : "Delete Everything"),
                             detail:(entry.original==nil ? "There is no untouched copy of this save on this \(Here.device)" : "The untouched copy goes too, for good")+words(lost),final:true) {[weak self] in self?.remove(all,lost)})
        return DeleteQuestion(title:"Delete \(entry.title)?",message:message,answers:answers)
    }
    func question(deleting version:GameVersion)->DeleteQuestion {
        question(deleting:version.entries,named:"the saves from \(when(version.date,inside:true))")
    }
    private func words(_ lost:[GameBackup])->String {lost.isEmpty ? "" : lost.count==1 ? ". 1 backup goes too." : ". \(lost.count) backups go too."}
    /// - Parameter note: what stays although somebody might not expect it.
    func question(deleting entries:[SaveEntry],named name:String,note:String="")->DeleteQuestion {
        let ids=deletable(entries),count=entries.count,lost=backups(goingWith:entries)
        let bytes=size(entries.reduce(Int64(0)){$0+$1.bytes})
        return DeleteQuestion(title:"Delete \(name)?",message:(count==1 ? "1 save, \(bytes) on this \(Here.device)." : "\(count) saves, \(bytes) on this \(Here.device).")+note+" "+kept,answers:[
            .init(title:(count==1 ? "Delete 1 Save" : "Delete \(count) Saves"),detail:"The untouched copies go too, for good"+words(lost),final:true) {[weak self] in self?.remove(ids,lost)}])
    }
    func question(deleting file:SaveFile,of copy:UUID)->DeleteQuestion {
        let back=file.state != .added
        return DeleteQuestion(title:"Delete \(file.name)?",message:(back ? "The save may not load without it. Undo Changes brings it back." : "You added this file. It cannot be brought back."),answers:[
            .init(title:"Delete",detail:kept,final:true) {[weak self] in self?.deleteFile(file.path,of:copy)}])
    }
    /// Some files of decrypted saves, and whole saves with them.
    func question(deleting files:[(copy:UUID,files:[SaveFile])],and entries:[SaveEntry])->DeleteQuestion {
        let all=files.flatMap(\.files),count=all.count,added=all.filter{$0.state == .added}.count,lost=backups(goingWith:entries),ids=deletable(entries)
        let what=count==1 ? "1 File" : "\(count) Files",saves=entries.count==1 ? "1 Save" : "\(entries.count) Saves",title=entries.isEmpty ? what : "\(saves) and \(what)"
        var words=files.count==1 ? "The save may not load without \(count==1 ? "it" : "them")." : "The saves may not load without them."
        if added<count {words+=" Undo Changes brings \(count-added==1 ? "it" : "them") back."}
        if added>0 {words+=added==count ? " You added \(count==1 ? "it" : "them"), so nothing brings \(count==1 ? "it" : "them") back." : added==1 ? " The one you added cannot be brought back." : " The \(added) you added cannot be brought back."}
        let paths=Dictionary(files.map{($0.copy,Set($0.files.map(\.path)))},uniquingKeysWith:{$0.union($1)})
        return DeleteQuestion(title:"Delete \(title)?",message:words,answers:[
            .init(title:"Delete \(title)",detail:entries.isEmpty ? kept : "The untouched copies of whole saves go too, for good"+self.words(lost),final:true) {[weak self] in self?.deleteFiles(paths,and:ids,lost)}])
    }
    /// The job a save is waiting for, to pause it or take it out of the line.
    func waitingJob(of entry:SaveEntry)->WorkItem? {items.first{!$0.isDone && family(of:$0)==entry.id}}
    func export(_ entry:SaveEntry,_ kind:LibrarySave.Kind) {
        switch kind {
        case .original:if let copy=entry.original {exportOriginals([copy.id],name:entry.slot)}
        case .decrypted:if let copy=entry.editable {exportDecrypted([copy.id],name:entry.title)}
        case .encrypted:if let copy=entry.result {exportResult(copy.id)}
        }
    }
    func exportResult(_ id:UUID) {
        guard let source=resultFile(id),saveExport==nil else{return}
        Task {
            do {
                SaveExportFiles.removeOld()
                let folder=try SaveExportFiles.makeFolder(),file=folder.appendingPathComponent(source.lastPathComponent)
                try await Task.detached(priority:.userInitiated){try FileManager.default.copyItem(at:source,to:file)}.value
                saveExport=SaveExportRequest(file:file,folder:folder)
            } catch {fileNotice=FileNotice(title:"Export failed",message:error.localizedDescription)}
        }
    }
}

/// The files a save can be exported as.
struct ExportLines:View {
    @ObservedObject var model:Model
    let entry:SaveEntry
    let actions:PadActions
    var body:some View {
        if entry.original != nil {Button("PS5 Original") {model.export(entry,.original)}}
        if entry.editable != nil {Button("Decrypted Files") {model.export(entry,.decrypted)}.disabled(model.busy || model.shelving)}
        if entry.result != nil || entry.editable != nil {Button("Encrypted Save") {actions.exportEncrypted(entry)}.disabled(model.busy)}
    }
}
/// Everything that can be done with one save. Sending is not here: the PS5 takes
/// the saves of a game together, so that is done with the game or a whole copy of it.
struct SaveMenu:View {
    @ObservedObject var model:Model
    let entry:SaveEntry
    let work:EntryWork?
    let actions:PadActions
    /// Beside the buttons that do the rest.
    var beside=false
    @ViewBuilder private func working(_ work:EntryWork)->some View {
        let waits=model.waitingForPS5.contains(work.operation)
        if work.running {MenuLine("Show Progress",symbol:"list.bullet.rectangle",action:actions.showWork)}
        else {
            MenuLine(model.restingWork?.paused == true ? "Resume" : "Start",waits ? Text("Starts when your PS5 is done") : nil,symbol:"play") {model.start(work.operation)}
                .disabled(waits || model.busy || !model.signedIn)
        }
        if let job=model.waitingJob(of:entry) {
            MenuLine("Cancel",Text(LocalizedStringKey(work.operation == .decrypt ? "The save stays here, still encrypted" : "Your edits stay here")),symbol:"xmark") {
                Task {await model.takeOut([job.id])}
            }.disabled(!model.canTakeOut(job))
        }
    }
    @ViewBuilder private var first:some View {
        if let copy=entry.editable {MenuLine("Show in Files",symbol:"folder") {model.showInFiles([copy.id])}}
        else if !beside,entry.step == .decrypt {
            MenuLine("Decrypt",symbol:"lock.open") {if let id=entry.original?.id {model.decrypt([id])}}.disabled(entry.original?.blocked != nil || !model.canDecrypt)
        }
    }
    var body:some View {
        if let work {working(work)}
        else {
            Section {first}
            Section {
                if !beside {
                    if entry.copies.count==1,entry.editable==nil {MenuLine("Export",symbol:"square.and.arrow.up") {model.export(entry,entry.newest.kind)}.disabled(model.busy)}
                    else {Menu {ExportLines(model:model,entry:entry,actions:actions)} label:{Label("Export",systemImage:"square.and.arrow.up")}.tint(.primary)}
                }
                if let source=entry.result ?? entry.original {
                    MenuLine("Re-sign",symbol:"person") {actions.library.resign([source.id])}.disabled(model.busy)
                }
                MenuLine("Details",Text("Name, account and more"),symbol:"info.circle") {actions.details(entry)}
            }
            Section {
                MenuLine("Delete",symbol:"trash",role:.destructive) {actions.ask(model.question(deleting:entry))}.disabled(!model.canDelete([entry]))
            }
        }
    }
}
/// What can be done with one file inside a decrypted save. Tapping it opens the editor.
struct FileMenu:View {
    @ObservedObject var model:Model
    let file:SaveFile
    let copy:UUID
    let actions:PadActions
    private var blocked:Bool {model.busy || model.shelving}
    var body:some View {
        if file.state == .removed {
            MenuLine("Put Back",symbol:"arrow.uturn.backward") {model.undoFile(file.path,of:copy)}.disabled(blocked)
        } else {
            Section {
                MenuLine("Show in Files",symbol:"folder") {model.showInFiles([copy])}
                MenuLine("Export",symbol:"square.and.arrow.up") {model.exportFile(file.path,of:copy)}
            }
            Section {
                MenuLine("Replace",Text("Pick another file. The name stays."),symbol:"arrow.left.arrow.right") {actions.replace(copy,file)}.disabled(blocked)
                if file.state != .same {MenuLine("Undo Changes",symbol:"arrow.uturn.backward") {model.undoFile(file.path,of:copy)}.disabled(blocked)}
            }
            Section {
                MenuLine("Delete",symbol:"trash",role:.destructive) {actions.ask(model.question(deleting:file,of:copy))}.disabled(blocked)
            }
        }
    }
}
/// What can be done with all saves of a game at once.
struct GameMenu:View {
    @ObservedObject var model:Model
    let game:GameEntries
    let actions:PadActions
    /// Not where the button for it is right beside the menu.
    var upload=true
    /// The copies that backups need, and their room.
    private func stays(_ needed:[GameVersion])->String {
        let size=model.size(model.room(of:needed))
        return needed.count==1 ? "1 earlier copy stays, because your backups need it (\(size))." : "\(needed.count) earlier copies stay, because your backups need them (\(size))."
    }
    var body:some View {
        let count=game.entries.count,older=model.earlierCopies(game),current=game.tops.count
        let locked=Set(game.tops.filter{$0.step == .decrypt}.compactMap(\.original).filter{$0.blocked==nil}.map(\.id))
        // The folders in the Files app, those of earlier copies too.
        let folders=Set(game.entries.flatMap(\.copies).filter{$0.kind == .decrypted}.map(\.id)),originals=Set(game.tops.compactMap{$0.original?.id})
        Section {
            if upload {MenuLine("Upload to PS5",game.versions.count>1 ? Text("You choose which version") : count==1 ? nil : Text("All \(count) saves go together"),symbol:"arrow.up.to.line") {actions.send(SendChoice(game.id))}.disabled(model.working)}
            if !locked.isEmpty {MenuLine("Decrypt All",locked.count==1 ? Text("1 save") : Text("\(locked.count) saves"),symbol:"lock.open") {model.decrypt(locked)}.disabled(!model.canDecrypt)}
        }
        Section {
            if !folders.isEmpty {MenuLine("Backup / Restore",symbol:"clock.arrow.circlepath") {actions.backups(game.id)}}
            if !folders.isEmpty {MenuLine("Show in Files",symbol:"folder") {model.showInFiles(folders)}}
            MenuLine("Export All",symbol:"square.and.arrow.up") {model.exportOriginals(originals,name:game.name)}.disabled(originals.isEmpty)
        }
        Section {
            if !older.free.isEmpty {
                MenuLine("Delete Earlier Copies",current==1 ? Text("Your current save stays") : Text("Your \(current) current saves stay"),symbol:"trash",role:.destructive) {
                    actions.ask(model.question(deleting:older.free,named:"Earlier Copies",note:older.needed.isEmpty ? "" : " "+stays(older.needed)))
                }.disabled(!model.canDelete(older.free))
            } else if !older.needed.isEmpty {
                MenuLine("Delete Earlier Copies",Text(verbatim:"Your backups need them (\(model.size(model.room(of:older.needed))))"),symbol:"trash",role:.destructive) {}.disabled(true)
            }
            MenuLine("Delete Game",symbol:"trash",role:.destructive) {actions.ask(model.question(deleting:game.entries,named:game.name))}.disabled(!model.canDelete(game.entries))
        }
    }
}
/// The rare facts about a save, away from the everyday page.
struct SaveFacts:View {
    @AppStorage("privacyMode") private var privacyMode=false
    @ObservedObject var model:Model
    let entry:SaveEntry
    let look:PadLook
    let close:()->Void
    @State private var name=""
    private func keep() {
        let text=name.trimmingCharacters(in:.whitespacesAndNewlines),own=model.library.gameName(entry.id) ?? ""
        // Its own name needs no other.
        if text != (model.library.label(entry.id) ?? own) {model.library.setLabel(text==own ? "" : text,for:entry.id)}
    }
    private func fact(_ name:LocalizedStringKey,_ value:String)->some View {
        HStack {
            Text(name).foregroundStyle(.secondary);Spacer(minLength:12);Text(verbatim:value).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        }.font(.callout).frame(minHeight:48).overlay(alignment:.bottom) {Rectangle().fill(look.line).frame(height:1)}
    }
    /// Whose save it is, as the decrypted files say.
    @ViewBuilder private func account(_ id:String)->some View {
        if let saved=model.accounts.accounts.first(where:{$0.accountID.lowercased()==id.lowercased()}) {fact("PSN Account",saved.name)}
        fact("Account ID",id)
    }
    var body:some View {
        VStack(spacing:0) {
            WindowTitle(title:"Details",close:close) {EmptyView()}
            ScrollView {
                VStack(alignment:.leading,spacing:0) {
                    Text("Name").font(.footnote.weight(.medium)).foregroundStyle(.secondary).accessibilityHidden(true)
                    HStack(spacing:10) {
                        TextField("Name",text:$name).font(.body.weight(.medium)).autocorrectionDisabled().submitLabel(.done).onSubmit(keep)
                        Image(systemName:"pencil").font(.system(size:15)).foregroundStyle(.secondary).accessibilityHidden(true)
                    }.padding(.horizontal,16).frame(minHeight:48).background(RoundedRectangle(cornerRadius:14).fill(look.soft)).padding(.top,8)
                    Text("Only changes the name in this app. The save itself is not touched.").font(.footnote).foregroundStyle(.secondary).padding(.top,8).padding(.bottom,10)
                    fact("Game",entry.game)
                    if entry.gameID != "imported" {fact("Game ID",entry.gameID)}
                    if let own=GameRegions.shared.owner(of:entry.gameID) {fact("Your Version",own)}
                    fact("Last Saved",model.when(entry.saved))
                    fact("Added Here",model.when(entry.downloaded))
                    fact("Size",model.size(entry.bytes))
                    fact("Name on the PS5",entry.slot)
                    if !privacyMode && !entry.owner.isEmpty {fact("PS5 user",entry.owner)}
                    if !privacyMode,let copy=entry.editable,let id=model.items.first(where:{$0.id==copy.id})?.owner {account(id)}
                }.padding(.horizontal,26).padding(.bottom,26)
            }
        }.background(look.raised.ignoresSafeArea()).modifier(WindowSize(wide:false))
        .onAppear {name=entry.title}.onDisappear(perform:keep)
    }
}
