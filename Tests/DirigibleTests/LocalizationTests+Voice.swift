import Foundation
import Testing

@testable import DirigibleApp

/// The first word of a step: a verb in the imperative.
private let stepVerbs: Set = [
    "Add", "Allow", "Answer", "Ask", "Check", "Choose", "Click", "Close", "Connect", "Copy", "Delete", "Download",
    "Drag",
    "Drop", "Edit", "Export", "Finalize", "Find", "Free", "Give", "Import", "Install", "Keep", "Locate", "Lower",
    "Move", "Open", "Paste", "Pick", "Place", "Play", "Press", "Put", "Quit", "Record", "Remove", "Rename", "Replace",
    "Restart",
    "Restore", "Run", "Save", "Scan", "Select", "Set", "Split", "Transcribe", "Try", "Turn", "Type", "Unarchive",
    "Undo", "Update", "Use", "Wait",
]

func isStep(_ sentence: Substring) -> Bool {
    let word = sentence.split(separator: " ").first.map { $0.trimmingCharacters(in: .punctuationCharacters) }
    return word.map(stepVerbs.contains) ?? false
}
