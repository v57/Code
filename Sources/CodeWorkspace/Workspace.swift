import CodeFolders
import CodeHighlighting
import Foundation
import Observation

/// An open project folder: its file tree, Quick Open index, open tabs, and the
/// file watcher that keeps them current.
///
/// Tabs follow VS Code and Zed: a single click opens a *preview* tab that the
/// next single click replaces; editing it, double-clicking the file, or
/// double-clicking the tab keeps it. Documents save as `autoSave` says; with it off, the app asks before closing a
/// tab with unsaved changes (`unsavedDocuments`).
@MainActor @Observable public final class Workspace {
  public let root: URL
  public let tree: FileTree
  public let index: FileIndex
  public private(set) var tabs: [TextDocument] = []
  public var selectedTabID: TextDocument.ID? {
    didSet {
      guard selectedTabID != oldValue else { return }
      // Leaving a tab saves it, as switching documents does in Markdown (unless saving waits for the window or ⌘S).
      tabs.first { $0.id == oldValue }?.autosave(.file)
      saveSession()
      if let document = selectedDocument { noteRecent(document.url) }
      // The document shown before, also when its tab just closed.
      let previous = shownDocument
      shownDocument = selectedDocument
      onSelectionChange?(previous)
    }
  }
  /// The files shown in this project, newest first (paths relative to the root, at most `recentFileLimit`): Open
  /// Quickly lists them before anything is typed. Kept per project in the defaults.
  public private(set) var recentFiles: [String] = []
  public static let recentFileLimit = 20
  /// When documents save without ⌘S, for every open document.
  public var autoSave: TextDocument.AutoSave = .afterDelay {
    didSet { for document in openDocuments { document.autoSave = autoSave } }
  }
  /// How long after typing pauses a document saves, with `autoSave` after a delay.
  public var autoSaveDelay: Duration = .seconds(1) {
    didSet { for document in openDocuments { document.saveDelay = autoSaveDelay } }
  }
  /// The tab a single click replaces; nil when every tab is kept.
  public private(set) var previewTabID: TextDocument.ID?
  /// A transient message for the status bar (a failed file operation).
  public var statusMessage: String?
  /// The packages the project depends on, from its manifests and
  /// lockfiles (the navigator's Package Dependencies).
  public private(set) var dependencies: [PackageDependency] = []
  /// Documents shown in their own window (Open in New Window) instead of a
  /// tab. They stay open (language servers, autosave, reloads from disk)
  /// and go back to the tabs with `reattach(_:)` when their window closes.
  public private(set) var detachedDocuments: [TextDocument] = []
  /// Called with documents whose tabs closed (language servers close them).
  @ObservationIgnored public var onCloseDocuments: (([TextDocument]) -> Void)?
  /// Called when `open(_:)` asks for a document that has its own window, so
  /// the app can bring that window to the front.
  @ObservationIgnored public var onOpenDetached: ((TextDocument) -> Void)?
  /// Called after another tab was selected, with the document that was
  /// (nil when none was; it may have just closed), for Go Back.
  @ObservationIgnored public var onSelectionChange: ((TextDocument?) -> Void)?
  /// Files changed on disk, by anyone: their URLs, and whether files or folders came or went (or everything has to be
  /// read again).
  @ObservationIgnored public var onFilesChange: ((_ urls: [URL], _ structural: Bool) -> Void)?

  /// The selected tab's document, kept past its tab closing for
  /// `onSelectionChange`.
  @ObservationIgnored private var shownDocument: TextDocument?
  @ObservationIgnored private var watcher: FileWatcher?
  /// Watches Xcode's DerivedData for package checkouts, which a build in
  /// Xcode adds outside the project (Swift projects only).
  @ObservationIgnored private var checkoutsWatcher: FileWatcher?
  @ObservationIgnored private var indexRebuild: Task<Void, Never>?
  @ObservationIgnored private var dependencyScan: Task<Void, Never>?
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private var isRestoring = false
  /// The root with symlinks resolved: FSEvents reports real paths
  /// ("/private/tmp/…" for "/tmp/…").
  @ObservationIgnored private let resolvedRootPath: String

  /// `hidesIgnoredFiles` is the app's setting, for projects that haven't
  /// chosen whether `.gitignore` hides files.
  public init(root: URL, hidesIgnoredFiles: Bool = true, defaults: UserDefaults = .standard) {
    let root = root.standardizedFileURL
    self.root = root
    self.defaults = defaults
    resolvedRootPath = FileTree.realPath(of: root)
    let visibility =
      defaults.data(forKey: Self.visibilityKey(root))
      .flatMap { try? JSONDecoder().decode(FileVisibility.self, from: $0) } ?? FileVisibility()
    tree = FileTree(root: root, visibility: visibility, hidesIgnoredFilesByDefault: hidesIgnoredFiles)
    index = FileIndex(root: root, rules: tree.rules)
    index.rebuild()
    watcher = FileWatcher(root: root) { [weak self] changes in self?.filesChanged(changes) }
    recentFiles = defaults.stringArray(forKey: recentFilesKey) ?? []
    restoreSession()
    reloadDependencies()
  }

  public var name: String { root.lastPathComponent }

  public var selectedDocument: TextDocument? {
    tabs.first { $0.id == selectedTabID }
  }

  public func document(for url: URL) -> TextDocument? {
    let url = url.standardizedFileURL
    return openDocuments.first { $0.url == url }
  }

  /// The tabs and the documents in their own windows.
  private var openDocuments: [TextDocument] { tabs + detachedDocuments }

  public func isPreview(_ document: TextDocument) -> Bool { document.id == previewTabID }

  // MARK: - Hidden files

  /// The project's hidden-file choices, saved for the next time it opens.
  /// The navigator and Quick Open follow changes.
  public var visibility: FileVisibility {
    get { tree.visibility }
    set {
      guard newValue != tree.visibility else { return }
      let rulesChanged = !Self.sameRules(newValue, tree.visibility)
      tree.visibility = newValue
      saveVisibility()
      if rulesChanged { rulesDidChange() }
    }
  }

  /// The app's setting, for projects that haven't chosen whether
  /// `.gitignore` hides files.
  public var hidesIgnoredFilesByDefault: Bool {
    get { tree.hidesIgnoredFilesByDefault }
    set {
      guard newValue != tree.hidesIgnoredFilesByDefault else { return }
      tree.hidesIgnoredFilesByDefault = newValue
      if tree.visibility.hidesIgnoredFiles == nil { rulesDidChange() }
    }
  }

  /// Shows or hides a file or folder in this project.
  public func setVisible(_ url: URL, _ visible: Bool) {
    guard let node = tree.node(for: url) else { return }
    visibility = tree.visibility(setting: node, visible: visible)
  }

  /// Adds a file or folder to the project's `.gitignore` (made if missing)
  /// as a pattern anchored at the project ("/build/" for a folder) and
  /// applies it. A choice to show the item anyway is dropped, so it hides.
  @discardableResult
  public func addToGitIgnore(_ url: URL) -> Bool {
    guard let node = tree.node(for: url), node.url != root else { return false }
    let path = tree.relativePath(of: node.url)
    let pattern = "/" + Self.gitIgnoreEscaped(path) + (node.isDirectory ? "/" : "")
    let file = root.appendingPathComponent(".gitignore")
    var text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    guard !text.split(whereSeparator: \.isNewline).contains(Substring(pattern)) else { return false }
    if !text.isEmpty && !text.hasSuffix("\n") { text += "\n" }
    text += pattern + "\n"
    do {
      try text.write(to: file, atomically: true, encoding: .utf8)
    } catch {
      statusMessage = String(localized: "Couldn’t write .gitignore: \(error.localizedDescription)")
      return false
    }
    if visibility.shownPaths.contains(path) {
      var visibility = visibility
      visibility.shownPaths.remove(path)
      self.visibility = visibility
    }
    // The watcher reports the change too, but the menu acts at once.
    tree.reload(directory: root)
    tree.reloadGitIgnore()
    rulesDidChange()
    return true
  }

  /// A path with the characters `.gitignore` treats specially escaped.
  static func gitIgnoreEscaped(_ path: String) -> String {
    var escaped = ""
    for character in path {
      if "*?[]\\!#".contains(character) { escaped.append("\\") }
      escaped.append(character)
    }
    // Trailing spaces are dropped unless escaped.
    while escaped.hasSuffix(" ") && !escaped.hasSuffix("\\ ") {
      escaped.removeLast()
      escaped += "\\ "
    }
    return escaped
  }

  /// Forgets the project's hidden and shown items.
  public func restoreDefaultVisibility() {
    var visibility = visibility
    visibility.hidesIgnoredFiles = nil
    visibility.hiddenPaths = []
    visibility.shownPaths = []
    self.visibility = visibility
  }

  private var visibilityKey: String { Self.visibilityKey(root) }
  private static func visibilityKey(_ root: URL) -> String { "CodeKit.visibility:" + root.path }

  private func saveVisibility() {
    if let data = try? JSONEncoder().encode(tree.visibility) { defaults.set(data, forKey: visibilityKey) }
  }

  /// Whether `a` and `b` hide the same files (the navigator toggle aside).
  private static func sameRules(_ a: FileVisibility, _ b: FileVisibility) -> Bool {
    var a = a
    a.showsHiddenFiles = b.showsHiddenFiles
    return a == b
  }

  private func rulesDidChange() {
    index.rules = tree.rules
    index.rebuild()
  }

  // MARK: - Tabs

  /// Opens `url` in a tab and selects it. With `preview`, the tab replaces the
  /// current preview tab instead of adding one.
  @discardableResult
  public func open(_ url: URL, preview: Bool = false) -> TextDocument {
    let url = url.standardizedFileURL
    if let detached = detachedDocuments.first(where: { $0.url == url }) {
      onOpenDetached?(detached)
      return detached
    }
    if let existing = document(for: url) {
      if !preview { keep(existing) }
      selectedTabID = existing.id
      return existing
    }
    let document = TextDocument(url: url)
    document.autoSave = autoSave
    document.saveDelay = autoSaveDelay
    document.onEdit = { [weak self, weak document] in
      if let self, let document { self.keep(document) }
    }
    if preview, let previewID = previewTabID, let i = tabs.firstIndex(where: { $0.id == previewID })
    {
      tabs[i].flush()
      let replaced = tabs[i]
      tabs[i] = document
      onCloseDocuments?([replaced])
    } else {
      insertTab(document)
    }
    previewTabID = preview ? document.id : (previewTabID == document.id ? nil : previewTabID)
    selectedTabID = document.id
    Task { await document.load() }
    saveSession()
    return document
  }

  /// Turns a preview tab into a kept one.
  public func keep(_ document: TextDocument) {
    if previewTabID == document.id { previewTabID = nil }
  }

  public func close(_ document: TextDocument) {
    if let i = detachedDocuments.firstIndex(where: { $0.id == document.id }) {
      document.flush()
      detachedDocuments.remove(at: i)
      onCloseDocuments?([document])
      saveSession()
      return
    }
    guard removeTab(document) else { return }
    onCloseDocuments?([document])
    saveSession()
  }

  /// Takes a tab out of the tab bar to show it in its own window; the
  /// document stays open.
  public func detach(_ document: TextDocument) {
    guard removeTab(document) else { return }
    detachedDocuments.append(document)
    saveSession()
  }

  /// Puts a document from its own window back in the tabs, after the
  /// selected tab.
  public func reattach(_ document: TextDocument) {
    guard let i = detachedDocuments.firstIndex(where: { $0.id == document.id }) else { return }
    detachedDocuments.remove(at: i)
    insertTab(document)
    if selectedTabID == nil { selectedTabID = document.id }
    saveSession()
  }

  /// Adds a tab after the selected one.
  private func insertTab(_ document: TextDocument) {
    if let selected = selectedTabID, let i = tabs.firstIndex(where: { $0.id == selected }) {
      tabs.insert(document, at: i + 1)
    } else {
      tabs.append(document)
    }
  }

  /// Removes a tab, selecting a neighbor if it was selected. False when
  /// `document` has no tab.
  private func removeTab(_ document: TextDocument) -> Bool {
    guard let i = tabs.firstIndex(where: { $0.id == document.id }) else { return false }
    document.flush()
    tabs.remove(at: i)
    if previewTabID == document.id { previewTabID = nil }
    if selectedTabID == document.id {
      // Select the neighbor, as editors do: the tab to the right, else left.
      selectedTabID = tabs.isEmpty ? nil : tabs[min(i, tabs.count - 1)].id
    }
    return true
  }

  public func closeOthers(_ document: TextDocument) {
    for other in tabs where other.id != document.id { other.flush() }
    onCloseDocuments?(tabs.filter { $0.id != document.id })
    tabs = tabs.filter { $0.id == document.id }
    previewTabID = previewTabID == document.id ? previewTabID : nil
    selectedTabID = document.id
    saveSession()
  }

  public func closeAll() {
    flushAll()
    onCloseDocuments?(tabs)
    tabs = []
    previewTabID = nil
    selectedTabID = nil
    saveSession()
  }

  /// Moves a tab to `index` (tab bar drag and drop).
  public func move(_ document: TextDocument, to index: Int) {
    guard let from = tabs.firstIndex(where: { $0.id == document.id }) else { return }
    let tab = tabs.remove(at: from)
    tabs.insert(tab, at: max(0, min(index, tabs.count)))
    saveSession()
  }

  public func selectNextTab(offset: Int) {
    guard !tabs.isEmpty else { return }
    let current = tabs.firstIndex { $0.id == selectedTabID } ?? 0
    selectedTabID = tabs[(current + offset + tabs.count) % tabs.count].id
  }

  /// Saves every document with pending edits.
  public func flushAll() {
    for document in openDocuments { document.flush() }
  }

  /// The window lost the focus, to another window or app: documents save as `autoSave` says.
  public func windowLostFocus() {
    for document in openDocuments { document.autosave(.window) }
  }

  /// The open documents whose edits aren't written yet, tabs first.
  public var unsavedDocuments: [TextDocument] { openDocuments.filter(\.hasUnsavedChanges) }

  /// Save All (⌥⌘S): an explicit save of every open document.
  public func saveAll() {
    for document in openDocuments { document.save() }
  }

  // MARK: - File operations

  /// Creates a file and opens it.
  @discardableResult
  public func createFile(named name: String, in directory: URL) -> URL? {
    perform {
      let url = try tree.createFile(named: name, in: directory)
      tree.reveal(url)
      open(url)
      return url
    }
  }

  @discardableResult
  public func createFolder(named name: String, in directory: URL) -> URL? {
    perform {
      let url = try tree.createFolder(named: name, in: directory)
      tree.reveal(url)
      return url
    }
  }

  /// Renames a file or folder, moving any open documents inside it along.
  @discardableResult
  public func rename(_ url: URL, to name: String) -> URL? {
    perform {
      for document in openDocuments where Self.contains(url, document.url) { document.flush() }
      let newURL = try tree.rename(url, to: name)
      saveVisibility()
      let oldPath = url.standardizedFileURL.path
      for document in openDocuments where Self.contains(url, document.url) {
        let suffix = document.url.path.dropFirst(oldPath.count)
        document.move(to: URL(fileURLWithPath: newURL.path + suffix))
      }
      saveSession()
      return newURL
    }
  }

  /// Moves a file or folder to the Trash and closes its documents.
  public func trash(_ url: URL) {
    _ = perform {
      for document in openDocuments where Self.contains(url, document.url) { document.flush() }
      try tree.trash(url)
      for document in openDocuments where Self.contains(url, document.url) { close(document) }
      return url
    }
  }

  private func perform(_ operation: () throws -> URL) -> URL? {
    do {
      statusMessage = nil
      return try operation()
    } catch {
      statusMessage = error.localizedDescription
      return nil
    }
  }

  /// Whether `item` is `container` or inside it.
  private static func contains(_ container: URL, _ item: URL) -> Bool {
    let c = container.standardizedFileURL.path
    let i = item.standardizedFileURL.path
    return i == c || i.hasPrefix(c + "/")
  }

  // MARK: - File system changes

  private func filesChanged(_ changes: [FileWatcher.Change]) {
    var directories: Set<URL> = []
    var structural = false
    var gitIgnoreChanged = false
    var manifestChanged = false
    for change in changes {
      let url = localURL(for: change.url)
      if change.rescan || DependencyScanner.isManifest(url.lastPathComponent) { manifestChanged = true }
      if url.lastPathComponent == ".gitignore" || url.path.hasSuffix("/.git/info/exclude") {
        gitIgnoreChanged = true
      }
      if change.rescan {
        tree.reloadAll()
        structural = true
        continue
      }
      directories.insert(url.deletingLastPathComponent())
      if change.structural {
        structural = true
        directories.insert(url)
      }
      if let document = document(for: url) {
        Task { await document.reloadFromDisk() }
      }
    }
    for directory in directories { tree.reload(directory: directory) }
    onFilesChange?(changes.map { localURL(for: $0.url) }, structural)
    if gitIgnoreChanged { tree.reloadGitIgnore() }
    if structural || gitIgnoreChanged { scheduleIndexRebuild() }
    if manifestChanged { reloadDependencies(after: .seconds(1)) }
  }

  /// The container (`ProjectContainer.fileName`) the dependencies are those of: the one the project builds from.
  public var dependencyContainer: String? {
    didSet { if dependencyContainer != oldValue { reloadDependencies() } }
  }

  /// Finds the project's package dependencies again, off the main thread
  /// (after `delay`, so an install writing many manifests scans once).
  public func reloadDependencies(after delay: Duration = .zero) {
    dependencyScan?.cancel()
    let root = root
    let container = dependencyContainer
    dependencyScan = Task { [weak self] in
      if delay > .zero { try? await Task.sleep(for: delay) }
      guard !Task.isCancelled else { return }
      let found = await Task.detached(priority: .utility) { DependencyScanner.scan(root, container: container) }.value
      guard !Task.isCancelled, let self else { return }
      if self.checkoutsWatcher == nil, found.contains(where: { $0.ecosystem == .swift }) {
        self.watchPackageCheckouts()
      }
      guard found != self.dependencies else { return }
      self.dependencies = found
    }
  }

  private func watchPackageCheckouts() {
    // Where Xcode's Settings › Locations puts DerivedData, for a project in this folder.
    let derivedData = XcodeDerivedData.root(nextTo: root)
    checkoutsWatcher = FileWatcher(root: derivedData, latency: 1, fileEvents: false) { [weak self] changes in
      guard changes.contains(where: { $0.rescan || $0.url.path.contains("/SourcePackages/checkouts") })
      else { return }
      self?.reloadDependencies(after: .seconds(1))
    }
  }

  /// Maps a real path from FSEvents back under `root` as the user opened it.
  private func localURL(for url: URL) -> URL {
    let path = url.path
    guard resolvedRootPath != root.path, path.hasPrefix(resolvedRootPath) else {
      return url.standardizedFileURL
    }
    return URL(fileURLWithPath: root.path + path.dropFirst(resolvedRootPath.count))
      .standardizedFileURL
  }

  private func scheduleIndexRebuild() {
    indexRebuild?.cancel()
    indexRebuild = Task { [weak self] in
      try? await Task.sleep(for: .seconds(1))
      guard !Task.isCancelled else { return }
      self?.index.rebuild()
    }
  }

  // MARK: - Recent files

  private var recentFilesKey: String { "CodeKit.recentFiles:" + root.path }

  private func noteRecent(_ url: URL) {
    guard !isRestoring else { return }
    let path = tree.relativePath(of: url)
    guard recentFiles.first != path else { return }
    recentFiles.removeAll { $0 == path }
    recentFiles.insert(path, at: 0)
    recentFiles = Array(recentFiles.prefix(Self.recentFileLimit))
    defaults.set(recentFiles, forKey: recentFilesKey)
  }

  // MARK: - Session

  /// Open tabs, the selected tab and expanded folders, restored when the
  /// project opens again. Paths are relative to the root.
  struct Session: Codable {
    var tabs: [String]
    var selected: String?
    var expanded: [String]
  }

  private var sessionKey: String { "CodeKit.session:" + root.path }

  /// Stores the open tabs and expanded folders for the next time this
  /// project opens. Called after tab changes; the app also calls it before
  /// closing the window to keep the latest expansion state.
  public func saveSession() {
    guard !isRestoring else { return }
    let session = Session(
      // Documents in their own windows come back as tabs.
      tabs: openDocuments.filter { $0.id != previewTabID }.map { tree.relativePath(of: $0.url) },
      selected: selectedDocument.map { tree.relativePath(of: $0.url) },
      expanded: tree.expanded.map { tree.relativePath(of: $0) }.sorted())
    if let data = try? JSONEncoder().encode(session) { defaults.set(data, forKey: sessionKey) }
  }

  private func restoreSession() {
    guard let data = defaults.data(forKey: sessionKey),
      let session = try? JSONDecoder().decode(Session.self, from: data)
    else { return }
    isRestoring = true
    defer { isRestoring = false }
    let fm = FileManager.default
    for path in session.expanded {
      let url = root.appendingPathComponent(path)
      if fm.fileExists(atPath: url.path) { tree.expand(url) }
    }
    for path in session.tabs {
      let url = root.appendingPathComponent(path)
      if fm.fileExists(atPath: url.path) { open(url) }
    }
    if let selected = session.selected, let document = document(for: root.appendingPathComponent(selected)) {
      selectedTabID = document.id
    }
  }
}
