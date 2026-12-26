import SwiftUI
import GarlicCore

/// One line of the two lists. Games open to their saves, and on their own page saves open to their files.
enum SaveLine:Identifiable {
    case game(GameEntries)
    /// Saves that came here together.
    case version(GameVersion,GameEntries)
    case save(SaveEntry,older:Bool,nested:Bool)
    case loading(UUID)
    case file(SaveFile,UUID,nested:Bool)
    case system(Int64,UUID,nested:Bool)
    /// Shows every file of a save, or only the first few again. Where the row of the save has no room for it.
    case more(SaveEntry,Int,open:Bool)
    case words(String)
    /// Its folder is not in the Files app.
    case missing(UUID)
    var id:String {
        switch self {
        case .game(let game):return "game-"+game.id
        case .version(let version,_):return "version-"+version.id
        case .save(let entry,_,_):return "save-"+entry.id.uuidString
        case .loading(let id):return "wait-"+id.uuidString
        case .file(let file,let copy,_):return "file-"+copy.uuidString+file.path
        case .system(_,let copy,_):return "system-"+copy.uuidString
        case .more(let entry,_,_):return "more-"+entry.id.uuidString
        case .words(let text):return "words-"+text
        case .missing(let id):return "missing-"+id.uuidString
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
extension SaveOrder {
    var title:LocalizedStringKey {
        switch self {
        case .name:return "Name"
        case .saved:return "Last Saved"
        case .size:return "Size"
        }
    }
    /// The saves of one transfer. The PS5's own backups always come last.
    func sorted(_ entries:[SaveEntry],turned:Bool)->[SaveEntry] {
        // Saves that are the same in this stay in the order of the PS5.
        let places=Dictionary(entries.enumerated().map{($1.id,$0)},uniquingKeysWith:{first,_ in first})
        func first(_ a:SaveEntry,_ b:SaveEntry)->Bool {(places[a.id] ?? 0)<(places[b.id] ?? 0)}
        func before(_ a:SaveEntry,_ b:SaveEntry)->Bool {
            let names=a.title.localizedStandardCompare(b.title),byName=names == .orderedSame ? first(a,b) : names == .orderedAscending
            switch self {
            case .name:return byName
            case .saved:return a.saved==b.saved ? first(a,b) : a.saved>b.saved
            case .size:return a.bytes==b.bytes ? byName : a.bytes>b.bytes
            }
        }
        let list=entries.sorted(by:before),turned=turned ? list.reversed() : list
        return turned.filter{!$0.isBackup}+turned.filter(\.isBackup)
    }
}
/// What a row offers when it is swiped. To the right is what keeps everything, to the left what
/// takes something away. The first one stands at the edge.
struct RowSwipes {
    struct Choice:Identifiable {
        enum Kind {case first,second,delete}
        let id:String
        let kind:Kind
        let action:()->Void
        var color:Color {
            switch kind {
            case .first:return Color(red:0.29,green:0.31,blue:0.34)
            case .second:return Color(red:0.39,green:0.41,blue:0.45)
            case .delete:return .red
            }
        }
    }
    var right:[Choice]=[]
    var left:[Choice]=[]
}
@MainActor extension RowSwipes {
    /// Deleting always asks first.
    init(delete entries:[SaveEntry],_ question:@autoclosure ()->DeleteQuestion,model:Model,actions:PadActions) {
        guard model.canDelete(entries) else{return}
        let question=question()
        left=[Choice(id:"Delete",kind:.delete) {actions.ask(question)}]
    }
    /// A save, the same in both lists. A locked one has nothing to show in Files or to go back to.
    init(_ entry:SaveEntry,model:Model,actions:PadActions) {
        self.init(delete:[entry],model.question(deleting:entry),model:model,actions:actions)
        if let copy=entry.editable {
            right.append(Choice(id:"Show in Files",kind:.first) {model.showInFiles([copy.id])})
            left.append(Choice(id:"Backup / Restore",kind:.second) {actions.backups(entry)})
        }
        if !model.busy {right.append(Choice(id:"Export",kind:.second) {model.export(entry,entry.editable != nil ? .decrypted : entry.original != nil ? .original : .encrypted)})}
    }
    /// One file inside a decrypted save.
    init(_ file:SaveFile,of copy:UUID,model:Model,actions:PadActions) {
        let free = !model.busy && !model.shelving
        if file.state == .removed {
            if free {left=[Choice(id:"Put Back",kind:.second) {model.undoFile(file.path,of:copy)}]}
            return
        }
        right=[Choice(id:"Show in Files",kind:.first) {model.showInFiles([copy])},Choice(id:"Export",kind:.second) {model.exportFile(file.path,of:copy)}]
        guard free else{return}
        let question=model.question(deleting:file,of:copy)
        left=[Choice(id:"Delete",kind:.delete) {actions.ask(question)}]
        if file.state != .same {left.append(Choice(id:"Undo Changes",kind:.second) {model.undoFile(file.path,of:copy)})}
        left.append(Choice(id:"Replace",kind:.first) {actions.replace(copy,file)})
    }
}
struct SwipedRow:ViewModifier {
    let swipes:RowSwipes?
    private func buttons(_ choices:[RowSwipes.Choice])->some View {
        ForEach(choices) {choice in Button(action:choice.action) {Text(LocalizedStringKey(choice.id))}.tint(choice.color)}
    }
    func body(content:Content)->some View {
        content
            .swipeActions(edge:.leading,allowsFullSwipe:false) {buttons(swipes?.right ?? [])}
            .swipeActions(edge:.trailing,allowsFullSwipe:false) {buttons(swipes?.left ?? [])}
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
    /// The opened saves that show every file, not only the first few.
    @State private var whole:Set<UUID>=[]
    @State private var search=""
    @FocusState private var searching:Bool
    @AppStorage("gamePageOrder") private var order=SaveOrder.saved
    @AppStorage("gamePageTurned") private var turned=false
    @State private var width:CGFloat=1000
    private var padding:CGFloat {width<700 ? 20 : 40}
    /// A phone, or a small part of the screen.
    private var narrow:Bool {width<560}
    /// The buttons of the game stand below its name.
    private var below:Bool {width<760}
    /// There is room for columns.
    private var columns:Bool {width>=720}
    private var looking:Bool {!search.trimmingCharacters(in:.whitespaces).isEmpty}

    private var back:some View {
        Button {actions.go(.games)} label:{
            HStack(spacing:7) {
                Image(systemName:"chevron.left").font(.system(size:15,weight:.medium))
                Text("Games").font(.callout).lineLimit(1)
            }.foregroundStyle(.secondary).padding(.trailing,12).frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).keyboardShortcut("[",modifiers:.command).fixedSize()
    }
    private func select() {picking=true;picked=[];search="";searching=false}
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
    private func dots<Content:View>(@ViewBuilder _ content:()->Content)->some View {
        Menu(content:content) {DotsLabel()}.accessibilityLabel(Text("More")).padding(.trailing,-12).frame(width:tail,alignment:.trailing)
    }
    private func facts(_ game:GameEntries)->some View {
        let tops=game.tops,count=tops.count,saved=model.when(game.saved,inside:true)
        var text=(count==1 ? "1 save" : "\(count) saves")+", "+model.size(model.room(game))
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
    private var choose:some View {PillButton(title:"Select",look:look,style:.plain,height:48,action:select).padding(.horizontal,6)}
    private func upload(_ game:GameEntries)->some View {
        PillButton(title:"Upload to PS5",look:look,style:.filled,height:48,wide:below) {actions.send(SendChoice(game.id))}.disabled(model.working)
    }
    /// The narrowest windows have the step that matters on a line of its own.
    private func buttons(_ game:GameEntries,step:Bool)->some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:10) {choose;manage(game,upload:!step);if step {upload(game)}}
            VStack(alignment:.leading,spacing:10) {
                HStack(spacing:10) {choose;manage(game,upload:!step)}
                if step {upload(game)}
            }
        }
    }
    /// The game stands out a little from its saves below.
    private func header(_ game:GameEntries)->some View {
        let step = !game.waiting.isEmpty
        return VStack(alignment:.leading,spacing:16) {
            HStack(spacing:narrow ? 14 : 20) {
                CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:narrow ? 64 : 76,height:narrow ? 80 : 95,corner:10,picture:library.pictures[game.id])
                names(game)
                Spacer(minLength:0)
                if !picking && !below {buttons(game,step:step).fixedSize().layoutPriority(1)}
            }
            if below && !picking {buttons(game,step:step)}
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
    /// When something was saved last. In a column, or empty when nobody knows.
    private func day(_ date:Date?)->some View {
        Text(verbatim:date.map{$0 == .distantPast ? "" : model.moment($0)} ?? "").font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            .frame(width:Self.dates,alignment:.leading)
    }
    private static let dates:CGFloat=180,sizes:CGFloat=80
    /// What a row says at its right end, in columns when there is room for them.
    @ViewBuilder private func end(_ date:Date?,_ bytes:Int64)->some View {
        if columns {
            day(date)
            size(bytes).frame(width:Self.sizes,alignment:.trailing)
        }
    }
    /// Without columns the second line says what the rows are sorted by.
    private func fact(_ entry:SaveEntry)->String {
        if columns {return ""}
        if order == .size {return ", "+model.size(entry.bytes)}
        guard entry.saved != .distantPast else{return ""}
        let text=model.moment(entry.saved),calendar=Calendar.current
        return ", "+(calendar.isDateInToday(entry.saved) || calendar.isDateInYesterday(entry.saved) ? text.prefix(1).lowercased()+text.dropFirst() : text)
    }
    /// The files of a save that people know. The others belong to the PS5.
    private func own(_ copy:UUID)->[SaveFile] {(library.files[copy] ?? []).filter{!$0.system}}
    private func found(_ copy:UUID)->[SaveFile] {own(copy).filter{WordSearch.finds(search,in:[$0.name])}}
    /// How many files the button stands for, when some are left out.
    private func hidden(_ entry:SaveEntry)->Int? {
        guard !looking,unfolded.contains(entry.id),let copy=entry.editable else{return nil}
        let files=own(copy.id)
        return SaveFiles.short(files).count<files.count ? files.count : nil
    }
    private func showAll(_ entry:SaveEntry,_ count:Int)->some View {
        PillButton(title:whole.contains(entry.id) ? "Show Fewer" : "Show All \(count)",look:look,style:.plain) {if whole.remove(entry.id)==nil {whole.insert(entry.id)}}
    }
    private func saveRow(_ entry:SaveEntry,_ work:EntryWork?)->some View {
        let running=work.flatMap{$0.running ? $0.job : nil},hidden=hidden(entry),matches=looking ? entry.editable.map{found($0.id).count} ?? 0 : 0
        return HStack(spacing:8) {
            if entry.editable != nil,!looking {OpenArrow(open:unfolded.contains(entry.id),name:entry.title) {toggle(entry)}} else {Color.clear.frame(width:28,height:1)}
            if picking {tick([entry.id],entry.title)}
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:7) {
                    LockMark(open:entry.editable != nil)
                    Text(verbatim:entry.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    if entry.isBackup {BackupTag(look:look)}
                }
                Group {
                    if looking {Text(verbatim:matches==1 ? "1 file found" : "\(matches) files found")}
                    else {EntryStatus(model:model,progress:model.workProgress,entry:entry,work:work,after:fact(entry),brief:!columns)}
                }.font(.system(narrow ? .footnote : .subheadline)).foregroundStyle(.secondary).lineLimit(1)
                if narrow,let running {EntryBar(progress:model.workProgress,job:running,look:look)}
            }
            Spacer(minLength:0)
            if !narrow,let running {EntryBar(progress:model.workProgress,job:running,look:look)}
            if columns,let hidden {showAll(entry,hidden).layoutPriority(1).padding(.trailing,14)}
            if !picking,!looking,entry.step == .decrypt,work==nil,let original=entry.original {
                PillButton(title:"Decrypt",look:look,style:.plain) {model.decrypt([original.id])}.disabled(original.blocked != nil || !model.canDecrypt).layoutPriority(1).padding(.trailing,narrow ? 0 : 14)
            }
            end(entry.saved,entry.bytes)
            if !picking {dots {SaveMenu(model:model,entry:entry,work:work,actions:actions)}} else if !columns {size(entry.bytes).layoutPriority(1)}
        }
        .padding(.leading,inside).padding(.vertical,narrow ? 8 : 0).frame(minHeight:narrow ? 64 : 68).contentShape(Rectangle())
        .onTapGesture {if picking {picked=SaveTicks.toggled([entry.id],ticked:picked,available:[entry.id])} else if !looking {toggle(entry)}}
        .onDrag {model.dragItem(entry.newest)}
        .contextMenu {SaveMenu(model:model,entry:entry,work:work,actions:actions)}
    }
    private func name(_ file:SaveFile,_ copy:UUID)->some View {
        Text(verbatim:file.shown(among:library.files[copy] ?? [])).foregroundStyle(file.state == .removed ? Color.secondary : Color.primary).lineLimit(1).truncationMode(.middle)
    }
    private func size(_ bytes:Int64)->some View {
        Text(verbatim:model.size(bytes)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
    }
    /// Where there are no columns: when it was saved, or how big it is.
    private func small(_ file:SaveFile)->some View {
        Text(verbatim:order == .size ? model.size(file.bytes) : file.date.map{model.moment($0)} ?? model.size(file.bytes)).font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
    }
    private func fileRow(_ file:SaveFile,_ copy:UUID)->some View {
        HStack(spacing:narrow ? 10 : 12) {
            Image(systemName:"doc").font(.system(size:15)).foregroundStyle(.secondary).frame(width:20).accessibilityHidden(true)
            name(file,copy)
            FileState(file:file,look:look).font(.system(narrow ? .footnote : .subheadline)).lineLimit(1).layoutPriority(1)
            Spacer(minLength:0)
            HStack(spacing:8) {
                end(file.date,file.bytes)
                if !columns {small(file).layoutPriority(1)}
                if !picking {Color.clear.frame(width:columns ? tail : 0,height:1)}
            }
        }
        .font(.system(narrow ? .subheadline : .callout)).padding(.leading,inside+(narrow ? 28 : 40)).frame(minHeight:46).contentShape(Rectangle())
        .onTapGesture {if file.state != .removed,!picking {searching=false;actions.edit(copy,file)}}
        .accessibilityElement(children:.combine).accessibilityAddTraits(.isButton)
        .contextMenu {FileMenu(model:model,file:file,copy:copy,actions:actions)}
    }
    private func systemRow(_ bytes:Int64)->some View {
        HStack(spacing:narrow ? 10 : 12) {
            Image(systemName:"folder").font(.system(size:15)).frame(width:20).accessibilityHidden(true)
            Text(narrow ? "System files" : "System files, needed by the PS5").font(.system(narrow ? .subheadline : .callout)).lineLimit(1)
            Spacer(minLength:0)
            HStack(spacing:8) {
                size(bytes)
                if !picking {Color.clear.frame(width:columns ? tail : 0,height:1)}
            }
        }.foregroundStyle(.secondary).opacity(0.75).padding(.leading,inside+(narrow ? 28 : 40)).frame(minHeight:46)
    }

    // MARK: Searching and sorting

    private var searchBar:some View {
        SearchField(text:$search,focus:$searching,look:look,hint:"Search all files of this game",height:44).disabled(picking).opacity(picking ? 0.5 : 1)
    }
    private func choose(_ next:SaveOrder) {
        // The same one again turns the order around.
        if order==next {turned.toggle()} else {order=next;turned=false}
    }
    private func title(_ value:SaveOrder)->some View {
        Button {choose(value)} label:{
            HStack(spacing:4) {
                Text(value.title)
                if order==value {Image(systemName:turned ? "arrow.up" : "arrow.down").font(.system(size:10,weight:.semibold)).accessibilityHidden(true)}
            }.lineLimit(1).fixedSize().foregroundStyle(order==value ? Color.primary : Color.secondary).frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint(Text("Sorts the saves and their files")).accessibilityAddTraits(order==value ? .isSelected : [])
    }
    @ViewBuilder private var titles:some View {
        if columns {
            HStack(spacing:8) {
                title(.name).padding(.leading,30)
                Spacer(minLength:0)
                title(.saved).frame(width:Self.dates,alignment:.leading)
                title(.size).frame(width:Self.sizes,alignment:.trailing)
                if !picking {Color.clear.frame(width:tail,height:1)}
            }.font(.footnote)
        } else {
            HStack(spacing:24) {
                Text("Sort by").foregroundStyle(.secondary).accessibilityHidden(true)
                ForEach(SaveOrder.allCases,id:\.self) {title($0)}
                Spacer(minLength:0)
            }.font(.footnote)
        }
    }
    private func versionRow(_ version:GameVersion,_ game:GameEntries,opened:Bool)->some View {
        let name=model.moment(version.date)
        return HStack(spacing:8) {
            if looking {Color.clear.frame(width:28,height:1)} else {OpenArrow(open:opened,name:name) {library.groups.toggle(version.id)}}
            if picking {tick(Set(version.entries.map(\.id)),name)}
            VStack(alignment:.leading,spacing:4) {
                Text(verbatim:name).font(.callout.weight(.medium))
                Text(verbatim:model.words(version,user:game.shared)).font(.footnote).foregroundStyle(.secondary)
            }.lineLimit(1)
            Spacer(minLength:8)
            if !narrow {size(version.bytes)}
            if !picking,!narrow {Color.clear.frame(width:tail,height:1)}
        }
        .frame(minHeight:62).contentShape(Rectangle()).onTapGesture {if !looking {library.groups.toggle(version.id)}}
        .contextMenu {VersionMenu(model:model,version:version,actions:actions)}
    }
    private func swipes(_ line:SaveLine)->RowSwipes? {
        if picking {return nil}
        switch line {
        case .version(let version,_):return RowSwipes(delete:version.entries,model.question(deleting:version),model:model,actions:actions)
        case .save(let entry,_,_):return RowSwipes(entry,model:model,actions:actions)
        case .file(let file,let copy,_):return RowSwipes(file,of:copy,model:model,actions:actions)
        case .game,.loading,.system,.more,.words,.missing:return nil
        }
    }
    private func opened(_ version:GameVersion,_ state:GroupState)->Bool {library.groups.isOpen(version.id,first:state.starts(version))}
    @ViewBuilder private func view(_ line:SaveLine,_ work:[UUID:EntryWork],_ state:GroupState)->some View {
        switch line {
        case .game:EmptyView()
        case .version(let version,let game):versionRow(version,game,opened:opened(version,state))
        case .save(let entry,_,_):saveRow(entry,work[entry.id])
        case .loading:ProgressView().controlSize(.small).padding(.leading,inside+44).frame(minHeight:46)
        case .file(let file,let copy,_):fileRow(file,copy)
        case .system(let bytes,_,_):systemRow(bytes)
        case .more(let entry,let count,_):showAll(entry,count).padding(.leading,inside+(narrow ? 28 : 40)).frame(maxWidth:.infinity,minHeight:46,alignment:.leading)
        case .missing:Text("The files of this save are missing.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:46,alignment:.leading).padding(.leading,inside+(narrow ? 28 : 40))
        case .words(let text):Text(verbatim:text).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:52,alignment:.leading).padding(.leading,inside)
        }
    }
    /// A save and, when it is open, its files.
    private func lines(_ entry:SaveEntry,older:Bool)->[SaveLine] {
        let row=SaveLine.save(entry,older:older,nested:true)
        guard unfolded.contains(entry.id),let copy=entry.editable else{return [row]}
        guard let files=library.files[copy.id] else{return [row,library.missing.contains(copy.id) ? .missing(copy.id) : .loading(copy.id)]}
        let sorted=order.sorted(own(copy.id),turned:turned),short=SaveFiles.short(sorted),all=whole.contains(entry.id) || short.count==sorted.count
        var result=[row]+(all ? sorted : short).map{.file($0,copy.id,nested:true)}
        let system=files.filter(\.system)
        if all,!system.isEmpty {result.append(.system(system.reduce(Int64(0)){$0+$1.bytes},copy.id,nested:true))}
        if !columns,short.count<sorted.count {result.append(.more(entry,sorted.count,open:all))}
        return result
    }
    private func all(_ game:GameEntries,_ state:GroupState)->[SaveLine] {
        var result:[SaveLine]=[]
        for version in game.current+game.earlier {
            result.append(.version(version,game))
            guard opened(version,state) else{continue}
            for entry in order.sorted(version.entries,turned:turned) {result+=lines(entry,older:!version.latest)}
        }
        return result
    }
    /// Every file with that name, below its save.
    private func results(_ game:GameEntries)->[SaveLine] {
        var result:[SaveLine]=[],waiting=false
        for version in game.current+game.earlier {
            var part:[SaveLine]=[]
            for entry in order.sorted(version.entries,turned:turned) {
                guard let copy=entry.editable else{continue}
                if library.files[copy.id]==nil,!library.missing.contains(copy.id) {waiting=true}
                let files=order.sorted(found(copy.id),turned:turned)
                if !files.isEmpty {part+=[.save(entry,older:!version.latest,nested:true)]+files.map{.file($0,copy.id,nested:true)}}
            }
            if !part.isEmpty {result+=[.version(version,game)]+part}
        }
        if waiting {result.append(.loading(game.entries[0].id))} else if result.isEmpty {result.append(.words("No file has that name."))}
        if game.entries.contains(where:{$0.editable==nil}) {result.append(.words("Encrypted saves can’t be searched until you decrypt them."))}
        return result
    }
    private var hint:LocalizedStringKey {
        if looking || unfolded.isEmpty {return "Tap a file to edit it. Hold a row for more."}
        return "Tap a file to edit it. Swipe it right to show it in Files or export it, left to replace, undo changes or delete. Holding it shows them all. Saves swipe too."
    }
    private func list(_ game:GameEntries)->some View {
        let work=model.entryWork(),state=GroupState([game],work),rows=looking ? results(game) : all(game,state)
        return ScrollViewReader {(scroll:ScrollViewProxy) in List {
            header(game).padding(.top,10).padding(.bottom,12).plainRow(padding)
            searchBar.padding(.bottom,narrow ? 6 : 8).plainRow(padding)
            if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions,here:game.id).padding(.vertical,8).plainRow(padding)}
            titles.plainRow(padding)
            ForEach(rows) {line in
                view(line,work,state).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}
                    .modifier(SwipedRow(swipes:swipes(line))).plainRow(padding)
            }
            ListHint(text:hint).plainRow(padding)
        }
        .modifier(PlainRows()).scrollDismissesKeyboard(.interactively).refreshable {await model.lookAgain()}
        .onChange(of:started,initial:true) {_,started in if started,let wanted {scroll.scrollTo("save-"+wanted.uuidString,anchor:.center)}}
        }
        .onChange(of:state,initial:true) {_,state in library.show(state.current,state.earlier,state.unfinished)}
        // A search looks into every decrypted save, also those that were never opened.
        .onChange(of:searching || looking,initial:true) {_,on in if on {for entry in game.entries {if let copy=entry.editable {model.listFiles(copy.id)}}}}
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
        .background {Button("Search") {searching=true}.keyboardShortcut("f",modifiers:.command).opacity(0).accessibilityHidden(true).allowsHitTesting(false)}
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
