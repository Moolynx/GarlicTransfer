import SwiftUI
import GarlicCore

/// One line of the list. Saves open to their files, games to their saves.
private enum SaveLine:Identifiable {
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
/// Which rows are open. Kept by the page, so scrolling does not lose it.
private struct OpenRows {
    var closed:Set<String>=[]
    var saves:Set<UUID>=[]
    /// A search opens everything. These were closed again by hand.
    var closedInSearch:Set<String>=[]
}
/// Changes when a group comes, goes, or gets work that has to be seen.
private struct GroupState:Equatable {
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
private struct SlideToDelete:ViewModifier {
    let allowed:Bool
    let ask:(()->Void)?
    func body(content:Content)->some View {
        content.swipeActions(edge:.trailing,allowsFullSwipe:false) {
            if let ask,allowed {Button(action:ask) {Text("Delete")}.tint(.red)}
        }
    }
}
/// The rows are drawn by the page. The system list adds sliding and pulling.
private struct PlainRows:ViewModifier {
    func body(content:Content)->some View {
        content.listStyle(.plain).environment(\.defaultMinListRowHeight,1).scrollContentBackground(.hidden)
    }
}
private extension View {
    func plainRow(_ padding:CGFloat)->some View {
        listRowInsets(EdgeInsets(top:0,leading:padding,bottom:0,trailing:padding)).listRowSeparator(.hidden).listRowBackground(Color.clear)
    }
}
private struct LockMark:View {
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

/// The compact list: games, their saves, the files inside, and older copies.
struct EntryList:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    let games:[GameEntries]
    let work:[UUID:EntryWork]
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    /// While searching, everything that matches is open.
    let searching:Bool
    let sort:GameSort
    let turned:Bool
    let choose:(GameSort)->Void
    let select:()->Void
    /// The game to begin with.
    let first:String?
    let picking:Bool
    @Binding var picked:Set<UUID>
    @State private var rows=OpenRows()
    @State private var width:CGFloat=1000

    private struct Columns {
        var status:CGFloat=0
        var date:CGFloat=0
        var size:CGFloat=0
        var action:CGFloat=0
        /// No columns at all. The status is under the name.
        var none=false
    }
    private var padding:CGFloat {width<700 ? 20 : 40}
    /// A phone, or a small part of the screen.
    private var narrow:Bool {width<560}
    /// Narrow windows drop the date column, then all of them.
    private var columns:Columns {
        let wide=width-padding*2,action:CGFloat=picking ? 0 : 184
        if wide<700 {return Columns(none:true)}
        if wide<820 {return Columns(status:wide*0.25,size:wide*0.12,action:action)}
        return Columns(status:wide*0.2,date:wide*0.135,size:wide*0.08,action:action)
    }
    /// Everything moves to the left when there is little room.
    private func indent(_ usual:CGFloat,_ small:CGFloat)->CGFloat {narrow ? small : usual}
    private func cell<Content:View>(_ width:CGFloat,@ViewBuilder _ content:()->Content)->some View {
        content().lineLimit(1).frame(width:width,alignment:.leading)
    }
    private func title(_ name:LocalizedStringKey,_ value:GameSort)->some View {
        Button {choose(value)} label:{
            HStack(spacing:4) {
                Text(name)
                if sort==value {Image(systemName:turned ? "arrow.up" : "arrow.down").font(.system(size:10,weight:.semibold)).accessibilityHidden(true)}
            }.foregroundStyle(sort==value ? Color.primary : Color.secondary).frame(minHeight:34).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint(Text("Sorts the list")).accessibilityAddTraits(sort==value ? .isSelected : [])
    }
    private var heading:some View {
        let columns=columns
        return HStack(spacing:12) {
            title("Name",.name).padding(.leading,32).frame(maxWidth:.infinity,alignment:.leading)
            if columns.status>0 {cell(columns.status) {Text("Status")}}
            if columns.date>0 {cell(columns.date) {title("Last Saved",.saved)}}
            if columns.size>0 {cell(columns.size) {title("Size",.size)}}
            if columns.action>0 {Color.clear.frame(width:columns.action,height:1)}
        }.font(.footnote).foregroundStyle(.secondary).frame(height:34)
    }
    private func tick(_ ids:Set<UUID>,_ name:String)->some View {
        SaveTickButton(state:SaveTicks.state(ids,ticked:picked,available:ids),name:name,tint:Color.primary) {
            picked=SaveTicks.toggled(ids,ticked:picked,available:ids)
        }
    }
    private func dots<Content:View>(@ViewBuilder _ content:()->Content)->some View {
        Menu(content:content) {DotsLabel()}.accessibilityLabel(Text("More")).padding(.trailing,-12)
    }
    private func toggle(_ entry:SaveEntry) {
        guard let copy=entry.editable else{return}
        if rows.saves.contains(entry.id) {rows.saves.remove(entry.id)} else {rows.saves.insert(entry.id);model.listFiles(copy.id)}
    }
    /// The parts every row has: name, status, date, size and what can be done.
    private func row<Name:View,Status:View,End:View>(date:Date?,bytes:Int64?,@ViewBuilder name:()->Name,@ViewBuilder status:()->Status,@ViewBuilder end:()->End)->some View {
        let columns=columns
        return HStack(spacing:12) {
            name().frame(maxWidth:.infinity,alignment:.leading)
            if columns.status>0 {cell(columns.status,status)}
            if columns.date>0 {cell(columns.date) {Text(verbatim:date.map{model.when($0)} ?? "")}.foregroundStyle(.secondary)}
            if columns.size>0 {cell(columns.size) {Text(verbatim:bytes.map{model.size($0)} ?? "")}.foregroundStyle(.secondary).monospacedDigit()}
            if columns.none {if !picking {HStack(spacing:4) {end()}.layoutPriority(1)}}
            else if columns.action>0 {HStack(spacing:4) {Spacer(minLength:0);end()}.frame(width:columns.action)}
        }.font(.subheadline)
    }
    /// The version of a game and how many saves it has.
    private func version(_ game:GameEntries)->some View {
        let count=game.tops.count,known=GameBadge.shows(game.id)
        let saves=count==1 ? "1 save" : "\(count) saves"
        return HStack(spacing:0) {
            GameBadge(id:game.id)
            Text(verbatim:known ? ", "+saves : saves)
        }
    }
    private func facts(_ game:GameEntries)->some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:10) {version(game);LockCount(game:game)}
            version(game)
            GameBadge(id:game.id)
        }.font(.footnote).foregroundStyle(.secondary).lineLimit(1)
    }
    private func gameRow(_ game:GameEntries,opened:Bool,lead:Bool)->some View {
        row(date:game.saved,bytes:game.bytes) {
            HStack(spacing:4) {
                OpenArrow(open:opened,name:game.name) {turn(game)}
                if picking {tick(Set(game.entries.map(\.id)),game.name)}
                Button {actions.go(.game(game.id))} label:{
                    HStack(spacing:12) {
                        CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:36,height:45,corner:6,picture:library.pictures[game.id])
                        VStack(alignment:.leading,spacing:4) {
                            Text(verbatim:game.name).font(.callout.weight(.semibold)).foregroundStyle(.primary).lineLimit(narrow ? 2 : 1).multilineTextAlignment(.leading)
                            facts(game)
                        }
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        } status:{
            Text(verbatim:gameHeadline(game,model:model,resting:false)).foregroundStyle(.secondary)
        } end:{
            // Narrow windows have it in the menu.
            if lead && !narrow {PillButton(title:"Upload to PS5",look:look,style:.filled,height:36) {actions.sendGame(game.id)}.disabled(model.working)}
            dots {GameMenu(model:model,game:game,actions:actions,select:select)}
        }.padding(.vertical,narrow ? 8 : 0).frame(minHeight:62)
    }
    private func saveRow(_ entry:SaveEntry,older:Bool,nested:Bool)->some View {
        let opened=rows.saves.contains(entry.id),running=work[entry.id],under=columns.none
        let state=EntryStatus(model:model,progress:model.workProgress,entry:entry,work:running,dated:under && !narrow)
        return row(date:entry.saved,bytes:entry.bytes) {
            HStack(spacing:4) {
                if entry.editable != nil {OpenArrow(open:opened,name:entry.title) {toggle(entry)}} else {Color.clear.frame(width:28,height:1)}
                if picking {tick([entry.id],entry.title)}
                LockMark(open:entry.editable != nil).padding(.trailing,4)
                VStack(alignment:.leading,spacing:1) {
                    Text(verbatim:entry.title).font(.system(.subheadline, weight: older ? .regular : .medium)).foregroundStyle(older ? Color.secondary : Color.primary).lineLimit(1).truncationMode(.middle)
                    if under {state.font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)}
                }
            }.padding(.leading,nested ? indent(62,24) : indent(34,8))
        } status:{
            state.foregroundStyle(entry.step == .encrypt && !older ? Color.primary : Color.secondary)
        } end:{
            if entry.step == .decrypt,running==nil,let original=entry.original {
                PillButton(title:"Decrypt",look:look,style:.plain) {model.decrypt([original.id])}.disabled(original.blocked != nil || !model.canDecrypt)
            }
            dots {SaveMenu(model:model,entry:entry,work:running,actions:actions)}
        }
        .frame(minHeight:48).contentShape(Rectangle())
        .onTapGesture {if picking {picked=SaveTicks.toggled([entry.id],ticked:picked,available:[entry.id])} else {toggle(entry)}}
        .onDrag {model.dragItem(entry.newest)}
        .contextMenu {SaveMenu(model:model,entry:entry,work:running,actions:actions)}
    }
    private func fileRow(_ file:SaveFile,_ copy:UUID,nested:Bool)->some View {
        row(date:nil,bytes:file.bytes) {
            HStack(spacing:10) {
                Image(systemName:"doc").font(.system(size:13)).foregroundStyle(.secondary).frame(width:18).accessibilityHidden(true)
                Text(verbatim:file.shown(among:library.files[copy] ?? [])).foregroundStyle(file.state == .removed ? Color.secondary : Color.primary).lineLimit(1).truncationMode(.middle)
                if columns.none {FileState(file:file,look:look).font(.caption)}
            }.padding(.leading,nested ? indent(104,56) : indent(76,40))
        } status:{FileState(file:file,look:look)} end:{dots {FileMenu(model:model,file:file,copy:copy,actions:actions)}}
        .frame(minHeight:42).contentShape(Rectangle())
        .onTapGesture(count:2) {if file.state != .removed {actions.edit(copy,file)}}
        .contextMenu {FileMenu(model:model,file:file,copy:copy,actions:actions)}
    }
    private func systemRow(_ bytes:Int64,nested:Bool)->some View {
        row(date:nil,bytes:bytes) {
            HStack(spacing:10) {
                Image(systemName:"folder").font(.system(size:13)).frame(width:18).accessibilityHidden(true)
                Text(narrow ? "System files" : "System files, needed by the PS5").lineLimit(1)
            }.foregroundStyle(.secondary).opacity(0.75).padding(.leading,nested ? indent(104,56) : indent(76,40))
        } status:{EmptyView()} end:{EmptyView()}.frame(minHeight:42)
    }
    private func headingRow(_ game:GameEntries,earlier:Bool)->some View {
        HStack(spacing:4) {
            Text(earlier ? "Earlier Copies" : "Current Copies").font(.footnote.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).accessibilityAddTraits(.isHeader)
            Spacer(minLength:0)
            if earlier && !picking {dots {EarlierMenu(model:model,game:game,actions:actions)}}
        }.padding(.leading,indent(40,14)).frame(minHeight:40)
    }
    private func versionRow(_ version:GameVersion,_ game:GameEntries,opened:Bool)->some View {
        let name=model.moment(version.date),words=model.words(version,user:game.shared)
        return row(date:nil,bytes:version.bytes) {
            HStack(spacing:4) {
                OpenArrow(open:opened,name:name) {turn(version)}
                if picking {tick(Set(version.entries.map(\.id)),name)}
                VStack(alignment:.leading,spacing:1) {
                    Text(verbatim:name).font(.subheadline.weight(.medium)).foregroundStyle(version.latest ? Color.primary : Color.secondary).lineLimit(1)
                    if columns.none {Text(verbatim:words).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                }
            }.padding(.leading,indent(34,8))
        } status:{Text(verbatim:words).foregroundStyle(.secondary)} end:{dots {VersionMenu(model:model,version:version,actions:actions)}}
        .frame(minHeight:48).contentShape(Rectangle()).onTapGesture {turn(version)}
        .contextMenu {VersionMenu(model:model,version:version,actions:actions)}
    }
    private func opened(_ game:GameEntries)->Bool {searching ? !rows.closedInSearch.contains(game.id) : !rows.closed.contains(game.id)}
    private func opened(_ version:GameVersion,_ state:GroupState)->Bool {
        searching ? !rows.closedInSearch.contains(version.id) : library.groups.isOpen(version.id,first:state.starts(version))
    }
    private func turnInSearch(_ id:String) {if rows.closedInSearch.remove(id)==nil {rows.closedInSearch.insert(id)}}
    private func turn(_ game:GameEntries) {
        if searching {turnInSearch(game.id)}
        else if rows.closed.remove(game.id)==nil {rows.closed.insert(game.id)}
    }
    private func turn(_ version:GameVersion) {if searching {turnInSearch(version.id)} else {library.groups.toggle(version.id)}}
    /// A game that came here once needs no groups: its saves are right below it.
    private func all(_ state:GroupState)->[SaveLine] {
        var result:[SaveLine]=[]
        func add(_ versions:[GameVersion],_ game:GameEntries) {
            for version in versions {
                result.append(.version(version,game))
                guard opened(version,state) else{continue}
                for entry in version.entries {result+=lines(entry,older:!version.latest,nested:true,open:rows.saves.contains(entry.id),library:library)}
            }
        }
        for game in games {
            result.append(.game(game))
            guard opened(game) else{continue}
            if game.versions.count==1 {
                for entry in game.entries {result+=lines(entry,older:false,nested:false,open:rows.saves.contains(entry.id),library:library)}
                continue
            }
            let current=game.current,earlier=game.earlier
            if !current.isEmpty {result.append(.heading(game,earlier:false));add(current,game)}
            if !earlier.isEmpty {result.append(.heading(game,earlier:true));add(earlier,game)}
        }
        return result
    }
    @ViewBuilder private func view(_ line:SaveLine,lead:String?,_ state:GroupState)->some View {
        switch line {
        case .game(let game):gameRow(game,opened:opened(game),lead:game.id==lead)
        case .heading(let game,let earlier):headingRow(game,earlier:earlier)
        case .version(let version,let game):versionRow(version,game,opened:opened(version,state))
        case .save(let entry,let older,let nested):saveRow(entry,older:older,nested:nested)
        case .loading:ProgressView().controlSize(.small).padding(.leading,80).frame(minHeight:42)
        case .file(let file,let copy,let nested):fileRow(file,copy,nested:nested)
        case .system(let bytes,_,let nested):systemRow(bytes,nested:nested)
        }
    }
    private func question(_ line:SaveLine)->(()->Void)? {
        if picking {return nil}
        switch line {
        case .game(let game):return model.canDelete(game.entries) ? {actions.ask(model.question(deleting:game.entries,named:game.name))} : nil
        case .version(let version,_):return model.canDelete(version.entries) ? {actions.ask(model.question(deleting:version))} : nil
        case .save(let entry,_,_):return model.canDelete([entry]) ? {actions.ask(model.question(deleting:entry))} : nil
        case .file(let file,let copy,_):return file.state == .removed || !model.canManageSaves ? nil : {actions.ask(model.question(deleting:file,of:copy))}
        case .heading,.loading,.system:return nil
        }
    }
    var body:some View {
        let lead=unfinishedEntry(games.flatMap(\.entries)).flatMap{$0.step == .edit ? nil : $0.gameID},state=GroupState(games,work)
        ScrollViewReader {(scroll:ScrollViewProxy) in
            List {
                if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions).padding(.vertical,8).plainRow(padding)}
                heading.plainRow(padding)
                ForEach(all(state)) {line in
                    let ask=question(line)
                    view(line,lead:lead,state).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}
                        .modifier(SlideToDelete(allowed:ask != nil,ask:ask)).plainRow(padding)
                }
                if games.isEmpty {ContentUnavailableView("Nothing matches your search",systemImage:"magnifyingglass").padding(.top,60).frame(maxWidth:.infinity).plainRow(padding)}
            }
            .modifier(PlainRows()).refreshable {await model.lookAgain()}
            .task {if let first {scroll.scrollTo("game-"+first,anchor:.top)}}
        }
        // A search shows only some of the groups. They must not count as gone.
        .onChange(of:state,initial:true) {_,state in if !searching {library.show(state.current,state.earlier,state.unfinished)}}
        .onChange(of:searching) {_,_ in rows.closedInSearch=[]}
        .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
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
    @State private var rows=OpenRows()
    @State private var started=false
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
    private func buttons(_ game:GameEntries?,short:Bool,gear:Bool=true)->some View {
        TopButtons(model:model,look:look,actions:actions,short:short,gear:gear) {
            Section {
                Button(action:select) {Label("Select",systemImage:"checkmark.circle")}.disabled(game==nil)
                RefreshCoversButton(model:model)
            }
        }
    }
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
                    HStack(spacing:6) {dashboard;buttons(game,short:false)}
                    HStack(spacing:6) {dashboard;buttons(game,short:true)}
                    buttons(game,short:true,gear:false)
                }
            }
        }
    }
    private var dashboard:some View {DashboardButton(model:model,look:look,open:actions.dashboard,pair:{actions.go(.console)},signIn:actions.signIn)}
    private func dots<Content:View>(@ViewBuilder _ content:()->Content)->some View {
        Menu(content:content) {DotsLabel()}.accessibilityLabel(Text("More")).padding(.trailing,-12)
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
            if button {PillButton(title:"Upload to PS5",look:look,style:.filled,height:48,wide:narrow) {actions.sendGame(game.id)}.disabled(model.working)}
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
        SaveTickButton(state:SaveTicks.state(ids,ticked:picked,available:ids),name:name,tint:Color.primary) {
            picked=SaveTicks.toggled(ids,ticked:picked,available:ids)
        }
    }
    private func toggle(_ entry:SaveEntry) {
        guard let copy=entry.editable else{return}
        if rows.saves.contains(entry.id) {rows.saves.remove(entry.id)} else {rows.saves.insert(entry.id);model.listFiles(copy.id)}
    }
    /// Everything in a group is a little to the right of its date.
    private var inside:CGFloat {narrow ? 16 : 30}
    private func saveRow(_ entry:SaveEntry,_ work:EntryWork?)->some View {
        let running=work.flatMap{$0.running ? $0.job : nil}
        return HStack(spacing:8) {
            if entry.editable != nil {OpenArrow(open:rows.saves.contains(entry.id),name:entry.title) {toggle(entry)}} else {Color.clear.frame(width:28,height:1)}
            if picking {tick([entry.id],entry.title)}
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:7) {
                    LockMark(open:entry.editable != nil)
                    Text(verbatim:entry.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                }
                EntryStatus(model:model,progress:model.workProgress,entry:entry,work:work,dated:!narrow).font(.system(narrow ? .footnote : .subheadline)).foregroundStyle(.secondary).lineLimit(1)
                if narrow,let running {EntryBar(progress:model.workProgress,job:running,look:look)}
            }
            Spacer(minLength:0)
            if !narrow,let running {EntryBar(progress:model.workProgress,job:running,look:look)}
            if picking {Text(verbatim:model.size(entry.bytes)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).layoutPriority(1)}
            else {
                if entry.step == .decrypt,work==nil,let original=entry.original {
                    PillButton(title:"Decrypt",look:look,style:.plain) {model.decrypt([original.id])}.disabled(original.blocked != nil || !model.canDecrypt).layoutPriority(1)
                }
                dots {SaveMenu(model:model,entry:entry,work:work,actions:actions)}
            }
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
            dots {FileMenu(model:model,file:file,copy:copy,actions:actions)}
        }
        .font(.system(narrow ? .subheadline : .callout)).padding(.leading,inside+(narrow ? 28 : 40)).frame(minHeight:46).contentShape(Rectangle())
        .onTapGesture(count:2) {if file.state != .removed {actions.edit(copy,file)}}
        .contextMenu {FileMenu(model:model,file:file,copy:copy,actions:actions)}
    }
    private func systemRow(_ bytes:Int64)->some View {
        HStack(spacing:narrow ? 10 : 12) {
            Image(systemName:"folder").font(.system(size:15)).frame(width:20).accessibilityHidden(true)
            Text(narrow ? "System files" : "System files, needed by the PS5").font(.system(narrow ? .subheadline : .callout)).lineLimit(1)
            Spacer(minLength:0)
            size(bytes).padding(.trailing,narrow ? 42 : 44)
        }.foregroundStyle(.secondary).opacity(0.75).padding(.leading,inside+(narrow ? 28 : 40)).frame(minHeight:46)
    }
    private func headingRow(_ game:GameEntries,earlier:Bool)->some View {
        HStack(spacing:8) {
            Text(earlier ? "Earlier Copies" : "Current Copies").font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength:8)
            if !picking {
                if earlier {dots {EarlierMenu(model:model,game:game,actions:actions)}}
                else {PillButton(title:"Select",look:look,style:.plain,action:select)}
            }
        }.padding(.top,earlier ? 18 : 0).frame(minHeight:earlier ? 66 : 48)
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
            if !picking {dots {VersionMenu(model:model,version:version,actions:actions)}}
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
                for entry in version.entries {result+=lines(entry,older:earlier,nested:true,open:rows.saves.contains(entry.id),library:library)}
            }
        }
        add(game.current,earlier:false);add(game.earlier,earlier:true)
        return result
    }
    private func list(_ game:GameEntries)->some View {
        let work=model.entryWork(),state=GroupState([game],work)
        return List {
            header(game).padding(.top,10).padding(.bottom,18).plainRow(padding)
            if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions,here:game.id).padding(.bottom,10).plainRow(padding)}
            ForEach(all(game,state)) {line in
                let ask=question(line)
                view(line,work,state).overlay(alignment:.top) {if case .heading=line {} else {Rectangle().fill(look.line).frame(height:1)}}
                    .modifier(SlideToDelete(allowed:ask != nil,ask:ask)).plainRow(padding)
            }
        }
        .modifier(PlainRows()).refreshable {await model.lookAgain()}
        .onChange(of:state,initial:true) {_,state in library.show(state.current,state.earlier,state.unfinished)}
    }
    private func open(_ entry:SaveEntry) {
        guard let copy=entry.editable else{return}
        rows.saves.insert(entry.id);model.listFiles(copy.id)
    }
    /// Open the save that is being edited, so its files are there at once.
    private func start(_ game:GameEntries?) {
        guard !started,let game else{return}
        started=true
        if let entry=unfinishedEntry(game.entries) {open(entry)}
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
            if picking {PickedBar(model:model,entries:(game?.entries ?? []).filter{picked.contains($0.id)},look:look,actions:actions,narrow:narrow) {picking=false;picked=[]}}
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
/// Several saves at once: one button does the next step of each.
struct PickedBar:View {
    @ObservedObject var model:Model
    let entries:[SaveEntry]
    let look:PadLook
    let actions:PadActions
    /// Two rows, with icons for words.
    let narrow:Bool
    let done:()->Void
    private func plan(_ steps:NextSteps)->String {
        var parts:[String]=[]
        if !steps.encrypt.isEmpty {parts.append("encrypt \(steps.encrypt.count)")}
        if !steps.decrypt.isEmpty {parts.append("decrypt \(steps.decrypt.count)")}
        if parts.isEmpty {return entries.isEmpty ? "Tick the saves you want." : "Nothing left to do for these."}
        return "Next"+": "+parts.joined(separator:", ")
    }
    @ViewBuilder private func mark(_ name:LocalizedStringKey,_ symbol:String)->some View {
        if narrow {
            Image(systemName:symbol).font(.system(size:17,weight:.regular)).foregroundStyle(Color.primary).frame(width:44,height:44).contentShape(Rectangle()).accessibilityLabel(Text(name))
        } else {
            Text(name).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).frame(minHeight:44).contentShape(Rectangle())
        }
    }
    private var export:some View {
        Menu {
            let originals=Set(entries.compactMap{$0.original?.id}),copies=Set(entries.compactMap{$0.editable?.id})
            Button("PS5 Originals (\(originals.count))") {model.exportOriginals(originals,name:"Saves")}.disabled(originals.isEmpty)
            Button("Decrypted Files (\(copies.count))") {model.exportDecrypted(Array(copies),name:"Saves")}
                .disabled(copies.isEmpty || model.busy || model.shelving)
        } label:{mark("Export","square.and.arrow.up")}
    }
    private func words(_ steps:NextSteps)->some View {
        VStack(alignment:.leading,spacing:3) {
            Text("\(entries.count) selected").font(.callout.weight(.medium))
            Text(verbatim:plan(steps)).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
        }
    }
    @ViewBuilder private var tools:some View {
        if !entries.isEmpty {
            Button {actions.ask(model.question(deleting:entries,named:"\(entries.count) selected"))} label:{mark("Delete","trash")}
                .buttonStyle(.plain).disabled(!model.canDelete(entries))
            export
        }
    }
    private func next(_ steps:NextSteps)->some View {
        PillButton(title:"Next Step",look:look,style:.filled,height:44,wide:narrow) {actions.advance(steps);done()}.disabled(steps.isEmpty || !model.canDecrypt)
    }
    @ViewBuilder private func content(_ steps:NextSteps)->some View {
        if narrow {
            VStack(spacing:10) {
                HStack(spacing:0) {words(steps);Spacer(minLength:8);tools}.frame(minHeight:44)
                next(steps)
            }.padding(.horizontal,20).padding(.vertical,12)
        } else {
            HStack(spacing:24) {words(steps);Spacer(minLength:0);tools;next(steps)}.padding(.horizontal,32)
        }
    }
    var body:some View {
        content(NextSteps(entries)).frame(minHeight:76).background(look.raised)
            .overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}
    }
}
