import SwiftUI
import UniformTypeIdentifiers
import GarlicCore

/// The first iPad page: every game as covers, or as a compact list.
struct GamesPage:View {
    @ObservedObject var model:Model
    @ObservedObject var library:SaveLibraryStore
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    @AppStorage("gamesAsList") private var asList=false
    @AppStorage("gamesSort") private var sort:GameSort = .saved
    @AppStorage("gamesSortTurned") private var turned=false
    @State private var search=""
    /// Without room for the field, a button opens it.
    @State private var searchOpen=false
    /// The game the list starts with, when it was opened from a cover.
    @State private var first:String?
    @State private var picking=false
    @State private var picked:Set<UUID>=[]
    @State private var dropTarget=false
    @State private var width:CGFloat=1000
    @FocusState private var searching:Bool
    @ObservedObject private var regions=GameRegions.shared
    /// A phone, or a small part of the screen.
    private var narrow:Bool {width<560}

    private func matches(_ entry:SaveEntry,_ words:[Substring])->Bool {
        let text=[entry.title,entry.slot,entry.game,entry.gameID,entry.owner].joined(separator:" ")
        return words.allSatisfy{text.localizedStandardContains($0)}
    }
    private func found(_ games:[GameEntries])->[GameEntries] {
        let words=search.split(separator:" ")
        if words.isEmpty {return games}
        return games.compactMap{game in game.only{matches($0,words)}}
    }

    // MARK: Top of the page
    private var title:some View {
        Text("Games").font(.title.weight(.semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
    }
    private func show(list:Bool) {
        asList=list;first=nil
        if !list {picking=false}
    }
    private func half(_ name:LocalizedStringKey,_ symbol:String,_ list:Bool)->some View {
        Button {show(list:list)} label:{
            Image(systemName:symbol).font(.system(size:15,weight:.medium)).foregroundStyle(asList==list ? Color.primary : Color.secondary)
                .frame(width:44,height:36)
                .background {if asList==list {RoundedRectangle(cornerRadius:10).fill(look.soft)}}
                .contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityLabel(Text(name)).accessibilityAddTraits(asList==list ? .isSelected : [])
    }
    private var toggle:some View {
        HStack(spacing:0) {half("Covers","square.grid.2x2",false);half("List","list.bullet",true)}
            .padding(3).background(RoundedRectangle(cornerRadius:13).fill(look.raised)).fixedSize()
    }
    private func choose(_ value:GameSort) {
        // The same one again turns the order around.
        if sort==value {turned.toggle()} else {sort=value;turned=false}
    }
    private var sortLines:some View {
        ForEach(GameSort.allCases,id:\.self) {value in
            Button {choose(value)} label:{
                Text(value.title);Text(value.detail(sort==value && turned))
                if sort==value {Image(systemName:"checkmark")}
            }
        }
    }
    private var sortMenu:some View {
        Menu {sortLines} label:{
            HStack(spacing:8) {
                Image(systemName:"arrow.up.arrow.down").font(.system(size:13,weight:.medium))
                Text(sort.title).font(.footnote).lineLimit(1)
            }.foregroundStyle(Color.secondary).padding(.horizontal,8).frame(minHeight:44).contentShape(Rectangle())
        }.accessibilityLabel(Text("Sort")).fixedSize()
    }
    private func topButton(_ title:LocalizedStringKey,_ symbol:String,short:Bool)->some View {
        HStack(spacing:8) {
            Image(systemName:symbol).font(.system(size:short ? 16 : 14,weight:.medium))
            if !short {Text(title).font(.subheadline.weight(.medium)).lineLimit(1)}
        }.foregroundStyle(Color.primary).padding(.horizontal,short ? 0 : 16).frame(minWidth:44,minHeight:44).background(Capsule().fill(look.soft)).contentShape(Capsule())
            .accessibilityElement(children:.ignore).accessibilityLabel(Text(title))
    }
    private func getMenu(short:Bool)->some View {
        Menu {
            MenuLine("Import from PS5",Text("Pick games and copy their saves here"),symbol:"gamecontroller",action:actions.library.download).disabled(!model.canDownload)
            MenuLine("Import from Files",Text("Add a save already on this iPad"),symbol:"folder",action:actions.pickFiles).disabled(model.busy)
            MenuLine("Add an Encrypted Save",Text("From Files, to send as it is"),symbol:"lock",action:actions.pickEncrypted).disabled(model.busy)
        } label:{topButton("Get Saves","arrow.down.to.line",short:short)}.fixedSize()
    }
    private func swapMenu(short:Bool)->some View {
        Menu {
            MenuLine("Swap a Save",Text("Put a shared save in place of yours"),symbol:"arrow.left.arrow.right") {actions.go(.swap)}
            MenuLine("Change Region",Text("Such as American to European"),symbol:"globe",action:actions.region).disabled(model.busy)
            MenuLine("Re-sign a Save",Text("Move a save to another PSN account"),symbol:"person",action:actions.resign).disabled(model.busy)
        } label:{topButton("Swap / Region","arrow.left.arrow.right",short:short)}.fixedSize()
    }
    private var gear:some View {
        Button {actions.go(.settings)} label:{
            Image(systemName:"gearshape").font(.system(size:18,weight:.regular)).foregroundStyle(Color.secondary).frame(width:44,height:44).contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityLabel(Text("Settings"))
    }
    /// How the games are shown. Only in the menu when the top of the page has no room for it.
    private var viewLines:some View {
        Section {
            Picker("View",selection:Binding<Bool>(get:{asList},set:{show(list:$0)})) {
                Label("Covers",systemImage:"square.grid.2x2").tag(false)
                Label("List",systemImage:"list.bullet").tag(true)
            }.pickerStyle(.inline).labelsHidden()
            Menu {sortLines} label:{Label("Sort",systemImage:"arrow.up.arrow.down")}
        }
    }
    private func moreMenu(settings:Bool,views:Bool)->some View {
        Menu {
            if views {viewLines}
            Section {
                Button {show(list:true);picking=true;picked=[]} label:{Label("Select",systemImage:"checkmark.circle")}
                RefreshCoversButton(model:model)
            }
            Section {
                Button {actions.go(.activity)} label:{Label("Activity",systemImage:"clock")}
                if settings {Button {actions.go(.settings)} label:{Label("Settings",systemImage:"gearshape")}}
            }
        } label:{DotsLabel()}.accessibilityLabel(Text("More"))
    }
    /// Only while saves are being ticked.
    private func pickButtons(_ all:Set<UUID>)->some View {
        HStack(spacing:22) {
            PillButton(title:picked==all ? "Select None" : "Select All",look:look,style:.plain) {picked=picked==all ? [] : all}
            PillButton(title:"Done",look:look,style:.plain) {picking=false;picked=[]}
        }
    }
    private func buttons(short:Bool)->some View {
        HStack(spacing:6) {getMenu(short:short);swapMenu(short:short);gear;moreMenu(settings:false,views:false)}
    }
    private var dashboard:some View {DashboardButton(model:model,look:look,open:actions.dashboard,pair:{actions.go(.console)},signIn:actions.signIn)}
    /// Always asks for the same width, so typing does not change the page.
    private var searchField:some View {
        SearchField(text:$search,focus:$searching,look:look).frame(minWidth:150,idealWidth:150,maxWidth:.infinity)
    }
    private func openSearch() {
        searchOpen=true
        // The field has to be on screen before it can be typed in.
        Task {@MainActor in
            try? await Task.sleep(nanoseconds:50_000_000)
            searching=true
        }
    }
    private func closeSearch() {searching=false;searchOpen=false;search=""}

    /// Everything in one row.
    private func wideHeader(empty:Bool,all:Set<UUID>)->some View {
        HStack(spacing:6) {
            title.fixedSize().padding(.trailing,10);toggle
            if picking {Spacer(minLength:10);pickButtons(all)}
            else {
                if !empty {sortMenu}
                Spacer(minLength:6)
                if !empty {SearchField(text:$search,focus:$searching,look:look).frame(width:180)}
                dashboard
                buttons(short:false)
            }
        }
    }
    private func twoRows(empty:Bool,all:Set<UUID>,short:Bool)->some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:6) {
                title.fixedSize().padding(.trailing,8);toggle
                Spacer(minLength:8)
                if picking {pickButtons(all)} else {buttons(short:short)}
            }
            if !picking {
                HStack(spacing:6) {
                    if !empty {searchField;sortMenu}
                    dashboard
                }
            }
        }
    }
    /// Beside the PS5 there is only room for a search field from this width on.
    private var fieldFits:Bool {width-padding*2>=310}
    @ViewBuilder private var searchRow:some View {
        if fieldFits {
            HStack(spacing:6) {searchField;dashboard}
        } else if searchOpen || !search.isEmpty {
            HStack(spacing:14) {searchField;PillButton(title:"Cancel",look:look,style:.plain,action:closeSearch).fixedSize()}
        } else {
            HStack(spacing:6) {
                dashboard.padding(.leading,-10)
                Spacer(minLength:0)
                IconButton(symbol:"magnifyingglass",name:"Search",background:look.raised,action:openSearch)
            }
        }
    }
    /// For narrow windows. What has no room is behind the dots.
    private func narrowHeader(empty:Bool,all:Set<UUID>)->some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:8) {
                title.minimumScaleFactor(0.6)
                Spacer(minLength:0)
                if picking {pickButtons(all)}
                else {getMenu(short:true);swapMenu(short:true);moreMenu(settings:true,views:!empty)}
            }
            if !picking {
                if empty {dashboard.padding(.leading,-10)} else {searchRow}
            }
        }
    }
    private func header(empty:Bool,all:Set<UUID>)->some View {
        ViewThatFits(in:.horizontal) {
            wideHeader(empty:empty,all:all)
            twoRows(empty:empty,all:all,short:false)
            twoRows(empty:empty,all:all,short:true)
            narrowHeader(empty:empty,all:all)
        }
    }

    // MARK: Covers
    /// Two covers side by side, even in the narrowest window.
    private var columns:[GridItem] {
        let smallest:CGFloat=narrow ? max(100,min(140,(width-60)/2)) : 210
        return [GridItem(.adaptive(minimum:smallest,maximum:320),spacing:narrow ? 18 : 24,alignment:.top)]
    }
    /// Saves are ticked in the list, so that opens with the saves of this game ticked.
    private func select(_ game:GameEntries) {
        show(list:true)
        first=game.id;picking=true;picked=Set(game.tops.map(\.id))
    }
    private func tile(_ game:GameEntries,_ work:[UUID:EntryWork])->some View {
        GameTile(model:model,game:game,working:game.entries.contains{work[$0.id]?.running == true},narrow:narrow,look:look,actions:actions,
                 picture:library.pictures[game.id],select:{select(game)}) {actions.go(.game(game.id))}
    }
    private func covers(_ all:[GameEntries],_ games:[GameEntries],_ work:[UUID:EntryWork])->some View {
        ScrollView {
            VStack(alignment:.leading,spacing:narrow ? 18 : 26) {
                if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions)}
                if !narrow,search.isEmpty,let entry=unfinishedEntry(all.flatMap(\.entries)),work[entry.id]==nil,
                   let version=all.lazy.flatMap(\.versions).first(where:{$0.entries.contains{$0.id==entry.id}}) {
                    ContinueStrip(model:model,entry:entry,version:version,look:look,actions:actions,picture:library.pictures[entry.gameID])
                }
                LazyVGrid(columns:columns,alignment:.leading,spacing:narrow ? 20 : 28) {
                    ForEach(games) {game in tile(game,work)}
                }
                if games.isEmpty {ContentUnavailableView.search(text:search)}
            }.padding(.horizontal,padding).padding(.top,14).padding(.bottom,28)
        }.refreshable {await model.lookAgain()}
    }

    // MARK: Page
    private var dropHint:some View {
        RoundedRectangle(cornerRadius:22).strokeBorder(look.accent.opacity(0.7),lineWidth:2)
            .background(look.accent.opacity(0.05),in:RoundedRectangle(cornerRadius:22))
            .overlay {
                Label("Drop saves to add them",systemImage:"tray.and.arrow.down").font(.body.weight(.medium))
                    .padding(16).background(.regularMaterial,in:Capsule())
            }.padding(12).allowsHitTesting(false)
    }
    private var shortcuts:some View {
        ZStack {
            Button("Covers") {show(list:false)}.keyboardShortcut("1",modifiers:.command)
            Button("List") {show(list:true)}.keyboardShortcut("2",modifiers:.command)
            Button("Search") {if fieldFits {searching=true} else {openSearch()}}.keyboardShortcut("f",modifiers:.command)
            Button("Settings") {actions.go(.settings)}.keyboardShortcut(",",modifiers:.command)
        }.opacity(0).accessibilityHidden(true).allowsHitTesting(false)
    }
    @ViewBuilder private func content(_ all:[GameEntries])->some View {
        let games=sort.sorted(found(all),turned:turned),work=model.entryWork()
        if all.isEmpty {
            StartPage(model:model,look:look,style:style,actions:actions,narrow:narrow)
        } else if asList {
            EntryList(model:model,library:library,games:games,work:work,look:look,style:style,actions:actions,
                      searching:!search.isEmpty,sort:sort,turned:turned,choose:choose,select:{picking=true;picked=[]},first:first,picking:picking,picked:$picked)
        } else {covers(all,games,work)}
    }
    private var padding:CGFloat {width<700 ? 20 : 40}
    var body:some View {
        let all=model.gameEntries()
        let entries=all.flatMap(\.entries),visible=Set(found(all).flatMap(\.entries).map(\.id))
        VStack(spacing:0) {
            VStack(spacing:0) {
                header(empty:all.isEmpty,all:visible).padding(.horizontal,padding).padding(.top,narrow ? 16 : 22).padding(.bottom,6)
                content(all)
            }
            if picking {PickedBar(model:model,entries:entries.filter{picked.contains($0.id)},look:look,actions:actions,narrow:narrow) {picking=false;picked=[]}}
        }
        // The width of the window, also when something in it is wider for a moment.
        .frame(minWidth:0,maxWidth:.infinity)
        .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
        .overlay {if dropTarget {dropHint}}
        .background {shortcuts}
        .onDrop(of:[UTType.item,UTType.folder],isTargeted:$dropTarget) {(providers:[NSItemProvider])->Bool in
            model.importDropped(providers,operation:nil)
        }
        .task {await model.forgetRemovedFolders();model.refreshLibrary()}
        .task {await regions.read()}
        .onChange(of:model.busy) {_,busy in if busy {picked=[]}}
    }
}
/// The save that was being worked on, with its next step.
private struct ContinueStrip:View {
    @ObservedObject var model:Model
    let entry:SaveEntry
    let version:GameVersion
    let look:PadLook
    let actions:PadActions
    let picture:URL?
    private var state:Text {
        guard entry.step == .encrypt,let edited=entry.edited else{return Text(verbatim:entry.game)}
        let changed=(entry.changes==1 ? "1 file changed" : "\(entry.changes) files changed")
        return Text(verbatim:changed+", "+model.when(edited,inside:true))
    }
    var body:some View {
        HStack(spacing:14) {
            Button {actions.go(.game(entry.gameID))} label:{
                HStack(spacing:14) {
                    CoverPicture(titleID:entry.gameID,accent:look.accent,enabled:look.covers,width:40,height:50,corner:7,picture:picture)
                    VStack(alignment:.leading,spacing:4) {
                        Text("Pick Up Where You Left Off").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        (Text(verbatim:entry.title+"  ").fontWeight(.medium)+state.foregroundStyle(.secondary)).font(.callout).foregroundStyle(.primary).lineLimit(1)
                    }
                    Spacer(minLength:0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Group {
                if entry.step == .edit {PillButton(title:"Open",look:look,style:.filled,height:40) {actions.go(.game(entry.gameID))}}
                else {PillButton(title:"Upload to PS5",look:look,style:.filled,height:40) {actions.sendVersion(version)}.disabled(model.working)}
            }.layoutPriority(1)
        }
        .padding(.leading,12).padding(.trailing,16).frame(minHeight:72)
        .background(RoundedRectangle(cornerRadius:18).fill(look.raised))
        .accessibilityElement(children:.contain)
    }
}
private struct GameTile:View {
    @ObservedObject var model:Model
    let game:GameEntries
    let working:Bool
    let narrow:Bool
    let look:PadLook
    let actions:PadActions
    let picture:URL?
    let select:()->Void
    let open:()->Void
    @ObservedObject private var regions=GameRegions.shared
    private func count(_ step:SaveNextStep)->Int {game.tops.filter{$0.step==step}.count}
    private var waiting:Bool {working || count(.encrypt)>0 || count(.upload)>0}
    private var headline:String {
        if working {return "Working on it"}
        return gameHeadline(game,model:model,resting:true)
    }
    private var cover:some View {
        CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:nil,height:nil,corner:narrow ? 12 : 14,picture:picture)
            .aspectRatio(0.8,contentMode:.fit)
            .overlay(alignment:.topTrailing) {
                LockCount(game:game,color:.white).padding(.horizontal,10).frame(minHeight:30)
                    .background(Capsule().fill(Color.black.opacity(0.62))).padding(8)
            }.contentShape(Rectangle())
    }
    private var name:some View {
        Text(verbatim:game.name).font(.system(narrow ? .subheadline : .callout, weight: .medium)).foregroundStyle(.primary).lineLimit(1)
            .frame(maxWidth:.infinity,minHeight:32,alignment:.leading).contentShape(Rectangle())
    }
    private var status:some View {
        HStack(spacing:7) {
            if waiting {Circle().fill(look.accent).frame(width:7,height:7)}
            Text(verbatim:headline).lineLimit(1)
        }
    }
    /// How it stands and which version it is. Without room for all of it the ID goes, then the flag.
    @ViewBuilder private var facts:some View {
        if narrow {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:7) {status;GameBadge(id:game.id,short:true)}
                status
            }
        } else {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:7) {status;GameBadge(id:game.id)}
                HStack(spacing:7) {status;GameBadge(id:game.id,short:true)}
                status
            }
        }
    }
    private var spoken:String {[game.name,headline,regions.words(game.id)].filter{!$0.isEmpty}.joined(separator:", ")}
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            Button(action:open) {cover}.buttonStyle(.plain).hoverEffect(.lift).accessibilityHidden(true)
            HStack(spacing:4) {
                Button(action:open) {name}.buttonStyle(.plain).accessibilityLabel(Text(verbatim:spoken))
                // The dots are taller than the line they are in.
                Menu {GameMenu(model:model,game:game,actions:actions,select:select)} label:{DotsLabel()}
                    .accessibilityLabel(Text(verbatim:"Menu for "+game.name)).padding(.vertical,-6).padding(.trailing,-12)
            }.padding(.top,6).zIndex(1)
            Button(action:open) {
                facts.font(.system(narrow ? .footnote : .subheadline)).foregroundStyle(.secondary).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHidden(true)
        }
        .contextMenu {GameMenu(model:model,game:game,actions:actions,select:select)}
    }
}
/// What a game needs, in a few words.
@MainActor func gameHeadline(_ game:GameEntries,model:Model,resting:Bool)->String {
    let edited=game.entries.filter{$0.step == .encrypt}.count,ready=game.entries.filter{$0.step == .upload}.count,tops=game.tops,total=tops.count
    if edited>0 {return "\(edited) edited"}
    if ready>0 {return "\(ready) ready to upload"}
    if tops.allSatisfy({$0.step == .done}) {return "Sent to your PS5"}
    if resting {return (total==1 ? "1 save" : "\(total) saves")}
    return (tops.allSatisfy{$0.editable==nil} ? "Downloaded" : "Decrypted")
}
/// How many saves are open for editing and how many are still locked.
struct LockCount:View {
    let game:GameEntries
    var color:Color = .secondary
    private func part(_ symbol:String,_ count:Int,_ alone:Bool)->some View {
        HStack(spacing:3) {
            Image(systemName:symbol).font(.system(size:11,weight:.semibold))
            if !alone {Text(count,format:.number).font(.footnote).monospacedDigit()}
        }
    }
    var body:some View {
        let tops=game.tops,open=tops.filter{$0.editable != nil}.count,locked=tops.count-open
        HStack(spacing:8) {
            if open>0 {part("lock.open",open,locked==0)}
            if locked>0 {part("lock",locked,open==0)}
        }.foregroundStyle(color).accessibilityElement(children:.ignore)
            .accessibilityLabel(Text("\(open) decrypted, \(locked) encrypted"))
    }
}
/// Before the first save: what to do, in order.
private struct StartPage:View {
    @ObservedObject var model:Model
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    let narrow:Bool
    private func step(_ number:Int,_ title:LocalizedStringKey,_ detail:LocalizedStringKey,done:Bool,next:Bool,_ button:LocalizedStringKey,enabled:Bool=true,_ action:@escaping ()->Void)->some View {
        RoomStack(narrow:narrow,below:14,beside:14) {
            HStack(spacing:18) {
                Group {
                    if done {Image(systemName:"checkmark").font(.system(size:15,weight:.semibold)).foregroundStyle(Color.green)}
                    else {Text(number,format:.number).font(.callout.weight(.medium)).foregroundStyle(.secondary)}
                }.frame(width:38,height:38).background(Circle().fill(look.soft))
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
            }
            if !done {PillButton(title:button,look:look,style:next ? .filled : .plain,wide:narrow && next,action:action).layoutPriority(1).disabled(!enabled)}
        }.padding(20).background(RoundedRectangle(cornerRadius:18).fill(look.raised))
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                PadNotices(model:model,look:look,style:style,actions:actions)
                step(1,"Pair Your PS5","So saves can move between your PS5 and this iPad.",done:model.isPaired,next:!model.isPaired,"Pair") {actions.go(.console)}
                step(2,"Sign in to GarlicSaves","GarlicSaves decrypts and encrypts your saves.",done:model.signedIn,next:model.isPaired && !model.signedIn,"Sign In",actions.signIn)
                step(3,"Get Your Saves","Your PS5 keeps its own copy.",done:false,next:model.isPaired && model.signedIn,"Get Saves",enabled:model.canDownload,actions.library.download)
                Text("Already have save files? Drop them anywhere on this page.").font(.subheadline).foregroundStyle(.secondary).padding(.top,6)
            }.frame(maxWidth:760).padding(narrow ? 20 : 40).frame(maxWidth:.infinity)
        }
    }
}
