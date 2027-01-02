#if os(macOS)
import Foundation
import Testing

@testable import CodeModel
@testable import CodeSwiftModel

/// A folder that isn't trusted has its `Package.swift` evaluated on the Mac, as SwiftPM's sandbox holds it. This fails
/// if a SwiftPM stops doing that: then `Project.sandboxesManifests` must be false.
@Suite struct ManifestSandboxTests {
  @Test func anUntrustedManifestIsReadAndWritesNothing() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("Manifest-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let sources = root.appendingPathComponent("Code")
    try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
    try "let a = 1\n".write(to: sources.appendingPathComponent("A.swift"), atomically: true, encoding: .utf8)
    let written = root.appendingPathComponent("written"), touched = root.appendingPathComponent("touched")
    try """
    // swift-tools-version: 5.9
    import Foundation
    import PackageDescription
    try? "x".write(toFile: "\(written.path)", atomically: false, encoding: .utf8)
    let touch = Process()
    touch.executableURL = URL(fileURLWithPath: "/usr/bin/touch")
    touch.arguments = ["\(touched.path)"]
    try? touch.run()
    touch.waitUntilExit()
    let socketFile = socket(AF_INET, SOCK_STREAM, 0)
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(9).bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    let connected = withUnsafePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(socketFile, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    // EPERM is the sandbox's answer; a closed port alone is ECONNREFUSED.
    let isBlocked = connected != 0 && errno == EPERM
    let package = Package(name: "P", targets: [.target(name: isBlocked ? "Blocked" : "Reached", path: "Code")])
    """.write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)

    let model = try #require(ModelLanguage.swift.make(root.path, false) as? Model)
    // The name is the manifest's own, so it ran.
    #expect(model.project.swift.moduleName(ofRelative: "Code/A.swift") == "Blocked")
    #expect(!FileManager.default.fileExists(atPath: written.path))
    #expect(!FileManager.default.fileExists(atPath: touched.path))
  }
}
#endif
