import SwiftUI
import GarlicCore

/// The colours of cards that are shared by several pages.
struct LibraryStyle {
    let accent: Color
    let button: Color
    let surface: Color?
    let background: Color?
    let covers: Bool
}

/// What the pages can ask the app to do with saves.
struct LibraryActions {
    let download: () -> Void
    let encrypt: (Set<UUID>, Bool) -> Void
    let resign: (Set<UUID>) -> Void
}
