import CodeKit
import ComponentKit
import SwiftUI

/// With saving off (Settings ▸ Files ▸ Save automatically), the question before tabs close or the app quits with
/// edits not written yet: Save (formatted, as ⌘S), Don't Save, or Cancel. Answered once, whichever way it closes.
@MainActor final class UnsavedChangesQuestion: Identifiable {
  enum Answer { case save, discard, cancel }

  let id = UUID()
  let documents: [TextDocument]
  let isQuitting: Bool
  /// Runs after the documents were saved or their changes dropped.
  private let proceed: () -> Void
  /// Runs on Cancel.
  private let cancel: () -> Void
  private var isAnswered = false

  init(documents: [TextDocument], isQuitting: Bool, proceed: @escaping () -> Void, cancel: @escaping () -> Void = {}) {
    self.documents = documents
    self.isQuitting = isQuitting
    self.proceed = proceed
    self.cancel = cancel
  }

  func answer(_ answer: Answer) {
    guard !isAnswered else { return }
    isAnswered = true
    switch answer {
    case .save:
      let documents = documents
      let proceed = proceed
      Task {
        for document in documents { await document.saveNow() }
        proceed()
      }
    case .discard:
      for document in documents { document.discardChanges() }
      proceed()
    case .cancel:
      cancel()
    }
  }

  var title: String {
    if documents.count == 1, let document = documents.first {
      return String(localized: "Save changes to “\(document.name)”?")
    }
    return String(localized: "Save changes to \(documents.count) files?")
  }

  var message: String {
    let names = documents.map(\.name).formatted(.list(type: .and))
    if isQuitting {
      return documents.count == 1
        ? String(localized: "Code is quitting. Its changes are lost if you don’t save them.")
        : String(localized: "Code is quitting. Changes to \(names) are lost if you don’t save them.")
    }
    return documents.count == 1
      ? String(localized: "Your changes are lost if you don’t save them.")
      : String(localized: "Changes to \(names) are lost if you don’t save them.")
  }
}

extension WindowModel {
  /// Closes tabs with `close`; with saving off, asks first about the ones with unsaved changes.
  func closeTabs(_ documents: [TextDocument], close: @escaping () -> Void) {
    let unsaved = documents.filter(\.hasUnsavedChanges)
    guard workspace.autoSave == .off, !unsaved.isEmpty else {
      close()
      return
    }
    unsavedQuestion = UnsavedChangesQuestion(documents: unsaved, isQuitting: false, proceed: close)
  }

  func closeTab(_ document: TextDocument) {
    closeTabs([document]) { [workspace] in workspace.close(document) }
  }

  func closeOtherTabs(_ document: TextDocument) {
    closeTabs(workspace.tabs.filter { $0.id != document.id }) { [workspace] in workspace.closeOthers(document) }
  }

  func closeAllTabs() {
    closeTabs(workspace.tabs) { [workspace] in workspace.closeAll() }
  }

  /// The window is about to close (its close button, File ▸ Close Window): with saving off and edits not written,
  /// asks and returns true; `close` closes it after Save or Don't Save.
  func asksBeforeClosingWindow(_ close: @escaping () -> Void) -> Bool {
    let unsaved = workspace.unsavedDocuments
    guard workspace.autoSave == .off, !unsaved.isEmpty else { return false }
    unsavedQuestion = UnsavedChangesQuestion(documents: unsaved, isQuitting: false, proceed: close)
    return true
  }
}

extension View {
  /// Shows the window's question about unsaved changes, also before the window closes.
  func unsavedChangesQuestion(model: WindowModel) -> some View {
    let question = model.unsavedQuestion
    return kitWindowShouldClose { [weak model] close in model?.asksBeforeClosingWindow(close) ?? false }
      .kitConfirmation(
        question?.title ?? "",
        isPresented: Binding(
          get: { model.unsavedQuestion != nil },
          set: { isPresented in
            guard !isPresented, let question = model.unsavedQuestion else { return }
            model.unsavedQuestion = nil
            question.answer(.cancel)
          }),
        message: question?.message, systemImage: "square.and.arrow.down", hue: .blue,
        buttons: [
          KitConfirmationButton("Don’t Save", role: .destructive) { question?.answer(.discard) },
          KitConfirmationButton(question?.isQuitting == true ? "Save and Quit" : "Save", isDefault: true) {
            question?.answer(.save)
          },
        ])
  }

  /// Saves the window's documents as Settings say when it loses the focus to another window or app.
  func savesWhenWindowLosesFocus(_ workspace: Workspace?) -> some View {
    modifier(WindowFocusSave(workspace: workspace))
  }
}

private struct WindowFocusSave: ViewModifier {
  let workspace: Workspace?
  #if os(macOS)
    @Environment(\.controlActiveState) private var activeState
  #endif

  func body(content: Content) -> some View {
    #if os(macOS)
      content.onChange(of: activeState) { old, new in
        if old == .key, new != .key { workspace?.windowLostFocus() }
      }
    #else
      content
    #endif
  }
}
