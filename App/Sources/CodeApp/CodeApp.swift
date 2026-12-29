import CodeKit
import ComponentKit
import SwiftUI
import UpdateKit
import VaultKit
import VaultUI

/// Code: a folder-based code editor. Each window shows one project folder;
/// a window without one shows the Welcome screen.
public struct CodeApp: App {
  #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  #endif

  /// Updates from GitHub Releases (Code.zip): checked daily once the user turns on automatic
  /// checks (never before), installed in place with a relaunch.
  private let updater = AppUpdater(github: "v57/Code", assetName: "Code.zip")

  public init() {
    updater.start()
    if ScreenshotDemo.isOn { ScreenshotDemo.prepare() }
    // A folder's own code runs only once it's trusted (before any window opens one).
    CodeFolderTrust.install()
    // The shared projects get their app icons, for this app's lists and the other v57 apps': every account's
    // (a window looks again at the account it shows, so one made later gets them too).
    if !ScreenshotDemo.isOn {
      // The devices and their projects sync on their own, whichever v57 apps this Mac runs.
      Vault.shared.startSync()
      VaultInterface.follow()
      let vaults = Vaults.shared
      for account in vaults.allAccounts {
        if let vault = vaults.vault(for: account) { ProjectAccounts.findIcons(in: vault) }
      }
    }
  }

  public var body: some Scene {
    WindowGroup(id: WorkspaceWindow.id, for: URL.self) { $root in
      WorkspaceWindow(root: $root)
        // Screenshots show every row the window has room for, never one still on its way.
        .kitLazyLoading(!ScreenshotDemo.isOn)
        .vaultHostKeyRequests()
        .kitToasts()
        .componentKit()
    }
    .defaultSize(width: 1200, height: 800)
    .commands {
      CodeCommands()
      UpdaterCommands(updater: updater)
    }

    // A document opened in a window of its own (Open in New Window). This group and the two below take no
    // commands of their own: a WindowGroup brings SwiftUI's File ▸ Close group, which replaced CodeCommands' Save
    // group (Save, Close Tab…), so ⌘S beeped and nothing saved or formatted.
    WindowGroup(id: DetachedEditorWindow.id, for: UUID.self) { $documentID in
      if let documentID { DetachedEditorWindow(documentID: documentID).componentKit() }
    }
    .defaultSize(width: 720, height: 560)
    .windowToolbarStyle(.unifiedCompact)
    .commandsRemoved()

    // A project's console in a window of its own (the console's Open in Window).
    WindowGroup(id: PreviewWindow.id, for: URL.self) { $root in
      if let root { PreviewWindow(root: root).componentKit() }
    }
    .defaultSize(width: 340, height: 720)
    .windowResizability(.contentMinSize)
    .commandsRemoved()
    WindowGroup(id: ConsoleWindow.id, for: URL.self) { $root in
      if let root { ConsoleWindow(root: root).componentKit() }
    }
    .defaultSize(width: 720, height: 480)
    .windowToolbarStyle(.unifiedCompact)
    .commandsRemoved()

    Settings {
      SettingsView()
        .componentKit()
    }
    .windowStyle(.hiddenTitleBar)
  }
}
