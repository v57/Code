import Foundation

/// Turns the AST's mangled types into source spellings: `$sSaySiGD` → `[Int]`.
struct TypeNames {
  /// mangled → simplified spelling (no module names), and mangled → full spelling (with module names)
  private var simple: [String: String] = [:]
  private var full: [String: String] = [:]
  /// Module names, learned from where the full spelling has a prefix the simplified one doesn't.
  private var modules: Set<String> = ["Swift", "__C"]

  init(mangled: Set<String>) throws {
    let names = mangled.sorted()
    guard !names.isEmpty else { return }
    let demangle = try tool("swift-demangle")
    let input = names.joined(separator: "\n") + "\n"
    let simple = try run(demangle, ["--simplified"], input: input).stdoutText.split(
      separator: "\n", omittingEmptySubsequences: false)
    let full = try run(demangle, [], input: input).stdoutText.split(separator: "\n", omittingEmptySubsequences: false)
    guard simple.count >= names.count, full.count >= names.count else { throw Failure("swift-demangle output") }
    for (i, name) in names.enumerated() {
      self.simple[name] = String(simple[i])
      self.full[name] = String(full[i])
      learnModules(full: String(full[i]), simple: String(simple[i]))
    }
  }

  private mutating func learnModules(full: String, simple: String) {
    for path in qualifiedNames(in: full) {
      let parts = path.split(separator: ".")
      guard parts.count > 1 else { continue }
      let rest = parts.dropFirst().joined(separator: ".")
      if !simple.contains(path), simple.contains(rest) { modules.insert(String(parts[0])) }
    }
  }

  private func qualifiedNames(in text: String) -> [String] {
    var result: [String] = []
    var current = ""
    for c in text {
      if c.isLetter || c.isNumber || c == "_" || c == "." {
        current.append(c)
      } else {
        if current.contains(".") { result.append(current) }
        current = ""
      }
    }
    if current.contains(".") { result.append(current) }
    return result
  }

  /// The full spelling without its module names: `SwiftUI.Binding<Swift.Int>` → `Binding<Int>`.
  private func stripModules(_ text: String) -> String {
    let chars = Array(text)
    func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }
    var out = ""
    var i = 0
    while i < chars.count {
      guard isWord(chars[i]) else {
        out.append(chars[i])
        i += 1
        continue
      }
      var j = i
      while j < chars.count, isWord(chars[j]) { j += 1 }
      let word = String(chars[i..<j])
      // a module's name before "." that isn't itself a member (Outer.Swift stays)
      let afterDot = i > 0 && chars[i - 1] == "."
      if j < chars.count, chars[j] == ".", !afterDot, modules.contains(word) {
        i = j + 1
        continue
      }
      out += word
      i = j
    }
    return out
  }

  /// A value's type as it would be written, if it can be written and is short enough.
  func spelling(_ mangled: String?, maxLength: Int) -> String? {
    guard let mangled, let text = simple[mangled] else { return nil }
    return writable(text, maxLength: maxLength)
  }

  /// A closure's result type, from its function type: `(Int) -> String` → `String`. Nil for `Void`, for effects
  /// (`async`, `throws`) and for anything not writable.
  func result(ofClosure mangled: String?, maxLength: Int) -> String? {
    guard let mangled, let text = full[mangled] else { return nil }
    // skip attributes before the parameters: @Sendable, @MainActor …
    guard let open = text.firstIndex(of: "(") else { return nil }
    var depth = 0
    var close: String.Index?
    var i = open
    while i < text.endIndex {
      let c = text[i]
      if c == "(" || c == "<" || c == "[" { depth += 1 }
      if c == ")" || c == ">" || c == "]" {
        depth -= 1
        if depth == 0 {
          close = i
          break
        }
      }
      i = text.index(after: i)
    }
    guard let close else { return nil }
    let rest = text[text.index(after: close)...]
    guard rest.hasPrefix(" -> ") else { return nil }  // `async`, `throws` …
    let result = stripModules(String(rest.dropFirst(4)))
    if result == "()" || result == "Void" || result == "Never" { return nil }
    return writable(result, maxLength: maxLength)
  }

  private func writable(_ text: String, maxLength: Int) -> String? {
    guard !text.isEmpty, text.count <= maxLength else { return nil }
    let refused = ["τ", "@", "<<", "#", " in ", "(extension", "$", "__", "some ", "Builtin.", "inout ", "(file)", "?."]
    if refused.contains(where: text.contains) { return nil }
    if text.hasPrefix("(") && text.contains("->") == false && text.contains(",") == false { return nil }  // (_:)
    return text
  }
}
