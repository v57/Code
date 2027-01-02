#if os(macOS) || os(Linux)
import CodeWorkspace
import Foundation
import Testing

@testable import CodeKit

/// In a folder that isn't trusted no installed formatter starts on a save, not even one from the PATH; Code's own does
/// when it's on.
@MainActor
@Suite struct UntrustedFormattingTests {
  @Test func onlyCodesOwnFormatterRunsUntilTrusted() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("Format-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let ran = root.appendingPathComponent("ran"), command = root.appendingPathComponent("gofmt")
    try "#!/bin/sh\ntouch '\(ran.path)'\necho formatted\n".write(to: command, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: command.path)
    let file = root.appendingPathComponent("main.go"), text = "package main\n\nfunc main() {\nx := 1\n}\n"

    var settings = ServiceSettings()
    settings.formatterCommands = ["gofmt": command.path]
    let services = ProjectServices(workspace: Workspace(root: root), settings: settings)
    defer { services.shutDown() }
    services.isTrusted = false
    #expect(try await services.formatted(text, url: file) == nil)
    #expect(services.statusMessage != nil)
    services.settings.usesBuiltInFormatter = true
    #expect(try await services.formatted(text, url: file) == "package main\n\nfunc main() {\n\tx := 1\n}\n")
    #expect(!FileManager.default.fileExists(atPath: ran.path))

    services.isTrusted = true
    #expect(try await services.formatted(text, url: file) == "formatted\n")
    #expect(FileManager.default.fileExists(atPath: ran.path))
  }
}
#endif
