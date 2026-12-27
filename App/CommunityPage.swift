import SwiftUI
import GarlicCore

/// The user's own saves of a game, as last downloaded for one PS5 user.
struct OwnSaves:Identifiable {
    let id:String
    let date:Date
    let user:String
    let name:String
    /// Who a shared save will belong to.
    let account:String?
    let files:[PS5File]
    /// The slots, by SharedSaves.key.
    var slots:Set<String> {Set(files.map{SharedSaves.key($0.name)})}
}
/// Somebody a shared save can be made for.
struct SharedOwner:Identifiable {
    let id:String
    let name:String
    let account:String
    let own:OwnSaves?
}
/// A shared save on its way into the app.
struct SharedImport {
    let slots:[SharedSlot]
    let title:String
    /// The user's version of the game.
    let game:String
    /// Nil when nobody knows it. Then it can only be kept here.
    let owner:SharedOwner?
    /// It was shared for another version of the game.
    let moves:Bool
}
extension Model {
    /// The games the PS5 had when it was last connected, and those in the app.
    var myGames:Set<String> {Set((gamesOnPS5+gamesHere).filter(GameID.isPS5))}

    /// Newest first, one for each PS5 user.
    func ownSaves(_ game:String)->[OwnSaves] {
        let groups=Dictionary(grouping:downloads.filter{$0.game==game}){$0.folder+"|"+$0.user}
        let all=groups.map {(id:String,mine:[PS5File])->OwnSaves in
            let accounts=Set(mine.compactMap(\.account)).filter(AccountID.belongsToSomebody)
            return OwnSaves(id:id,date:mine.map(\.arrived).max() ?? .distantPast,user:mine[0].user,name:mine[0].userName,
                            account:accounts.count==1 ? accounts.first : nil,files:mine)
        }.sorted{$0.date>$1.date}
        var seen=Set<String>()
        return all.filter{seen.insert($0.user).inserted}
    }
    /// Everybody a save of this game can be for: the users of the PS5, or else the saved accounts.
    /// Those with own saves here come first.
    func sharedOwners(_ game:String)->[SharedOwner] {
        let own=ownSaves(game),hidden=UserDefaults.standard.bool(forKey:"privacyMode")
        var owners=own.compactMap {(saves:OwnSaves)->SharedOwner? in
            guard let account=saves.account ?? consoleUsers.first(where:{$0.id==saves.user})?.account else{return nil}
            return SharedOwner(id:saves.user,name:saves.name,account:account.lowercased(),own:saves)
        }
        for user in consoleUsers where !owners.contains(where:{$0.id==user.id}) {
            if let account=user.account,AccountID.belongsToSomebody(account) {owners.append(SharedOwner(id:user.id,name:user.name,account:account.lowercased(),own:own.first{$0.user==user.id}))}
        }
        if owners.isEmpty {
            owners=accounts.accounts.map{SharedOwner(id:$0.accountID,name:name(of:$0,privacy:false),account:$0.accountID.lowercased(),own:nil)}
        }
        return owners.enumerated().map{SharedOwner(id:$1.id,name:hidden || $1.name.isEmpty ? "User \($0+1)" : $1.name,account:$1.account,own:$1.own)}
    }
    /// The version of a game somebody has, when a save was shared for another one. The game itself when
    /// it is theirs, or when they have none.
    func myVersion(of game:String)->String {
        let mine=myGames
        guard !mine.contains(game) else{return game}
        let others=GameTitles.regions.alternatives(for:game).map(\.id).filter(mine.contains)
        let here=Set(gamesHere)
        return others.first(where:here.contains) ?? others.first ?? game
    }
}

/// What the community page is looking at. Kept while the app runs, so going back and
/// forth does not ask GarlicSaves for the same list again.
@MainActor final class CommunityStore:ObservableObject {
    /// How many saves were shared for a game, and when GarlicSaves said so.
    private struct Known:Codable {
        let count:Int
        let asked:Date
        var fresh:Bool {let age=Date().timeIntervalSince(asked);return age>=0 && age<24*3600}
    }
    /// By game. The app remembers it for a day.
    @Published private var known:[String:Known]=[:]
    /// The game that is being asked about.
    @Published private(set) var asking:String?
    /// The order of the list. It does not change while games are being looked up, or the rows would jump.
    @Published private(set) var shared:Set<String>=[]
    @Published private(set) var game:String?
    @Published private(set) var saves:[CommunitySave]=[]
    @Published private(set) var loading=false
    @Published private(set) var problem:String?
    @Published private(set) var chosen:CommunitySave?
    /// How much of the chosen save has arrived.
    @Published private(set) var fetched:Double?
    @Published private(set) var slots:[SharedSlot]=[]
    /// Games found by name.
    @Published private(set) var found:[GameFinder.Game]=[]
    private var folder:URL?
    private var task:Task<Void,Never>?
    private var looking:Task<Void,Never>?
    private var waiting:[String]=[]
    private var finding:Task<Void,Never>?
    private var lists:[String:[CommunitySave]]=[:]
    private static let file=URL.cachesDirectory.appendingPathComponent("SharedSaves.json")

    init() {
        guard let data=try? Data(contentsOf:Self.file),let saved=try? JSONDecoder().decode([String:Known].self,from:data) else{return}
        known=saved.filter(\.value.fresh)
        sort()
    }
    private func sort() {shared=Set(known.filter{$0.value.count>0}.keys)}
    private func keep(_ count:Int,for game:String) {
        known[game]=Known(count:count,asked:Date())
        try? JSONEncoder().encode(known).write(to:Self.file,options:.atomic)
    }
    /// Nil when nobody knows yet.
    func count(_ game:String)->Int? {known[game]?.count}
    var fetching:Bool {chosen != nil && slots.isEmpty}

    // MARK: Games

    /// Asks which of these games have shared saves, one after the other.
    func look(_ games:[String],model:Model) {
        let new=games.filter{known[$0]?.fresh != true && !waiting.contains($0) && asking != $0}
        guard model.signedIn,!new.isEmpty else{return}
        waiting+=new
        guard looking==nil else{return}
        looking=Task { [weak self] in
            while let self,!self.waiting.isEmpty,!Task.isCancelled {
                let next=self.waiting.removeFirst()
                self.asking=next
                do {self.keep(try await model.garlic.communitySaves(title:next,firstPageOnly:true).count,for:next)} catch {
                    // One failed look must not hide a game. Stop asking for now.
                    self.waiting=[]
                    if self.problem==nil,self.game==nil {self.problem=error.localizedDescription}
                }
                self.asking=nil
            }
            self?.looking=nil
            self?.sort()
        }
    }
    /// Another search began, so nobody has to know about the games of the last one.
    func find(_ text:String,mine:Set<String>) {
        finding?.cancel()
        waiting.removeAll{!mine.contains($0)}
        guard text.trimmingCharacters(in:.whitespaces).count>=2 else{found=[];return}
        finding=Task { [weak self] in
            try? await Task.sleep(nanoseconds:250_000_000)
            guard !Task.isCancelled else{return}
            let games=await Task.detached(priority:.userInitiated) {GameTitles.finder.find(text,without:mine)}.value
            if !Task.isCancelled {self?.found=games}
        }
    }

    // MARK: The saves of one game

    func open(_ value:String?,model:Model) {
        clear()
        game=value;saves=[];problem=nil;loading=false
        guard let value,model.signedIn else{return}
        if let list=lists[value] {saves=list;return}
        loading=true
        task=Task { [weak self] in
            do {
                let list=try await model.garlic.communitySaves(title:value)
                guard !Task.isCancelled,let self,self.game==value else{return}
                self.lists[value]=list;self.saves=list;self.keep(list.count,for:value)
                self.loading=false
            } catch {
                guard !Task.isCancelled,let self,self.game==value else{return}
                self.problem=error.localizedDescription;self.loading=false
            }
        }
    }
    func again(_ games:[String],model:Model) {
        problem=nil
        if let game {lists[game]=nil;open(game,model:model)}
        look(games,model:model)
    }
    private func clear() {
        task?.cancel();task=nil
        if let folder {try? FileManager.default.removeItem(at:folder)}
        folder=nil;chosen=nil;slots=[];fetched=nil
    }
    private static let prefix="SharedSave-"
    private func newFolder()throws->URL {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(Self.prefix+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true,attributes:Disk.unlockedOnce)
        return folder
    }
    static func removeOld() {
        let fm=FileManager.default,root=fm.temporaryDirectory
        for name in (try? fm.contentsOfDirectory(atPath:root.path)) ?? [] where name.hasPrefix(prefix) {
            try? fm.removeItem(at:root.appendingPathComponent(name,isDirectory:true))
        }
    }
    /// Gets a shared save, so that the page can say what it brings.
    func choose(_ save:CommunitySave,model:Model) {
        guard chosen != save,let game else{return}
        clear();problem=nil;chosen=save
        task=Task { [weak self] in
            do {
                guard let folder=try self?.newFolder() else{return}
                self?.folder=folder
                let zip=folder.appendingPathComponent("shared.zip"),place=folder.appendingPathComponent("files",isDirectory:true)
                try await model.garlic.downloadCommunitySave(save,to:zip) {done,total in
                    guard total>0 else{return}
                    await MainActor.run {if self?.chosen==save {self?.fetched=Double(done)/Double(total)}}
                }
                let slots=try await Task.detached(priority:.userInitiated) {()throws->[SharedSlot] in
                    let slots=try SharedSaves.unpack(zip,game:game,to:place)
                    try? FileManager.default.removeItem(at:zip)
                    return slots
                }.value
                guard !Task.isCancelled,self?.chosen==save else{return}
                self?.slots=slots;self?.fetched=nil
            } catch {
                guard !Task.isCancelled,self?.chosen==save else{return}
                self?.problem=error.localizedDescription;self?.chosen=nil;self?.fetched=nil
            }
        }
    }
}

/// Saves that other players shared: the games on the left, what was shared for one of them on the right.
/// A small window shows the games first and the saves after a tap.
struct CommunityPage:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    @ObservedObject var store:CommunityStore
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    /// What waits for somebody to say who it is for.
    private struct Question {
        let owners:[SharedOwner]
        let edit:Bool
        let onPS5:Bool
        var words:String {
            let safe=owners.filter{$0.own != nil}.map(\.name)
            // The page only warns when nobody has a copy.
            guard !edit,onPS5,!safe.isEmpty,safe.count<owners.count else{return "Your PS5 has several users."}
            return "Only the save of \(safe.formatted(.list(type:.and))) has a copy here. For anybody else, the upload may replace it for good."
        }
    }
    @State private var question:Question?
    @State private var search=""
    @State private var room=CGSize(width:1000,height:700)
    @FocusState private var searching:Bool
    private var padding:CGFloat {room.width<700 ? 20 : 40}
    private var both:Bool {room.width>=700}
    private var gamesWidth:CGFloat {min(382,max(280,room.width*0.33))}
    private var looking:Bool {!search.trimmingCharacters(in:.whitespaces).isEmpty}
    private var low:Bool {searching && room.height<640}

    // MARK: Top

    private var top:some View {
        let inside = !both && store.game != nil
        return HStack(spacing:6) {
            Button {if inside {store.open(nil,model:model)} else {actions.go(.games)}} label:{
                HStack(spacing:7) {
                    Image(systemName:"chevron.left").font(.system(size:15,weight:.medium))
                    Text(inside ? "Community" : "Games").font(.callout).lineLimit(1)
                }.foregroundStyle(.secondary).padding(.trailing,12).frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain).hoverEffect(.highlight).keyboardShortcut("[",modifiers:.command).fixedSize()
            Spacer(minLength:0)
            ViewThatFits(in:.horizontal) {
                TopButtons(model:model,look:look,actions:actions)
                TopButtons(model:model,look:look,actions:actions,console:.icon)
                TopButtons(model:model,look:look,actions:actions,console:.icon,short:true)
                TopButtons(model:model,look:look,actions:actions,console:.icon,short:true,packed:true)
                TopButtons(model:model,look:look,actions:actions,console:.none,short:true,packed:true)
            }
        }
    }
    private var header:some View {
        VStack(alignment:.leading,spacing:5) {
            Text("Import from Community").font(.system(room.width<560 ? .title3 : .title2,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
            Text("Saves other players shared").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,20).padding(.vertical,16)
        .background(RoundedRectangle(cornerRadius:22).fill(look.raised))
    }
    private var line:some View {Rectangle().fill(look.line).frame(height:1)}
    @ViewBuilder private var trouble:some View {
        if let text=store.problem {
            HStack(spacing:12) {
                Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                Text(verbatim:text).font(.subheadline).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:8)
                PillButton(title:"Try Again",look:look) {store.again(Array(model.myGames),model:model)}
            }.padding(.leading,18).padding(.trailing,12).padding(.vertical,10).background(RoundedRectangle(cornerRadius:22).fill(look.raised))
        }
    }

    // MARK: Games

    private func about(_ game:String)->String {
        guard let count=store.count(game) else{return store.asking==game ? "checking…" : ""}
        return count==0 ? "no shared saves" : count==1 ? "1 shared save" : count>=100 ? "100 or more shared saves" : "\(count) shared saves"
    }
    private func facts(_ game:String)->some View {
        let about=about(game)
        return HStack(spacing:0) {
            GameBadge(id:game)
            if !about.isEmpty {Text(verbatim:", "+about)}
        }.lineLimit(1).foregroundStyle(.secondary)
    }
    private func gameRow(_ id:String,_ name:String)->some View {
        let on=both && store.game==id
        return Button {searching=false;if store.game != id {store.open(id,model:model)}} label:{
            HStack(spacing:13) {
                CoverPicture(titleID:id,accent:look.accent,enabled:look.covers,width:34,height:43,corner:6,picture:library.pictures[id])
                VStack(alignment:.leading,spacing:4) {
                    Text(verbatim:name).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                    facts(id).font(.footnote)
                }
                Spacer(minLength:0)
                if !both {Image(systemName:"chevron.right").font(.system(size:12,weight:.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)}
            }
            // Nobody has shared a save for it.
            .opacity(store.count(id)==0 ? 0.45 : 1)
            .padding(.horizontal,12).padding(.vertical,8).frame(minHeight:62)
            .background(RoundedRectangle(cornerRadius:14).fill(on ? look.soft : Color.clear)).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityAddTraits(on ? .isSelected : [])
            .onAppear {store.look([id],model:model)}
    }
    private var games:some View {
        let mine=model.myGames.map{(id:$0,name:GameTitles.name($0))}.filter{!looking || WordSearch.finds(search,in:[$0.name,$0.id])}.sorted {a,b in
            let x=store.shared.contains(a.id),y=store.shared.contains(b.id)
            if x != y {return x}
            let order=a.name.localizedStandardCompare(b.name)
            return order == .orderedSame ? a.id<b.id : order == .orderedAscending
        }
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                ForEach(mine,id:\.id) {game in gameRow(game.id,game.name)}
                if looking,!store.found.isEmpty {
                    Text("Other Games").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal,12).padding(.top,mine.isEmpty ? 10 : 16).padding(.bottom,8).accessibilityAddTraits(.isHeader)
                    ForEach(store.found) {game in gameRow(game.id,game.name)}
                }
                if mine.isEmpty,store.found.isEmpty || !looking {
                    Text(looking ? "No game has that name." : "Connect to your PS5 once, so the app knows your games. You can search for any game now.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth:.infinity).padding(.horizontal,20).padding(.vertical,40)
                }
            }.padding(8)
        }
        .scrollDismissesKeyboard(.immediately)
        .modifier(PanelCard(look:look)).accessibilityElement(children:.contain).accessibilityLabel(Text("Games"))
    }

    // MARK: Shared saves

    /// Where the chosen save goes, and what that means for the saves somebody has.
    private struct Way {
        let game:String
        let owners:[SharedOwner]
        let plan:SharedPlan
        /// It was shared for another version of the game.
        let moves:Bool
        let onPS5:Bool
        /// Nobody knows who it could be for.
        var nobody:Bool {owners.isEmpty}
        /// The only copy of the user's own save is on the PS5.
        var warns:Bool {onPS5 && owners.allSatisfy{$0.own==nil}}
    }
    private func way(_ shared:String)->Way {
        let game=model.myVersion(of:shared),owners=model.sharedOwners(game)
        return Way(game:game,owners:owners,plan:SharedPlan(store.slots,mine:owners.first?.own?.slots ?? []),moves:game != shared,onPS5:model.gamesOnPS5.contains(game))
    }
    /// What an upload of the chosen save would do.
    private func words(_ way:Way)->String {
        guard let own=way.owners.first?.own else {
            if way.onPS5 {return "Uploading it replaces the save on your PS5."}
            return model.gamesOnPS5.isEmpty ? "Uploading it replaces the saves of this game on your PS5." : "Your PS5 has no save of this game yet, so nothing is replaced."
        }
        let plan=way.plan,added=plan.added.count
        var text="Uploading it "
        if plan.replaced.count==1,let file=own.files.first(where:{SharedSaves.key($0.name)==plan.replaced[0]}) {
            let title=model.librarySaves().first{$0.id==file.id}.map{model.title(of:$0)} ?? SharedSaves.readable(file.name)
            text+="replaces your \(title) from \(model.when(PS5Record.saved(file.record) ?? file.arrived,inside:true))"
        } else if !plan.replaced.isEmpty {text+="replaces \(plan.replaced.count) of your saves"}
        if added>0 {text+=(plan.replaced.isEmpty ? "adds " : " and adds ")+(added==1 ? "1 save" : "\(added) saves")}
        text+="."
        if plan.keepsOthers {text+=plan.keepsSettings ? " Your other saves and your settings stay." : " Your other saves stay."}
        else if plan.keepsSettings {text+=" Your settings stay."}
        return text
    }
    private func points(_ score:Int)->some View {
        Text(verbatim:abs(score)==1 ? "\(score) point" : "\(score) points").font(.subheadline).foregroundStyle(score<0 ? Color.red : Color.secondary).monospacedDigit().fixedSize()
    }
    private func saveRow(_ save:CommunitySave,_ way:Way)->some View {
        let on=store.chosen==save
        return Button {store.choose(save,model:model)} label:{
            HStack(alignment:.firstTextBaseline,spacing:14) {
                Image(systemName:on ? "largecircle.fill.circle" : "circle").font(.system(size:21)).foregroundStyle(on ? look.accent : Color.secondary).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:4) {
                    HStack(alignment:.firstTextBaseline,spacing:12) {
                        Text(verbatim:save.title).font(.callout.weight(.medium)).foregroundStyle(Color.primary)
                        Spacer(minLength:0)
                        points(save.score)
                    }
                    if !save.about.isEmpty {Text(verbatim:save.about).font(.subheadline).foregroundStyle(.secondary).lineLimit(on ? nil : 3)}
                    if on {
                        Text(verbatim:store.fetching ? "Getting the save…"+(store.fetched.map{" \(Int(min(1,max(0,$0))*100))%"} ?? "") : words(way))
                            .font(.subheadline).foregroundStyle(Color.primary.opacity(0.8)).monospacedDigit()
                    }
                }.multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
            }.padding(.vertical,14).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    /// Some games have several versions in one region. Then only the ID tells them apart.
    private func moving(_ mine:String,_ shared:String)->LocalizedStringKey {
        let names=GameTitles.regions
        guard let own=names.entry(for:mine)?.region,own != names.entry(for:shared)?.region else{return "Prepare makes it fit your version, \(mine). Some games may not load it."}
        return "Prepare changes its region to \(own.versionName.replacingOccurrences(of:" version",with:"")). Some games may not load it."
    }
    private func strip(_ text:LocalizedStringKey,_ button:LocalizedStringKey)->some View {
        let tight=room.width<460
        let words=HStack(alignment:.firstTextBaseline,spacing:12) {
            Image(systemName:"exclamationmark.triangle").font(.system(size:16)).foregroundStyle(.orange).accessibilityHidden(true)
            Text(text).font(.subheadline).fixedSize(horizontal:false,vertical:true)
            Spacer(minLength:0)
        }
        let get=PillButton(title:button,look:look,wide:tight,action:actions.library.download).disabled(!model.canDownload)
        return Group {
            // In the narrowest windows there is no room beside the words.
            if tight {VStack(alignment:.leading,spacing:10) {words;get}} else {HStack(spacing:12) {words;get.fixedSize()}}
        }.padding(.leading,20).padding(.trailing,16).padding(.vertical,10)
    }
    private func ask(_ way:Way,edit:Bool) {
        if way.owners.count>1 {question=Question(owners:way.owners,edit:edit,onPS5:way.onPS5)} else {bring(way,way.owners.first,edit:edit)}
    }
    private func bring(_ way:Way,_ owner:SharedOwner?,edit:Bool) {
        // Somebody else on this PS5 has other saves, so it is sorted out again for them.
        let parts=SharedPlan(store.slots,mine:owner?.own?.slots ?? []).parts
        actions.bring(SharedImport(slots:store.slots.filter{parts.contains($0.id)},title:store.chosen?.title ?? "",game:way.game,owner:owner,moves:way.moves),edit)
    }
    @ViewBuilder private func bar(_ shared:String,_ way:Way)->some View {
        let ready = !store.slots.isEmpty && !model.busy
        if store.chosen != nil,way.nobody {line;strip("Connect to your PS5 once, so the app knows who the save is for.","Get from PS5")}
        else if store.chosen != nil,way.warns {line;strip("You have no copy of your own save. The upload may replace it for good.","Download My Save")}
        line
        let words=VStack(alignment:.leading,spacing:4) {
            Text(verbatim:store.chosen?.title ?? "Pick a shared save").font(.subheadline.weight(.semibold)).lineLimit(1)
            Group {
                if way.moves {Text(moving(way.game,shared))}
                else {Text("Prepare encrypts it for your account and opens the upload. Import lets you edit it first.")}
            }.font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
        }
        let wide=room.width>=960
        let buttons=HStack(spacing:10) {
            PillButton(title:"Import",look:look,height:46,wide:!wide) {ask(way,edit:true)}.disabled(!ready)
            PillButton(title:"Prepare for My PS5",look:look,style:.filled,height:46,wide:!wide) {ask(way,edit:false)}.disabled(!ready || way.nobody || !model.signedIn)
        }
        Group {
            if wide {HStack(spacing:18) {words.frame(maxWidth:.infinity,alignment:.leading);buttons.fixedSize()}}
            else {VStack(alignment:.leading,spacing:12) {words;buttons}}
        }.padding(.leading,20).padding(.trailing,16).padding(.vertical,14)
    }
    private func saves(_ game:String)->some View {
        let way=way(game)
        return VStack(alignment:.leading,spacing:0) {
            VStack(alignment:.leading,spacing:5) {
                Text(verbatim:GameTitles.name(game)).font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
                facts(game).font(.subheadline)
            }.padding(.horizontal,20).padding(.vertical,16)
            line.padding(.horizontal,20)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0) {
                    ForEach(store.saves) {save in
                        saveRow(save,way)
                        if save != store.saves.last {line}
                    }
                    if store.loading {ProgressView().frame(maxWidth:.infinity,minHeight:160)}
                    else if store.saves.isEmpty,store.problem==nil {
                        Text("Nobody has shared a save for this game yet.\nIf you have a file, take Import from Files.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth:.infinity).padding(.vertical,60)
                    }
                }.padding(.horizontal,20)
            }.frame(maxHeight:.infinity)
            if !store.saves.isEmpty {bar(game,way)}
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        .modifier(PanelCard(look:look)).accessibilityElement(children:.contain).accessibilityLabel(Text("Shared saves"))
    }
    private var nothing:some View {
        Text("Pick a game to see its shared saves.").font(.subheadline).foregroundStyle(.secondary)
            .frame(maxWidth:.infinity,maxHeight:.infinity).modifier(PanelCard(look:look))
    }
    private var signIn:some View {
        VStack(spacing:16) {
            Text("Sign in to GarlicSaves to see shared saves.").font(.callout).multilineTextAlignment(.center)
            PillButton(title:"Sign In",look:look,style:.filled,action:actions.signIn)
        }.padding(20).frame(maxWidth:.infinity,maxHeight:.infinity).modifier(PanelCard(look:look))
    }

    // MARK: Page

    @ViewBuilder private var panels:some View {
        if !model.signedIn {signIn}
        else if both {
            HStack(spacing:12) {
                games.frame(width:gamesWidth)
                if let game=store.game {saves(game)} else {nothing}
            }
        }
        else if let game=store.game {saves(game)} else {games}
    }
    var body:some View {
        let alone = !both && store.game != nil
        VStack(spacing:0) {
            top.padding(.horizontal,padding).padding(.top,14).padding(.bottom,4)
            VStack(spacing:12) {
                if !alone {
                    // With the keyboard there is no room for everything.
                    if !low {header}
                    if model.signedIn {SearchField(text:$search,focus:$searching,look:look,hint:"Search any PS5 game",height:44)}
                }
                trouble
                if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions)}
                panels
            }.padding(.horizontal,padding).padding(.top,8).padding(.bottom,16)
        }
        .frame(minWidth:0,maxWidth:.infinity)
        .onGeometryChange(for:CGSize.self) {space in space.size} action:{value in room=value}
        .onAppear {store.look(Array(model.myGames),model:model)}
        .onChange(of:model.signedIn) {_,on in if on {store.look(Array(model.myGames),model:model)}}
        .onChange(of:search) {_,text in store.find(text,mine:model.myGames)}
        .background {Button("Search") {searching=true}.keyboardShortcut("f",modifiers:.command).opacity(0).accessibilityHidden(true).allowsHitTesting(false)}
        .alert("Who Is It For?",isPresented:Binding(get:{question != nil},set:{if !$0 {question=nil}}),presenting:question) {question in
            ForEach(question.owners) {owner in
                Button {if let game=store.game {bring(way(game),owner,edit:question.edit)}} label:{Text(verbatim:owner.name)}
            }
            Button("Cancel",role:.cancel) {}
        } message:{question in Text(verbatim:question.words)}
    }
}
