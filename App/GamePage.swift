import SwiftUI
import GarlicCore

/// The dates somebody opened or closed. Without that, the newest one is open.
struct OpenDates {
    private static let key="openDates"
    /// By version, whether it is open. The ones that were touched last are at the end.
    private var said:[(id:String,open:Bool)]
    init() {
        said=(UserDefaults.standard.stringArray(forKey:Self.key) ?? []).map {($0.dropFirst().description,$0.hasPrefix("+"))}
    }
    /// - Parameter anyway: whether it is open as long as nobody said anything.
    func isOpen(_ id:String,anyway:Bool)->Bool {said.last{$0.id==id}?.open ?? anyway}
    mutating func turn(_ id:String,open:Bool) {
        said=Array((said.filter{$0.id != id}+[(id,open)]).suffix(300))
        UserDefaults.standard.set(said.map{($0.open ? "+" : "-")+$0.id},forKey:Self.key)
    }
}

/// One game: its saves on the left, by the day they came here, and the files of one of them on the right.
/// A small window shows the saves first and the files after a tap.
struct GamePage:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    let gameID:String
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    @State private var picking=false
    @State private var picks=GamePicks()
    /// The save whose files are shown.
    @State private var chosen:UUID?
    /// Without room for both, the files have the page for themselves.
    @State private var atFiles=false
    @State private var search=""
    @FocusState private var searching:Bool
    @State private var room=CGSize(width:1000,height:700)
    /// The save that was shown first. Its date is open, too.
    @State private var first:UUID?
    private var padding:CGFloat {room.width<700 ? 20 : 40}
    private var narrow:Bool {room.width<560}
    private var both:Bool {room.width>=700}
    /// The buttons of the game stand below its name.
    private var below:Bool {room.width<760}
    private var savesWidth:CGFloat {min(340,max(270,room.width*0.3))}
    private var looking:Bool {!search.trimmingCharacters(in:.whitespaces).isEmpty}

    // MARK: What is shown

    /// The saves of one day.
    private struct Day:Identifiable {
        let version:GameVersion
        let entries:[SaveEntry]
        var id:String {version.id}
    }
    /// How many files of each save match the search.
    private func matches(_ game:GameEntries)->[UUID:Int] {
        guard looking else{return [:]}
        var result:[UUID:Int]=[:]
        for entry in game.entries {if let copy=entry.editable {result[entry.id]=library.found(search,in:copy.id).count}}
        return result
    }
    private func days(_ game:GameEntries,_ matches:[UUID:Int])->[Day] {
        (game.current+game.earlier).compactMap {version in
            let entries=looking ? version.ordered.filter{matches[$0.id,default:0]>0} : version.ordered
            return entries.isEmpty ? nil : Day(version:version,entries:entries)
        }
    }
    private func choose(_ entry:SaveEntry) {
        chosen=entry.id;library.chosen[gameID]=entry.id
        if !both {atFiles=true;searching=false}
    }
    private func start(_ game:GameEntries?) {
        guard chosen==nil,let game else{return}
        let last=library.chosen[gameID].flatMap{id in game.entries.first{$0.id==id}}
        // An earlier copy only opens when somebody picks it.
        chosen=(last ?? unfinishedEntry(game.tops) ?? game.current.first?.ordered.first ?? game.entries.first)?.id
        first=chosen
    }
    /// What has just been decrypted is shown, unless somebody looks at the files of another save.
    private func finished(_ work:FinishedWork?,_ game:GameEntries?) {
        guard let work,work.operation == .decrypt,let game else{return}
        let ready=game.entries.filter{entry in entry.copies.contains{work.saves.contains($0.id)}}
        guard let first=ready.first,!ready.contains(where:{$0.id==chosen}) else{return}
        if game.entries.first(where:{$0.id==chosen})?.editable==nil {
            chosen=first.id
            if let day=game.versions.first(where:{$0.entries.contains{$0.id==first.id}}) {library.dates.turn(day.id,open:true)}
        }
    }

    // MARK: Top

    private var back:some View {
        Button {if !both,atFiles {atFiles=false} else {actions.go(.games)}} label:{
            HStack(spacing:7) {
                Image(systemName:"chevron.left").font(.system(size:15,weight:.medium))
                Text(!both && atFiles ? "Saves" : "Games").font(.callout).lineLimit(1)
            }.foregroundStyle(.secondary).padding(.trailing,12).frame(minHeight:44).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).keyboardShortcut("[",modifiers:.command).fixedSize()
    }
    /// What the page with all games has at its top, so nobody has to go back for it.
    private var top:some View {
        HStack(spacing:6) {
            back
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
    private func facts(_ game:GameEntries)->some View {
        let count=game.tops.count,earlier=game.entries.count-count,saved=model.when(game.saved,inside:true)
        // The same number as in the list of games. Earlier copies of the same saves count for themselves.
        var text=count==1 ? "1 save" : "\(count) saves"
        if earlier>0 && !narrow {text+=earlier==1 ? ", 1 earlier copy" : ", \(earlier) earlier copies"}
        text+=", "+model.size(model.room(game))
        if !narrow && !saved.isEmpty {text+=", last saved "+saved}
        return Text(verbatim:text)
    }
    private func names(_ game:GameEntries)->some View {
        VStack(alignment:.leading,spacing:5) {
            Text(verbatim:game.name).font(.system(narrow ? .title3 : .title2,weight:.semibold)).lineLimit(2).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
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
            }.padding(.horizontal,18).frame(minHeight:46).background(Capsule().fill(look.soft)).contentShape(Capsule())
                .accessibilityElement(children:.ignore).accessibilityLabel(Text("Manage"))
        }.hoverEffect(.highlight).fixedSize()
    }
    @ViewBuilder private func buttons(_ game:GameEntries)->some View {
        let step = !game.waiting.isEmpty
        if picking {
            let all=Set(game.entries.map(\.id)),full=picks.saves.isSuperset(of:all)
            HStack(spacing:10) {
                PillButton(title:full ? "Select None" : "Select All",look:look,style:.plain,height:ButtonHeight.normal) {picks=GamePicks();if !full {picks.turn(all)}}.padding(.horizontal,6)
                PillButton(title:"Done",look:look,height:ButtonHeight.normal) {picking=false;picks=GamePicks()}
            }
        } else {
            HStack(spacing:10) {
                PillButton(title:"Select",look:look,style:.plain,height:ButtonHeight.normal) {picking=true;picks=GamePicks()}.padding(.horizontal,6)
                manage(game,upload:!step)
                if step {PillButton(title:"Upload to PS5",look:look,style:.filled,height:ButtonHeight.normal,wide:below) {actions.send(SendChoice(game.id))}.disabled(model.working)}
            }
        }
    }
    private func header(_ game:GameEntries)->some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:narrow ? 14 : 18) {
                CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:56,height:70,corner:Corner.small,picture:library.pictures[game.id])
                names(game)
                Spacer(minLength:0)
                if !below {buttons(game).fixedSize().layoutPriority(1)}
            }
            if below {buttons(game)}
        }
        .padding(14).padding(.trailing,narrow ? 0 : 6).background(RoundedRectangle(cornerRadius:Corner.card).fill(look.raised))
    }

    // MARK: Saves

    private func tick(_ ids:Set<UUID>,_ name:String,height:CGFloat=44)->some View {
        SaveTickButton(state:picks.state(ids),name:name,look:look,height:height) {picks.turn(ids)}
    }
    /// The ticked files that are still there, by save.
    private func pickedFiles(_ game:GameEntries?)->[(entry:SaveEntry,files:[SaveFile])] {
        (game?.entries ?? []).compactMap {entry in
            guard let paths=picks.files[entry.id],let copy=entry.editable else{return nil}
            let files=library.present(copy.id).filter{paths.contains($0.path)}
            return files.isEmpty ? nil : (entry,files)
        }
    }
    /// What a closed date holds: "From Cloud, 3 saves, 1 edited".
    private func inside(_ day:Day,_ origin:String?)->Text {
        let count=day.entries.count,edited=day.version.edited
        let words=Text(verbatim:[origin,count==1 ? "1 save" : "\(count) saves"].compactMap{$0}.joined(separator:", ")).foregroundStyle(.secondary)
        return edited>0 ? words+Text(verbatim:", \(edited) edited").foregroundStyle(look.accent) : words
    }
    /// A tap opens or closes the date. With one date there is nothing to close.
    private func dayRow(_ day:Day,_ game:GameEntries,open:Bool,alone:Bool)->some View {
        let version=day.version,name=model.moment(version.date),ids=Set(day.entries.map(\.id)),origin=model.origin(of:version,user:game.shared),turns = !alone && !looking
        func turn() {withAnimation(.snappy(duration:0.25)) {library.dates.turn(version.id,open:!open)}}
        return HStack(spacing:8) {
            if !alone {
                Image(systemName:"chevron.right").font(.system(size:12,weight:.semibold)).foregroundStyle(Color.primary.opacity(0.8)).rotationEffect(.degrees(open ? 90 : 0)).frame(width:16).accessibilityHidden(true)
            }
            if picking {tick(ids,name)}
            VStack(alignment:.leading,spacing:2) {
                Text(verbatim:name).fontWeight(.semibold).foregroundStyle(Color.primary.opacity(0.8))
                if !open {inside(day,origin)} else if let origin {Text(verbatim:origin).foregroundStyle(.secondary)}
            }
            Spacer(minLength:8)
            Text(verbatim:model.size(version.bytes)).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.footnote).lineLimit(1).padding(.horizontal,12).padding(.top,6).frame(minHeight:!open ? 54 : origin==nil ? 40 : 50).contentShape(Rectangle())
        .onTapGesture {if turns {turn()} else if picking {picks.turn(ids)}}
        .accessibilityElement(children:picking ? .contain : .combine).accessibilityAddTraits(turns ? [.isHeader,.isButton] : .isHeader)
        .accessibilityValue(Text(LocalizedStringKey(alone ? "" : open ? "Open" : "Closed"))).accessibilityAction {if turns {turn()}}
    }
    private func saveRow(_ entry:SaveEntry,_ work:EntryWork?,on:Bool,found:Int,under:Bool)->some View {
        let wide = !both || savesWidth>=320,part=picks.files[entry.id]?.count ?? 0
        return HStack(spacing:11) {
            if picking {tick([entry.id],entry.title,height:58)} else {LockMark(open:entry.editable != nil)}
            VStack(alignment:.leading,spacing:4) {
                Text(verbatim:entry.title).font(.subheadline.weight(.medium)).truncationMode(.middle)
                Group {
                    if looking {Text(verbatim:found==1 ? "1 file found" : "\(found) files found")}
                    else if part>0,let copy=entry.editable {Text(verbatim:"\(part) of \(library.present(copy.id).count) files selected").foregroundStyle(look.accent)}
                    else {EntryStatus(model:model,progress:model.workProgress,entry:entry,work:work,brief:true).foregroundStyle(entry.step == .encrypt && work==nil ? look.accent : Color.secondary)}
                }.font(.footnote).foregroundStyle(.secondary)
                if !wide,entry.isBackup {BackupTag(look:look)}
            }.lineLimit(1)
            Spacer(minLength:0)
            if wide,entry.isBackup {BackupTag(look:look)}
            if !both {Image(systemName:"chevron.right").font(.system(size:12,weight:.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)}
        }
        // Below a date that opens and closes, the saves stand a little further in.
        .padding(.leading,under ? 32 : 12).padding(.trailing,12).padding(.vertical,8).frame(minHeight:58)
        .background(RoundedRectangle(cornerRadius:Corner.row).fill(on && both ? look.soft : Color.clear)).contentShape(Rectangle())
        // While selecting, only the circle ticks it.
        .onTapGesture {choose(entry)}
        .onDrag {model.dragItem(entry.newest)}
        .contextMenu {if !picking {SaveMenu(model:model,entry:entry,work:work,actions:actions)}}
        .accessibilityElement(children:picking ? .contain : .combine).accessibilityAddTraits(on && both ? [.isButton,.isSelected] : .isButton)
    }
    private func saves(_ game:GameEntries,_ days:[Day],_ shown:UUID?,_ work:[UUID:EntryWork],_ matches:[UUID:Int])->some View {
        ScrollViewReader {scroll in List {
            ForEach(days) {day in
                let alone=game.versions.count==1,open=alone || looking || library.dates.isOpen(day.id,anyway:day.id==days.first?.id || day.entries.contains{$0.id==first})
                dayRow(day,game,open:open,alone:alone).plainRow(8)
                ForEach(open ? day.entries : []) {entry in
                    saveRow(entry,work[entry.id],on:entry.id==shown,found:matches[entry.id,default:0],under:!alone)
                        .modifier(SwipedRow(swipes:picking ? nil : RowSwipes(entry,model:model,actions:actions))).plainRow(8)
                }
            }
            if looking,game.entries.contains(where:{$0.editable==nil}) {
                Text("Encrypted saves can’t be searched until you decrypt them.").font(.footnote).foregroundStyle(.secondary).padding(.vertical,14).plainRow(20)
            }
        }
        .modifier(PlainRows()).contentMargins(.vertical,6,for:.scrollContent).refreshable {await model.lookAgain()}
        // The chosen save is never outside of what can be seen.
        .onChange(of:shown,initial:true) {_,row in if let row,both {Task {scroll.scrollTo(row)}}}}
        .modifier(PanelCard(look:look)).accessibilityElement(children:.contain).accessibilityLabel(Text("Saves"))
    }

    // MARK: Page

    @ViewBuilder private func panels(_ game:GameEntries)->some View {
        let work=model.entryWork(),matches=matches(game),days=days(game,matches),all=days.flatMap(\.entries)
        let entry=all.first{$0.id==chosen} ?? all.first
        let waiting=looking && game.entries.contains{$0.editable.map{library.files[$0.id]==nil && !library.missing.contains($0.id)} ?? false}
        // On its own page, a save keeps standing there when none of its files match.
        let alone = !both && atFiles ? game.entries.first{$0.id==chosen} ?? entry : nil
        Group {
            if let alone {files(alone,work[alone.id])}
            else if entry==nil,looking {
                VStack(spacing:14) {
                    if waiting {ProgressView()} else {Text("No file has that name.").foregroundStyle(.secondary)}
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                HStack(spacing:12) {
                    saves(game,days,entry?.id,work,matches).frame(width:both ? savesWidth : nil)
                    if both,let entry {files(entry,work[entry.id])}
                }
            }
        }
        .onChange(of:entry?.editable?.id,initial:true) {_,copy in if let copy {model.listFiles(copy)}}
        // A search looks into every decrypted save, also those that were never opened.
        .onChange(of:searching || looking,initial:true) {_,on in if on {for entry in game.entries {if let copy=entry.editable {model.listFiles(copy.id)}}}}
    }
    private func files(_ entry:SaveEntry,_ work:EntryWork?)->some View {
        FilesPanel(model:model,library:library,entry:entry,work:work,search:search,low:searching && room.height<640,look:look,actions:actions,picks:picking ? $picks : nil) {searching=false}
    }
    private func content(_ game:GameEntries)->some View {
        let alone = !both && atFiles
        return VStack(spacing:12) {
            // With the keyboard there is no room for everything.
            if !alone,!(searching && room.height<640) {header(game)}
            SearchField(text:$search,focus:$searching,look:look,hint:alone ? "Search the files of this save" : "Search all files of this game",height:44)
            if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions,here:game.id)}
            panels(game)
        }.padding(.horizontal,padding).padding(.top,8).padding(.bottom,picking ? 12 : 16)
    }
    var body:some View {
        let game=model.gameEntries().first{$0.id==gameID}
        VStack(spacing:0) {
            VStack(spacing:0) {
                top.padding(.horizontal,padding).padding(.top,14).padding(.bottom,4)
                if let game {content(game)}
                else {
                    ContentUnavailableView {Label("No saves for this game",systemImage:"gamecontroller")} actions:{
                        PillButton(title:"Import from PS5",look:look,style:.filled,action:actions.library.download).disabled(!model.canDownload)
                    }.frame(maxHeight:.infinity)
                }
            }
            if picking {PickedBar(model:model,entries:(game?.entries ?? []).filter{picks.saves.contains($0.id)},files:pickedFiles(game),games:game.map{[$0]} ?? [],here:true,look:look,actions:actions,narrow:narrow) {picking=false;picks=GamePicks()}}
        }
        // The size of the window, also when something in it is wider for a moment.
        .frame(minWidth:0,maxWidth:.infinity)
        .onGeometryChange(for:CGSize.self) {space in space.size} action:{value in room=value}
        .onAppear {start(game);finished(model.finishedWork,game)}
        .task {await model.forgetRemovedFolders();model.refreshLibrary()}
        .background {Button("Search") {searching=true}.keyboardShortcut("f",modifiers:.command).opacity(0).accessibilityHidden(true).allowsHitTesting(false)}
        .onChange(of:model.busy) {_,busy in if busy {picks=GamePicks()}}
        .onChange(of:model.finishedWork) {_,work in finished(work,model.gameEntries().first{$0.id==gameID})}
    }
}
/// Each side of the page is a card of its own.
struct PanelCard:ViewModifier {
    let look:PadLook
    func body(content:Content)->some View {
        content.background(look.raised).clipShape(RoundedRectangle(cornerRadius:Corner.card))
    }
}

/// One save with everything that can be done with it, and its files below.
private struct FilesPanel:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    let entry:SaveEntry
    let work:EntryWork?
    let search:String
    /// The keyboard leaves little room, so only the files stay.
    let low:Bool
    let look:PadLook
    let actions:PadActions
    /// What is ticked while somebody selects.
    let picks:Binding<GamePicks>?
    /// Called before a file opens, so the keyboard does not come back afterwards.
    let leaving:()->Void
    @AppStorage("gamePageOrder") private var order=SaveOrder.saved
    @AppStorage("gamePageTurned") private var turned=false
    @State private var width:CGFloat=700
    /// There is room for the dates in a column.
    private var columns:Bool {width>=600}
    private static let dates:CGFloat=176,sizes:CGFloat=74
    private var looking:Bool {!search.trimmingCharacters(in:.whitespaces).isEmpty}

    // MARK: The save

    private var facts:String {
        let saved=model.when(entry.saved,inside:true),size=model.size(entry.bytes)
        return ([saved.isEmpty ? size : "Last saved "+saved+", "+size]+[count].compactMap{$0}).joined(separator:", ")
    }
    /// How many files there are, were found or are selected. Nil while nobody can look inside.
    private var count:String? {
        guard let copy=entry.editable?.id,library.files[copy] != nil else{return nil}
        let all=library.present(copy).count
        if let picks=picks?.wrappedValue {
            if picks.saves.contains(entry.id) {return all==1 ? "the only file selected" : "all \(all) files selected"}
            if let some=picks.files[entry.id]?.count {return "\(some) of \(all) files selected"}
        }
        if looking {
            let found=library.found(search,in:copy).count
            return found==1 ? "1 file found" : "\(found) files found"
        }
        return all==1 ? "1 file" : "\(all) files"
    }
    private var names:some View {
        VStack(alignment:.leading,spacing:5) {
            HStack(spacing:8) {
                Text(verbatim:entry.title).font(.headline).lineLimit(1).truncationMode(.middle).accessibilityAddTraits(.isHeader)
                if entry.isBackup {BackupTag(look:look)}
            }
            Group {
                if entry.editable != nil,let work {EntryStatus(model:model,progress:model.workProgress,entry:entry,work:work)}
                else {Text(verbatim:facts)}
            }.font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
        }
    }
    private func pill(_ name:LocalizedStringKey)->some View {
        Text(name).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1).padding(.horizontal,16).frame(minHeight:44)
            .background(Capsule().fill(look.soft)).contentShape(Capsule())
    }
    private var buttons:some View {
        HStack(spacing:8) {
            if work != nil {PillButton(title:"Show Progress",look:look,action:actions.showWork)}
            else {
                if picks==nil,let copy=entry.editable {
                    Button {leaving();actions.newFiles(copy.id)} label:{pill("Add File")}.buttonStyle(.plain).hoverEffect(.highlight).disabled(model.busy || model.shelving)
                }
                Menu {ExportLines(model:model,entry:entry,actions:actions)} label:{pill("Export")}.hoverEffect(.highlight)
            }
            Menu {SaveMenu(model:model,entry:entry,work:work,actions:actions,beside:true)} label:{
                DotsLabel().background(Circle().fill(look.soft))
            }.hoverEffect(.highlight).accessibilityLabel(Text("More"))
        }.fixedSize()
    }
    private var header:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:12) {names.frame(minWidth:210,maxWidth:.infinity,alignment:.leading);buttons}
            VStack(alignment:.leading,spacing:12) {names;buttons}.frame(maxWidth:.infinity,alignment:.leading)
        }.padding(.leading,20).padding(.trailing,16).padding(.vertical,16)
    }

    // MARK: Its files

    private func choose(_ next:SaveOrder) {
        // The same one again turns the order around.
        if order==next {turned.toggle()} else {order=next;turned=false}
    }
    private func title(_ value:SaveOrder)->some View {
        Button {choose(value)} label:{
            HStack(spacing:4) {
                Text(value.title)
                if order==value {Image(systemName:turned ? "arrow.up" : "arrow.down").font(.system(size:10,weight:.semibold)).accessibilityHidden(true)}
            }.lineLimit(1).fixedSize().foregroundStyle(order==value ? Color.primary : Color.secondary).frame(minHeight:38).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint(Text("Sorts the files")).accessibilityAddTraits(order==value ? .isSelected : [])
    }
    private func tick(_ state:SaveTicks.State,_ name:String,_ paths:[String],_ copy:UUID,height:CGFloat)->some View {
        SaveTickButton(state:state,name:name,look:look,height:height) {turn(paths,copy)}
    }
    private func turn(_ paths:[String],_ copy:UUID) {picks?.wrappedValue.turn(paths,of:entry.id,all:library.present(copy).map(\.path))}
    /// - Parameter shown: what the circle in front takes, all files or those that a search found.
    private func titles(_ copy:UUID,_ shown:[String])->some View {
        HStack(spacing:12) {
            if let picks {tick(picks.wrappedValue.state(shown,of:entry.id),"All Files",shown,copy,height:38)}
            title(.name)
            Spacer(minLength:0)
            title(.saved).frame(width:columns ? Self.dates : nil,alignment:.leading)
            title(.size).frame(width:Self.sizes,alignment:.trailing)
        }.font(.footnote).padding(.horizontal,20)
    }
    private var line:some View {Rectangle().fill(look.line).frame(height:1).padding(.horizontal,20)}
    private func small(_ text:String)->some View {
        Text(verbatim:text).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
    }
    /// When a file was saved, or nothing when nobody knows.
    private func day(_ file:SaveFile)->String {file.date.map{model.moment($0)} ?? ""}
    private func fileRow(_ file:SaveFile,_ copy:UUID,_ all:[SaveFile])->some View {
        let day=day(file),there=file.state != .removed,name=file.shown(among:all)
        return HStack(spacing:12) {
            if let picks {
                if there {tick(picks.wrappedValue.state([file.path],of:entry.id),name,[file.path],copy,height:columns ? 46 : 54)} else {Color.clear.frame(width:32,height:1)}
            }
            if picks==nil || columns {Image(systemName:"doc").font(.system(size:15)).foregroundStyle(.secondary).frame(width:18).accessibilityHidden(true)}
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:10) {
                    Text(verbatim:name).foregroundStyle(there ? Color.primary : Color.secondary).lineLimit(1).truncationMode(.middle)
                    if columns {FileState(file:file,look:look).lineLimit(1).layoutPriority(1)}
                }.font(.subheadline)
                // A long name needs the whole line.
                if !columns,!day.isEmpty || file.state != .same {
                    // Side by side when the whole date fits, or else below each other.
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:8) {
                            FileState(file:file,look:look)
                            if !day.isEmpty {Text(verbatim:day).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()}
                        }.lineLimit(1).fixedSize()
                        VStack(alignment:.leading,spacing:3) {
                            if file.state != .same {FileState(file:file,look:look).lineLimit(1)}
                            if !day.isEmpty {small(day)}
                        }
                    }.font(.footnote)
                }
            }
            Spacer(minLength:0)
            if columns {small(day).frame(width:Self.dates,alignment:.leading)}
            small(model.size(file.bytes)).frame(width:Self.sizes,alignment:.trailing)
        }
        .frame(minHeight:columns ? 46 : 54).contentShape(Rectangle())
        .onTapGesture {
            guard there else{return}
            if picks != nil {turn([file.path],copy)} else {leaving();actions.edit(copy,file)}
        }
        .accessibilityElement(children:picks==nil ? .combine : .contain).accessibilityAddTraits(.isButton)
        .contextMenu {if picks==nil {FileMenu(model:model,file:file,copy:copy,actions:actions)}}
    }
    private func systemRow(_ bytes:Int64)->some View {
        HStack(spacing:12) {
            Image(systemName:"folder").font(.system(size:15)).frame(width:18).accessibilityHidden(true)
            Text(columns ? "System files, needed by the PS5" : "System files").font(.subheadline).lineLimit(1)
            Spacer(minLength:0)
            small(model.size(bytes))
        }.foregroundStyle(.secondary).opacity(0.75).frame(minHeight:46)
    }
    @ViewBuilder private func files(_ copy:UUID)->some View {
        if let all=library.files[copy] {
            let shown=order.sorted(library.found(search,in:copy),turned:turned),system=looking ? [] : all.filter(\.system)
            line
            titles(copy,shown.filter{$0.state != .removed}.map(\.path))
            List {
                ForEach(shown,id:\.path) {file in
                    fileRow(file,copy,all).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}
                        .modifier(SwipedRow(swipes:picks==nil ? RowSwipes(file,of:copy,model:model,actions:actions) : nil)).plainRow(20)
                }
                if !system.isEmpty {systemRow(system.reduce(Int64(0)){$0+$1.bytes}).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}.plainRow(20)}
                if shown.isEmpty,looking {Text("No file has that name.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth:.infinity,minHeight:80).plainRow(20)}
            }
            .modifier(PlainRows()).scrollDismissesKeyboard(.immediately).refreshable {await model.lookAgain()}
        } else {
            Group {
                if library.missing.contains(copy) {Text("The files of this save are missing.").font(.subheadline).foregroundStyle(.secondary)} else {ProgressView()}
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    /// What stands there as long as the files cannot be seen.
    private var closed:some View {
        VStack(spacing:12) {
            Image(systemName:"lock").font(.system(size:38,weight:.light)).foregroundStyle(.secondary).accessibilityHidden(true)
            if let work {
                EntryStatus(model:model,progress:model.workProgress,entry:entry,work:work).font(.headline)
                if work.running {EntryBar(progress:model.workProgress,job:work.job,look:look).padding(.top,4)}
            } else {
                let original=entry.step == .decrypt ? entry.original : nil
                Text("This save is encrypted").font(.headline)
                Text(original==nil ? "The app cannot look inside. An upload signs it for your account when it has to." : "Decrypt it to see and edit its files. The copy from your PS5 stays as it is.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth:340)
                if let original {
                    PillButton(title:"Decrypt",look:look,style:.strong,height:ButtonHeight.normal) {model.decrypt([original.id])}.disabled(original.blocked != nil || !model.canDecrypt).padding(.top,8)
                    if let blocked=original.blocked {Text(verbatim:blocked).font(.footnote).foregroundStyle(.secondary)}
                }
            }
        }.padding(.horizontal,30).padding(.bottom,40).frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    var body:some View {
        VStack(spacing:0) {
            header
            // Another save begins at its top again.
            if let copy=entry.editable {VStack(spacing:0) {files(copy.id)}.id(copy.id)} else {closed}
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
        .modifier(PanelCard(look:look)).onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
        .accessibilityElement(children:.contain).accessibilityLabel(Text("Files"))
    }
}
/// A thin line for the save being worked on.
private struct EntryBar:View {
    @ObservedObject var progress:WorkProgressStore
    let job:UUID
    let look:PadLook
    var body:some View {
        let done=progress.step(job).map{min(1,max(0,$0.jobShare))} ?? 0
        return Capsule().fill(look.soft).frame(width:220,height:4)
            .overlay(alignment:.leading) {Capsule().fill(Color.primary.opacity(0.7)).frame(width:220*done,height:4)}.accessibilityHidden(true)
    }
}
