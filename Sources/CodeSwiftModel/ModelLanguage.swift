import CodeModel

extension Model: LanguageModel {}

extension ModelLanguage {
  /// Swift: `.swift` files, read again when a `Package.swift` changes. The manifest is evaluated in a trusted
  /// folder, and in any on the Mac (`Project.sandboxesManifests`).
  public static let swift = ModelLanguage(name: "Swift", extensions: ["swift"], manifests: ["Package.swift"]) { root, trusted in
    Model(project: Project(root: root, runsManifest: trusted || Project.sandboxesManifests))
  }
}
