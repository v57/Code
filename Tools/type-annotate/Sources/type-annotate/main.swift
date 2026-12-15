import Foundation

let usage = """
  type-annotate --log <xcodebuild output> --module <name> [options] [files…]

  Rewrites code so the type checker has less to solve, measured: each file is type-checked before and after,
  counting how many times its expressions were checked (the same on a busy machine), and kept only if that
  number went down. Edits on lines that no longer compile are dropped.
  onChange: `.onChange(of: x) { … }` → `{ _, _ in … }`, one overload instead of two (the big one)
  closure:  the inferred types written into closure parameters, `{ (value: Int) -> Int in`
  binding:  `let a = 0` → `let a: Int = 0`
  closure and binding only write types up to --max-length characters, and on their own measured no gain.

  --log <path>        xcodebuild's normal output of a build of the module (not -quiet): the source of the
                      compiler arguments. The build's folder must still be there (its modules are imported).
  --module <name>     the Swift module, as -module-name has it (Vijo)
  --max-length <n>    longest type written (40)
  --min-ms <n>        skip files whose function bodies take less than n ms to type-check in all (0)
  --kinds <list>      onChange, closure, binding, comma separated (onChange): see Edits.swift
  -j <n>              files at a time (4)
  --dry-run           print the edits, change nothing
  --report <path>     write a JSON report
  files               only these files (paths or a part of them); default every file of the module
  """

var arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
  guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { return nil }
  let value = arguments[i + 1]
  arguments.removeSubrange(i...(i + 1))
  return value
}
func flag(_ name: String) -> Bool {
  guard let i = arguments.firstIndex(of: name) else { return false }
  arguments.remove(at: i)
  return true
}

guard let logPath = option("--log"), let moduleName = option("--module") else {
  print(usage)
  exit(2)
}
let maxLength = Int(option("--max-length") ?? "") ?? 40
let minMs = Double(option("--min-ms") ?? "") ?? 0
let jobs = Int(option("-j") ?? "") ?? 4
let kinds = Set((option("--kinds") ?? "onChange").split(separator: ",").map(String.init))
let reportPath = option("--report")
let dryRun = flag("--dry-run")
let filters = arguments

struct FileReport: Codable {
  var file: String
  var beforeMs: Double
  var afterMs: Double?
  var slowestBefore: String?
  var slowestAfter: String?
  var closures = 0
  var bindings = 0
  var onChanges = 0
  var checksBefore = 0
  var checksAfter: Int?
  var dropped = 0
  var note: String?
}

let lock = NSLock()
func say(_ text: String) {
  lock.lock()
  print(text)
  fflush(stdout)
  lock.unlock()
}

@Sendable func describe(_ slowest: (line: Int, name: String, ms: Double)?) -> String? {
  guard let slowest else { return nil }
  return String(format: "%.0f ms line %d %@", slowest.ms, slowest.line, slowest.name)
}

func process(_ file: String, module: ModuleCommand) throws -> FileReport {
  let before = try module.check(file)
  var report = FileReport(file: file, beforeMs: before.totalMs, slowestBefore: describe(before.slowest))
  report.checksBefore = before.expressionChecks
  guard before.status == 0, before.errors.isEmpty else {
    report.note = "doesn't type-check on its own: \(before.errors.first ?? "status \(before.status)")"
    return report
  }
  guard before.totalMs >= minMs else {
    report.note = "below --min-ms"
    return report
  }
  let original = try Data(contentsOf: URL(fileURLWithPath: file))
  let source = Source(original)
  let ast = try readAST(try module.dumpAST(file))
  var mangled = Set<String>()
  for closure in ast.closures {
    if let t = closure.type { mangled.insert(t) }
    for p in closure.params { if let t = p.type { mangled.insert(t) } }
  }
  for binding in ast.bindings { if let t = binding.type { mangled.insert(t) } }
  let annotator = Annotator(source: source, types: try TypeNames(mangled: mangled), maxLength: maxLength)
  var edits: [Edit] = []
  if kinds.contains("closure") { edits += ast.closures.compactMap(annotator.edit(for:)) }
  if kinds.contains("binding") { edits += ast.bindings.compactMap(annotator.edit(for:)) }
  if kinds.contains("onChange") { edits += ast.closures.compactMap(annotator.onChangeEdit(for:)) }
  // one edit per place
  var seen = Set<Int>()
  edits = edits.filter { seen.insert($0.start).inserted }
  guard !edits.isEmpty else {
    report.note = "nothing to annotate"
    return report
  }
  if dryRun {
    var lines: [String] = []
    for edit in edits.sorted(by: { $0.start < $1.start }) {
      let old = source.text(edit.start..<edit.end)
      lines.append("  \(edit.line): \(old.isEmpty ? "+" : old + " →") \(edit.text)")
    }
    say("\(file)\n" + lines.joined(separator: "\n"))
    report.closures = edits.filter { $0.kind == .closure }.count
    report.onChanges = edits.filter { $0.kind == .onChange }.count
    report.bindings = edits.filter { $0.kind == .binding }.count
    return report
  }
  var kept = edits
  var after: CheckResult?
  for _ in 0..<4 {
    try apply(kept, to: source.bytes).write(to: URL(fileURLWithPath: file))
    let check = try module.check(file)
    if check.errors.isEmpty, check.status == 0 {
      after = check
      break
    }
    let bad = check.errorLines
    let remaining = kept.filter { !bad.contains($0.line) }
    if remaining.count == kept.count || remaining.isEmpty {
      kept = []
      break
    }
    kept = remaining
  }
  guard let after, !kept.isEmpty else {
    try original.write(to: URL(fileURLWithPath: file))
    report.note = "reverted: annotations didn't compile"
    report.dropped = edits.count
    return report
  }
  report.checksAfter = after.expressionChecks
  guard after.expressionChecks < before.expressionChecks else {
    try original.write(to: URL(fileURLWithPath: file))
    report.note = "reverted: \(before.expressionChecks) → \(after.expressionChecks) expression checks, no gain"
    return report
  }
  report.afterMs = after.totalMs
  report.slowestAfter = describe(after.slowest)
  report.closures = kept.filter { $0.kind == .closure }.count
  report.bindings = kept.filter { $0.kind == .binding }.count
  report.onChanges = kept.filter { $0.kind == .onChange }.count
  report.dropped = edits.count - kept.count
  return report
}

do {
  let module = try ModuleCommand.load(log: logPath, module: moduleName)
  var files = module.files
  if !filters.isEmpty { files = files.filter { file in filters.contains { file.contains($0) } } }
  // onChange alone: a file without one has nothing to change, and needn't be compiled to find that out
  if kinds == ["onChange"] {
    files = files.filter { (try? String(contentsOfFile: $0, encoding: .utf8))?.contains(".onChange(") == true }
  }
  say("\(module.name): \(files.count) of \(module.files.count) files, \(jobs) at a time\(dryRun ? ", dry run" : "")")
  var reports: [FileReport] = []
  let queue = OperationQueue()
  queue.maxConcurrentOperationCount = jobs
  for file in files {
    queue.addOperation {
      let name = (file as NSString).lastPathComponent
      do {
        let r = try process(file, module: module)
        lock.lock()
        reports.append(r)
        lock.unlock()
        if let afterMs = r.afterMs {
          say(
            String(
              format: "%@  checks %d → %d, %.0f → %.0f ms  onChange %d, closures %d, bindings %d, dropped %d", name,
              r.checksBefore, r.checksAfter ?? 0, r.beforeMs, afterMs, r.onChanges, r.closures, r.bindings, r.dropped))
        } else if !dryRun {
          say(String(format: "%@  %.0f ms  %@", name, r.beforeMs, r.note ?? ""))
        }
      } catch {
        say("\(name)  failed: \(error)")
      }
    }
  }
  queue.waitUntilAllOperationsAreFinished()
  let changed = reports.filter { $0.afterMs != nil }
  let before = changed.reduce(0) { $0 + $1.beforeMs }
  let after = changed.reduce(0) { $0 + ($1.afterMs ?? 0) }
  say(
    String(
      format: "\n%d files changed: checks %d → %d, %.1f s → %.1f s of function bodies; %d onChange, %d closures, %d bindings, %d dropped",
      changed.count, changed.reduce(0) { $0 + $1.checksBefore }, changed.reduce(0) { $0 + ($1.checksAfter ?? 0) },
      before / 1000, after / 1000, changed.reduce(0) { $0 + $1.onChanges }, changed.reduce(0) { $0 + $1.closures },
      changed.reduce(0) { $0 + $1.bindings }, changed.reduce(0) { $0 + $1.dropped }))
  if let reportPath {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(reports.sorted { $0.beforeMs > $1.beforeMs }).write(to: URL(fileURLWithPath: reportPath))
  }
} catch {
  FileHandle.standardError.write(Data("\(error)\n".utf8))
  exit(1)
}
