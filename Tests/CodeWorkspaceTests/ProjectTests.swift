import CodeFolders
import Foundation
import Testing

@testable import CodeWorkspace

/// A fresh temporary folder, removed when the test ends.
private final class TempFolder {
  let url: URL
  init() throws {
    url = FileManager.default.temporaryDirectory
      .appendingPathComponent("CodeKitTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }
  deinit { try? FileManager.default.removeItem(at: url) }

  func file(_ path: String, _ contents: String = "") throws {
    let file = url.appendingPathComponent(path)
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try contents.write(to: file, atomically: true, encoding: .utf8)
  }
}

@MainActor @Suite struct ProjectTests {
  @Test func treeSortsFoldersFirstAndMarksHidden() throws {
    let temp = try TempFolder()
    try temp.file("b.swift")
    try temp.file("A10.txt")
    try temp.file("A9.txt")
    try temp.file("Sources/x.swift")
    try temp.file(".git/HEAD")
    try temp.file(".gitignore")
    let tree = FileTree(root: temp.url)
    #expect(tree.root.children?.map(\.name) == [".git", "Sources", ".gitignore", "A9.txt", "A10.txt", "b.swift"])
    #expect(tree.root.children?.filter(\.isHidden).map(\.name) == [".git"])
    let sources = tree.root.children![1]
    #expect(sources.children == nil)
    tree.setExpanded(sources, true)
    #expect(sources.children?.map(\.name) == ["x.swift"])
    #expect(tree.expanded.contains(sources.url))
  }

  @Test func reloadKeepsNodesAndPicksUpNewFiles() throws {
    let temp = try TempFolder()
    try temp.file("a.swift")
    let tree = FileTree(root: temp.url)
    let a = tree.root.children![0]
    try temp.file("b.swift")
    tree.reload(directory: temp.url)
    #expect(tree.root.children?.map(\.name) == ["a.swift", "b.swift"])
    #expect(tree.root.children![0] === a)
  }

  @Test func fileOperations() throws {
    let temp = try TempFolder()
    let tree = FileTree(root: temp.url)
    let file = try tree.createFile(named: "Sources/App/main.swift", in: temp.url)
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(tree.root.children?.map(\.name) == ["Sources"])
    #expect(throws: FileTree.OperationError.self) {
      try tree.createFile(named: "Sources/App/main.swift", in: temp.url)
    }
    #expect(throws: FileTree.OperationError.self) { try tree.createFile(named: "../x", in: temp.url) }
    let renamed = try tree.rename(file, to: "App.swift")
    #expect(renamed.lastPathComponent == "App.swift")
    #expect(!FileManager.default.fileExists(atPath: file.path))
  }

  @Test func revealExpandsParents() throws {
    let temp = try TempFolder()
    try temp.file("a/b/c.swift")
    let tree = FileTree(root: temp.url)
    let node = tree.reveal(temp.url.appendingPathComponent("a/b/c.swift"))
    #expect(node?.name == "c.swift")
    #expect(tree.expanded.count == 2)
    #expect(tree.relativePath(of: node!.url) == "a/b/c.swift")
  }

  @Test func gitIgnorePatterns() throws {
    func ignored(_ lines: String, _ path: String, directory: Bool = false) throws -> Bool {
      let temp = try TempFolder()
      try temp.file(".gitignore", lines)
      var ignore = GitIgnore(root: temp.url)
      if let slash = path.lastIndex(of: "/") { ignore.load(folder: String(path[..<slash])) }
      return ignore.rule(ignoring: path, isDirectory: directory) != nil
    }
    #expect(try ignored("build/", "build", directory: true))
    #expect(try !ignored("build/", "build"))
    #expect(try ignored("build/", "Sources/build", directory: true))
    #expect(try !ignored("/build", "Sources/build"))
    #expect(try ignored("*.log", "a/b/x.log"))
    #expect(try !ignored("*.log\n!keep.log", "keep.log"))
    #expect(try ignored("doc/*.txt", "doc/a.txt"))
    #expect(try !ignored("doc/*.txt", "doc/sub/a.txt"))
    #expect(try ignored("doc/**/a.txt", "doc/a.txt"))
    #expect(try ignored("doc/**/a.txt", "doc/x/y/a.txt"))
    #expect(try ignored("**/cache", "a/b/cache", directory: true))
    #expect(try ignored("x/**", "x/y/z"))
    #expect(try ignored("file[0-9].txt", "file7.txt"))
    #expect(try !ignored("file[!0-9].txt", "file7.txt"))
    #expect(try ignored("# comment\n\n.DS_Store  ", ".DS_Store"))
  }

  @Test func gitIgnoreOutsideARepositoryStopsAtTheRoot() {
    // Looking for the repository walked "/" → "/.." forever once.
    let ignore = GitIgnore(root: URL(fileURLWithPath: "/"))
    #expect(ignore.rule(ignoring: "x.swift", isDirectory: false) == nil)
  }

  @Test func nestedGitIgnoreOverridesParent() throws {
    let temp = try TempFolder()
    try temp.file(".gitignore", "*.gen\n")
    try temp.file("Sources/.gitignore", "!keep.gen\n")
    try temp.file("Sources/keep.gen")
    try temp.file("Sources/drop.gen")
    let tree = FileTree(root: temp.url)
    let sources = tree.root.children!.first { $0.name == "Sources" }!
    tree.setExpanded(sources, true)
    #expect(sources.children?.filter(\.isHidden).map(\.name) == ["drop.gen"])
  }

  @Test func userChoicesOverrideRules() throws {
    let temp = try TempFolder()
    try temp.file(".gitignore", "build/\nCLAUDE.md\n")
    try temp.file("build/out.o")
    try temp.file("CLAUDE.md")
    try temp.file("Tests/a.swift")
    let defaults = UserDefaults(suiteName: "CodeKitTests-\(UUID().uuidString)")!
    let workspace = Workspace(root: temp.url, defaults: defaults)
    let tree = workspace.tree
    func hidden() -> [String] { tree.root.children!.filter(\.isHidden).map(\.name) }
    #expect(hidden() == ["build", "CLAUDE.md"])
    #expect(tree.root.children!.first { $0.name == "build" }?.hiddenReason == .gitIgnore("build/"))

    workspace.setVisible(temp.url.appendingPathComponent("CLAUDE.md"), true)
    workspace.setVisible(temp.url.appendingPathComponent("Tests"), false)
    #expect(hidden() == ["build", "Tests"])
    #expect(workspace.visibility.shownPaths == ["CLAUDE.md"])
    #expect(workspace.visibility.hiddenPaths == ["Tests"])

    // Saved per project.
    let reopened = Workspace(root: temp.url, defaults: defaults)
    #expect(reopened.tree.root.children!.filter(\.isHidden).map(\.name) == ["build", "Tests"])

    var visibility = workspace.visibility
    visibility.hidesIgnoredFiles = false
    workspace.visibility = visibility
    #expect(hidden() == ["Tests"])
    workspace.restoreDefaultVisibility()
    #expect(hidden() == ["build", "CLAUDE.md"])
    workspace.hidesIgnoredFilesByDefault = false
    #expect(hidden() == [])
  }

  @Test func addToGitIgnore() throws {
    let temp = try TempFolder()
    try temp.file(".gitignore", "*.log")
    try temp.file("build/out.o")
    try temp.file("notes [draft].txt")
    try temp.file("a.swift")
    let defaults = UserDefaults(suiteName: "CodeKitTests-\(UUID().uuidString)")!
    let workspace = Workspace(root: temp.url, defaults: defaults)
    let tree = workspace.tree
    func hidden() -> [String] { tree.root.children!.filter(\.isHidden).map(\.name) }
    workspace.setVisible(temp.url.appendingPathComponent("build"), true)
    #expect(workspace.addToGitIgnore(temp.url.appendingPathComponent("build")))
    #expect(workspace.addToGitIgnore(temp.url.appendingPathComponent("notes [draft].txt")))
    // Already there: nothing to add.
    #expect(!workspace.addToGitIgnore(temp.url.appendingPathComponent("build")))
    let text = try String(contentsOf: temp.url.appendingPathComponent(".gitignore"), encoding: .utf8)
    #expect(text == "*.log\n/build/\n/notes \\[draft\\].txt\n")
    // Showing it anyway is dropped, so it hides.
    #expect(workspace.visibility.shownPaths.isEmpty)
    #expect(hidden() == ["build", "notes [draft].txt"])
  }

  @Test func indexListsHiddenFilesSeparately() throws {
    let temp = try TempFolder()
    try temp.file(".gitignore", "node_modules/\n")
    try temp.file("Sources/a.swift")
    try temp.file("node_modules/x/index.js")
    try temp.file(".git/HEAD")
    let rules = VisibilityRules(visibility: FileVisibility(), hidesIgnoredFiles: true)
    let visible = FileIndex.enumerate(temp.url, rules: rules, includingHidden: false)
    #expect(visible.paths == [".gitignore", "Sources/a.swift"])
    #expect(visible.hiddenPaths.isEmpty)
    // The inside of .git stays out even with hidden files.
    let all = FileIndex.enumerate(temp.url, rules: rules, includingHidden: true)
    #expect(all.paths == visible.paths)
    #expect(all.hiddenPaths == ["node_modules/x/index.js"])
  }

  @Test func searchRanksHiddenFilesBelowVisibleOnes() {
    let results = FileIndex.search(
      "demo", in: ["Sources/DemoKit/Demo.swift"], hidden: [".build/debug/Demo"], limit: 10)
    #expect(results.map(\.path) == ["Sources/DemoKit/Demo.swift", ".build/debug/Demo"])
    #expect(results.map(\.isHidden) == [false, true])
  }

  @Test func fuzzyMatchRanksWordStartsAndFileNames() {
    let paths = [
      "Sources/CodeKit/Workspace/Workspace.swift", "Code/Workspace/WorkspaceWindow.swift",
      "Tests/CodeKitTests/ProjectTests.swift", "Sources/CodeKit/Project/FileWatcher.swift",
    ]
    func best(_ query: String) -> String? {
      paths.compactMap { p in FuzzyMatch.match(query, in: p).map { (p, $0.score) } }
        .max { $0.1 < $1.1 }?.0
    }
    #expect(best("fw") == "Sources/CodeKit/Project/FileWatcher.swift")
    #expect(best("wsw") == "Code/Workspace/WorkspaceWindow.swift")
    #expect(best("projtest") == "Tests/CodeKitTests/ProjectTests.swift")
    #expect(FuzzyMatch.match("zzz", in: paths[0]) == nil)
    #expect(FuzzyMatch.match("ws", in: "Workspace")?.positions == [0, 4])
    // The name the query covers wins over one with more words between (they tied, then sorted by path).
    let named = ["Sources/Chat/Message content view.swift", "Sources/Chat/Views/Message view.swift"]
    #expect(
      named.max { FuzzyMatch.match("Message view", in: $0)!.score < FuzzyMatch.match("Message view", in: $1)!.score }
        == "Sources/Chat/Views/Message view.swift")
  }

  @Test func workspaceTabsAndPreview() async throws {
    let temp = try TempFolder()
    try temp.file("a.swift", "let a = 1\n")
    try temp.file("b.swift", "let b = 2\n")
    try temp.file("c.swift", "let c = 3\n")
    let defaults = UserDefaults(suiteName: "CodeKitTests-\(UUID().uuidString)")!
    let workspace = Workspace(root: temp.url, defaults: defaults)
    let a = workspace.open(temp.url.appendingPathComponent("a.swift"), preview: true)
    #expect(workspace.isPreview(a))
    let b = workspace.open(temp.url.appendingPathComponent("b.swift"), preview: true)
    #expect(workspace.tabs.map(\.name) == ["b.swift"])
    workspace.keep(b)
    workspace.open(temp.url.appendingPathComponent("c.swift"))
    #expect(workspace.tabs.map(\.name) == ["b.swift", "c.swift"])
    workspace.close(workspace.selectedDocument!)
    #expect(workspace.selectedDocument?.name == "b.swift")

    // The session restores kept tabs.
    let restored = Workspace(root: temp.url, defaults: defaults)
    #expect(restored.tabs.map(\.name) == ["b.swift"])
    #expect(restored.selectedDocument?.name == "b.swift")
  }

  @Test func detachedDocumentsLeaveTheTabsAndComeBack() async throws {
    let temp = try TempFolder()
    try temp.file("a.swift", "let a = 1\n")
    try temp.file("b.swift", "let b = 2\n")
    let defaults = UserDefaults(suiteName: "CodeKitTests-\(UUID().uuidString)")!
    let workspace = Workspace(root: temp.url, defaults: defaults)
    var closed: [String] = []
    workspace.onCloseDocuments = { closed += $0.map(\.name) }
    var focused: [String] = []
    workspace.onOpenDetached = { focused.append($0.name) }
    let a = workspace.open(temp.url.appendingPathComponent("a.swift"))
    let b = workspace.open(temp.url.appendingPathComponent("b.swift"))

    workspace.detach(b)
    #expect(workspace.tabs.map(\.name) == ["a.swift"])
    #expect(workspace.selectedDocument === a)
    #expect(workspace.detachedDocuments.map(\.name) == ["b.swift"])
    #expect(closed.isEmpty)  // still open with its language server
    // Opening it again brings its window forward instead of adding a tab.
    #expect(workspace.open(b.url) === b)
    #expect(focused == ["b.swift"])
    #expect(workspace.tabs.count == 1)
    // Close All leaves the windows alone; the session keeps them as tabs.
    workspace.closeAll()
    #expect(workspace.detachedDocuments.count == 1)
    #expect(Workspace(root: temp.url, defaults: defaults).tabs.map(\.name) == ["b.swift"])

    workspace.reattach(b)
    #expect(workspace.detachedDocuments.isEmpty)
    #expect(workspace.tabs.map(\.name) == ["b.swift"])
    #expect(workspace.selectedDocument === b)

    // Trashing a detached file closes it.
    workspace.detach(b)
    workspace.trash(b.url)
    #expect(workspace.detachedDocuments.isEmpty)
    #expect(closed.contains("b.swift"))
  }
}

@MainActor @Suite struct TextDocumentTests {
  @Test func decodesEncodingsAndDetectsBinary() {
    guard case .text(let utf8, .utf8) = TextDocument.decode(Data("héllo".utf8)) else {
      Issue.record("UTF-8")
      return
    }
    #expect(utf8 == "héllo")
    let latin1 = "café".data(using: .isoLatin1)!
    guard case .text(let text, let encoding) = TextDocument.decode(latin1) else {
      Issue.record("Latin-1")
      return
    }
    #expect(text == "café")
    #expect(encoding != .utf8)
    let utf16 = "hi".data(using: .utf16)!
    guard case .text("hi", .utf16) = TextDocument.decode(utf16) else {
      Issue.record("UTF-16")
      return
    }
    guard case .binary = TextDocument.decode(Data([0x50, 0x4B, 0x00, 0x01])) else {
      Issue.record("binary")
      return
    }
  }

  @Test func autosaveWritesInTheOriginalEncoding() async throws {
    let temp = try TempFolder()
    let url = temp.url.appendingPathComponent("latin.txt")
    try "café".data(using: .isoLatin1)!.write(to: url)
    let document = TextDocument(url: url)
    await document.load()
    #expect(document.content == .text)
    var live = document.text
    document.textProvider = { live }
    live += " noir"
    document.saveDelay = .milliseconds(10)
    document.markEdited()
    #expect(document.saveState == .unsaved)
    try await Task.sleep(for: .milliseconds(200))
    #expect(document.saveState == .saved)
    #expect(String(data: try Data(contentsOf: url), encoding: .isoLatin1) == "café noir")

    // A character Latin-1 can't hold switches the file to UTF-8.
    live += " 😀"
    document.markEdited()
    document.flush()
    #expect(document.encoding == .utf8)
    #expect(try String(contentsOf: url, encoding: .utf8) == "café noir 😀")
  }

  @Test func reloadPicksUpExternalChangesButKeepsPendingEdits() async throws {
    let temp = try TempFolder()
    let url = temp.url.appendingPathComponent("a.txt")
    try "one".write(to: url, atomically: true, encoding: .utf8)
    let document = TextDocument(url: url)
    await document.load()
    let revision = document.revision
    try "two".write(to: url, atomically: true, encoding: .utf8)
    await document.reloadFromDisk()
    #expect(document.text == "two")
    #expect(document.revision == revision + 1)

    document.textProvider = { "mine" }
    document.markEdited()
    try "three".write(to: url, atomically: true, encoding: .utf8)
    await document.reloadFromDisk()
    document.flush()
    #expect(try String(contentsOf: url, encoding: .utf8) == "mine")
  }

  /// A loaded document with live text the test changes, its edits marked.
  private func editedDocument(in temp: TempFolder, mode: TextDocument.AutoSave) async throws -> (TextDocument, URL) {
    let url = temp.url.appendingPathComponent("a.txt")
    try "one".write(to: url, atomically: true, encoding: .utf8)
    let document = TextDocument(url: url)
    document.autoSave = mode
    document.saveDelay = .milliseconds(10)
    await document.load()
    document.textProvider = { "two" }
    document.markEdited()
    return (document, url)
  }

  @Test func eachAutoSaveModeWritesOnItsOwnChange() async throws {
    let temp = try TempFolder()
    func onDisk(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    // After a delay: a pause in typing writes, and a focus change writes at once.
    var (document, url) = try await editedDocument(in: temp, mode: .afterDelay)
    try await Task.sleep(for: .milliseconds(200))
    #expect(try onDisk(url) == "two")

    // When focus changes: no delayed save; leaving the file writes (an explicit save).
    (document, url) = try await editedDocument(in: temp, mode: .onFocusChange)
    try await Task.sleep(for: .milliseconds(200))
    #expect(try onDisk(url) == "one")
    #expect(document.hasUnsavedChanges)
    document.autosave(.file)
    #expect(try onDisk(url) == "two")
    #expect(!document.hasUnsavedChanges)

    // When the window changes: another tab keeps the edits, the window losing focus writes them.
    (document, url) = try await editedDocument(in: temp, mode: .onWindowChange)
    document.autosave(.file)
    #expect(try onDisk(url) == "one")
    document.autosave(.window)
    #expect(try onDisk(url) == "two")

    // Off: only ⌘S writes.
    (document, url) = try await editedDocument(in: temp, mode: .off)
    try await Task.sleep(for: .milliseconds(200))
    document.autosave(.file)
    document.autosave(.window)
    #expect(try onDisk(url) == "one")
    #expect(document.saveState == .unsaved)
    document.save()
    #expect(try onDisk(url) == "two")
    #expect(document.saveState == .saved)
  }

  @Test func explicitSaveOnFocusChangeRunsPreSave() async throws {
    let temp = try TempFolder()
    let (document, url) = try await editedDocument(in: temp, mode: .onFocusChange)
    var live = "two"
    document.textProvider = { live }
    document.preSave = { live = "formatted" }
    document.autosave(.file)
    try await Task.sleep(for: .milliseconds(100))
    #expect(try String(contentsOf: url, encoding: .utf8) == "formatted")
  }

  @Test func discardingKeepsTheFileAndSaveNowWaits() async throws {
    let temp = try TempFolder()
    var (document, url) = try await editedDocument(in: temp, mode: .off)
    let revision = document.revision
    document.discardChanges()
    #expect(!document.hasUnsavedChanges)
    #expect(document.saveState == .saved)
    #expect(document.revision == revision + 1)
    document.flush()
    #expect(try String(contentsOf: url, encoding: .utf8) == "one")

    (document, url) = try await editedDocument(in: temp, mode: .off)
    document.preSave = { try? await Task.sleep(for: .milliseconds(50)) }
    await document.saveNow()
    #expect(try String(contentsOf: url, encoding: .utf8) == "two")
  }

  @Test func workspaceHandsItsModeToDocumentsAndListsUnsavedOnes() async throws {
    let temp = try TempFolder()
    try temp.file("a.txt", "a")
    try temp.file("b.txt", "b")
    let workspace = Workspace(root: temp.url)
    workspace.autoSave = .off
    let a = workspace.open(temp.url.appendingPathComponent("a.txt"), preview: false)
    let b = workspace.open(temp.url.appendingPathComponent("b.txt"), preview: false)
    await a.load()
    await b.load()
    #expect(a.autoSave == .off)
    a.textProvider = { "edited" }
    a.markEdited()
    #expect(workspace.unsavedDocuments.map(\.name) == ["a.txt"])
    // Switching tabs keeps the edit with saving off.
    workspace.selectedTabID = a.id
    workspace.selectedTabID = b.id
    #expect(a.hasUnsavedChanges)
    workspace.autoSave = .onFocusChange
    #expect(b.autoSave == .onFocusChange)
    workspace.selectedTabID = a.id
    workspace.selectedTabID = b.id
    #expect(!a.hasUnsavedChanges)
    #expect(try String(contentsOf: temp.url.appendingPathComponent("a.txt"), encoding: .utf8) == "edited")
  }
}
