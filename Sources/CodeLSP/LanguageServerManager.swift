#if os(macOS) || os(Windows) || os(Linux)
  import CodeFolders
  import Foundation
  import Observation

  /// The language servers of one workspace folder: starts the right server
  /// for each opened file (one per server and project root, so a folder of
  /// several projects gets a server for each), keeps documents in sync, and
  /// collects diagnostics.
  @MainActor @Observable public final class LanguageServerManager {
    public enum ServerState: Equatable, Sendable {
      /// The server's command isn't installed.
      case notInstalled
      case starting
      case running
      case failed(String)
    }

    public let workspace: URL
    /// The environment servers run with (the login shell's, for its PATH).
    @ObservationIgnored public var environment: [String: String]
    /// Off: no servers run.
    public var isEnabled = true {
      didSet { if !isEnabled { stopAll() } }
    }
    /// Servers turned off in settings, by ID.
    public var disabledServerIDs: Set<String> = [] {
      didSet {
        for (key, server) in servers where disabledServerIDs.contains(server.configuration.id) {
          servers[key] = nil
          Task { await server.stop() }
        }
      }
    }
    @ObservationIgnored public var configurations = LanguageServerCatalog.all
    /// Whether the folder's own code may run (`FolderTrust`): until then only the built-in server (`code-lsp`) starts,
    /// as the others run what the repository names (sourcekit-lsp a `buildServer.json`, typescript-language-server
    /// the repo's `node_modules/typescript`, rust-analyzer build scripts and proc macros). Security audit H1.
    public var isTrusted: Bool {
      didSet {
        guard !isTrusted else { return }
        // Trust taken back: the external servers stop, and the built-in one takes their files with the next open.
        for (key, server) in servers where server.configuration.install != .builtIn {
          servers[key] = nil
          for (url, document) in documents where document.server == key { documents[url] = nil }
          Task { await server.stop() }
        }
      }
    }

    /// Diagnostics by file.
    public private(set) var diagnostics: [URL: [LSPDiagnostic]] = [:]
    /// The state of each server ID used in this workspace.
    public private(set) var states: [String: ServerState] = [:]
    /// What a server is busy with ("Indexing"), for the status bar.
    public private(set) var activity: String?

    @ObservationIgnored private var servers: [String: LanguageServer] = [:]
    @ObservationIgnored private var documents: [URL: (server: String, version: Int)] = [:]
    /// Workspace folders added to a server's root, by server ID.
    @ObservationIgnored private var extraFolders: [String: [URL]] = [:]

    public init(workspace: URL, environment: [String: String] = ProcessInfo.processInfo.environment) {
      self.workspace = workspace.standardizedFileURL
      self.environment = environment
      isTrusted = FolderTrust.isTrusted(workspace)
    }

    /// What runs the built-in server (CodeServer): the app's own binary, set by the app. Without one, as in a host
    /// that doesn't link the server, it counts as not installed.
    public static var builtInExecutable: String?

    /// The full path of a server's command, or nil when it isn't installed.
    public func executable(for configuration: LanguageServerConfiguration) -> String? {
      if configuration.install == .builtIn { return Self.builtInExecutable }
      return ExecutableSearch.find(configuration.command, environment: environment)
    }

    /// The server configuration for a file, when servers are on: the first enabled one that's installed (the built-in
    /// scanner is last), else the first enabled, to say what's missing.
    public func configuration(for url: URL) -> LanguageServerConfiguration? {
      guard isEnabled else { return nil }
      let matching = configurations.filter {
        $0.languageID(for: url) != nil && !disabledServerIDs.contains($0.id) && (isTrusted || $0.install == .builtIn)
      }
      return matching.first { executable(for: $0) != nil } ?? matching.first
    }

    /// Whether the file's language has a server that waits for the folder to be trusted.
    public func waitsForTrust(_ url: URL) -> Bool {
      isEnabled && !isTrusted
        && configurations.contains {
          $0.install != .builtIn && !disabledServerIDs.contains($0.id) && $0.languageID(for: url) != nil
        }
    }

    /// The server for a file, started on first use; nil when there is none
    /// or it isn't installed.
    func server(for url: URL) -> LanguageServer? {
      guard let configuration = configuration(for: url) else { return nil }
      let root = LanguageServerCatalog.root(for: url, configuration: configuration, workspace: workspace)
      // Servers index their root's whole tree.
      guard !FolderScope.isBroad(root) else { return nil }
      let key = configuration.id + "|" + root.path
      if let server = servers[key] {
        if case .failed = server.status { return nil }
        return server
      }
      guard let executable = executable(for: configuration) else {
        states[configuration.id] = .notInstalled
        return nil
      }
      let server = LanguageServer(
        configuration: configuration, root: root, executable: executable, environment: environment,
        extraFolders: extraFolders[configuration.id] ?? [])
      server.onDiagnostics = { [weak self] url, diagnostics in
        self?.diagnostics[url] = diagnostics.isEmpty ? nil : diagnostics
      }
      server.onStatusChange = { [weak self] in self?.updateStates() }
      servers[key] = server
      states[configuration.id] = .starting
      Task { await server.start() }
      return server
    }

    private func updateStates() {
      var states: [String: ServerState] = [:]
      for server in servers.values {
        let state: ServerState
        switch server.status {
        case .starting: state = .starting
        case .running: state = .running
        case .failed(let message): state = .failed(message)
        case .stopped: continue
        }
        // A failure anywhere wins, then starting.
        if case .failed = states[server.configuration.id] { continue }
        if states[server.configuration.id] == .starting, state == .running { continue }
        states[server.configuration.id] = state
      }
      for (id, state) in self.states where state == .notInstalled && states[id] == nil {
        states[id] = .notInstalled
      }
      self.states = states
      activity = servers.values.compactMap { server in
        server.activity.map { "\(server.configuration.name): \($0)" }
      }.sorted().first
    }

    /// Adds workspace folders to a server's (SourceKit-LSP takes a
    /// compilation database for Xcode targets as one), for its running and
    /// future instances.
    public func setExtraWorkspaceFolders(_ folders: [URL], forServer id: String) {
      extraFolders[id] = folders.isEmpty ? nil : folders
      for server in servers.values where server.configuration.id == id { server.setExtraFolders(folders) }
    }

    /// Tells a server's instances that files changed on disk.
    public func filesChanged(_ urls: [URL], forServer id: String) {
      for server in servers.values where server.configuration.id == id { server.filesChanged(urls) }
    }

    // MARK: - Documents

    public func didOpen(_ url: URL, text: String) {
      let url = url.standardizedFileURL
      guard documents[url] == nil, let server = server(for: url),
        let languageID = server.configuration.languageID(for: url)
      else { return }
      documents[url] = (server.configuration.id + "|" + server.root.path, 1)
      server.open(url, languageID: languageID, version: 1, text: text)
    }

    /// Sends an edit (or the whole text, for servers that take only that).
    public func didChange(_ url: URL, changes: [LSPTextChange], text: () -> String) {
      let url = url.standardizedFileURL
      guard let document = documents[url], let server = servers[document.server] else { return }
      let version = document.version + 1
      documents[url] = (document.server, version)
      server.change(url, version: version, changes: changes, text: text)
    }

    /// Whether the server for this open file takes whole texts.
    public func wantsFullText(_ url: URL) -> Bool {
      guard let document = documents[url.standardizedFileURL], let server = servers[document.server]
      else { return false }
      return server.wantsFullText
    }

    public func isOpen(_ url: URL) -> Bool { documents[url.standardizedFileURL] != nil }

    public func didSave(_ url: URL, text: String) {
      let url = url.standardizedFileURL
      guard let document = documents[url], let server = servers[document.server] else { return }
      server.save(url, text: text)
    }

    public func didClose(_ url: URL) {
      let url = url.standardizedFileURL
      guard let document = documents.removeValue(forKey: url), let server = servers[document.server]
      else { return }
      server.close(url)
    }

    // MARK: - Navigation

    /// Where the symbol at a position is defined (or declared, or its
    /// type, with another method).
    public func locations(
      _ method: String = "textDocument/definition", url: URL, position: LSPPosition
    ) async -> [LSPLocation] {
      let url = url.standardizedFileURL
      guard let document = documents[url], let server = servers[document.server] else { return [] }
      return (try? await server.locations(method, url: url, position: position)) ?? []
    }

    public func hover(url: URL, position: LSPPosition) async -> String? {
      let url = url.standardizedFileURL
      guard let document = documents[url], let server = servers[document.server] else { return nil }
      return try? await server.hover(url: url, position: position)
    }

    /// Whether this open file's server renames symbols.
    public func supportsRename(_ url: URL) -> Bool {
      server(ofOpen: url)?.supportsRename ?? false
    }

    /// The edits that rename the symbol at a position; none when the file has no server that renames, or it failed.
    public func rename(url: URL, position: LSPPosition, newName: String) async -> [LSPTextEdit] {
      let url = url.standardizedFileURL
      guard let server = server(ofOpen: url) else { return [] }
      return (try? await server.rename(url: url, position: position, newName: newName)) ?? []
    }

    // MARK: - Completion

    /// Whether this open file's server completes code.
    public func supportsCompletion(_ url: URL) -> Bool {
      server(ofOpen: url)?.supportsCompletion ?? false
    }

    /// Whether this open file's server is Code's own (`code-lsp`: Code's scanner in a process of its own).
    public func isBuiltIn(_ url: URL) -> Bool {
      server(ofOpen: url)?.configuration.install == .builtIn
    }

    /// The characters that ask this file's server for completions.
    public func completionTriggerCharacters(_ url: URL) -> Set<String> {
      server(ofOpen: url)?.completionTriggerCharacters ?? []
    }

    /// Completions at a position; nil when the file has no server that
    /// completes code, or the request failed (or was cancelled).
    public func completions(url: URL, position: LSPPosition, trigger: LSPCompletionTrigger) async
      -> LSPCompletionList?
    {
      let url = url.standardizedFileURL
      guard let server = server(ofOpen: url), server.supportsCompletion else { return nil }
      return try? await server.completions(url: url, position: position, trigger: trigger)
    }

    public func resolve(_ item: LSPCompletionItem, url: URL) async -> LSPCompletionItem? {
      guard let server = server(ofOpen: url) else { return nil }
      return try? await server.resolve(item)
    }

    private func server(ofOpen url: URL) -> LanguageServer? {
      guard let document = documents[url.standardizedFileURL] else { return nil }
      return servers[document.server]
    }

    // MARK: - Lifecycle

    /// The last lines a server wrote to standard error, for settings.
    public func log(for id: String) -> String {
      servers.values.filter { $0.configuration.id == id }.map(\.log).joined(separator: "\n")
    }

    /// Stops every server; open documents reopen with the next `didOpen`.
    public func stopAll() {
      let running = servers.values
      servers = [:]
      documents = [:]
      diagnostics = [:]
      states = [:]
      activity = nil
      for server in running { Task { await server.stop() } }
    }

    /// Forgets that a server was missing or failed, so the next file opened
    /// tries it again (after installing it).
    public func retry(_ id: String) {
      states[id] = nil
      for (key, server) in servers where server.configuration.id == id {
        servers[key] = nil
        for (url, document) in documents where document.server == key { documents[url] = nil }
        Task { await server.stop() }
      }
    }
  }
#endif
