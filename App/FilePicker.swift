import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The system's window for picking something from the Files app. The app gets a copy,
/// so the file itself stays where and how it is.
struct FilePicker: UIViewControllerRepresentable {
    /// Nothing in it means that the window was closed.
    let picked: ([URL]) -> Void

    func makeCoordinator() -> Answer { Answer(picked) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let window = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
        // One at a time. Picking several got stuck on some system versions.
        window.allowsMultipleSelection = false
        window.delegate = context.coordinator
        return window
    }
    func updateUIViewController(_ window: UIDocumentPickerViewController, context: Context) {}

    final class Answer: NSObject, UIDocumentPickerDelegate {
        /// Used up after one answer. Some system versions give two.
        private var picked: (([URL]) -> Void)?
        init(_ picked: @escaping ([URL]) -> Void) { self.picked = picked }

        private func answer(_ files: [URL]) {
            picked?(files)
            picked = nil
        }
        func documentPicker(_ window: UIDocumentPickerViewController, didPickDocumentsAt files: [URL]) { answer(files) }
        func documentPickerWasCancelled(_ window: UIDocumentPickerViewController) { answer([]) }
    }
}
