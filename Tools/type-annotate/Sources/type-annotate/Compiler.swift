import Foundation

/// One module's compiler invocation, taken from an xcodebuild log, turned into a frontend command that type-checks a
/// single file of it (`-primary-file`) with every other file of the module as context.
struct ModuleCommand {
  var name: String
  var directory: String
  var files: [String]
  /// The frontend and its arguments, without input files or a primary file.
  var frontend: [String]

  /// The xcodebuild log (its normal output, not `-quiet`) has a `builtin-SwiftDriver -- swiftc …` line for every Swift
  /// module, after the task's `cd` line.
  static func load(log: String, module: String) throws -> ModuleCommand {
    let text = try String(contentsOfFile: log, encoding: .utf8)
    var directory: String?
    var driver: [String]?
    for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
      let trimmed = line.drop { $0 == " " }
      if trimmed.hasPrefix("cd ") {
        directory = shellWords(trimmed.dropFirst(3)).first
      } else if trimmed.hasPrefix("builtin-SwiftDriver -- "), trimmed.contains(" -module-name \(module) ") {
        driver = Array(shellWords(trimmed.dropFirst("builtin-SwiftDriver -- ".count)))
        break
      }
    }
    guard let driver, let directory else { throw Failure("no swiftc command for module \(module) in \(log)") }
    guard let list = driver.first(where: { $0.hasPrefix("@") && $0.hasSuffix(".SwiftFileList") }) else {
      throw Failure("the \(module) command has no .SwiftFileList")
    }
    let files = shellWords(Substring(try String(contentsOfFile: String(list.dropFirst()), encoding: .utf8)))
    return ModuleCommand(
      name: module, directory: directory, files: files,
      frontend: try frontendCommand(driver: driver, directory: directory))
  }

  /// Asks the driver which frontend job it would run to type-check the module (`-###`), from the build's own
  /// arguments minus everything about outputs, explicit modules and incremental builds.
  private static func frontendCommand(driver: [String], directory: String) throws -> [String] {
    let dropFlag: Set<String> = [
      "-c", "-enable-batch-mode", "-incremental", "-save-temps", "-no-color-diagnostics", "-explicit-module-build",
      "-emit-dependencies", "-emit-module", "-serialize-diagnostics", "-emit-const-values", "-emit-localized-strings",
      "-validate-clang-modules-once", "-g", "-emit-objc-header", "-experimental-emit-module-separately",
      "-whole-module-optimization", "-wmo",
    ]
    let dropWithValue: Set<String> = [
      "-output-file-map", "-module-cache-path", "-clang-scanner-module-cache-path", "-sdk-module-cache-path",
      "-emit-module-path", "-dependency-scan-serialize-diagnostics-path", "-clang-build-session-file",
      "-const-gather-protocols-list", "-index-store-path", "-emit-localized-strings-path", "-emit-objc-header-path",
      "-emit-module-interface-path", "-emit-private-module-interface-path", "-emit-abi-descriptor-path",
      "-emit-api-descriptor-path", "-pch-output-dir", "-num-threads", "-o",
    ]
    let frontendOnly: Set<String> = ["-serialize-debugging-options", "-debug-time-function-bodies"]
    var args: [String] = []
    var i = 1  // past swiftc itself
    while i < driver.count {
      let a = driver[i]
      if dropFlag.contains(a) || (a.hasPrefix("-j") && a.count > 2 && a.dropFirst(2).allSatisfy(\.isNumber)) {
        i += 1
      } else if dropWithValue.contains(a) {
        i += 2
      } else if a == "-Xfrontend", i + 1 < driver.count, frontendOnly.contains(driver[i + 1]) {
        i += 2
      } else {
        args.append(a)
        i += 1
      }
    }
    let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("type-annotate/ModuleCache").path
    args += ["-module-cache-path", cache, "-typecheck", "-###"]
    let result = try run(driver[0], args, in: directory)
    guard result.status == 0, let job = result.stdoutText.split(separator: "\n").first else {
      throw Failure("swiftc -### failed:\n\(result.stderrText)")
    }
    var words = shellWords(job)
    // the job's own inputs and outputs: the primary file and the rest are given per file
    let dropJob: Set<String> = [
      "-filelist", "-primary-file", "-supplementary-output-file-map", "-emit-reference-dependencies-path",
      "-emit-dependencies-path", "-serialize-diagnostics-path", "-o",
    ]
    var cleaned: [String] = []
    var k = 0
    while k < words.count {
      if dropJob.contains(words[k]) {
        k += 2
      } else {
        cleaned.append(words[k])
        k += 1
      }
    }
    words = cleaned
    guard words.first?.hasSuffix("swift-frontend") == true else { throw Failure("unexpected job: \(job.prefix(200))") }
    // a job without -filelist lists its inputs inline: take them out, they're added per file
    let inputs = Set(words.filter { $0.hasSuffix(".swift") })
    return words.filter { !inputs.contains($0) }
  }

  /// The frontend arguments that check `file` (`mode` is `-typecheck` or `-dump-ast`) with the module around it.
  func arguments(for file: String, mode: String, extra: [String] = []) -> [String] {
    var args = Array(frontend.dropFirst()).map { $0 == "-typecheck" ? mode : $0 }
    args += extra
    args += ["-primary-file", file]
    args += files.filter { $0 != file }
    return args
  }
}

/// What a type check of one file said: how long each function body took and where errors are.
struct CheckResult {
  var status: Int32
  var bodies: [(line: Int, name: String, ms: Double)]
  var errorLines: Set<Int>
  var errors: [String]
  /// How many times expressions of the file were type-checked: the same however busy the machine is, unlike the
  /// times, so it's what tells an edit helped. A body the solver goes through again and again shows up here.
  var expressionChecks: Int
  var totalMs: Double { bodies.reduce(0) { $0 + $1.ms } }
  var slowest: (line: Int, name: String, ms: Double)? { bodies.max { $0.ms < $1.ms } }
}

extension ModuleCommand {
  func check(_ file: String) throws -> CheckResult {
    let result = try run(
      frontend[0],
      arguments(
        for: file, mode: "-typecheck",
        extra: ["-debug-time-function-bodies", "-debug-time-expression-type-checking"]), in: directory)
    var bodies: [(Int, String, Double)] = []
    var errorLines = Set<Int>()
    var errors: [String] = []
    var expressionChecks = 0
    let prefix = file + ":"
    for line in result.stderrText.split(separator: "\n") {
      // 12.34ms\t/path/file.swift:10:5\tgetter Module.(file).Type.body.getter@...  (a function body)
      // 0.12ms\t/path/file.swift:10:5  (an expression)
      if let tab = line.firstIndex(of: "\t"), line[..<tab].hasSuffix("ms") {
        let parts = line.split(separator: "\t", maxSplits: 2)
        if parts.count == 2, parts[1].hasPrefix(prefix) { expressionChecks += 1 }
        guard parts.count == 3, parts[1].hasPrefix(prefix), let ms = Double(parts[0].dropLast(2)) else { continue }
        let place = parts[1].dropFirst(prefix.count).split(separator: ":")
        let name = parts[2].split(separator: "@").first.map(String.init) ?? ""
        bodies.append((Int(place.first ?? "") ?? 0, name, ms))
      } else if line.hasPrefix(prefix), line.contains(": error: ") {
        let place = line.dropFirst(prefix.count).split(separator: ":")
        if let n = Int(place.first ?? "") { errorLines.insert(n) }
        errors.append(String(line))
      } else if line.contains(": error: ") {
        errors.append(String(line))
      }
    }
    return CheckResult(
      status: result.status, bodies: bodies, errorLines: errorLines, errors: errors, expressionChecks: expressionChecks)
  }

  func dumpAST(_ file: String) throws -> Data {
    let result = try run(
      frontend[0], arguments(for: file, mode: "-dump-ast", extra: ["-dump-ast-format", "json"]), in: directory)
    guard result.status == 0 else { throw Failure("AST dump failed for \(file):\n\(result.stderrText.prefix(2000))") }
    return result.stdout
  }
}
