import Foundation

/// Where a folder's git repository was cloned from, read from its config without running git.
enum GitOrigin {
  /// The sites whose clones `FolderTrust.asksFirst` needs no question for.
  static let knownHosts: Set<String> = ["github.com", "gitlab.com", "bitbucket.org"]
  /// The sites' SSH over port 443.
  private static let aliases = [
    "ssh.github.com": "github.com", "altssh.gitlab.com": "gitlab.com", "altssh.bitbucket.org": "bitbucket.org",
  ]

  /// Whether the folder is in a repository cloned from one of `knownHosts`. The nearest repository decides, so a
  /// submodule from elsewhere isn't trusted for the repository around it.
  static func isKnown(_ path: String, home: String = NSHomeDirectory()) -> Bool {
    guard let config = config(above: path, home: home), let remote = remote(in: config), let host = host(of: remote)
    else { return false }
    return knownHosts.contains(host)
  }

  /// The config of the repository the folder is in. The home folder and those above it don't count: one kept in git
  /// (dotfiles) would make every download in it part of that repository.
  static func config(above path: String, home: String) -> String? {
    let home = FolderTrust.path(URL(fileURLWithPath: home))
    var folder = path
    while folder != home, !home.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") {
      let git = folder + "/.git"
      var isDirectory: ObjCBool = false
      if FileManager.default.fileExists(atPath: git, isDirectory: &isDirectory) {
        return isDirectory.boolValue ? read(git + "/config") : linkedConfig(git, in: folder)
      }
      let parent = (folder as NSString).deletingLastPathComponent
      if parent == folder || parent.isEmpty { return nil }
      folder = parent
    }
    return nil
  }

  /// A worktree's or submodule's `.git` is a file naming its git folder; a worktree's config is in the main one's
  /// (`commondir`).
  private static func linkedConfig(_ file: String, in folder: String) -> String? {
    guard let line = read(file)?.split(whereSeparator: \.isNewline).first, line.hasPrefix("gitdir:") else { return nil }
    let git = resolve(line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces), in: folder)
    if let common = read(git + "/commondir")?.trimmingCharacters(in: .whitespacesAndNewlines), !common.isEmpty {
      return read(resolve(common, in: git) + "/config")
    }
    return read(git + "/config")
  }

  private static func resolve(_ path: String, in folder: String) -> String {
    URL(fileURLWithPath: path, relativeTo: URL(fileURLWithPath: folder, isDirectory: true)).standardizedFileURL.path
  }

  private static func read(_ path: String) -> String? {
    try? String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8)
  }

  /// The URL of `origin`, else of the only remote.
  static func remote(in config: String) -> String? {
    var urls: [String: String] = [:]
    var name: String?
    for line in config.split(whereSeparator: \.isNewline) {
      let line = line.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("[") {
        name = nil
        let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
        if parts.count == 3, parts[0].dropFirst().trimmingCharacters(in: .whitespaces).lowercased() == "remote" {
          name = String(parts[1])
        }
      } else if let name, urls[name] == nil, let equals = line.firstIndex(of: "="),
        line[..<equals].trimmingCharacters(in: .whitespaces).lowercased() == "url"
      {
        urls[name] = line[line.index(after: equals)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\""))
      }
    }
    return urls["origin"] ?? (urls.count == 1 ? urls.first?.value : nil)
  }

  /// The host of an https or ssh remote, or of `git@host:owner/repo`. Others (http, git, a path) name none: nothing
  /// says their code came from that host.
  static func host(of remote: String) -> String? {
    var host: String?
    if remote.contains("://") {
      guard let url = URLComponents(string: remote), ["https", "ssh", "git+ssh"].contains(url.scheme?.lowercased() ?? "")
      else { return nil }
      host = url.host
    } else if let colon = remote.firstIndex(of: ":"), !remote[..<colon].contains("/") {
      host = remote[..<colon].split(separator: "@").last.map(String.init)
    }
    return host.map { $0.lowercased() }.map { aliases[$0] ?? $0 }
  }
}
