import SwiftUI
import UIKit

/// Where a pull is. Separate from the page, so that only the words above the saves are drawn again while a finger moves.
@MainActor final class PullStore: ObservableObject {
    enum Stage: Equatable { case idle, pull, saves, covers, working, done(String) }

    @Published private(set) var stage = Stage.idle
    /// How far the page is pulled down.
    @Published private(set) var gap: CGFloat = 0
    /// How far the page is scrolled, and where it has to go back to when it opens.
    private(set) var offset: CGFloat = 0
    var back: CGFloat?
    /// Whether a longer pull gets the cover art, too.
    var hasCovers = true
    var refresh: ((_ covers: Bool) async -> String?)?
    /// The room the words keep while the app looks again.
    static let room: CGFloat = 76
    private static let first: CGFloat = 64, second: CGFloat = 128
    private var busy = false

    var isOpen: Bool { stage == .working || { if case .done = stage { return true } else { return false } }() }

    func moved(_ distance: CGFloat, touching: Bool) {
        offset = max(0, -distance)
        if touching { back = nil }
        let distance = max(0, distance)
        if abs(distance - gap) >= 0.5 { gap = distance }
        guard !busy else { return }
        let next: Stage = !touching || distance < 6 ? .idle : distance < Self.first ? .pull : distance < Self.second || !hasCovers ? .saves : .covers
        if next != stage { stage = next }
    }

    func released() {
        guard !busy, stage == .saves || stage == .covers else { return }
        let covers = stage == .covers
        busy = true
        withAnimation(.snappy) { stage = .working }
        Task {
            if let words = await refresh?(covers) {
                stage = .done(words)
                try? await Task.sleep(nanoseconds: 1_600_000_000)
            }
            withAnimation(.snappy) { stage = .idle }
            busy = false
        }
    }
}

/// Follows the scroll view it is in. iPadOS 17 does not tell a page how far it is pulled.
private struct PullWatcher: UIViewRepresentable {
    let store: PullStore

    final class Watcher: UIView {
        weak var store: PullStore?
        private weak var scroll: UIScrollView?
        private var watch: [NSKeyValueObservation] = []

        override func didMoveToWindow() {
            super.didMoveToWindow()
            watch = []
            scroll?.panGestureRecognizer.removeTarget(self, action: nil)
            var above = superview
            while let view = above, !(view is UIScrollView) { above = view.superview }
            guard window != nil, let found = above as? UIScrollView else { return scroll = nil }
            scroll = found
            // Also when everything fits on the screen.
            found.alwaysBounceVertical = true
            found.panGestureRecognizer.addTarget(self, action: #selector(panned))
            watch = [found.observe(\.contentOffset) { [weak self] scroll, _ in MainActor.assumeIsolated { self?.look(scroll) } },
                     found.observe(\.contentSize, options: .initial) { [weak self] scroll, _ in MainActor.assumeIsolated { self?.goBack(scroll) } }]
        }
        /// As soon as the page is long enough again, before anybody sees it.
        private func goBack(_ scroll: UIScrollView) {
            guard let back = store?.back, back > 0, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom >= back - 1 else { return }
            store?.back = nil
            scroll.contentOffset.y = back - scroll.adjustedContentInset.top
        }
        private func look(_ scroll: UIScrollView) { store?.moved(-(scroll.contentOffset.y + scroll.adjustedContentInset.top), touching: scroll.isTracking) }
        @objc private func panned(_ pan: UIPanGestureRecognizer) { if pan.state == .ended { store?.released() } }
    }

    func makeUIView(context: Context) -> Watcher {
        let view = Watcher()
        view.isUserInteractionEnabled = false
        view.store = store
        return view
    }
    func updateUIView(_ view: Watcher, context: Context) { view.store = store }
}

/// The first thing in a list that can be pulled: nothing to see, but it keeps the page a
/// little lower while the app looks again.
struct PullRoom: View {
    @ObservedObject var store: PullStore
    var body: some View { Color.clear.frame(height: store.isOpen ? PullStore.room : 0).background { PullWatcher(store: store) } }
}

/// What a pull does, in the gap it opens.
struct PullWords: View {
    @ObservedObject var store: PullStore
    let look: PadLook

    private var words: (symbol: String, title: String, detail: String?) {
        switch store.stage {
        case .idle, .pull: return ("arrow.down", "Pull to refresh", nil)
        case .saves: return ("arrow.clockwise", "Release to refresh", store.hasCovers ? "Keep pulling to refresh cover art" : nil)
        case .covers: return ("photo", "Release to refresh cover art", "Refreshes your saves too")
        case .working: return ("", "Refreshing…", nil)
        case .done(let words): return ("checkmark", words, nil)
        }
    }
    var body: some View {
        let words = words, ready = store.stage == .saves || store.stage == .covers, height = max(store.gap, store.isOpen ? PullStore.room : 0)
        VStack(spacing: 5) {
            Group {
                if store.stage == .working { ProgressView().controlSize(.small) } else { Image(systemName: words.symbol).font(.system(size: 14, weight: .medium)) }
            }.frame(width: 30, height: 30).background { if ready { Circle().fill(look.soft) } }.foregroundStyle(ready ? Color.primary : Color.secondary)
            Text(verbatim: words.title).font(.subheadline).foregroundStyle(ready ? Color.primary : Color.secondary)
            if let detail = words.detail { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }
        }
        .lineLimit(1).frame(maxWidth: .infinity).frame(height: height).clipped()
        .opacity(store.stage == .idle ? 0 : 1).allowsHitTesting(false)
        .sensoryFeedback(.selection, trigger: store.stage) { _, now in now == .saves || now == .covers }
        .accessibilityElement(children: .combine).accessibilityHidden(store.stage == .idle)
    }
}
