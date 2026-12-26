import SwiftUI
import GarlicCore

/// One line of the two lists. Games open to their saves, and on their own page saves open to their files.
enum SaveLine:Identifiable {
    case game(GameEntries)
    /// Above the newest transfer, or above the earlier ones.
    case heading(GameEntries,earlier:Bool)
    /// Saves that came here together.
    case version(GameVersion,GameEntries)
    case save(SaveEntry,older:Bool,nested:Bool)
    case loading(UUID)
    case file(SaveFile,UUID,nested:Bool)
    case system(Int64,UUID,nested:Bool)
    var id:String {
        switch self {
        case .game(let game):return "game-"+game.id
        case .heading(let game,let earlier):return (earlier ? "earlier-" : "current-")+game.id
        case .version(let version,_):return "version-"+version.id
        case .save(let entry,_,_):return "save-"+entry.id.uuidString
        case .loading(let id):return "wait-"+id.uuidString
        case .file(let file,let copy,_):return "file-"+copy.uuidString+file.path
        case .system(_,let copy,_):return "system-"+copy.uuidString
        }
    }
}
/// Changes when a group comes, goes, or gets work that has to be seen.
struct GroupState:Equatable {
    let current:[String]
    let earlier:[String]
    let unfinished:Set<String>
    init(_ games:[GameEntries],_ work:[UUID:EntryWork]) {
        current=games.flatMap(\.current).map(\.id)
        let older=games.flatMap(\.earlier)
        earlier=older.map(\.id)
        unfinished=Set(older.filter{group in group.entries.contains{$0.waiting || work[$0.id] != nil}}.map(\.id))
    }
    /// How a group starts, before the user touched it.
    func starts(_ version:GameVersion)->Bool {version.latest || unfinished.contains(version.id)}
}
extension SaveFile {
    /// Without the folder that every file of the save is in.
    func shown(among files:[SaveFile])->String {
        guard let inner=files.first(where:{$0.path.hasSuffix("sce_sys/param.sfo")})?.path.dropLast("sce_sys/param.sfo".count),!inner.isEmpty,path.hasPrefix(inner) else{return path}
        return String(path.dropFirst(inner.count))
    }
}
@MainActor private func lines(_ entry:SaveEntry,older:Bool,nested:Bool,open:Bool,library:SaveLibraryStore)->[SaveLine] {
    var result:[SaveLine]=[.save(entry,older:older,nested:nested)]
    guard open,let copy=entry.editable else{return result}
    guard let files=library.files[copy.id] else{return result+[.loading(copy.id)]}
    result+=files.filter{!$0.system}.map{.file($0,copy.id,nested:nested)}
    let system=files.filter(\.system)
    if !system.isEmpty {result.append(.system(system.reduce(Int64(0)){$0+$1.bytes},copy.id,nested:nested))}
    return result
}
/// Slide a row to the left to delete it. It always asks first.
struct SlideToDelete:ViewModifier {
    let allowed:Bool
    let ask:(()->Void)?
    func body(content:Content)->some View {
        content.swipeActions(edge:.trailing,allowsFullSwipe:false) {
            if let ask,allowed {Button(action:ask) {Text("Delete")}.tint(.red)}
        }
    }
}
/// The rows are drawn by the page. The system list adds sliding and pulling.
struct PlainRows:ViewModifier {
    func body(content:Content)->some View {
        content.listStyle(.plain).environment(\.defaultMinListRowHeight,1).scrollContentBackground(.hidden)
    }
}
extension View {
    func plainRow(_ padding:CGFloat)->some View {
        listRowInsets(EdgeInsets(top:0,leading:padding,bottom:0,trailing:padding)).listRowSeparator(.hidden).listRowBackground(Color.clear)
    }
}
struct LockMark:View {
    let open:Bool
    var body:some View {
        Image(systemName:open ? "lock.open" : "lock").font(.system(size:13,weight:.medium)).foregroundStyle(open ? Color.primary : Color.secondary)
            .frame(width:18).accessibilityLabel(Text(LocalizedStringKey(open ? "Decrypted" : "Encrypted")))
    }
}
private struct FileState:View {
    let file:SaveFile
    let look:PadLook
    var body:some View {
        switch file.state {
        case .same:EmptyView()
        case .changed:Text("Changed").foregroundStyle(look.accent)
        case .added:Text("Added").foregroundStyle(look.accent)
        case .removed:Text("Deleted").foregroundStyle(Color.secondary)
        }
    }
}

/// One game: its newest saves with their files, and one button for the game.
struct GamePage:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    let gameID:String
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    @State private var picking=false
    @State private var picked:Set<UUID>=[]
    /// The saves whose files are shown. Kept by the page, so scrolling does not lose it.
    @State private var unfolded:Set<UUID>=[]
    @State private var started=false
    @State private var wanted:UUID?
    @State private var width:CGFloat=1000
    private var padding:CGFloat {width<700 ? 20 : 40}
    /// A phone, or a small part of the screen.
    private var narrow:Bool {width<560}

    private var back:some View {
        Button {actions.go(.games)} label:{
            HStack(spacing:7) {
                Image(systemName:"chevron.left").font(.system(size:15,weight:.medium))
                Text("Games").font(.callout).lineLimit(1)
            }.foregroundStyle(.secondary).padding(.trailing,12).frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).keyboardShortcut("[",modifiers:.command).fixedSize()
    }
    private func select() {picking=true;picked=[]}
    /// What the page with all games has at its top, so nobody has to go back for it.
    private func top(_ game:GameEntries?)->some View {
        HStack(spacing:6) {
            back
            Spacer(minLength:0)
            if picking,let game {
                let all=Set(game.tops.map(\.id))
                HStack(spacing:narrow ? 16 : 22) {
                    PillButton(title:picked.isSuperset(of:all) ? "Select None" : "Select All",look:look,style:.plain) {picked=picked.isSuperset(of:all) ? [] : picked.union(all)}
                    PillButton(title:"Done",look:look,style:.plain) {picking=false;picked=[]}
                }
            } else {
                ViewThatFits(in:.horizontal) {
                    TopButtons(model:model,look:look,actions:actions)
                    TopButtons(model:model,look:look,actions:actions,console:.icon)
                    TopButtons(model:model,look:look,actions:actions,console:.icon,short:true)
                    TopButtons(model:model,look:look,actions:actions,console:.icon,short:true,packed:true)
                    TopButtons(model:model,look:look,actions:actions,console:.none,short:true,packed:true)
                }
            }
        }
    }
    /// What stands at the end of a row: dots, an arrow or nothing, always in the same width.
    private var tail:CGFloat {narrow ? 26 : 34}
    private var arrow:some View {
        Image(systemName:"chevron.right").font(.system(size:12,weight:.semibold)).foregroundStyle(Color.secondary).frame(width:tail,alignment:.trailing).accessibilityHidden(true)
    }
    private func dots<Content:View>(@ViewBuilder _ content:()->Content)->some View {
        Menu(content:content) {DotsLabel()}.accessibilityLabel(Text("More")).padding(.trailing,-12).frame(width:tail,alignment:.trailing)
    }
    private func facts(_ game:GameEntries)->some View {
        let tops=game.tops,count=tops.count,saved=model.when(game.saved,inside:true)
        var text=(count==1 ? "1 save" : "\(count) saves")+", "+model.size(tops.reduce(Int64(0)){$0+$1.bytes})
        if !narrow && !saved.isEmpty {text+=", last saved "+saved}
        return Text(verbatim:text)
    }
    private func names(_ game:GameEntries)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(verbatim:game.name).font(.system(narrow ? .title3 : .title, weight: .semibold)).lineLimit(narrow ? 3 : 2).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
            Group {
                if GameBadge.shows(game.id) {
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:0) {GameBadge(id:game.id);Text(verbatim:", ");facts(game)}
                        VStack(alignment:.leading,spacing:4) {GameBadge(id:game.id);facts(game)}
                    }
                } else {facts(game)}
            }.font(.subheadline).foregroundStyle(.secondary)
        }
    }
    /// Everything for the whole game, behind a word instead of dots.
    private func manage(_ game:GameEntries,upload:Bool)->some View {
        Menu {GameMenu(model:model,game:game,actions:actions,upload:upload)} label:{
            HStack(spacing:8) {
                Text("Manage").font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                Image(systemName:"chevron.down").font(.system(size:11,weight:.semibold)).foregroundStyle(Color.secondary)
            }.padding(.horizontal,18).frame(minHeight:48).background(Capsule().fill(look.soft)).contentShape(Capsule())
                .accessibilityElement(children:.ignore).accessibilityLabel(Text("Manage"))
        }.hoverEffect(.highlight).fixedSize()
    }
    private func send(_ game:GameEntries,button:Bool)->some View {
        HStack(spacing:10) {
            manage(game,upload:!button)
            if button {PillButton(title:"Upload to PS5",look:look,style:.filled,height:48,wide:narrow) {actions.send(SendChoice(game.id))}.disabled(model.working)}
        }
    }
    /// The game stands out a little from its saves below.
    private func header(_ game:GameEntries)->some View {
        let button = !game.waiting.isEmpty && !picking
        return VStack(alignment:.leading,spacing:16) {
            HStack(spacing:narrow ? 14 : 20) {
                CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:narrow ? 64 : 76,height:narrow ? 80 : 95,corner:10,picture:library.pictures[game.id])
                names(game)
                Spacer(minLength:0)
                if !picking && !narrow {send(game,button:button).layoutPriority(1)}
            }
            if narrow && !picking {send(game,button:button)}
        }
        .padding(narrow ? 14 : 18).padding(.trailing,narrow ? 0 : 4)
        .background(RoundedRectangle(cornerRadius:22).fill(look.raised))
    }
    private func tick(_ ids:Set<UUID>,_ name:String)->some View {
        SaveTickButton(state:SaveTicks.state(ids,ticked:picked,available:ids),name:name,look:look) {
            picked=SaveTicks.toggled(ids,ticked:picked,available:ids)
        }
    }
    private func toggle(_ entry:SaveEntry) {
        guard let copy=entry.editable else{return}
        if unfolded.contains(entry.id) {unfolded.remove(entry.id)} else {unfolded.insert(entry.id);model.listFiles(copy.id)}
    }
    /// Everything in a group is a little to the right of its date.
    private var inside:CGFloat {narrow ? 16 : 30}
    private func saveRow(_ entry:SaveEntry,_ work:EntryWork?)->some View {
        let running=work.flatMap{$0.running ? $0.job : nil}
        return HStack(spacing:8) {
            if entry.editable != nil {OpenArrow(open:unfolded.contains(entry.id),name:entry.title) {toggle(entry)}} else {Color.clear.frame(width:28,height:1)}
            if picking {tick([entry.id],entry.title)}
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:7) {
                    LockMark(open:entry.editable != nil)
                    Text(verbatim:entry.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    if entry.isBackup {BackupTag(look:look)}
                }
                EntryStatus(model:model,progress:model.workProgress,entry:entry,work:work,dated:!narrow).font(.system(narrow ? .footnote : .subheadline)).foregroundStyle(.secondary).lineLimit(1)
                if narrow,let running {EntryBar(progress:model.workProgress,job:running,look:look)}
            }
            Spacer(minLength:0)
            if !narrow,let running {EntryBar(progress:model.workProgress,job:running,look:look)}
            if !picking,entry.step == .decrypt,work==nil,let original=entry.original {
                PillButton(title:"Decrypt",look:look,style:.plain) {model.decrypt([original.id])}.disabled(original.blocked != nil || !model.canDecrypt).layoutPriority(1).padding(.trailing,narrow ? 0 : 8)
            }
            if !narrow || picking {size(entry.bytes).layoutPriority(1)}
            if !picking {dots {SaveMenu(model:model,entry:entry,work:work,actions:actions)}}
        }
        .padding(.leading,inside).padding(.vertical,narrow ? 8 : 0).frame(minHeight:narrow ? 64 : 68).contentShape(Rectangle())
        .onTapGesture {if picking {picked=SaveTicks.toggled([entry.id],ticked:picked,available:[entry.id])} else {toggle(entry)}}
        .onDrag {model.dragItem(entry.newest)}
        .contextMenu {SaveMenu(model:model,entry:entry,work:work,actions:actions)}
    }
    private func name(_ file:SaveFile,_ copy:UUID)->some View {
        Text(verbatim:file.shown(among:library.files[copy] ?? [])).foregroundStyle(file.state == .removed ? Color.secondary : Color.primary).lineLimit(1).truncationMode(.middle)
    }
    private func size(_ bytes:Int64)->some View {
        Text(verbatim:model.size(bytes)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
    }
    private func fileLine(_ file:SaveFile,_ copy:UUID)->some View {
        HStack(spacing:narrow ? 10 : 12) {
            name(file,copy)
            FileState(file:file,look:look).font(.subheadline).lineLimit(1)
            Spacer(minLength:0)
            size(file.bytes).layoutPriority(1)
        }
    }
    private func fileRow(_ file:SaveFile,_ copy:UUID)->some View {
        HStack(spacing:narrow ? 10 : 12) {
            Image(systemName:"doc").font(.system(size:15)).foregroundStyle(.secondary).frame(width:20).accessibilityHidden(true)
            if narrow {
                ViewThatFits(in:.horizontal) {
                    fileLine(file,copy)
                    VStack(alignment:.leading,spacing:2) {
                        name(file,copy)
                        HStack(spacing:8) {FileState(file:file,look:look).font(.footnote);size(file.bytes)}
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            } else {fileLine(file,copy)}
            if !picking {if file.state == .removed {Color.clear.frame(width:tail,height:1)} else {arrow}}
        }
        .font(.system(narrow ? .subheadline : .callout)).padding(.leading,inside+(narrow ? 28 : 40)).frame(minHeight:46).contentShape(Rectangle())
        .onTapGesture {if file.state != .removed,!picking {actions.edit(copy,file)}}
        .accessibilityElement(children:.combine).accessibilityAddTraits(.isButton)
        .contextMenu {FileMenu(model:model,file:file,copy:copy,actions:actions)}
    }
    private func systemRow(_ bytes:Int64)->some View {
        HStack(spacing:narrow ? 10 : 12) {
            Image(systemName:"folder").font(.system(size:15)).frame(width:20).accessibilityHidden(true)
            Text(narrow ? "System files" : "System files, needed by the PS5").font(.system(narrow ? .subheadline : .callout)).lineLimit(1)
            Spacer(minLength:0)
            size(bytes)
            if !picking {Color.clear.frame(width:tail,height:1)}
        }.foregroundStyle(.secondary).opacity(0.75).padding(.leading,inside+(narrow ? 28 : 40)).frame(minHeight:46)
    }
    private func headingRow(_ game:GameEntries,earlier:Bool)->some View {
        HStack(spacing:8) {
            Text(earlier ? "Earlier Copies" : "Current Copies").font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength:8)
            if !picking,!earlier {PillButton(title:"Select",look:look,style:.plain,action:select)}
        }.padding(.top,earlier ? 18 : 0).frame(minHeight:earlier ? 66 : 48).contentShape(Rectangle())
            .contextMenu {if earlier {EarlierMenu(model:model,game:game,actions:actions)}}
    }
    private func versionRow(_ version:GameVersion,_ game:GameEntries,opened:Bool)->some View {
        let name=model.moment(version.date)
        return HStack(spacing:8) {
            OpenArrow(open:opened,name:name) {library.groups.toggle(version.id)}
            if picking {tick(Set(version.entries.map(\.id)),name)}
            VStack(alignment:.leading,spacing:4) {
                Text(verbatim:name).font(.callout.weight(.medium))
                Text(verbatim:model.words(version,user:game.shared)).font(.footnote).foregroundStyle(.secondary)
            }.lineLimit(1)
            Spacer(minLength:8)
            if !narrow {size(version.bytes)}
            if !picking,!narrow {Color.clear.frame(width:tail,height:1)}
        }
        .frame(minHeight:62).contentShape(Rectangle()).onTapGesture {library.groups.toggle(version.id)}
        .contextMenu {VersionMenu(model:model,version:version,actions:actions)}
    }
    private func question(_ line:SaveLine)->(()->Void)? {
        if picking {return nil}
        switch line {
        case .version(let version,_):return model.canDelete(version.entries) ? {actions.ask(model.question(deleting:version))} : nil
        case .save(let entry,_,_):return model.canDelete([entry]) ? {actions.ask(model.question(deleting:entry))} : nil
        case .file(let file,let copy,_):return file.state == .removed || !model.canManageSaves ? nil : {actions.ask(model.question(deleting:file,of:copy))}
        case .game,.heading,.loading,.system:return nil
        }
    }
    private func opened(_ version:GameVersion,_ state:GroupState)->Bool {library.groups.isOpen(version.id,first:state.starts(version))}
    @ViewBuilder private func view(_ line:SaveLine,_ work:[UUID:EntryWork],_ state:GroupState)->some View {
        switch line {
        case .game:EmptyView()
        case .heading(let game,let earlier):headingRow(game,earlier:earlier)
        case .version(let version,let game):versionRow(version,game,opened:opened(version,state))
        case .save(let entry,_,_):saveRow(entry,work[entry.id])
        case .loading:ProgressView().controlSize(.small).padding(.leading,inside+44).frame(minHeight:46)
        case .file(let file,let copy,_):fileRow(file,copy)
        case .system(let bytes,_,_):systemRow(bytes)
        }
    }
    private func all(_ game:GameEntries,_ state:GroupState)->[SaveLine] {
        var result:[SaveLine]=[]
        func add(_ versions:[GameVersion],earlier:Bool) {
            guard !versions.isEmpty else{return}
            result.append(.heading(game,earlier:earlier))
            for version in versions {
                result.append(.version(version,game))
                guard opened(version,state) else{continue}
                for entry in version.entries {result+=lines(entry,older:earlier,nested:true,open:unfolded.contains(entry.id),library:library)}
            }
        }
        add(game.current,earlier:false);add(game.earlier,earlier:true)
        return result
    }
    private func list(_ game:GameEntries)->some View {
        let work=model.entryWork(),state=GroupState([game],work)
        return ScrollViewReader {(scroll:ScrollViewProxy) in List {
            header(game).padding(.top,10).padding(.bottom,18).plainRow(padding)
            if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions,here:game.id).padding(.bottom,10).plainRow(padding)}
            ForEach(all(game,state)) {line in
                let ask=question(line)
                view(line,work,state).overlay(alignment:.top) {if case .heading=line {} else {Rectangle().fill(look.line).frame(height:1)}}
                    .modifier(SlideToDelete(allowed:ask != nil,ask:ask)).plainRow(padding)
            }
            ListHint(text:"Tap a file to edit it. Hold a row for more.").plainRow(padding)
        }
        .modifier(PlainRows()).refreshable {await model.lookAgain()}
        .onChange(of:started,initial:true) {_,started in if started,let wanted {scroll.scrollTo("save-"+wanted.uuidString,anchor:.center)}}
        }
        .onChange(of:state,initial:true) {_,state in library.show(state.current,state.earlier,state.unfinished)}
    }
    private func open(_ entry:SaveEntry) {
        guard let copy=entry.editable else{return}
        unfolded.insert(entry.id);model.listFiles(copy.id)
    }
    /// The save that was tapped in the list, or the one that is being edited, so its files are there at once.
    private func start(_ game:GameEntries?) {
        guard !started,let game else{return}
        if let id=library.wanted,let entry=game.entries.first(where:{$0.id==id}) {
            wanted=id
            open(entry)
            if let version=game.versions.first(where:{$0.entries.contains{$0.id==id}}) {library.groups.unfold(version.id)}
        } else if let entry=unfinishedEntry(game.entries) {open(entry)}
        library.wanted=nil
        started=true
        unfold(model.finishedWork,game)
    }
    /// What has just been decrypted opens by itself.
    private func unfold(_ work:FinishedWork?,_ game:GameEntries?) {
        guard let work,work.operation == .decrypt,let game else{return}
        let ready=game.entries.filter{entry in entry.copies.contains{work.saves.contains($0.id)}}
        for entry in ready {open(entry)}
        let ids=Set(ready.map(\.id))
        for version in game.versions where version.entries.contains(where:{ids.contains($0.id)}) {library.groups.unfold(version.id)}
    }
    var body:some View {
        let game=model.gameEntries().first{$0.id==gameID}
        VStack(spacing:0) {
            VStack(spacing:0) {
                top(game).padding(.horizontal,padding).padding(.top,14).padding(.bottom,4)
                if let game {list(game)}
                else {
                    ContentUnavailableView {Label("No saves for this game",systemImage:"gamecontroller")} actions:{
                        PillButton(title:"Get from PS5",look:look,style:.filled,action:actions.library.download).disabled(!model.canDownload)
                    }.frame(maxHeight:.infinity)
                }
            }
            if picking {PickedBar(model:model,entries:(game?.entries ?? []).filter{picked.contains($0.id)},games:game.map{[$0]} ?? [],here:true,look:look,actions:actions,narrow:narrow) {picking=false;picked=[]}}
        }
        // The width of the window, also when something in it is wider for a moment.
        .frame(minWidth:0,maxWidth:.infinity)
        .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
        .task {start(game);await model.forgetRemovedFolders();model.refreshLibrary()}
        .onChange(of:model.busy) {_,busy in if busy {picked=[]}}
        .onChange(of:model.finishedWork) {_,work in unfold(work,model.gameEntries().first{$0.id==gameID})}
    }
}

/// A thin line for the save being worked on.
private struct EntryBar:View {
    @ObservedObject var progress:WorkProgressStore
    let job:UUID
    let look:PadLook
    var body:some View {
        let done=progress.step(job).map{min(1,max(0,$0.jobShare))} ?? 0
        return Capsule().fill(look.soft).frame(width:120,height:3)
            .overlay(alignment:.leading) {Capsule().fill(Color.primary.opacity(0.7)).frame(width:120*done,height:3)}
            .padding(.trailing,14).accessibilityHidden(true)
    }
}
