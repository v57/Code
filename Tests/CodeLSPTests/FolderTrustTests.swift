import Foundation
import Testing

@testable import CodeFolders

/// Clones from GitHub, GitLab and Bitbucket are trusted at their first build without a question (`GitOrigin`).
@Suite struct FolderTrustTests {
  @Test(arguments: [
    ("https://github.com/v57/Code.git", true), ("https://user@GitHub.com/v57/Code", true),
    ("git@github.com:v57/Code.git", true), ("ssh://git@ssh.github.com:443/v57/Code.git", true),
    ("git@gitlab.com:group/app.git", true), ("https://bitbucket.org/team/app.git", true),
    ("https://github.com.evil.example/v57/Code.git", false), ("https://github.com@evil.example/Code.git", false),
    ("git@evil.example:github.com/Code.git", false), ("https://gitlab.company.example/app.git", false),
    // Nothing proves these came from the site.
    ("http://github.com/v57/Code.git", false), ("git://github.com/v57/Code.git", false),
    ("/Volumes/USB/github.com/Code", false), ("./github.com:x", false), ("", false),
  ])
  func knownHosts(remote: String, isKnown: Bool) {
    #expect(GitOrigin.host(of: remote).map(GitOrigin.knownHosts.contains) ?? false == isKnown)
  }

  @Test func remoteOfAConfig() {
    let origin = """
      [core]
      \tbare = false
      [remote "fork"]
      \turl = https://evil.example/app.git
      [remote "origin"]
      \turl = git@github.com:v57/Code.git
      \tfetch = +refs/heads/*:refs/remotes/origin/*
      [branch "main"]
      \tremote = origin
      """
    #expect(GitOrigin.remote(in: origin) == "git@github.com:v57/Code.git")
    #expect(GitOrigin.remote(in: "[remote \"up\"]\n url = https://github.com/a/b") == "https://github.com/a/b")
    // Several and none is origin: nothing says which one the files are from.
    #expect(GitOrigin.remote(in: "[remote \"a\"]\nurl = https://github.com/a/b\n[remote \"b\"]\nurl = x") == nil)
    #expect(GitOrigin.remote(in: "[core]\n\tbare = false") == nil)
  }

  @Test func theNearestRepositoryDecides() throws {
    let base = URL(fileURLWithPath: FolderTrust.path(FileManager.default.temporaryDirectory))
      .appendingPathComponent("Origin-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    func write(_ text: String, _ path: String) throws {
      let url = base.appendingPathComponent(path)
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try text.write(to: url, atomically: true, encoding: .utf8)
    }
    func isKnown(_ path: String, home: String = "home") -> Bool {
      GitOrigin.isKnown(base.appendingPathComponent(path).path, home: base.appendingPathComponent(home).path)
    }
    func config(_ url: String) -> String { "[remote \"origin\"]\n\turl = \(url)\n" }
    try write(config("https://github.com/v57/App.git"), "home/App/.git/config")
    try write("", "home/App/Sources/a.swift")
    try write("", "home/Plain/a.swift")
    #expect(isKnown("home/App"))
    #expect(isKnown("home/App/Sources"))
    #expect(!isKnown("home/Plain"))

    // A submodule from elsewhere, inside the GitHub clone.
    try write("gitdir: ../../.git/modules/Lib\n", "home/App/Libs/Lib/.git")
    try write(config("https://evil.example/Lib.git"), "home/App/.git/modules/Lib/config")
    #expect(!isKnown("home/App/Libs/Lib"))

    // A worktree: its config is the main checkout's.
    try write("gitdir: \(base.path)/home/App/.git/worktrees/fix\n", "home/App-fix/.git")
    try write("../..\n", "home/App/.git/worktrees/fix/commondir")
    #expect(isKnown("home/App-fix"))

    // Dotfiles on GitHub don't make the whole home folder a clone.
    try write(config("https://github.com/me/dotfiles.git"), "home/.git/config")
    #expect(!isKnown("home/Plain"))
    #expect(!isKnown("home"))
    #expect(isKnown("home/App"))
  }
}
