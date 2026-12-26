import SwiftUI
import GarlicCore

/// Where the page with all games was left. A row is found again by its name, a poster by how far the page was scrolled.
enum GamesPlace {
    case row(String,CGFloat)
    case scrolled(CGFloat)
}

/// The compact list: games and their saves. The files inside are on the page of the game.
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
    let select:(GameEntries)->Void
    let picking:Bool
    @Binding var picked:Set<UUID>
    let pull:PullStore
    /// A search opens everything. These were closed again by hand.
    @State private var closedInSearch:Set<String>=[]
    /// Nobody sees the list look for its place.
    @State private var settled=true
    @State private var room=CGSize(width:1000,height:700)
    /// Where the list begins on the screen.
    @State private var top:CGFloat=0

    private struct Columns {
        var status:CGFloat=0
        var date:CGFloat=0
        var size:CGFloat=0
        /// No columns at all. The status is under the name.
        var none=false
    }
    private var padding:CGFloat {room.width<700 ? 20 : 40}
    /// A small part of the screen.
    private var narrow:Bool {room.width<560}
    /// Narrow windows drop the date column, then all of them.
    private var columns:Columns {
        let wide=room.width-padding*2
        if wide<620 {return Columns(none:true)}
        if wide<820 {return Columns(status:wide*0.26,size:wide*0.13)}
        return Columns(status:wide*0.18,date:wide*0.17,size:wide*0.09)
    }
    /// Everything moves to the left when there is little room.
    private func indent(_ usual:CGFloat,_ small:CGFloat)->CGFloat {narrow ? small : usual}
    private func title(_ name:LocalizedStringKey,_ value:GameSort)->some View {
        Button {choose(value)} label:{
            HStack(spacing:4) {
                Text(name)
                if sort==value {Image(systemName:turned ? "arrow.up" : "arrow.down").font(.system(size:10,weight:.semibold)).accessibilityHidden(true)}
            }.foregroundStyle(sort==value ? Color.primary : Color.secondary).frame(minHeight:34).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint(Text("Sorts the list")).accessibilityAddTraits(sort==value ? .isSelected : [])
    }
    /// The parts every row has: name, status, date and size, then room for an arrow.
    private func row<Name:View,Status:View,Day:View,Size:View>(arrow:Bool=false,long:Bool=false,@ViewBuilder name:()->Name,@ViewBuilder status:()->Status,@ViewBuilder date:()->Day,@ViewBuilder size:()->Size)->some View {
        let columns=columns
        return HStack(spacing:12) {
            name().frame(maxWidth:.infinity,alignment:.leading)
            if columns.status>0 {status().frame(width:columns.status+(long && columns.date>0 ? columns.date+12 : 0),alignment:.leading)}
            if columns.date>0,!long {date().frame(width:columns.date,alignment:.leading)}
            if columns.size>0 {size().monospacedDigit().frame(width:columns.size,alignment:.trailing)}
            if !picking {
                Image(systemName:"chevron.right").font(.system(size:12,weight:.semibold)).foregroundStyle(Color.secondary).opacity(arrow ? 1 : 0)
                    .frame(width:18,alignment:.trailing).accessibilityHidden(true)
            }
        }.font(.subheadline).lineLimit(1)
    }
    private func size(_ bytes:Int64)->some View {Text(verbatim:model.size(bytes)).foregroundStyle(.secondary)}
    private func date(_ date:Date)->some View {Text(verbatim:model.when(date)).foregroundStyle(.secondary)}
    private var heading:some View {
        row {title("Name",.name).padding(.leading,32)} status:{Text("Status")} date:{title("Last Saved",.saved)} size:{title("Size",.size)}
            .font(.footnote).foregroundStyle(.secondary).frame(height:34)
    }
    @ViewBuilder private func tick(_ ids:Set<UUID>,_ name:String)->some View {
        if picking {SaveTickButton(state:state(ids),name:name,look:look) {toggle(ids)}}
    }
    private func state(_ ids:Set<UUID>)->SaveTicks.State {SaveTicks.state(ids,ticked:picked,available:ids)}
    private func toggle(_ ids:Set<UUID>) {picked=SaveTicks.toggled(ids,ticked:picked,available:ids)}
    /// Rows that are ticked stand out a little.
    private func shade(_ ids:Set<UUID>)->some View {
        Rectangle().fill(picking && state(ids) == .on ? look.raised : Color.clear)
    }

    // MARK: Games

    private func status(_ game:GameEntries)->String {
        let tops=game.tops,count=tops.count,saves=count==1 ? "1 save" : "\(count) saves"
        let edited=game.entries.filter{$0.step == .encrypt}.count,ready=game.entries.filter{$0.step == .upload}.count,open=tops.filter{$0.editable != nil}.count
        if edited>0 {return saves+", \(edited) edited"}
        if ready>0 {return saves+", \(ready) ready to upload"}
        if tops.allSatisfy({$0.step == .done}) {return saves+", sent"}
        return saves+(open==0 ? ", encrypted" : open==count ? ", decrypted" : ", \(open) decrypted")
    }
    private func gameRow(_ game:GameEntries,opened:Bool)->some View {
        // Earlier copies are only ticked one by one, never along with the rest.
        let ids=Set(game.tops.map(\.id)),under=columns.none
        return row {
            HStack(spacing:4) {
                tick(ids,game.name)
                OpenArrow(open:opened,name:game.name) {turn(game)}
                HStack(spacing:12) {
                    CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:36,height:45,corner:6,picture:library.pictures[game.id])
                    VStack(alignment:.leading,spacing:4) {
                        Text(verbatim:game.name).font(.callout.weight(.semibold)).foregroundStyle(.primary).lineLimit(narrow ? 2 : 1).multilineTextAlignment(.leading)
                        Group {
                            if under {ViewThatFits(in:.horizontal) {HStack(spacing:10) {GameBadge(id:game.id);Text(verbatim:status(game))};Text(verbatim:status(game))}}
                            else {GameBadge(id:game.id)}
                        }.font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        } status:{Text(verbatim:status(game)).foregroundStyle(.secondary)} date:{date(game.saved)} size:{size(game.bytes)}
        .padding(.vertical,narrow ? 8 : 0).frame(minHeight:64).background {shade(ids)}.contentShape(Rectangle())
        .onTapGesture(coordinateSpace:.global) {place in
            if picking {toggle(ids)} else {leave("game-"+game.id,place);actions.go(.game(game.id))}
        }
        .contextMenu {if !picking {GameMenu(model:model,game:game,actions:actions,select:{select(game)})}}
        .accessibilityElement(children:.contain).accessibilityAction(named:Text("Open")) {actions.go(.game(game.id))}
    }

    // MARK: Saves

    private func saveRow(_ entry:SaveEntry,older:Bool,nested:Bool)->some View {
        let running=work[entry.id],under=columns.none
        let state=EntryStatus(model:model,progress:model.workProgress,entry:entry,work:running,brief:true)
        return row(arrow:true) {
            HStack(spacing:4) {
                tick([entry.id],entry.title)
                LockMark(open:entry.editable != nil).padding(.trailing,4)
                VStack(alignment:.leading,spacing:1) {
                    HStack(spacing:9) {
                        Text(verbatim:entry.title).font(.system(.subheadline,weight:older ? .regular : .medium)).foregroundStyle(older ? Color.secondary : Color.primary).truncationMode(.middle)
                        if entry.isBackup {BackupTag(look:look)}
                    }
                    if under {state.font(.caption).foregroundStyle(.secondary).minimumScaleFactor(0.8)}
                }
            }.padding(.leading,nested ? indent(66,24) : indent(40,8))
        } status:{state.foregroundStyle(entry.step == .encrypt ? look.accent : Color.secondary)} date:{date(entry.saved)} size:{size(entry.bytes)}
        .frame(minHeight:50).background {shade([entry.id])}.contentShape(Rectangle())
        .onTapGesture(coordinateSpace:.global) {place in
            if picking {toggle([entry.id])} else {
                leave("save-"+entry.id.uuidString,place)
                library.wanted=entry.id
                actions.go(.game(entry.gameID))
            }
        }
        .onDrag {model.dragItem(entry.newest)}
        .contextMenu {if !picking {SaveMenu(model:model,entry:entry,work:running,actions:actions)}}
        .accessibilityElement(children:picking ? .contain : .combine).accessibilityAddTraits(picking ? [] : .isButton)
    }
    private func headingRow(_ game:GameEntries,earlier:Bool)->some View {
        Text(earlier ? "Earlier Copies" : "Current Copies").font(.footnote.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).accessibilityAddTraits(.isHeader)
            .padding(.leading,indent(40,14)).frame(maxWidth:.infinity,minHeight:40,alignment:.leading).contentShape(Rectangle())
            .contextMenu {if earlier,!picking {EarlierMenu(model:model,game:game,actions:actions)}}
    }
    private func versionRow(_ version:GameVersion,_ game:GameEntries,opened:Bool)->some View {
        let name=model.moment(version.date),words=model.words(version,user:game.shared),ids=Set(version.entries.map(\.id))
        return row(long:true) {
            HStack(spacing:4) {
                tick(ids,name)
                OpenArrow(open:opened,name:name) {turn(version)}
                VStack(alignment:.leading,spacing:1) {
                    Text(verbatim:name).font(.subheadline.weight(.medium)).foregroundStyle(version.latest ? Color.primary : Color.secondary)
                    if columns.none {Text(verbatim:words).font(.caption).foregroundStyle(.secondary)}
                }
            }.padding(.leading,indent(34,8))
        } status:{Text(verbatim:words).foregroundStyle(.secondary)} date:{EmptyView()} size:{size(version.bytes)}
        .frame(minHeight:48).background {shade(ids)}.contentShape(Rectangle()).onTapGesture {if picking {toggle(ids)} else {turn(version)}}
        .contextMenu {if !picking {VersionMenu(model:model,version:version,actions:actions)}}
    }

    // MARK: What is open

    private func opened(_ game:GameEntries)->Bool {!(searching ? closedInSearch : library.closedGames).contains(game.id)}
    private func opened(_ version:GameVersion,_ state:GroupState)->Bool {
        searching ? !closedInSearch.contains(version.id) : library.groups.isOpen(version.id,first:state.starts(version))
    }
    private func turnInSearch(_ id:String) {if closedInSearch.remove(id)==nil {closedInSearch.insert(id)}}
    private func turn(_ game:GameEntries) {
        if searching {turnInSearch(game.id)}
        else if library.closedGames.remove(game.id)==nil {library.closedGames.insert(game.id)}
    }
    private func turn(_ version:GameVersion) {if searching {turnInSearch(version.id)} else {library.groups.toggle(version.id)}}
    /// A game that came here once needs no groups: its saves are right below it.
    private func all(_ state:GroupState)->[SaveLine] {
        var result:[SaveLine]=[]
        func add(_ versions:[GameVersion],_ game:GameEntries) {
            for version in versions {
                result.append(.version(version,game))
                if opened(version,state) {result+=version.entries.map{.save($0,older:!version.latest,nested:true)}}
            }
        }
        for game in games {
            result.append(.game(game))
            guard opened(game) else{continue}
            if game.versions.count==1 {result+=game.entries.map{.save($0,older:false,nested:false)};continue}
            let current=game.current,earlier=game.earlier
            if !current.isEmpty {result.append(.heading(game,earlier:false));add(current,game)}
            if !earlier.isEmpty {result.append(.heading(game,earlier:true));add(earlier,game)}
        }
        return result
    }
    @ViewBuilder private func view(_ line:SaveLine,_ state:GroupState)->some View {
        switch line {
        case .game(let game):gameRow(game,opened:opened(game))
        case .heading(let game,let earlier):headingRow(game,earlier:earlier)
        case .version(let version,let game):versionRow(version,game,opened:opened(version,state))
        case .save(let entry,let older,let nested):saveRow(entry,older:older,nested:nested)
        case .loading,.file,.system:EmptyView()
        }
    }
    private func question(_ line:SaveLine)->(()->Void)? {
        if picking {return nil}
        switch line {
        case .game(let game):return model.canDelete(game.entries) ? {actions.ask(model.question(deleting:game.entries,named:game.name))} : nil
        case .version(let version,_):return model.canDelete(version.entries) ? {actions.ask(model.question(deleting:version))} : nil
        case .save(let entry,_,_):return model.canDelete([entry]) ? {actions.ask(model.question(deleting:entry))} : nil
        case .heading,.loading,.file,.system:return nil
        }
    }

    // MARK: Going back to the same place

    /// Remembers which row was tapped and how far down it stood.
    private func leave(_ row:String,_ place:CGPoint) {library.place=pull.isAtTop ? nil : .row(row,place.y-top)}
    private func comeBack(_ scroll:ScrollViewProxy) {
        guard case .row(let row,let height)?=library.place else{return}
        library.place=nil
        settled=false
        Task {
            // A list only knows top, middle and bottom. The rest of the way goes unseen.
            scroll.scrollTo(row,anchor:.top)
            await pull.lower {min(height,room.height-60)-25}
            settled=true
        }
    }

    var body:some View {
        let state=GroupState(games,work)
        ScrollViewReader {(scroll:ScrollViewProxy) in
            List {
                PullRoom(store:pull).plainRow(0)
                if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions).padding(.vertical,8).plainRow(padding)}
                heading.plainRow(padding)
                ForEach(all(state)) {line in
                    let ask=question(line)
                    view(line,state).overlay(alignment:.top) {Rectangle().fill(look.line).frame(height:1)}
                        .modifier(SlideToDelete(allowed:ask != nil,ask:ask)).plainRow(padding)
                }
                if games.isEmpty {ContentUnavailableView("Nothing matches your search",systemImage:"magnifyingglass").padding(.top,60).frame(maxWidth:.infinity).plainRow(padding)}
                else {ListHint(text:picking ? "Tick what you want." : "Tap a save to open it in its game. Hold a row for more.").plainRow(padding)}
            }
            .modifier(PlainRows()).opacity(settled ? 1 : 0)
            .overlay(alignment:.top) {PullWords(store:pull,look:look)}
            .onAppear {comeBack(scroll)}
        }
        // A search shows only some of the groups. They must not count as gone.
        .onChange(of:state,initial:true) {_,state in if !searching {library.show(state.current,state.earlier,state.unfinished)}}
        .onChange(of:searching) {_,_ in closedInSearch=[]}
        .onGeometryChange(for:CGRect.self) {space in space.frame(in:.global)} action:{value in room=value.size;top=value.minY}
    }
}
