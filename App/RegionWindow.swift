import SwiftUI
import GarlicCore

/// Make a copy of a save for the same game from another region.
struct RegionWindow:View {
    @AppStorage("privacyMode") private var privacyMode=false
    @ObservedObject var model:Model
    let look:PadLook
    /// Opened on the page of this game, so the window starts with it.
    var start:String?
    let onQueued:()->Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var check=RegionCheck()
    @State private var gameID=""
    @State private var picked:Set<UUID>=[]
    @State private var target=""
    @State private var typing=false
    @State private var typed=""
    @State private var sure=false
    @State private var account:UUID?
    @State private var manual=""
    @State private var chosenAccount=false
    @State private var helping=false
    @State private var sample:UUID?
    @State private var working=false
    @State private var problem=""

    /// Only decrypted saves can be changed. Earlier copies are left out.
    private var games:[GameEntries] {
        model.gameEntries().filter{$0.id != "imported" && !saves($0).isEmpty}
    }
    private func saves(_ game:GameEntries)->[SaveEntry] {game.tops.filter{$0.editable != nil}}
    private var game:GameEntries? {games.first{$0.id==gameID} ?? games.first}
    private var copies:Set<UUID> {Set((game.map(saves) ?? []).filter{picked.contains($0.id)}.compactMap{$0.editable?.id})}
    private var versions:[RegionNames.Entry] {game.map{GameTitles.regions.alternatives(for:$0.id)} ?? []}
    private var destination:String {typing ? typed.trimmingCharacters(in:.whitespacesAndNewlines).uppercased() : target}
    private var match:RegionMatch? {
        guard let game,GameID.isPS5(destination) else{return nil}
        return GameTitles.compare(destination,with:game.id)
    }
    private var from:String? {model.originalAccount(of:copies)}
    private var accountID:String {
        if let account,let saved=model.accounts.accounts.first(where:{$0.id==account}) {return saved.accountID}
        return manual.trimmingCharacters(in:.whitespacesAndNewlines)
    }
    private var ready:Bool {
        !copies.isEmpty && GameID.isPS5(destination) && destination != game?.id && AccountID.belongsToSomebody(accountID)
            && model.canDecrypt && model.signedIn && !working && (!typing || match == .matching || sure)
    }
    private func region(_ region:RegionNames.Region)->LocalizedStringKey {
        switch region {
        case .us:return "America"
        case .eu:return "Europe"
        case .jp:return "Japan"
        case .asia:return "Asia"
        case .kr:return "Korea"
        }
    }
    private func version(_ region:RegionNames.Region)->LocalizedStringKey {
        switch region {
        case .us:return "American version"
        case .eu:return "European version"
        case .jp:return "Japanese version"
        case .asia:return "Asian version"
        case .kr:return "Korean version"
        }
    }
    private func label(_ text:LocalizedStringKey)->some View {
        Text(text).font(.footnote.weight(.medium)).foregroundStyle(.secondary)
    }
    // MARK: Which saves
    private func head(_ game:GameEntries)->some View {
        HStack(spacing:14) {
            CoverPicture(titleID:game.id,accent:look.accent,enabled:look.covers,width:36,height:45,corner:Corner.small,picture:model.library.pictures[game.id])
            VStack(alignment:.leading,spacing:4) {
                Text(verbatim:game.name).font(.callout.weight(.semibold)).lineLimit(1)
                Group {
                    if let entry=GameTitles.regions.entry(for:game.id) {Text(version(entry.region))+Text(verbatim:", "+game.id)} else {Text(verbatim:game.id)}
                }.font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength:8)
            if games.count>1 {
                Menu {
                    ForEach(games) {other in Button {choose(other)} label:{Text(verbatim:other.name);Text(verbatim:other.id)}}
                } label:{
                    HStack(spacing:6) {Text("Other Game").font(.subheadline);Image(systemName:"chevron.down").font(.system(size:12,weight:.semibold))}
                        .foregroundStyle(.secondary).frame(minHeight:44).contentShape(Rectangle())
                }.tint(.primary)
            }
        }
    }
    private func detail(_ entry:SaveEntry)->String {
        if let edited=entry.edited {return "Edited \(model.when(edited,inside:true))"}
        return "Decrypted \(model.when(entry.editable?.date ?? entry.downloaded,inside:true))"
    }
    private func saveRow(_ entry:SaveEntry)->some View {
        Button {if picked.contains(entry.id) {picked.remove(entry.id)} else {picked.insert(entry.id)}} label:{
            HStack(spacing:14) {
                TickMark(state:picked.contains(entry.id) ? .on : .off,look:look,size:22).accessibilityHidden(true)
                Text(verbatim:entry.title).font(.callout).lineLimit(1).truncationMode(.middle)
                if entry.isBackup {BackupTag(look:look)}
                Spacer(minLength:8)
                Text(verbatim:detail(entry)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }.frame(minHeight:48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(picked.contains(entry.id) ? .isSelected : [])
    }
    private func choose(_ game:GameEntries) {
        gameID=game.id;target="";sample=nil;sure=false
        let list=saves(game)
        // One save, or the one that was edited last, is the likely one.
        picked=Set([list.filter{$0.edited != nil}.max{($0.edited ?? .distantPast)<($1.edited ?? .distantPast)} ?? list.first].compactMap{$0?.id})
        pickVersion();suggestAccount()
    }
    private func pickVersion() {
        if !versions.contains(where:{$0.id==target}) {target=versions.first?.id ?? "";typing=versions.isEmpty}
    }
    // MARK: Which version
    private func option(_ title:Text,_ detail:String?,on:Bool,_ action:@escaping ()->Void)->some View {
        Button(action:action) {
            HStack(spacing:12) {
                Image(systemName:on ? "largecircle.fill.circle" : "circle").font(.system(size:20)).foregroundStyle(on ? look.accent : Color.secondary)
                VStack(alignment:.leading,spacing:2) {
                    title.font(.subheadline.weight(.medium)).lineLimit(1)
                    if let detail {Text(verbatim:detail).font(.caption).foregroundStyle(.secondary)}
                }
                Spacer(minLength:0)
            }.padding(.horizontal,16).frame(minHeight:50).background(RoundedRectangle(cornerRadius:Corner.row).fill(look.soft.opacity(on ? 1.6 : 0.8))).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    @ViewBuilder private var checked:some View {
        switch check.state {
        case .checking:HStack(spacing:8) {ProgressView().controlSize(.mini);Text("Checking for new versions…")}
        case .checked:Text("Regions checked just now")
        case .offline:Text("Offline, using the saved list")
        }
    }
    @ViewBuilder private var versionPart:some View {
        let list=versions,counts=Dictionary(grouping:list,by:\.region).mapValues(\.count)
        HStack {
            label("To Which Version?")
            Spacer(minLength:8)
            checked.font(.footnote).foregroundStyle(.secondary)
        }
        LazyVGrid(columns:[GridItem(.adaptive(minimum:150),spacing:10)],spacing:10) {
            ForEach(list) {entry in
                // Some games have several IDs in one region. Only then do they matter.
                option(Text(region(entry.region)),(counts[entry.region] ?? 0)>1 ? entry.id : nil,on:!typing && target==entry.id) {target=entry.id;typing=false;sample=nil}
            }
            option(Text("Type an ID"),nil,on:typing) {typing=true;sample=nil}
        }
        if typing {
            TextField("Such as PPSA21881",text:$typed).font(.callout).textInputAutocapitalization(.characters).autocorrectionDisabled()
                .padding(.horizontal,16).frame(height:50).background(RoundedRectangle(cornerRadius:Corner.row).fill(look.soft)).onChange(of:typed) {_,_ in sure=false}
            if list.isEmpty {Text("No other region of this game is in the list. The ID is on the game's page in the PlayStation Store.").font(.footnote).foregroundStyle(.secondary)}
            if destination == game?.id {
                Text("Choose a different ID.").font(.footnote).foregroundStyle(Tone.orange)
            } else if let match, match != .matching {
                Text(match == .differentGame ? "This ID looks like another game." : "This ID is not in the list.").font(.footnote).foregroundStyle(Tone.orange)
                Toggle("I checked this ID", isOn: $sure).font(.subheadline).tint(look.accent)
            }
        }
    }
    // MARK: Who for
    private func suggestAccount() {
        guard !chosenAccount else{return}
        account=nil;manual=""
        if let owner=from {
            if let saved=model.accounts.accounts.first(where:{$0.accountID.lowercased()==owner}) {account=saved.id} else {manual=owner}
        } else {account=model.accounts.defaultID}
    }
    private var accountName:String {
        if let account,let saved=model.accounts.accounts.first(where:{$0.id==account}) {return model.name(of: saved, privacy: privacyMode)}
        if let owner=from,manual==owner {return privacyMode ? "The same user as now" : (game.map(saves) ?? []).first{picked.contains($0.id) && !$0.owner.isEmpty}?.owner ?? "The same user as now"}
        return "Another account"
    }
    @ViewBuilder private var accountPart:some View {
        label("Who Is It For?")
        Menu {
            if let owner=from,!model.accounts.accounts.contains(where:{$0.accountID.lowercased()==owner}) {
                Button("The same user as now") {account=nil;manual=owner;chosenAccount=true}
            }
            ForEach(model.accounts.accounts) {saved in Button(model.name(of: saved, privacy: privacyMode)) {account=saved.id;chosenAccount=true}}
            Button("Another account") {account=nil;manual="";chosenAccount=true}
        } label:{
            HStack {
                Text(verbatim:accountName).font(.callout.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1)
                Spacer(minLength:8)
                Image(systemName:"chevron.down").font(.system(size:12,weight:.semibold)).foregroundStyle(.secondary)
            }.padding(.horizontal,16).frame(minHeight:52).background(RoundedRectangle(cornerRadius:Corner.row).fill(look.soft)).contentShape(Rectangle())
        }.tint(.primary)
        if account==nil,from==nil || manual != from {
            PrivateField("16-character Account ID",text:accountDigits($manual)).textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(.horizontal,16).frame(minHeight:50).background(RoundedRectangle(cornerRadius:Corner.row).fill(look.soft))
        }
    }
    // MARK: Help
    private var samples:[SaveEntry] {
        guard GameID.isPS5(destination) else{return []}
        return model.gameEntries().first{$0.id==destination}?.entries.filter{$0.editable != nil} ?? []
    }
    @ViewBuilder private var helpPart:some View {
        Button {withAnimation(Motion.glide) {helping.toggle()}} label:{
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text("If the Game Does Not Load It").font(.callout.weight(.medium)).foregroundStyle(Color.primary)
                    Text("Try again with a small save from the new region").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength:8)
                Image(systemName:"chevron.right").font(.system(size:12,weight:.semibold)).foregroundStyle(.secondary).rotationEffect(.degrees(helping ? 90 : 0))
            }.frame(minHeight:52).contentShape(Rectangle())
        }.buttonStyle(.plain)
        if helping {
            Text("Some games only load saves with their own region's key. Make a save in the new game, import it from the PS5, decrypt it and pick it here. It is only used for its key.").font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            if samples.isEmpty {Text("There is no decrypted save from that region yet.").font(.footnote)}
            else {
                Menu {
                    Button("Without one") {sample=nil}
                    ForEach(samples) {entry in Button {sample=entry.id} label:{Text(verbatim:entry.title);Text(verbatim:model.when(entry.saved))}}
                } label:{
                    HStack {
                        Text(verbatim:samples.first{$0.id==sample}?.title ?? "Choose a save").font(.subheadline).foregroundStyle(Color.primary).lineLimit(1)
                        Spacer(minLength:8)
                        Image(systemName:"chevron.down").font(.system(size:12,weight:.semibold)).foregroundStyle(.secondary)
                    }.padding(.horizontal,16).frame(minHeight:48).background(RoundedRectangle(cornerRadius:Corner.row).fill(look.soft)).contentShape(Rectangle())
                }.tint(.primary)
            }
        }
    }
    private func go() {
        let ids=Array(copies),region=destination,who=accountID
        working=true;problem=""
        Task {
            defer{working=false}
            do {
                var key:Data?
                if let id=samples.first(where:{$0.id==sample})?.editable?.id,let url=model.resultFile(id) {
                    let found=try await Task.detached(priority:.userInitiated){try RegionChange.sample(url)}.value
                    guard found.game==region else{throw GarlicError.told("The save you picked for its key is not from that version of the game.")}
                    key=found.key
                }
                model.encrypt(ids,for:who,region:(region,key),start:true)
                onQueued()
            } catch {problem=error.localizedDescription}
        }
    }
    var body:some View {
        VStack(spacing:0) {
            WindowTitle(title:"Change Region",close:{dismiss()}) {EmptyView()}
            if let game {
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        label("Which Saves?")
                        VStack(alignment:.leading,spacing:4) {
                            head(game)
                            ForEach(saves(game)) {entry in saveRow(entry)}
                        }.padding(.horizontal,16).padding(.vertical,12).background(RoundedRectangle(cornerRadius:Corner.card).fill(look.soft.opacity(0.6)))
                        versionPart.padding(.top,4)
                        accountPart.padding(.top,4)
                        helpPart
                        Text("This creates a new save, and yours stays unchanged. It does not work for every game.").font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        if !problem.isEmpty {WindowNote(text:Text(verbatim:problem),look:look)}
                    }.padding(.horizontal,26).padding(.vertical,8)
                }
                let count=copies.count
                PillButton(title:count==1 ? "Change Region of 1 Save" : "Change Region of \(count) Saves",look:look,style:.filled,height:ButtonHeight.main,wide:true,action:go)
                    .disabled(!ready).padding(.horizontal,26).padding(.top,12).padding(.bottom,22)
            } else {
                ContentUnavailableView {Label("Decrypt a save first",systemImage:"lock")} description:{Text("Only decrypted saves can move to another region.")}.frame(maxHeight:.infinity)
            }
        }
        .background(look.raised.ignoresSafeArea()).modifier(WindowSize(wide: true))
        .onAppear {if gameID.isEmpty,let first=games.first(where:{$0.id==start}) ?? games.first {choose(first)}}
        .onChange(of:picked) {_,_ in suggestAccount()}
        .task {await check.run();pickVersion()}
    }
}
