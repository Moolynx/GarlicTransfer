import SwiftUI
import UniformTypeIdentifiers
import GarlicCore

/// The user's own saves of a game, as last downloaded for one PS5 user.
struct SwapBackup:Identifiable,Hashable {
    let id:String
    let date:Date
    let owner:String
    /// Who the swapped save will belong to.
    let account:String?
    let files:[PS5File]
    static func ==(a:SwapBackup,b:SwapBackup)->Bool {a.id==b.id}
    func hash(into hasher:inout Hasher) {hasher.combine(id)}
}
struct SwapGame:Identifiable,Hashable {
    let id:String
    let name:String
}
extension Model {
    /// Games on the paired PS5 or in the app.
    func swapGames()->[SwapGame] {
        let ids=Set(gamesOnPS5+gamesHere).filter{GameID.isPS5($0)}
        return ids.map{SwapGame(id:$0,name:GameTitles.name($0))}.sorted {(a:SwapGame,b:SwapGame)->Bool in
            a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }
    /// Newest first, one for each PS5 user.
    func swapBackups(_ game:String)->[SwapBackup] {
        let files=downloads.filter{$0.game==game}
        let groups=Dictionary(grouping:files){$0.folder+"|"+$0.user}
        let all=groups.map {(id:String,mine:[PS5File])->SwapBackup in
            let accounts=Set(mine.compactMap(\.account)).filter(AccountID.belongsToSomebody)
            return SwapBackup(id:id,date:mine.map(\.arrived).max() ?? .distantPast,owner:mine[0].userName,
                              account:accounts.count==1 ? accounts.first : nil,files:mine)
        }.sorted {(a:SwapBackup,b:SwapBackup)->Bool in a.date>b.date}
        var seen=Set<String>()
        return all.filter{seen.insert($0.files[0].user).inserted}
    }
}
/// What the swap page is looking at. Kept while the app runs, so going back and
/// forth does not ask GarlicSaves for the same list again.
@MainActor final class SwapStore:ObservableObject {
    enum Shared:Equatable {case unknown,checking,some,none}
    @Published private(set) var shared:[String:Shared]=[:]
    @Published private(set) var game:SwapGame?
    @Published private(set) var saves:[CommunitySave]=[]
    @Published private(set) var loading=false
    @Published private(set) var problem:String?
    /// The chosen save, or nil when it came from the user's own file.
    @Published private(set) var chosen:CommunitySave?
    @Published private(set) var fileName:String?
    @Published private(set) var fetching=false
    @Published private(set) var fetched:Double?
    @Published private(set) var slots:[SharedSlot]=[]
    @Published var wanted:Set<String>=[]
    private var folder:URL?
    private var task:Task<Void,Never>?
    private var checking:Task<Void,Never>?
    private var lists:[String:[CommunitySave]]=[:]

    var title:String {chosen?.title ?? fileName ?? ""}
    var picked:[SharedSlot] {slots.filter{wanted.contains($0.id)}}

    func check(_ games:[SwapGame],model:Model) {
        guard checking==nil,model.canSwapSaves else{return}
        let waiting=games.filter{(shared[$0.id] ?? .unknown) == .unknown}
        guard !waiting.isEmpty else{return}
        checking=Task { [weak self] in
            for game in waiting {
                guard !Task.isCancelled,let self else{return}
                self.shared[game.id] = .checking
                do {
                    let found=try await model.garlic.communitySaves(title:game.id,firstPageOnly:true)
                    self.shared[game.id]=found.isEmpty ? Shared.none : .some
                } catch {
                    // One failed look must not hide a game. Stop asking for now.
                    self.shared[game.id] = .unknown
                    if self.problem==nil && self.game==nil {self.problem=error.localizedDescription}
                    break
                }
            }
            self?.checking=nil
        }
    }
    func open(_ value:SwapGame?,model:Model) {
        clear()
        game=value;saves=[];problem=nil;loading=false
        guard let value else{return}
        if let known=lists[value.id] {saves=known;return}
        loading=true
        task=Task { [weak self] in
            do {
                let found=try await model.garlic.communitySaves(title:value.id)
                guard !Task.isCancelled,let self,self.game==value else{return}
                self.lists[value.id]=found;self.saves=found;self.shared[value.id]=found.isEmpty ? Shared.none : .some
                self.loading=false
            } catch {
                guard !Task.isCancelled,let self,self.game==value else{return}
                self.problem=error.localizedDescription;self.loading=false
            }
        }
    }
    func reload(model:Model) {
        if let game {lists[game.id]=nil;open(game,model:model)} else {problem=nil;check(model.swapGames(),model:model)}
    }
    private func clear() {
        task?.cancel();task=nil
        if let folder {try? FileManager.default.removeItem(at:folder)}
        folder=nil;chosen=nil;fileName=nil;slots=[];wanted=[];fetching=false;fetched=nil
    }
    private func newFolder()throws->URL {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("SharedSave-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:Disk.unlockedOnce)
        return folder
    }
    static func removeOld() {
        let fm=FileManager.default,root=fm.temporaryDirectory
        for name in (try? fm.contentsOfDirectory(atPath:root.path)) ?? [] where name.hasPrefix("SharedSave-") {
            try? fm.removeItem(at:root.appendingPathComponent(name,isDirectory:true))
        }
    }
    private func show(_ found:[SharedSlot]) {
        slots=found
        let useful=found.filter{!$0.holdsSettings}
        wanted=Set((useful.isEmpty ? found : useful).map(\.id))
        fetching=false;fetched=nil
    }
    func choose(_ save:CommunitySave,model:Model) {
        guard chosen != save || slots.isEmpty,let game else{return}
        clear();problem=nil;chosen=save;fetching=true
        task=Task { [weak self] in
            do {
                guard let folder=try self?.newFolder() else{return}
                self?.folder=folder
                let zip=folder.appendingPathComponent("shared.zip"),place=folder.appendingPathComponent("files",isDirectory:true)
                try await model.garlic.downloadCommunitySave(save,to:zip) {done,total in
                    guard total>0 else{return}
                    await MainActor.run {self?.fetched=Double(done)/Double(total)}
                }
                let found=try await Task.detached(priority:.userInitiated) {try SharedSaves.unpack(zip,game:game.id,to:place)}.value
                guard !Task.isCancelled,self?.chosen==save else{return}
                self?.show(found)
            } catch {
                guard !Task.isCancelled,self?.chosen==save else{return}
                self?.problem=error.localizedDescription;self?.fetching=false;self?.chosen=nil
            }
        }
    }
    func use(_ file:URL) {
        guard let game else{return}
        clear();problem=nil;fetching=true
        let name=file.deletingPathExtension().lastPathComponent
        fileName=name
        task=Task { [weak self] in
            do {
                guard let folder=try self?.newFolder() else{return}
                self?.folder=folder
                let zip=folder.appendingPathComponent("shared.zip"),place=folder.appendingPathComponent("files",isDirectory:true)
                let found=try await Task.detached(priority:.userInitiated) {()throws->[SharedSlot] in
                    let access=file.startAccessingSecurityScopedResource()
                    defer{if access {file.stopAccessingSecurityScopedResource()}}
                    try FileManager.default.copyItem(at:file,to:zip)
                    return try SharedSaves.unpack(zip,game:game.id,to:place)
                }.value
                guard !Task.isCancelled,self?.fileName==name else{return}
                self?.show(found)
            } catch {
                guard !Task.isCancelled,self?.fileName==name else{return}
                self?.problem=error.localizedDescription;self?.fetching=false;self?.fileName=nil
            }
        }
    }
}

/// Put a save that someone shared in place of your own.
struct SwapPage:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    @ObservedObject var swap:SwapStore
    let look:PadLook
    let actions:PadActions
    @State private var owner:String?
    @State private var picking=false
    @State private var search=""
    @State private var width:CGFloat=1000
    @FocusState private var searching:Bool
    private var room:Bool {width>=820}

    private var top:some View {
        HStack(spacing:10) {
            Button {if swap.game==nil {actions.go(.games)} else {swap.open(nil,model:model)}} label:{
                Label(LocalizedStringKey(swap.game==nil ? "Games" : "Swap a Save"),systemImage:"chevron.left").font(.callout).foregroundStyle(.secondary)
                    .padding(.trailing,12).frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain).hoverEffect(.highlight).keyboardShortcut("[",modifiers:.command)
            Spacer(minLength:8)
            if swap.game==nil {SearchField(text:$search,focus:$searching,look:look).frame(maxWidth:260)}
        }
    }
    private func heading(_ title:String,_ detail:LocalizedStringKey)->some View {
        VStack(alignment:.leading,spacing:8) {
            Text(verbatim:title).font(.title.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            Text(detail).font(.callout).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private var problem:some View {
        if let text=swap.problem {
            HStack(spacing:12) {
                Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                Text(verbatim:text).font(.callout)
                Spacer(minLength:8)
                PillButton(title:"Try Again",look:look) {swap.reload(model:model)}
            }.padding(16).background(RoundedRectangle(cornerRadius:16).fill(look.raised))
        }
    }

    // MARK: Choose a game
    private func gameRow(_ game:SwapGame)->some View {
        let state=swap.shared[game.id] ?? .unknown
        return Button {swap.open(game,model:model)} label:{
            HStack(spacing:16) {
                CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:46,height:60,corner:8,picture:library.pictures[game.id])
                VStack(alignment:.leading,spacing:3) {
                    Text(verbatim:game.name).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                    Group {
                        switch state {
                        case .some:Text("Shared saves available").foregroundStyle(.primary)
                        case .none:Text("Nothing shared yet").foregroundStyle(.secondary)
                        case .checking:Text("Checking…").foregroundStyle(.secondary)
                        case .unknown:Text(verbatim:" ")
                        }
                    }.font(.subheadline)
                }
                Spacer(minLength:8)
                Image(systemName:"chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
            }.frame(minHeight:76).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
    private var gameList:some View {
        let words=search.split(separator:" ")
        let games=model.swapGames().filter{game in words.allSatisfy{(game.name+" "+game.id).localizedStandardContains($0)}}
        func order(_ game:SwapGame)->Int {swap.shared[game.id] == .some ? 0 : 1}
        let sorted=games.filter{order($0)==0}+games.filter{order($0)==1}
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                heading("Swap a Save","Choose a game to see what others have shared for it.").padding(.bottom,20)
                problem.padding(.bottom,12)
                if !model.canSwapSaves {
                    HStack {
                        Text("Sign in to GarlicSaves to see shared saves.").font(.callout)
                        Spacer(minLength:8)
                        PillButton(title:"Sign In",look:look,style:.filled,action:actions.signIn)
                    }.padding(16).background(RoundedRectangle(cornerRadius:16).fill(look.raised))
                }
                ForEach(sorted) {game in gameRow(game);Rectangle().fill(look.line).frame(height:1)}
                if model.swapGames().isEmpty {
                    ContentUnavailableView {Label("No games yet",systemImage:"gamecontroller")} description:{
                        Text("Connect to your PS5 once, so the app knows which games you have.")
                    } actions:{PillButton(title:"Get from PS5",look:look,style:.filled,action:actions.library.download).disabled(!model.canDownload)}
                }
            }.frame(maxWidth:760).padding(.horizontal,40).padding(.bottom,30).frame(maxWidth:.infinity)
        }
        .onAppear {swap.check(model.swapGames(),model:model)}
    }

    // MARK: Choose a save
    private func saveCard(_ save:CommunitySave)->some View {
        let on=swap.chosen==save
        return Button {swap.choose(save,model:model)} label:{
            HStack(spacing:18) {
                VStack(alignment:.leading,spacing:5) {
                    Text(verbatim:save.title).font(.body.weight(.medium)).foregroundStyle(.primary).lineLimit(2)
                    if !save.about.isEmpty {Text(verbatim:save.about).font(.subheadline).foregroundStyle(.secondary).lineLimit(on ? nil : 3)}
                }.multilineTextAlignment(.leading)
                Spacer(minLength:8)
                if save.score != 0 {Text("\(save.score) points").font(.subheadline).foregroundStyle(.secondary).fixedSize()}
            }
            .padding(20).frame(minHeight:84)
            .background(RoundedRectangle(cornerRadius:16).fill(on ? look.soft : look.raised))
            .overlay {RoundedRectangle(cornerRadius:16).strokeBorder(on ? Color.primary.opacity(0.6) : Color.clear,lineWidth:1.5)}
            .contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : [])
    }
    private var ownFile:some View {
        Button {picking=true} label:{
            HStack {
                Text(verbatim:swap.fileName ?? "Use a File of My Own").font(.callout).foregroundStyle(.primary).lineLimit(1)
                Spacer(minLength:0)
            }
            .padding(.horizontal,20).frame(minHeight:64)
            .background(RoundedRectangle(cornerRadius:16).fill(swap.fileName==nil ? look.raised : look.soft))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight)
    }
    private func saveList(_ game:SwapGame)->some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:10) {
                heading(game.name,"Pick a shared save to put in place of yours.").padding(.bottom,12)
                problem
                if swap.loading {ProgressView().frame(maxWidth:.infinity,minHeight:120)}
                else if swap.saves.isEmpty && swap.problem==nil {Text("Nobody has shared a save for this version of the game yet.").font(.callout).foregroundStyle(.secondary).padding(.vertical,12)}
                ForEach(swap.saves) {save in saveCard(save)}
                ownFile
                if !room {panel(game).padding(.top,16)}
            }.padding(.horizontal,width<700 ? 20 : 40).padding(.bottom,30)
        }
    }

    // MARK: What to replace
    private func mine(_ slot:SharedSlot,_ backup:SwapBackup?)->PS5File? {backup?.files.first{SharedSaves.key($0.name)==slot.id}}
    private func slotNote(_ slot:SharedSlot,_ backup:SwapBackup?)->String {
        guard let backup else{return slot.about ?? ""}
        guard let file=mine(slot,backup) else{return "Added as a new slot"}
        return "Replaces yours from \(model.when(PS5Record.saved(file.record) ?? file.arrived,inside:true))"
    }
    private func slotRow(_ slot:SharedSlot,_ backup:SwapBackup?)->some View {
        let on=swap.wanted.contains(slot.id)
        return Button {if on {swap.wanted.remove(slot.id)} else {swap.wanted.insert(slot.id)}} label:{
            HStack(spacing:14) {
                TickMark(state:on ? .on : .off,look:look,size:22).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:2) {
                    Text(verbatim:slot.about ?? slot.name).font(.body).foregroundStyle(on ? Color.primary : Color.secondary).lineLimit(2)
                    let note=slotNote(slot,backup)
                    if !note.isEmpty {Text(verbatim:note).font(.footnote).foregroundStyle(.secondary).lineLimit(2)}
                }.multilineTextAlignment(.leading).padding(.vertical,8)
                Spacer(minLength:0)
                if SaveInfo.isBackup(slot.name) {BackupTag(look:look)}
            }.frame(minHeight:56).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private func backupPart(_ backups:[SwapBackup],_ backup:SwapBackup?)->some View {
        if let backup {
            VStack(alignment:.leading,spacing:6) {
                if backups.count>1 {
                    Picker("PS5 user",selection:Binding(get:{backup.id},set:{owner=$0})) {
                        ForEach(backups) {item in Text(verbatim:item.owner).tag(item.id)}
                    }.font(.callout)
                }
                Label {
                    Text("Your own saves from \(model.when(backup.date,inside:true)) are kept on this \(Here.device). Anything you leave unticked stays yours.")
                } icon:{Image(systemName:"checkmark").foregroundStyle(.green)}.font(.subheadline).foregroundStyle(.secondary)
                Button("Played Since Then? Back Up Again") {actions.library.download()}.font(.subheadline).buttonStyle(.plain).underline().disabled(!model.canDownload)
                if backup.account==nil {Text("This backup does not say which account it belongs to. Back up again first.").font(.footnote).foregroundStyle(.orange)}
            }
        } else {
            VStack(alignment:.leading,spacing:10) {
                Text("Back Up Your Own Save First").font(.callout.weight(.semibold))
                Text("Get this game's saves from your PS5. They are your way back, and they tell the app which account to use.").font(.subheadline).foregroundStyle(.secondary)
                PillButton(title:"Get from PS5",look:look,style:.filled,wide:true,action:actions.library.download).disabled(!model.canDownload)
            }
        }
    }
    private func panel(_ game:SwapGame)->some View {
        let backups=model.swapBackups(game.id)
        let backup=backups.first{$0.id==owner} ?? backups.first
        return VStack(alignment:.leading,spacing:18) {
            Text("What to Replace").font(.title3.weight(.semibold))
            if swap.fetching {
                VStack(alignment:.leading,spacing:8) {
                    Text("Getting the save…").font(.callout).foregroundStyle(.secondary)
                    if let done=swap.fetched {ProgressView(value:min(1,max(0,done))).tint(look.accent)} else {ProgressView()}
                }
            } else if swap.slots.isEmpty {
                Text("Pick a save to see what is inside.").font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(alignment:.leading,spacing:0) {
                    ForEach(swap.slots) {slot in slotRow(slot,backup);Rectangle().fill(look.line).frame(height:1)}
                }
            }
            backupPart(backups,backup)
            if let backup,backup.account != nil {
                PillButton(title:"Prepare for My PS5",look:look,style:.filled,height:54,wide:true) {
                    actions.swap(swap.picked,swap.title,game.id,backup)
                }.disabled(swap.picked.isEmpty || swap.fetching || model.busy || !model.canSwapSaves)
                Text("Nothing on your PS5 changes until you start the upload.").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth:.infinity)
            }
        }
    }
    var body:some View {
        HStack(spacing:0) {
            VStack(spacing:0) {
                top.padding(.horizontal,width<700 ? 20 : 40).padding(.top,14).padding(.bottom,6)
                if let game=swap.game {saveList(game)} else {gameList}
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            if room,let game=swap.game {
                ScrollView {panel(game).padding(.horizontal,30).padding(.vertical,30)}
                    .frame(width:min(392,width*0.36)).background(look.raised.ignoresSafeArea())
            }
        }
        .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
        .fileImporter(isPresented:$picking,allowedContentTypes:[.zip]) {result in
            if case .success(let file)=result {swap.use(file)}
        }
    }
}
