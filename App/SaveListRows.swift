import SwiftUI
import GarlicCore

/// Shared pieces for the compact save lists.
struct SaveTickButton:View {
    let state:SaveTicks.State
    let name:String
    let tint:Color
    let action:()->Void
    private var symbol:String {
        switch state {
        case .unavailable,.off:return "square"
        case .partial:return "minus.square.fill"
        case .on:return "checkmark.square.fill"
        }
    }
    private var color:Color {
        switch state {
        case .unavailable:return Color.secondary.opacity(0.4)
        case .off:return Color.secondary
        case .partial,.on:return tint
        }
    }
    private var value:LocalizedStringKey {
        switch state {
        case .unavailable:return "Unavailable"
        case .off:return "Not selected"
        case .partial:return "Partly selected"
        case .on:return "Selected"
        }
    }
    var body:some View {
        Button(action:action) {
            Image(systemName:symbol).font(.title3).foregroundStyle(color)
                .frame(width:32,height:28).contentShape(Rectangle().inset(by:-8))
        }
        .buttonStyle(.borderless)
        .disabled(state == .unavailable)
        .accessibilityLabel(Text(verbatim:name))
        .accessibilityValue(Text(value))
    }
}


