import CodeKit
import ComponentKit
import SwiftUI
import VaultKit

/// Folder trust (security audit H1, H2, L10): CodeFolders' `FolderTrust`, kept in Code's keychain item on this Mac.
/// Until a folder is trusted, only Code's own language server and formatter run, and nothing reads the project through
/// xcodebuild. Its first build, test or run trusts it.
nonisolated enum CodeFolderTrust {
  static let keychain = VaultKeychain(service: "dev.v57.code.trust")
  static let account = "folders"

  /// Makes trust apply in this process. The screenshot demo's folders are Code's own, and trusted.
  @MainActor static func install() {
    #if DEBUG
      // -CodeTrustInMemory YES: asks as on a new Mac and keeps the answers out of the keychain. With
      // --screenshot-demo, whose vault and secrets are its own too, this tests the question on no real data.
      if UserDefaults.standard.bool(forKey: "CodeTrustInMemory") { return FolderTrust.use(.memory()) }
    #endif
    guard !ScreenshotDemo.isOn else { return }
    let keychain = keychain
    let options = VaultKeychain.Options(synchronizable: false, label: "Code: trusted folders")
    FolderTrust.use(FolderTrust.Store(
      load: {
        guard let data = (try? keychain.read(account, options: options)) ?? nil,
          let paths = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(paths)
      },
      save: { paths in
        guard let data = try? JSONEncoder().encode(paths.sorted()) else { return }
        try? keychain.write(data, account: account, options: options)
      }))
  }
}

/// The trust question, asked before the first thing that runs the project's code: never for opening a folder, and never
/// for a clone from GitHub, GitLab or Bitbucket (`FolderTrust.asksFirst`).
struct FolderTrustRequest {
  /// The project it's about when no window shows it (the Projects list's menu); else this window's.
  var target: WindowModel?
  /// What waits for the answer; none when the status bar asks.
  var actions: [@MainActor (WindowModel) -> Void] = []

  /// Trusts the folder, then does what waited.
  @MainActor func allow(in model: WindowModel) {
    let model = target ?? model
    model.services.trustFolder()
    for action in actions { action(model) }
  }
}

extension WindowModel {
  /// Trusts the project's folder, then does `action`; asks first unless it's a clone from a known site. Without a window of its own, the window whose Projects
  /// list started it asks.
  func trust(then action: (@MainActor (WindowModel) -> Void)? = nil) {
    guard FolderTrust.asksFirst(workspace.root) else {
      services.trustFolder()
      action?(self)
      return
    }
    let host = keepsRunsInBackground || isInBackground ? sheetHost ?? self : self
    let target = host === self ? nil : self
    var request = FolderTrustRequest(target: target)
    // Several actions picked while the project loaded share one question.
    if let asked = host.trustRequest, asked.target === target { request = asked }
    if let action { request.actions.append(action) }
    host.trustRequest = request
  }
}

extension View {
  /// Asks whether to trust the folder, when something needs it (`WindowModel.trust`).
  func folderTrustPrompt(_ model: WindowModel) -> some View {
    modifier(FolderTrustPrompt(model: model))
  }
}

private struct FolderTrustPrompt: ViewModifier {
  let model: WindowModel

  func body(content: Content) -> some View {
    // Read here, so the body follows it: the binding's getter alone isn't observed.
    let request = model.trustRequest
    let name = (request?.target ?? model).workspace.root.lastPathComponent
    content
      .kitConfirmation(
        "Trust “\(name)”?",
        isPresented: Binding(get: { request != nil }, set: { if !$0 { model.trustRequest = nil } }),
        message: "Building, testing or running it runs the project’s own code, which can do anything you can on this computer. Its language servers and formatters start too. Code asks once for a folder.",
        systemImage: "lock.shield", hue: .orange,
        buttons: [
          KitConfirmationButton(request?.actions.isEmpty == false ? "Trust and Continue" : "Trust Folder", isDefault: true) {
            request?.allow(in: model)
          }
        ])
  }
}
