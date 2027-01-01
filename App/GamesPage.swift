import SwiftUI
import UniformTypeIdentifiers
import GarlicCore

/// How big the covers are. They always fill the page, so their size is a number of columns.
enum CoverSize:Int {
    case small,medium,large,huge
    static let key="coverWidth"
    /// About as wide as somebody wants them, on every page. Before, there were four sizes.
    static var usual:Double {[120,165,255,350][min(3,max(0,UserDefaults.standard.object(forKey:"posterSize") as? Int ?? 2))]}
    /// What goes with a cover this wide: its words and corners.
    init(_ width:CGFloat,narrow:Bool) {self=width<(narrow ? 92 : 145) ? .small : width<(narrow ? 130 : 210) ? .medium : width<300 ? .large : .huge}
}
/// The columns a page has room for.
struct CoverColumns {
    let page:CGFloat
    let narrow:Bool
    static func gap(_ narrow:Bool)->CGFloat {narrow ? 16 : 24}
    private var gap:CGFloat {Self.gap(narrow)}
    var fewest:Int {max(1,Int((page/420).rounded(.up)))}
    var most:Int {max(fewest,Int((page+gap)/((narrow ? 78 : 112)+gap)))}
    func width(_ count:Int)->CGFloat {max(1,(page-CGFloat(count-1)*gap)/CGFloat(count))}
    /// The number of columns whose covers come closest to this width.
    func count(for width:CGFloat)->Int {
        (fewest...most).min {abs(log(self.width($0)/max(1,width)))<abs(log(self.width($1)/max(1,width)))} ?? fewest
    }
}

/// The first page: every game as covers, or as a compact list.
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
    @AppStorage(CoverSize.key) private var wanted=CoverSize.usual
    /// How far two fingers have moved apart, and the number of columns meanwhile. Nil when nobody pinches.
    @State private var pinch:CGFloat?
    @State private var columns:Int?
    @StateObject private var pull=PullStore()
    @State private var picking=false
    @State private var picked:Set<UUID>=[]
    @State private var dropTarget=false
    @State private var width:CGFloat=1000
    @FocusState private var searching:Bool
    @AppStorage("downloadGameCovers") private var coversOn=true
    @ObservedObject private var regions=GameRegions.shared
    /// A small part of the screen.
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
        asList=list
    }
    private func half(_ name:LocalizedStringKey,_ symbol:String,_ list:Bool)->some View {
        Button {show(list:list)} label:{
            Image(systemName:symbol).font(.system(size:15,weight:.medium)).foregroundStyle(asList==list ? Color.primary : Color.secondary)
                .frame(width:44,height:36)
                .background {if asList==list {Capsule().fill(look.soft)}}
                .contentShape(Rectangle())
        }.buttonStyle(.plain).hoverEffect(.highlight).accessibilityLabel(Text(name)).accessibilityAddTraits(asList==list ? .isSelected : [])
    }
    private var toggle:some View {
        HStack(spacing:0) {half("Covers","square.grid.2x2",false);half("List","list.bullet",true)}
            .padding(3).background(Capsule().fill(look.raised)).fixedSize()
    }
    private var layout:CoverColumns {CoverColumns(page:max(100,width-2*padding),narrow:narrow)}
    private func grid(_ columns:Int,_ scale:CGFloat=1)->PullStore.Grid {
        PullStore.Grid(items:found(model.gameEntries()).count,columns:columns,gap:CoverColumns.gap(narrow)+(CoverSize(layout.width(columns),narrow:narrow) == .small ? 0 : 4),scale:scale)
    }
    /// One column more or less.
    private func resize(_ step:Int) {
        let layout=layout,now=layout.count(for:wanted),next=min(layout.most,max(layout.fewest,now+step))
        guard next != now,!asList else{return}
        pull.hold(grid(now));pull.change(from:grid(now),to:grid(next))
        wanted=layout.width(next)
        pull.letGo()
    }
    private func canResize(_ step:Int)->Bool {let next=layout.count(for:wanted)+step;return next>=layout.fewest && next<=layout.most}
    private func choose(_ value:GameSort) {
        // The same one again turns the order around.
        if sort==value {turned.toggle()} else {sort=value;turned=false}
    }
    @ViewBuilder private var sortLines:some View {
        Section {
            ForEach(GameSort.allCases,id:\.self) {value in
                Button {choose(value)} label:{
                    Text(value.title);Text(value.detail(sort==value && turned))
                    if sort==value {Image(systemName:"checkmark")}
                }
            }
        }
        if !asList {
            Section {
                Button {resize(1)} label:{Label("Smaller Covers",systemImage:"minus.magnifyingglass")}.disabled(!canResize(1))
                Button {resize(-1)} label:{Label("Bigger Covers",systemImage:"plus.magnifyingglass")}.disabled(!canResize(-1))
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
    /// How the games are shown. Only in the menu when the top of the page has no room for it.
    private var viewLines:some View {
        Section {
            Picker("View",selection:Binding<Bool>(get:{asList},set:{show(list:$0)})) {
                Label("Covers",systemImage:"square.grid.2x2").tag(false)
                Label("List",systemImage:"list.bullet").tag(true)
            }.pickerStyle(.inline).labelsHidden()
            Menu {sortLines} label:{Label("Sort",systemImage:"arrow.up.arrow.down")}
            Button(action:select) {Label("Select",systemImage:"checkmark.circle")}
        }
    }
    private func select() {picking=true;picked=[]}
    private var selectButton:some View {
        Button(action:select) {Text("Select").font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).padding(.horizontal,8).frame(minHeight:44).contentShape(Rectangle())}
            .buttonStyle(.plain).hoverEffect(.highlight).fixedSize()
    }
    /// Only while saves are being ticked.
    private func pickButtons(_ all:Set<UUID>)->some View {
        HStack(spacing:22) {
            PillButton(title:picked.isSuperset(of:all) ? "Select None" : "Select All",look:look,style:.plain) {picked=picked.isSuperset(of:all) ? [] : picked.union(all)}
            PillButton(title:"Done",look:look,style:.plain) {picking=false;picked=[]}
        }.fixedSize()
    }
    /// Always asks for the same width, so typing does not change the page.
    private var searchField:some View {
        SearchField(text:$search,focus:$searching,look:look).frame(minWidth:150,idealWidth:150,maxWidth:.infinity)
    }
    /// Everything in one row.
    private func wideHeader(empty:Bool,all:Set<UUID>,console:TopButtons<EmptyView>.Console)->some View {
        HStack(spacing:6) {
            title.fixedSize().padding(.trailing,10);toggle
            if !empty {sortMenu}
            if picking {Spacer(minLength:10);pickButtons(all)}
            else {
                if !empty {selectButton}
                Spacer(minLength:6)
                if !empty {SearchField(text:$search,focus:$searching,look:look).frame(minWidth:130,idealWidth:130,maxWidth:200)}
                TopButtons(model:model,look:look,actions:actions,console:console)
            }
        }
    }
    private func twoRows(empty:Bool,all:Set<UUID>,console:TopButtons<EmptyView>.Console,short:Bool)->some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:6) {
                title.fixedSize().padding(.trailing,8);toggle
                Spacer(minLength:8)
                if picking {pickButtons(all)} else {TopButtons(model:model,look:look,actions:actions,console:console,short:short)}
            }
            if !empty {
                HStack(spacing:6) {
                    searchField;sortMenu
                    if !picking {selectButton}
                }
            }
        }
    }
    /// For narrow windows. What has no room is behind the dots.
    private func narrowHeader(empty:Bool,all:Set<UUID>)->some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:6) {
                title.minimumScaleFactor(0.6)
                Spacer(minLength:0)
                if picking {pickButtons(all)}
                else {TopButtons(model:model,look:look,actions:actions,console:.icon,short:true,packed:true) {if !empty {viewLines}}}
            }
            if !empty {searchField}
        }
    }
    private func header(empty:Bool,all:Set<UUID>)->some View {
        ViewThatFits(in:.horizontal) {
            wideHeader(empty:empty,all:all,console:.words)
            wideHeader(empty:empty,all:all,console:.icon)
            twoRows(empty:empty,all:all,console:.words,short:false)
            twoRows(empty:empty,all:all,console:.icon,short:false)
            twoRows(empty:empty,all:all,console:.icon,short:true)
            narrowHeader(empty:empty,all:all)
        }
    }

    // MARK: Covers
    private func tile(_ game:GameEntries,_ work:[UUID:EntryWork],_ size:CoverSize)->some View {
        let ids=Set(game.tops.map(\.id))
        return GameTile(model:model,game:game,working:game.entries.contains{work[$0.id]?.running == true},size:size,narrow:narrow,look:look,actions:actions,picture:library.pictures[game.id],
                        ticked:picking ? SaveTicks.state(ids,ticked:picked,available:ids) : nil) {
            // The fingers that zoomed also touched covers. Letting go of them opens nothing.
            guard pinch==nil,!pull.hasZoomed else{return}
            if picking {picked=SaveTicks.toggled(ids,ticked:picked,available:ids)}
            else {library.place = .scrolled(pull.offset);actions.go(.game(game.id))}
        }
    }
    /// The covers follow two fingers. The one at the top left stays there, and a further column comes in from the right.
    private var pinching:some Gesture {
        MagnifyGesture(minimumScaleDelta:0.02).onChanged {value in
            let layout=layout,held=reach(value.magnification),old=columns ?? layout.count(for:wanted)
            var now=old
            if pinch==nil {pull.hold(grid(old))}
            while now<layout.most,held<layout.width(now)*0.97 {now+=1}
            while now>layout.fewest,held>=layout.width(now-1) {now-=1}
            if now != old {pull.change(from:grid(old,(pinch.map(reach) ?? layout.width(old))/layout.width(old)),to:grid(now,held/layout.width(now)))}
            columns=now;pinch=value.magnification;pull.zoomed()
        }.onEnded {value in
            let layout=layout,held=reach(value.magnification),best=layout.count(for:held),now=columns ?? best
            if best != now {pull.change(from:grid(now,held/layout.width(now)),to:grid(best,held/layout.width(best)))}
            withAnimation(Motion.glide) {wanted=layout.width(best);pinch=nil;columns=nil}
            pull.zoomed();pull.letGo()
        }
    }
    /// How wide a cover is under the fingers. At the ends it only gives a little.
    private func reach(_ change:CGFloat)->CGFloat {
        let layout=layout,now=layout.width(layout.count(for:wanted))*change,least=layout.width(layout.most),most=layout.width(layout.fewest)
        if now<least {return least*pow(now/least,0.3)}
        return now>most ? most*pow(now/most,0.3) : now
    }
    private func covers(_ games:[GameEntries],_ work:[UUID:EntryWork])->some View {
        let layout=layout,count=columns ?? layout.count(for:wanted),held=pinch.map(reach) ?? layout.width(count),cover=layout.width(count),size=CoverSize(cover,narrow:narrow),gap=CoverColumns.gap(narrow)
        return ScrollView {
            VStack(spacing:0) {
                PullRoom(store:pull)
                VStack(alignment:.leading,spacing:narrow ? 18 : 26) {
                    if PadNotices.needed(model) {PadNotices(model:model,look:look,style:style,actions:actions).transition(Motion.card)}
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:gap,alignment:.top),count:count),alignment:.leading,spacing:gap+(size == .small ? 0 : 4)) {
                        ForEach(games) {game in tile(game,work,size)}
                    }
                    // Another number of columns is there at once. Otherwise everything would fly to its new place.
                    .transaction(value:count) {$0.animation=nil}
                    .onGeometryChange(for:CGFloat.self) {space in space.frame(in:.named("covers")).minY} action:{top in pull.gridTop=top}
                    if games.isEmpty {ContentUnavailableView.search(text:search)}
                }.padding(.horizontal,padding).padding(.top,14).padding(.bottom,PullStore.gridEnd).animation(Motion.glide,value:PadNotices.shown(model))
            }.coordinateSpace(.named("covers"))
        }
        // Fingers that zoom do not scroll.
        .scrollDisabled(pinch != nil)
        .overlay(alignment:.top) {PullWords(store:pull,look:look)}
        .modifier(CoverStretch(held:held,cover:cover))
        // The fingers are measured on something that does not change its size with them.
        .frame(maxWidth:.infinity,maxHeight:.infinity).clipped().contentShape(Rectangle())
        .simultaneousGesture(pinching).sensoryFeedback(.selection,trigger:count)
        .onAppear {
            if case .scrolled(let offset)?=library.place {pull.back=offset}
            library.place=nil
        }
    }
    private func lookAgain(_ covers:Bool) async->String? {
        await model.lookAgain()
        return covers ? GameCovers.shared.pulled(model.librarySaves().map(\.gameID)+model.gamesOnPS5) : nil
    }

    // MARK: Page
    private var dropHint:some View {
        RoundedRectangle(cornerRadius:Corner.card).strokeBorder(look.accent.opacity(0.7),lineWidth:2)
            .background(look.accent.opacity(0.05),in:RoundedRectangle(cornerRadius:Corner.card))
            .overlay {
                Label("Drop saves to add them",systemImage:"tray.and.arrow.down").font(.body.weight(.medium))
                    .padding(16).background(.regularMaterial,in:Capsule())
            }.padding(12).allowsHitTesting(false)
    }
    private var shortcuts:some View {
        ZStack {
            Button("Covers") {show(list:false)}.keyboardShortcut("1",modifiers:.command)
            Button("List") {show(list:true)}.keyboardShortcut("2",modifiers:.command)
            Button("Search") {searching=true}.keyboardShortcut("f",modifiers:.command)
            Button("Settings") {actions.go(.settings)}.keyboardShortcut(",",modifiers:.command)
            Button("Smaller Covers") {resize(1)}.keyboardShortcut("-",modifiers:.command)
            Button("Bigger Covers") {resize(-1)}.keyboardShortcut("+",modifiers:.command)
            Button("Bigger Covers") {resize(-1)}.keyboardShortcut("=",modifiers:.command)
        }.opacity(0).accessibilityHidden(true).allowsHitTesting(false)
    }
    @ViewBuilder private func content(_ all:[GameEntries])->some View {
        let games=sort.sorted(found(all),turned:turned,room:{model.room($0)}),work=model.entryWork()
        if all.isEmpty {
            StartPage(model:model,look:look,style:style,actions:actions,narrow:narrow)
        } else if asList {
            GamesList(model:model,library:library,games:games,look:look,style:style,actions:actions,sort:sort,turned:turned,choose:choose,picking:picking,picked:$picked,pull:pull)
        } else {covers(games,work)}
    }
    private var padding:CGFloat {width<700 ? 20 : 40}
    var body:some View {
        let all=model.gameEntries()
        let entries=all.flatMap(\.entries),visible=Set(found(all).flatMap(\.tops).map(\.id))
        VStack(spacing:0) {
            VStack(spacing:0) {
                header(empty:all.isEmpty,all:visible).padding(.horizontal,padding).padding(.top,narrow ? 16 : 22).padding(.bottom,6)
                content(all)
            }
            VStack(spacing:0) {
                if picking {PickedBar(model:model,entries:entries.filter{picked.contains($0.id)},games:all,look:look,actions:actions,narrow:narrow) {picking=false;picked=[]}.transition(Motion.bar)}
            }.comes(picking)
        }
        // The width of the window, also when something in it is wider for a moment.
        .frame(minWidth:0,maxWidth:.infinity)
        .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
        .overlay {ZStack {if dropTarget {dropHint.transition(Motion.card)}}.comes(dropTarget)}
        .background {shortcuts}
        .onDrop(of:[UTType.item,UTType.folder],isTargeted:$dropTarget) {(providers:[NSItemProvider])->Bool in
            model.importDropped(providers,operation:nil)
        }
        .task {await model.forgetRemovedFolders();model.refreshLibrary()}
        .task {await regions.read()}
        .onChange(of:model.busy) {_,busy in if busy {picked=[]}}
        .onChange(of:coversOn,initial:true) {_,on in pull.hasCovers=on}
        .onAppear {pull.refresh={covers in await lookAgain(covers)}}
    }
}
/// Between two numbers of columns the page itself is a little larger or smaller. Its corner at the top left stays.
private struct CoverStretch:ViewModifier,Animatable {
    /// How wide a cover is on the screen, and on the page.
    var held:CGFloat
    let cover:CGFloat
    var animatableData:CGFloat {get {held} set {held=newValue}}
    func body(content:Content)->some View {content.scaleEffect(held/cover,anchor:.topLeading)}
}
private struct GameTile:View {
    @ObservedObject var model:Model
    let game:GameEntries
    let working:Bool
    let size:CoverSize
    let narrow:Bool
    let look:PadLook
    let actions:PadActions
    let picture:URL?
    /// While games are being ticked.
    let ticked:SaveTicks.State?
    let tap:()->Void
    @ObservedObject private var regions=GameRegions.shared
    private var headline:String {
        if working {return "Working"}
        return gameHeadline(game,model:model)
    }
    private var waiting:Bool {working || !game.waiting.isEmpty}
    private var small:Bool {size == .small}
    private var corner:CGFloat {small ? 9 : narrow || size == .medium ? 12 : 14}
    private var isOn:Bool {ticked == .on || ticked == .partial}
    private var cover:some View {
        CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:nil,height:nil,corner:corner,picture:picture)
            .aspectRatio(0.8,contentMode:.fit)
            .overlay {if isOn {RoundedRectangle(cornerRadius:corner).strokeBorder(look.button,lineWidth:3)}}
            .overlay(alignment:.topLeading) {if let ticked {TickMark(state:ticked,look:look,size:small ? 22 : 28,onPicture:true).padding(small ? 7 : 10)}}
            .overlay(alignment:.topTrailing) {
                if !small {
                    LockCount(game:game,color:.white).padding(.horizontal,10).frame(minHeight:30)
                        .background(Capsule().fill(Color.black.opacity(0.62))).padding(8)
                }
            }.contentShape(Rectangle())
    }
    private var status:some View {Text(verbatim:headline).foregroundStyle(waiting ? look.accent : Color.secondary).lineLimit(1)}
    private var bytes:some View {Text(verbatim:model.size(model.room(game))).monospacedDigit().lineLimit(1)}
    /// How it stands, which version it is and its size. Without room for all of it the ID goes, then the flag, then the size.
    private var facts:some View {
        ViewThatFits(in:.horizontal) {
            HStack(spacing:7) {status;GameBadge(id:game.id);Spacer(minLength:0);bytes}
            HStack(spacing:7) {status;GameBadge(id:game.id,short:true);Spacer(minLength:0);bytes}
            HStack(spacing:7) {status;Spacer(minLength:0);bytes}
            status
        }
    }
    private var words:some View {
        VStack(alignment:.leading,spacing:4) {
            Text(verbatim:game.name).font(.system(small ? .caption : narrow || size == .medium ? .subheadline : .callout,weight:.medium)).foregroundStyle(.primary)
                // Every row is as high as the others.
                .lineLimit(small ? 2 : 1,reservesSpace:small).multilineTextAlignment(.leading)
            // The smallest posters only have room for the name.
            if !small {facts.font(.system(narrow || size == .medium ? .footnote : .subheadline)).foregroundStyle(.secondary)}
        }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,small ? 7 : 10)
    }
    private var spoken:String {[game.name,headline,model.size(model.room(game)),regions.words(game.id)].filter{!$0.isEmpty}.joined(separator:", ")}
    var body:some View {
        Button(action:tap) {VStack(alignment:.leading,spacing:0) {cover;words}.contentShape(Rectangle())}
            .buttonStyle(.plain).hoverEffect(.lift)
            .contextMenu {if ticked==nil {PanelMenuLines(lines:gameLines(model,game,actions,page:false))}}
            .accessibilityElement(children:.ignore).accessibilityLabel(Text(verbatim:spoken))
            .accessibilityAddTraits(isOn ? [.isButton,.isSelected] : .isButton).accessibilityValue(ticked.map{Text(TickMark.words($0))} ?? Text(verbatim:""))
    }
}
/// What a game needs, in a few words.
@MainActor func gameHeadline(_ game:GameEntries,model:Model)->String {
    let tops=game.tops,edited=tops.filter{$0.step == .encrypt}.count,ready=tops.filter{$0.step == .upload}.count,total=tops.count
    if edited>0 {return "\(edited) edited"}
    if ready>0 {return "\(ready) ready to upload"}
    if tops.allSatisfy({$0.step == .done}) {return "Uploaded to PS5"}
    return total==1 ? "1 save" : "\(total) saves"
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
                    if done {Image(systemName:"checkmark").font(.system(size:15,weight:.semibold)).foregroundStyle(Tone.green)}
                    else {Text(number,format:.number).font(.callout.weight(.medium)).foregroundStyle(.secondary)}
                }.frame(width:38,height:38).background(Circle().fill(look.soft))
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
            }
            if !done {PillButton(title:button,look:look,style:next ? .filled : .plain,wide:narrow && next,action:action).layoutPriority(1).disabled(!enabled)}
        }.padding(20).background(RoundedRectangle(cornerRadius:Corner.card).fill(look.raised))
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                PadNotices(model:model,look:look,style:style,actions:actions)
                step(1,"Pair Your PS5","Required to transfer saves between your PS5 and this \(Here.device).",done:model.isPaired,next:!model.isPaired,"Pair") {actions.go(.console)}
                step(2,"Sign in to GarlicSaves","GarlicSaves decrypts and encrypts your saves.",done:model.signedIn,next:model.isPaired && !model.signedIn,"Sign In",actions.signIn)
                step(3,"Import Your Saves","Your PS5 keeps its own copy.",done:false,next:model.isPaired && model.signedIn,"Import",enabled:model.canDownload,actions.library.download)
                Text("Already have save files? Drop them anywhere on this page.").font(.subheadline).foregroundStyle(.secondary).padding(.top,6)
            }.frame(maxWidth:760).padding(narrow ? 20 : 40).frame(maxWidth:.infinity).animation(Motion.glide,value:PadNotices.shown(model))
        }
    }
}
