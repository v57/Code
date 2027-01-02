import CodeKit
import ComponentKit
import SwiftUI

extension View {
  /// The editor's status bar, the kit's card under the editor at its trailing side, as wide as what it shows: a failed
  /// save or file operation, indexing and the language server's work lead (in the live icon), the caret position
  /// trails and opens Go to Line. With nothing to show there is no card.
  func codeStatusBar() -> some View {
    modifier(CodeStatusBar())
  }
}

private struct CodeStatusBar: ViewModifier {
  @Environment(Workspace.self) private var workspace
  @Environment(WindowModel.self) private var model

  func body(content: Content) -> some View {
    content.kitStatusBar(isPresented: hasContent, systemImage: icon.systemImage, hue: icon.hue, status: icon.status) {
      leading
        .padding(.trailing, 4)
      if let document = workspace.selectedDocument, document.isSaving {
        Text("Formatting…")
      }
      if waitsForTrust {
        // Security audit H1: the language's own server starts once the folder is trusted, here or by the first build.
        Button("Trust Folder…", systemImage: "lock.shield") { model.askForTrust() }
          .buttonStyle(.kitPlain)
          .kitHelp("This folder’s own language server and formatters start once you build it or trust it. Until then Code’s own answer.")
          // The bar is one accessibility element: its action reaches the question too.
          .accessibilityAction(named: Text("Trust Folder…")) { model.askForTrust() }
      }
      if let document = workspace.selectedDocument, document.content == .text {
        Button(position) { model.isGoToLinePresented = true }
          .buttonStyle(.kitPlain)
          .kitHelp("Go to Line", shortcut: "⌘L")
      }
    }
  }

  /// A message, work going on, or a text document's caret.
  private var hasContent: Bool {
    icon.systemImage != nil || workspace.selectedDocument?.content == .text
  }

  /// The shown file would get more from a trusted folder.
  private var waitsForTrust: Bool {
    guard let document = workspace.selectedDocument, document.content == .text else { return false }
    return model.services.languageServers.waitsForTrust(document.url)
  }

  /// What the status bar's message is about; no icon while there is none.
  private var icon: (systemImage: String?, hue: Hue, status: WorkStatus) {
    if model.services.statusMessage != nil { return ("info", .accent, .idle) }
    if workspace.statusMessage != nil { return ("exclamationmark.triangle", .orange, .idle) }
    if case .failed? = workspace.selectedDocument?.saveState { return ("square.and.arrow.down", .red, .failed) }
    if model.services.languageServers.activity != nil { return ("curlybraces", .accent, .working) }
    if workspace.index.isIndexing { return ("doc.text.magnifyingglass", .accent, .working) }
    return (nil, .accent, .idle)
  }

  @ViewBuilder private var leading: some View {
    if let message = model.services.statusMessage {
      Text(message)
    } else if let message = workspace.statusMessage {
      Text(message)
        .foregroundStyle(Hue.orange.text)
        .onTapGesture { workspace.statusMessage = nil }
    } else if let document = workspace.selectedDocument, case .failed(let message) = document.saveState {
      Text("Couldn’t save: \(message)")
        .foregroundStyle(Hue.red.text)
    } else if let activity = model.services.languageServers.activity {
      Text(activity).truncationMode(.middle).kitHelp(activity)
    } else if workspace.index.isIndexing {
      Text("Indexing…")
    }
  }

  private var position: String {
    let selection = model.selection
    let line = selection.line
    let column = selection.column
    let place = String(localized: "Line: \(line)  Col: \(column)")
    guard selection.length > 0 else { return place }
    // Each count is its own phrase, so each takes its language's plural.
    var counts = String(localized: "\(selection.length) characters")
    if selection.lineCount > 1 { counts += ", " + String(localized: "\(selection.lineCount) lines") }
    return place + "  (" + counts + ")"
  }
}
