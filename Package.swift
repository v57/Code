// swift-tools-version: 6.4

import PackageDescription

let swiftSettings: [SwiftSetting] = [.enableUpcomingFeature("ApproachableConcurrency")]

/// Another v57 repository: GitHub's main branch, or the checkout next to this one with `V57_LOCAL=1`.
func v57(_ name: String) -> Package.Dependency {
  Context.environment["V57_LOCAL"] == nil
    ? .package(url: "https://github.com/v57/\(name).git", branch: "main") : .package(path: "../\(name)")
}

/// CodeKit is split into libraries a project can take one at a time:
///
/// - CodeHighlighting: languages, the incremental syntax highlighter, themes
///   (platform-neutral, no dependencies; what Git's diffs and Md's fenced code need).
/// - CodeWorkspace: project folders — file tree, watching, Quick Open index,
///   text documents with autosave, tabs and sessions (platform-neutral).
/// - CodeEditor: the code editor view (text in, text out): AppKit on the Mac, UIKit on iPhone and iPad.
/// - CodeActions: Xcode-style schemes found in a project folder (Xcode,
///   SwiftPM, Cargo, Go, Gradle/Android, Node, Python, …), run destinations
///   (Mac, simulators, devices, Android), and running build/run/test with
///   progress and the build log's issues (macOS), or on another machine
///   over SSH (SSHKit's in-process client on iPhone and iPad).
/// - CodeActionsUI: the actions' sheets drawn with ComponentKit, for every
///   app that runs CodeActions (Code, Shell): the Notarization sheet.
/// - CodeProgress: progress of operations made of stages (builds, downloads
///   and installs, batches), estimated from how long each stage took before,
///   by the resource it waits on and the size of its work (platform-neutral).
/// - CodeLSP: language server client (JSON-RPC over stdio) and the servers
///   for each language, installed from their official sources (macOS).
/// - CodeMinimap: Xcode's minimap, drawn as shapes, with marks (AppKit).
/// - CodeFormatting: formatters run before an explicit save (swift-format,
///   prettier, gofmt, …) (macOS).
/// - CodeAutocompletion: Xcode's completion list over the editor, fed by a
///   provider (a language server, or the file's words and the language's
///   keywords), fuzzy matching, snippets as placeholders (AppKit).
/// - CodeIcons: file icons for languages, data and project files: an SF
///   Symbol, else one to three letters in the language's color (SwiftUI,
///   platform-neutral).
/// - CodeScan: a byte-level scanner over CodeHighlighting's languages, every file's declarations and scopes, and a
///   workspace index that answers definitions, references, symbols and completions without a compiler
///   (platform-neutral).
/// - CodePretty: a formatter for every language on CodeScan's tokens; refuses any result whose tokens changed.
/// - CodeServer: a language server (LSP over stdio) for every language on CodeScan and CodePretty.
/// - CodeModel: the language-neutral core of a code model: a file's declarations as tables, token navigation and
///   conditional compilation, the project's modules and what each file sees, types, answers, places and references.
/// - CodeSwiftModel: Swift's code model on CodeModel, built in layers only as far as a question needs:
///   definitions (exact, candidates or unknown), completions and references, without a compiler or an index
///   (`swift-model` measures it).
/// - CodeGoModel: Go's code model on CodeModel: packages, the standard library and modules from source
///   (`code-model` measures any language's model).
/// - CodeTypeScriptModel: TypeScript's and JavaScript's code model on CodeModel: each file a module, TypeScript's lib
///   files and a project's own `node_modules` types from source.
/// - CodeClangModel: C's, C++'s and Objective-C's code model on CodeModel: includes, macros and conditional code as
///   the platform builds, the SDK's headers and frameworks from source (its module maps are also Swift's Clang importer's).
/// - CodePythonModel: Python's code model on CodeModel: modules and packages from the file tree, the standard library
///   and a project's virtual environment from source, builtins and C modules from generated stubs.
/// - CodeRustModel: Rust's code model on CodeModel: crates and modules from Cargo.toml and `mod` items, cfg as this machine
///   builds, dependencies from Cargo's registry on disk, the standard library from a hand-written stub.
/// - CodeJavaModel: Java's code model on CodeModel: packages from the file tree and Gradle/Maven source roots, the
///   platform's sources (a JDK's src.zip or the Android SDK's stubs) and dependencies' -sources.jars read in place.
/// - CodeKotlinModel: Kotlin's code model on CodeModel, over CodeJavaModel's JVM layout (a mixed project's Java files
///   are Java's units), the standard library from a generated stub of its declarations.
/// - CodeCSharpModel: C#'s code model on CodeModel: projects from .csproj files (ProjectReference, implicit and global
///   usings, DefineConstants), namespaces whatever the folders, the .NET base library from a generated stub.
/// - CodeDartModel: Dart's code model on CodeModel: libraries and parts, packages from package_config.json or
///   pubspec.lock and the pub cache read in place, the dart: libraries from an SDK on disk or a hand-written stub.
/// - CodePHPModel: PHP's code model on CodeModel: namespaces and use imports, Composer's autoloading (PSR-4, PSR-0,
///   classmap, files) from composer.json and vendor/composer read in place, PHP's own declarations from a hand-written stub.
/// - CodeRubyModel: Ruby's code model on CodeModel: constants by lexical scope and ancestors, requires through the load
///   path, Gemfile.lock's gems and the standard library read in place, Ruby's core classes from a stub generated from rbs.
/// - CodeScalaModel: Scala's code model on CodeModel, over CodeJavaModel's JVM layout (sbt, Mill and scala-cli source
///   roots; a mixed project's Java files are Java's units), the standard library from a hand-written stub.
/// - CodeLuaModel: Lua's code model on CodeModel: locals by Lua's scoping, globals over the program, tables through
///   require, setmetatable and __index, LuaLS annotations, the standard library from a hand-written stub.
/// - CodeHaskellModel: Haskell's code model on CodeModel: the layout rule, locals by Haskell's scoping, names through
///   imports and export lists as GHC's renamer finds them, class methods, record fields; base from a hand-written stub.
/// - CodeShellModel: the code models of shell scripts (sh, bash, zsh) and PowerShell on CodeModel: functions and
///   variables by dynamic scope, sourced and dot-sourced files, modules, builtins and cmdlets from hand-written stubs.
/// - CodeSimulator: a booted iOS Simulator's screen and input from Xcode's own frameworks (CoreSimulator and
///   SimulatorKit, private, loaded at run time), with the SwiftUI view that shows it (macOS; empty elsewhere).
/// - CodeKit: all of the above, plus what connects them (an editor for a
///   workspace's documents with language services, issues and breakpoints).
///
/// The apps are the package in App/ (App/Package.swift), so the libraries carry none of their dependencies.
/// CodeSimulatorPrivate is Objective-C over Xcode's simulator frameworks, macOS only (an empty stub elsewhere, since
/// SwiftPM builds every target on every platform).
#if os(Windows) || os(Linux) || V57_ANDROID
let simulatorPrivateExcludes = ["CodeSimulatorPrivate.m"]
#else
let simulatorPrivateExcludes = ["Stub.c"]
#endif

let package = Package(
  name: "Code",
  platforms: [
    .macOS(.v14),
    .iOS(.v17),
  ],
  products: [
    .library(name: "CodeKit", targets: ["CodeKit"]),
    .library(name: "CodeHighlighting", targets: ["CodeHighlighting"]),
    .library(name: "CodeWorkspace", targets: ["CodeWorkspace"]),
    .library(name: "CodeEditor", targets: ["CodeEditor"]),
    .library(name: "CodeActions", targets: ["CodeActions"]),
    .library(name: "CodeActionsUI", targets: ["CodeActionsUI"]),
    .library(name: "CodeLSP", targets: ["CodeLSP"]),
    .library(name: "CodeMinimap", targets: ["CodeMinimap"]),
    .library(name: "CodeFormatting", targets: ["CodeFormatting"]),
    .library(name: "CodeAutocompletion", targets: ["CodeAutocompletion"]),
    .library(name: "CodeIcons", targets: ["CodeIcons"]),
    .library(name: "CodeProgress", targets: ["CodeProgress"]),
    .library(name: "CodeFolders", targets: ["CodeFolders"]),
    .library(name: "CodeScan", targets: ["CodeScan"]),
    .library(name: "CodePretty", targets: ["CodePretty"]),
    .library(name: "CodeServer", targets: ["CodeServer"]),
    .library(name: "CodeModel", targets: ["CodeModel"]),
    .library(name: "CodeSwiftModel", targets: ["CodeSwiftModel"]),
    .library(name: "CodeGoModel", targets: ["CodeGoModel"]),
    .library(name: "CodeTypeScriptModel", targets: ["CodeTypeScriptModel"]),
    .library(name: "CodeClangModel", targets: ["CodeClangModel"]),
    .library(name: "CodePythonModel", targets: ["CodePythonModel"]),
    .library(name: "CodeRustModel", targets: ["CodeRustModel"]),
    .library(name: "CodeJavaModel", targets: ["CodeJavaModel"]),
    .library(name: "CodeKotlinModel", targets: ["CodeKotlinModel"]),
    .library(name: "CodeCSharpModel", targets: ["CodeCSharpModel"]),
    .library(name: "CodeDartModel", targets: ["CodeDartModel"]),
    .library(name: "CodePHPModel", targets: ["CodePHPModel"]),
    .library(name: "CodeRubyModel", targets: ["CodeRubyModel"]),
    .library(name: "CodeScalaModel", targets: ["CodeScalaModel"]),
    .library(name: "CodeLuaModel", targets: ["CodeLuaModel"]),
    .library(name: "CodeHaskellModel", targets: ["CodeHaskellModel"]),
    .library(name: "CodeShellModel", targets: ["CodeShellModel"]),
    .library(name: "CodeSimulator", targets: ["CodeSimulator"]),
    .executable(name: "code-lsp", targets: ["code-lsp"]),
    .executable(name: "code-pretty", targets: ["code-pretty"]),
    .executable(name: "swift-model", targets: ["swift-model"]),
    .executable(name: "code-model", targets: ["code-model"]),
  ],
  // SSHKit: remote actions over SSH, in-process (../SSH). ComponentKit: CodeActionsUI's sheets (../Component).
  dependencies: [v57("SSH"), v57("Component")],
  targets: [
    .target(name: "CodeHighlighting", swiftSettings: swiftSettings),
    .target(name: "CodeFolders", swiftSettings: swiftSettings),
    .target(name: "CodeWorkspace", dependencies: ["CodeHighlighting", "CodeFolders"], swiftSettings: swiftSettings),
    .target(name: "CodeEditor", dependencies: ["CodeHighlighting"], swiftSettings: swiftSettings),
    .target(name: "CodeProgress", swiftSettings: swiftSettings),
    .target(
      name: "CodeActions", dependencies: ["CodeProgress", "CodeFolders", .product(name: "SSHKit", package: "SSH")],
      // Release/: the linker and asset catalog compiler Install archives Mac apps with (copies of Dev's).
      resources: [.copy("Release")], swiftSettings: swiftSettings),
    .target(
      name: "CodeActionsUI", dependencies: ["CodeActions", .product(name: "ComponentKit", package: "Component")],
      swiftSettings: swiftSettings),
    .target(name: "CodeLSP", dependencies: ["CodeFolders"], swiftSettings: swiftSettings),
    .target(name: "CodeScan", dependencies: ["CodeHighlighting", "CodeFolders"], swiftSettings: swiftSettings),
    .target(name: "CodePretty", dependencies: ["CodeScan"], swiftSettings: swiftSettings),
    .target(name: "CodeServer", dependencies: ["CodeScan", "CodePretty", "CodeLSP"], swiftSettings: swiftSettings),
    .executableTarget(name: "code-lsp", dependencies: ["CodeServer"], swiftSettings: swiftSettings),
    .executableTarget(name: "code-pretty", dependencies: ["CodeScan", "CodePretty"], swiftSettings: swiftSettings),
    // Swift 5 mode: their tables are plain classes used from one thread at a time (CodeKit's SwiftModelService).
    .target(name: "CodeModel", dependencies: ["CodeScan"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    // CodeClangModel's module maps and frameworks are the ones Swift's Clang importer reads.
    .target(name: "CodeSwiftModel", dependencies: ["CodeScan", "CodeModel", "CodeClangModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .executableTarget(name: "swift-model", dependencies: ["CodeSwiftModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeGoModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeTypeScriptModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeClangModel", dependencies: ["CodeHighlighting", "CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodePythonModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeRustModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeJavaModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    // Kotlin reads its project's Java files, the platform and the Gradle layout with Java's model.
    .target(name: "CodeKotlinModel", dependencies: ["CodeScan", "CodeModel", "CodeJavaModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeCSharpModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeDartModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodePHPModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeRubyModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    // Scala reads its project's Java files, the platform and the JVM build layouts with Java's model.
    .target(name: "CodeScalaModel", dependencies: ["CodeScan", "CodeModel", "CodeJavaModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeLuaModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeHaskellModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeShellModel", dependencies: ["CodeScan", "CodeModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    // Every language's model, by file extension or --language: the language-neutral swift-model.
    .executableTarget(
      name: "code-model",
      dependencies: [
        "CodeModel", "CodeSwiftModel", "CodeGoModel", "CodeTypeScriptModel", "CodeClangModel", "CodePythonModel", "CodeRustModel",
        "CodeJavaModel", "CodeKotlinModel", "CodeCSharpModel", "CodeDartModel", "CodePHPModel", "CodeRubyModel", "CodeScalaModel",
        "CodeLuaModel", "CodeHaskellModel", "CodeShellModel",
      ],
      swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .target(name: "CodeSimulatorPrivate", exclude: simulatorPrivateExcludes),
    .target(
      name: "CodeSimulator",
      dependencies: [.target(name: "CodeSimulatorPrivate", condition: .when(platforms: [.macOS]))],
      swiftSettings: swiftSettings),
    .target(name: "CodeMinimap", dependencies: ["CodeHighlighting"], swiftSettings: swiftSettings),
    .target(name: "CodeFormatting", swiftSettings: swiftSettings),
    .target(name: "CodeIcons", swiftSettings: swiftSettings),
    .target(
      name: "CodeAutocompletion", dependencies: ["CodeHighlighting", "CodeEditor"],
      swiftSettings: swiftSettings),
    .target(
      name: "CodeKit",
      dependencies: [
        "CodeHighlighting", "CodeWorkspace", "CodeEditor", "CodeActions", "CodeLSP", "CodeMinimap",
        "CodeFormatting", "CodeAutocompletion", "CodeIcons", "CodeProgress", "CodeFolders", "CodeScan", "CodePretty", "CodeSwiftModel",
        "CodeGoModel", "CodeTypeScriptModel", "CodeClangModel", "CodePythonModel", "CodeRustModel", "CodeJavaModel", "CodeKotlinModel",
        "CodeCSharpModel", "CodeDartModel", "CodePHPModel", "CodeRubyModel", "CodeScalaModel", "CodeLuaModel",
        "CodeHaskellModel",
        "CodeShellModel",
      ],
      swiftSettings: swiftSettings),

    .testTarget(
      name: "CodeHighlightingTests", dependencies: ["CodeHighlighting"],
      swiftSettings: swiftSettings),
    .testTarget(name: "CodeScanTests", dependencies: ["CodeScan"], swiftSettings: swiftSettings),
    .testTarget(name: "CodePrettyTests", dependencies: ["CodePretty"], swiftSettings: swiftSettings),
    .testTarget(name: "CodeServerTests", dependencies: ["CodeServer"], swiftSettings: swiftSettings),
    .testTarget(
      name: "CodeSwiftModelTests", dependencies: ["CodeSwiftModel"],
      swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeGoModelTests", dependencies: ["CodeGoModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeTypeScriptModelTests", dependencies: ["CodeTypeScriptModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodePythonModelTests", dependencies: ["CodePythonModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeRustModelTests", dependencies: ["CodeRustModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeJavaModelTests", dependencies: ["CodeJavaModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeKotlinModelTests", dependencies: ["CodeKotlinModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeCSharpModelTests", dependencies: ["CodeCSharpModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeDartModelTests", dependencies: ["CodeDartModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodePHPModelTests", dependencies: ["CodePHPModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeRubyModelTests", dependencies: ["CodeRubyModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeScalaModelTests", dependencies: ["CodeScalaModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeLuaModelTests", dependencies: ["CodeLuaModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeHaskellModelTests", dependencies: ["CodeHaskellModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeShellModelTests", dependencies: ["CodeShellModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeClangModelTests", dependencies: ["CodeClangModel"], swiftSettings: swiftSettings + [.swiftLanguageMode(.v5)]),
    .testTarget(
      name: "CodeWorkspaceTests", dependencies: ["CodeWorkspace"], swiftSettings: swiftSettings),
    .testTarget(name: "CodeEditorTests", dependencies: ["CodeEditor"], swiftSettings: swiftSettings),
    .testTarget(name: "CodeSimulatorTests", dependencies: ["CodeSimulator"], swiftSettings: swiftSettings),
    .testTarget(name: "CodeKitTests", dependencies: ["CodeKit"], swiftSettings: swiftSettings),
    .testTarget(
      name: "CodeActionsTests", dependencies: ["CodeActions"], swiftSettings: swiftSettings),
    .testTarget(name: "CodeLSPTests", dependencies: ["CodeLSP"], swiftSettings: swiftSettings),
    .testTarget(
      name: "CodeAutocompletionTests", dependencies: ["CodeAutocompletion"],
      swiftSettings: swiftSettings),
    .testTarget(name: "CodeIconsTests", dependencies: ["CodeIcons"], swiftSettings: swiftSettings),
    .testTarget(
      name: "CodeProgressTests", dependencies: ["CodeProgress"], swiftSettings: swiftSettings),
    .testTarget(
      name: "CodeFormattingTests", dependencies: ["CodeFormatting"], swiftSettings: swiftSettings),
  ])

#if os(Windows) || os(Linux) || V57_ANDROID
// Off Apple platforms SwiftUI, CryptoKit and os are v57/SwiftUI's, and SwiftUIPortability adds the Foundation APIs
// swift-corelibs-foundation lacks.
package.dependencies += [v57("SwiftUI")]
for target in package.targets
where (target.type == .regular || target.type == .executable) && target.name != "CodeSimulatorPrivate" {
  target.dependencies += [
    .product(name: "SwiftUIPortability", package: "SwiftUI"), .product(name: "os", package: "SwiftUI"),
    .product(name: "CryptoKit", package: "SwiftUI"),
  ]
  // Imported everywhere, as Foundation brings `String(localized:)` and the rest on Apple platforms.
  target.swiftSettings = (target.swiftSettings ?? []) + [
    .unsafeFlags(["-Xfrontend", "-import-module", "-Xfrontend", "SwiftUIPortability"])
  ]
  if ["CodeIcons", "CodeEditor", "CodeKit", "CodeActionsUI"].contains(target.name) {
    target.dependencies += [.product(name: "SwiftUI", package: "SwiftUI")]
  }
}
#endif
