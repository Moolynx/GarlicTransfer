import SwiftUI
import GarlicCore

/// What is running, what is done and what was written down about it.
struct PadActivityPage:View {
    @AppStorage("privacyMode") private var privacyMode=false
    @AppStorage("activityClearedAt") private var clearedAt=0.0
    @ObservedObject var model:Model
    @ObservedObject var progress:WorkProgressStore
    @ObservedObject var library:SaveLibraryStore
    let look:PadLook
    let style:LibraryStyle
    let actions:PadActions
    enum LogKind:CaseIterable {case all,problems,console}
    @State private var kind:LogKind = .all
    @State private var question:DeleteQuestion?
    @State private var showLog=false
    @State private var width:CGFloat=1000
    private var wide:Bool {width>=820}

    private struct Done:Identifiable {
        let id:String
        let gameID:String
        let title:String
        let problem:String?
        let text:String
        let date:Date
        let bytes:Int64
        var item:UUID?
    }
    // MARK: Now
    /// Failed, or nobody knows what became of it. Somebody has to decide.
    private func troubled(_ item:WorkItem)->Bool {[.failed,.lost].contains(item.state) || (item.state == .sending && !model.busy)}
    private var waiting:[WorkItem] {model.items.filter{!$0.isDone && !troubled($0)}}
    private func facts(_ item:WorkItem)->(title:String,game:String) {
        let root=model.rootSave(item.id)
        if let save=model.librarySaves().first(where:{$0.root==root}) {return (model.title(of:save),save.gameID)}
        let name=item.slot
        return (privacyMode ? "Save" : SaveInfo.tidy(name),"imported")
    }
    private func verb(_ item:WorkItem,running:Bool)->String {
        switch item.operation {
        case .decrypt:return (running ? "Decrypting" : "Waiting to decrypt")
        case .encrypt:return (running ? "Encrypting" : "Waiting to encrypt")
        case .resign:return (running ? "Re-signing" : "Waiting to re-sign")
        }
    }
    private func cover(_ game:String)->some View {
        CoverPicture(titleID:game,accent:look.accent,enabled:look.covers,width:36,height:45,corner:6,picture:library.pictures[game])
    }
    private func section(_ title:LocalizedStringKey,@ViewBuilder _ end:()->some View)->some View {
        HStack {
            Text(title).font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer(minLength:8)
            end()
        }.frame(minHeight:44)
    }
    private var line:some View {Rectangle().fill(look.line).frame(height:1)}
    private func nowRow(_ item:WorkItem)->some View {
        let running=model.busy && model.running==item.operation && progress.step(item.leader ?? item.id) != nil
        let facts=facts(item),share=progress.step(item.leader ?? item.id)?.jobShare ?? 0
        return HStack(spacing:14) {
            cover(facts.game)
            VStack(alignment:.leading,spacing:5) {
                Text(verbatim:running ? verb(item,running:true)+" "+facts.title : facts.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if running {
                    Text(verbatim:progress.display?.detail ?? "").font(.footnote).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    ProgressView(value:min(1,max(0,share))).tint(look.accent).padding(.top,3)
                } else {Text(verbatim:verb(item,running:false)).font(.footnote).foregroundStyle(.secondary)}
            }
            Spacer(minLength:8)
            if running {
                PillButton(title:"Show",look:look,style:.plain,action:actions.showWork).padding(.trailing,8)
                PillButton(title:"Pause",look:look,style:.plain) {model.pause()}
            }
            else if model.canTakeOut(item) {
                IconButton(symbol:"xmark",name:"Take out of the line") {Task {await model.takeOut([item.id])}}.padding(.trailing,-12)
            }
        }.padding(.vertical,8).frame(minHeight:66)
    }
    /// The PS5's own line. Its window has the rest.
    @ViewBuilder private var transfer:some View {
        if let bar=model.transferBar {
            HStack(spacing:14) {
                Image(systemName:model.uploading ? "arrow.up.to.line" : "arrow.down.to.line").font(.system(size:17)).foregroundStyle(.secondary).frame(width:36,height:45)
                VStack(alignment:.leading,spacing:5) {
                    Text(verbatim:bar.title).font(.callout.weight(.medium))
                    Text(verbatim:bar.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength:8)
                PillButton(title:"Show",look:look,style:.plain,action:actions.showTransfer)
            }.padding(.vertical,8)
        }
    }
    // MARK: Finished
    private var finished:[Done] {
        let cleared=Date(timeIntervalSince1970:clearedAt),saves=model.librarySaves()
        let known=Dictionary(saves.map{($0.id,$0)},uniquingKeysWith:{first,_ in first})
        var list:[Done]=[]
        for item in model.items where troubled(item) {
            let facts=facts(item)
            let what:String
            switch item.operation {
            case .decrypt:what="Couldn't decrypt."
            case .encrypt:what="Couldn't encrypt."
            case .resign:what="Couldn't re-sign."
            }
            list.append(Done(id:"failed-"+item.id.uuidString,gameID:facts.game,title:facts.title,problem:what,text:model.shown(item.trouble ?? model.words(for:item)+".",privacy:privacyMode),
                             date:.distantFuture,bytes:0,item:item.id))
        }
        for item in model.items where item.isDone {
            guard let date=item.finished,date>cleared,let save=known[item.id] else{continue}
            let text:String
            switch item.operation {
            case .decrypt:text="Decrypted \(model.when(date,inside:true))"
            case .encrypt:text="Encrypted \(model.when(date,inside:true))"
            case .resign:text="Re-signed \(model.when(date,inside:true))"
            }
            list.append(Done(id:item.id.uuidString,gameID:save.gameID,title:model.title(of:save),problem:nil,text:text,date:date,bytes:save.bytes))
        }
        for save in saves {
            guard let date=library.uploaded(save.id),date>cleared else{continue}
            list.append(Done(id:"sent-"+save.id.uuidString,gameID:save.gameID,title:model.title(of:save),problem:nil,text:"Sent to your PS5 \(model.when(date,inside:true))",date:date,bytes:save.bytes))
        }
        for (key,group) in Dictionary(grouping:saves.filter{$0.kind == .original && $0.date>cleared},by:{$0.session+$0.gameID}) {
            guard let first=group.first else{continue}
            let count=group.count
            list.append(Done(id:"got-"+key,gameID:first.gameID,title:first.game+", "+(count==1 ? "1 save" : "\(count) saves"),problem:nil,
                             text:"Arrived from your PS5 \(model.when(first.date,inside:true))",date:first.date,bytes:group.reduce(Int64(0)){$0+$1.bytes}))
        }
        return Array(list.sorted{$0.date==$1.date ? $0.id<$1.id : $0.date>$1.date}.prefix(80))
    }
    private func doneRow(_ done:Done)->some View {
        HStack(spacing:14) {
            cover(done.gameID)
            VStack(alignment:.leading,spacing:5) {
                Text(verbatim:done.title).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                if let problem=done.problem {
                    (Text(verbatim:problem+" ").foregroundStyle(Color.red)+Text(verbatim:done.text).foregroundStyle(Color.secondary)).font(.footnote).lineLimit(3)
                } else {Text(verbatim:done.text).font(.footnote).foregroundStyle(.secondary).lineLimit(1)}
            }
            Spacer(minLength:8)
            if let id=done.item,let item=model.items.first(where:{$0.id==id}) {
                if model.canSendAgain(item) {PillButton(title:item.state == .failed ? "Try Again" : "Send Again",look:look,style:.plain) {model.sendAgain(id)}}
                if model.canTakeOut(item) {
                    IconButton(symbol:"xmark",name:"Dismiss") {Task {await model.takeOut([id])}}.padding(.trailing,-12)
                }
            } else if done.bytes>0 {Text(verbatim:model.size(done.bytes)).font(.footnote).foregroundStyle(.secondary).monospacedDigit()}
        }.padding(.vertical,8).frame(minHeight:62)
    }
    private var work:some View {
        let waiting=waiting,finished=finished,moving=model.transferring
        let next=waiting.first.flatMap{model.busy ? nil : $0.operation}
        return ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                Button {actions.go(.games)} label:{
                    HStack(spacing:7) {
                        Image(systemName:"chevron.left").font(.system(size:15,weight:.medium));Text("Games").font(.callout)
                    }.foregroundStyle(.secondary).frame(minHeight:44).contentShape(Rectangle())
                }.buttonStyle(.plain).hoverEffect(.highlight).keyboardShortcut("[",modifiers:.command)
                HStack {
                    Text("Activity").font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer(minLength:8)
                    if !wide {PillButton(title:"Log",look:look,style:.plain) {showLog=true}}
                }.padding(.bottom,10)
                if model.problem != nil && !model.busy {
                    ProblemCard(model:model,style:style,quiet:true)
                        .padding(16).background(RoundedRectangle(cornerRadius:16).fill(look.raised)).padding(.bottom,10)
                }
                section("Now") {
                    if let next {PillButton(title:"Start",look:look,style:.plain) {model.start(next)}.disabled(!model.signedIn)}
                }
                line
                if moving {transfer;line}
                ForEach(waiting) {item in nowRow(item);line}
                if waiting.isEmpty && !moving {
                    Text(LocalizedStringKey(model.busy ? "Working on it" : "Nothing is running.")).font(.subheadline).foregroundStyle(.secondary).frame(minHeight:56)
                    line
                }
                section("Finished") {
                    if finished.contains(where:{$0.problem==nil}) {PillButton(title:"Clear",look:look,style:.plain) {clearedAt=Date().timeIntervalSince1970}.foregroundStyle(.secondary)}
                }.padding(.top,18)
                line
                ForEach(finished) {done in doneRow(done);line}
                if finished.isEmpty {Text("Finished work shows up here.").font(.subheadline).foregroundStyle(.secondary).frame(minHeight:56)}
            }.padding(.horizontal,wide ? 40 : 20).padding(.top,14).padding(.bottom,30)
        }
    }
    // MARK: Log
    private static let console:Set<String>=["PS5"]
    private func isProblem(_ line:LogLine)->Bool {
        line.words.range(of:#"\b(fail|failed|failure|error|could not|cannot|couldn't|unable|refused|timed out|stopped|expired|unavailable|HTTP [45]\d\d)\b"#,options:[.regularExpression,.caseInsensitive]) != nil
    }
    private var logLines:[LogLine] {
        let all=model.logLines.reversed()
        switch kind {
        case .all:return Array(all.prefix(500))
        case .problems:return Array(all.filter(isProblem).prefix(500))
        case .console:return Array(all.filter{Self.console.contains($0.topic)}.prefix(500))
        }
    }
    private func stamp(_ date:Date)->String {
        Calendar.current.isDateInToday(date) ? date.formatted(date:.omitted,time:.shortened) : date.formatted(.dateTime.day().month(.abbreviated))
    }
    private func words(_ line:LogLine)->String {
        line.words
    }
    private func tab(_ value:LogKind,_ name:LocalizedStringKey)->some View {
        Button {kind=value} label:{
            Text(name).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(kind==value ? Color.primary : Color.secondary)
                .frame(maxWidth:.infinity,minHeight:34).background {if kind==value {RoundedRectangle(cornerRadius:9).fill(look.soft)}}.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(kind==value ? .isSelected : [])
    }
    private func share() {
        do {
            SaveExportFiles.removeOld()
            let folder=try SaveExportFiles.makeFolder(),file=folder.appendingPathComponent("GarlicTransfer Log.txt")
            try model.logText.write(to:file,atomically:true,encoding:.utf8)
            showLog=false
            model.saveExport=SaveExportRequest(file:file,folder:folder)
        } catch {model.fileNotice=FileNotice(title:"Export failed",message:error.localizedDescription)}
    }
    private func askToClear() {
        showLog=false
        question=DeleteQuestion(title:"Clear the log?",message:"Your saves and the Finished list stay.",answers:[
            .init(title:"Clear Log",detail:"What the app wrote down is gone for good",final:true) {model.clearLog()}])
    }
    private var log:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:18) {
                Text("Log").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength:0)
                PillButton(title:"Clear Log",look:look,style:.plain,action:askToClear).disabled(model.logLines.isEmpty)
                PillButton(title:"Share",look:look,style:.plain,action:share).disabled(model.logLines.isEmpty)
            }.padding(.bottom,10)
            HStack(spacing:0) {tab(.all,"Everything");tab(.problems,"Problems");tab(.console,"PS5")}
                .padding(3).background(RoundedRectangle(cornerRadius:12).fill(look.soft.opacity(0.5))).padding(.bottom,12)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
                    ForEach(logLines) {line in
                        HStack(alignment:.firstTextBaseline,spacing:14) {
                            Text(verbatim:stamp(line.date)).foregroundStyle(.secondary).monospacedDigit().frame(width:66,alignment:.leading)
                            Text(verbatim:words(line)).foregroundStyle(isProblem(line) ? Color.red.opacity(0.9) : Color.primary.opacity(0.85)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                        }.font(.footnote)
                    }
                    if logLines.isEmpty {Text("Nothing here.").font(.subheadline).foregroundStyle(.secondary)}
                }.padding(.vertical,4).padding(.bottom,24)
            }
        }.padding(.horizontal,26).padding(.top,22)
    }
    var body:some View {
        HStack(spacing:0) {
            work.frame(maxWidth:.infinity)
            if wide {log.frame(width:min(470,width*0.4)).background(look.raised.ignoresSafeArea())}
        }
        .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
        .sheet(isPresented:$showLog) {log.background(look.raised.ignoresSafeArea())}
        .overlay {if let question {DeleteQuestionWindow(question:question,look:look) {self.question=nil}}}
        .task {await model.refreshNumbers()}
    }
}
