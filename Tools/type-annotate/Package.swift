// swift-tools-version:6.0

import PackageDescription

/// type-annotate: writes the types the compiler inferred into closure parameters and variables, where the type is
/// short, so the type checker has less to solve. Types come from the compiler's own typed AST (`-dump-ast-format json`)
/// run with the build's exact arguments, and every file is type-checked again after the edit: an annotation that
/// doesn't compile is dropped.
let package = Package(
  name: "type-annotate",
  platforms: [.macOS(.v14)],
  targets: [
    .executableTarget(name: "type-annotate", swiftSettings: [.swiftLanguageMode(.v5)])
  ]
)
