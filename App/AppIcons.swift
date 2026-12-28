import SwiftUI
import UIKit

/// The icons of the app. The names are those of the icon sets in Assets.xcassets,
/// which also stand in project.yml and Scripts/VerifyAppIcons.py.
enum AppIcon:String,CaseIterable,Identifiable {
    case garlicClassic="GarlicClassic"
    case spicyGarlic="SpicyGarlic"
    case chillOnion="ChillOnion"
    case evilOnion="EvilOnion"
    case greenOnion="GreenOnion"
    case onion="OnionIcon"
    var id:String {rawValue}
    /// What iOS calls it. The default icon has no name.
    var alternate:String? {self == .garlicClassic ? nil : rawValue}
    var preview:String {"IconPreview-"+rawValue}
    var title:String {
        switch self {
        case .garlicClassic:return "Garlic Classic"
        case .spicyGarlic:return "Spicy Garlic"
        case .chillOnion:return "Chill Onion"
        case .evilOnion:return "Evil Onion"
        case .greenOnion:return "Green Onion"
        case .onion:return "Onion"
        }
    }
}
/// Which icon the app has. The system is asked once, when the app opens: it answers on the
/// main thread, and not at all while its own message about a new icon is still open.
@MainActor final class AppIconStore:ObservableObject {
    static let shared=AppIconStore()
    @Published private(set) var icon=AppIcon.garlicClassic
    private var read=false
    private init() {}
    /// Goes back to the default when the chosen icon came with an older version and is gone.
    /// iOS only changes the icon of an app that is active, so call it then.
    func start() {
        let app=UIApplication.shared
        guard !read,app.applicationState == .active else{return}
        read=true
        guard let name=app.alternateIconName else{return}
        if let known=AppIcon(rawValue:name) {icon=known} else {app.setAlternateIconName(nil) {_ in}}
    }
    func change(to next:AppIcon)async throws {
        try await UIApplication.shared.setAlternateIconName(next.alternate)
        icon=next
    }
}
@MainActor struct AppIconPage:View {
    let look:PadLook
    @ObservedObject private var store=AppIconStore.shared
    @State private var changing=false
    @State private var problem:String?
    @State private var width:CGFloat=700
    private var columns:[GridItem] {Array(repeating:GridItem(.flexible(),spacing:12,alignment:.top),count:width<400 ? 2 : 3)}
    private func choose(_ icon:AppIcon) {
        guard icon != store.icon,!changing else{return}
        guard UIApplication.shared.supportsAlternateIcons else{problem="This copy of the app can't change its icon.";return}
        changing=true;problem=nil
        Task {
            do {try await store.change(to:icon)} catch {problem="The icon wasn't changed. "+error.localizedDescription}
            changing=false
        }
    }
    private func tile(_ icon:AppIcon)->some View {
        let on=icon==store.icon
        return Button {choose(icon)} label:{
            VStack(spacing:12) {
                Image(icon.preview).resizable().interpolation(.high).scaledToFit().frame(width:92,height:92)
                    .clipShape(RoundedRectangle(cornerRadius:Corner.card,style:.continuous)).padding(5)
                    .overlay {if on {RoundedRectangle(cornerRadius:Corner.card,style:.continuous).strokeBorder(look.accent,lineWidth:2.5)}}
                Text(verbatim:icon.title).font(.subheadline).foregroundStyle(on ? Color.primary : Color.secondary).multilineTextAlignment(.center)
            }.padding(.vertical,16).frame(maxWidth:.infinity).contentShape(RoundedRectangle(cornerRadius:Corner.card))
        }.buttonStyle(.plain).hoverEffect(.highlight)
            .accessibilityLabel(Text(verbatim:icon.title)).accessibilityAddTraits(on ? .isSelected : [])
    }
    var body:some View {
        SettingsColumn(title:"App Icon",look:look) {
            SettingCard(look:look) {
                LazyVGrid(columns:columns,spacing:4) {ForEach(AppIcon.allCases) {icon in tile(icon)}}
                    .padding(.horizontal,12).padding(.vertical,8)
                    .onGeometryChange(for:CGFloat.self) {space in space.size.width} action:{value in width=value}
            }
            if let problem {Text(verbatim:problem).font(.subheadline).foregroundStyle(Tone.red)}
            Text("Artwork from GarlicTransfer by earthonion, licensed under GPL-3.0. The five characters were added by SkillerCMP.")
                .font(.footnote).foregroundStyle(.secondary).padding(.horizontal,4)
        }
        .onAppear {store.start()}
    }
}
