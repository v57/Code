import Foundation

/// A change to a file: bytes `start..<end` replaced by `text`. Annotations never add a line break, so `line` stays
/// right after other edits are applied, and compiler errors can be traced back to the edit on their line.
struct Edit {
  var start: Int
  var end: Int
  var text: String
  var line: Int
  var kind: Kind
  enum Kind: String { case closure, binding, onChange }
}

/// Byte-level reading of Swift source around the offsets the AST gave.
struct Source {
  let bytes: [UInt8]
  private let lineStarts: [Int]

  init(_ data: Data) {
    bytes = [UInt8](data)
    var starts = [0]
    for (i, b) in bytes.enumerated() where b == 0x0A { starts.append(i + 1) }
    lineStarts = starts
  }

  func line(at offset: Int) -> Int {
    var low = 0
    var high = lineStarts.count - 1
    while low < high {
      let mid = (low + high + 1) / 2
      if lineStarts[mid] <= offset { low = mid } else { high = mid - 1 }
    }
    return low + 1
  }

  subscript(_ i: Int) -> UInt8? { i >= 0 && i < bytes.count ? bytes[i] : nil }

  /// Past spaces, line breaks and comments.
  func skipTrivia(_ start: Int) -> Int {
    var i = start
    while let c = self[i] {
      if c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D {
        i += 1
      } else if c == 0x2F, self[i + 1] == 0x2F {
        while let d = self[i], d != 0x0A { i += 1 }
      } else if c == 0x2F, self[i + 1] == 0x2A {
        i += 2
        while self[i] != nil, !(self[i] == 0x2A && self[i + 1] == 0x2F) { i += 1 }
        i += 2
      } else {
        break
      }
    }
    return i
  }

  private func isIdentifierByte(_ c: UInt8) -> Bool {
    (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c >= 0x80
  }

  /// An identifier at `start` (`name`, `` `name` ``, `_`): its text without backticks and where it ends.
  func identifier(at start: Int) -> (name: String, end: Int)? {
    var i = start
    if self[i] == 0x60 {  // `
      i += 1
      let begin = i
      while let c = self[i], c != 0x60 { i += 1 }
      guard self[i] == 0x60, i > begin else { return nil }
      return (String(decoding: bytes[begin..<i], as: UTF8.self), i + 1)
    }
    guard let first = self[i], isIdentifierByte(first), !(first >= 0x30 && first <= 0x39) else { return nil }
    while let c = self[i], isIdentifierByte(c) { i += 1 }
    return (String(decoding: bytes[start..<i], as: UTF8.self), i)
  }

  /// The keyword `word` at `start`, not as the beginning of a longer identifier.
  func keyword(_ word: String, at start: Int) -> Bool {
    guard let found = identifier(at: start), self[start] != 0x60 else { return false }
    return found.name == word
  }

  /// Past a balanced bracket group starting at `start` (`(`, `[`), strings included.
  func skipGroup(_ start: Int) -> Int? {
    var depth = 0
    var i = start
    while let c = self[i] {
      switch c {
      case 0x28, 0x5B, 0x7B: depth += 1
      case 0x29, 0x5D, 0x7D:
        depth -= 1
        if depth == 0 { return i + 1 }
      case 0x22:
        i += 1
        while let d = self[i], d != 0x22 {
          if d == 0x5C { i += 1 }
          if d == 0x0A { return nil }
          i += 1
        }
      default: break
      }
      i += 1
    }
    return nil
  }

  func text(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }
}

struct Annotator {
  var source: Source
  var types: TypeNames
  var maxLength: Int

  /// `{ a, b in` → `{ (a: A, b: B) -> R in`. Only closures whose parameters are all named, untyped, and whose
  /// signature is just the names before `in`.
  func edit(for closure: ClosureNode) -> Edit? {
    guard source[closure.start] == 0x7B, !closure.params.isEmpty,
      !closure.params.contains(where: { $0.name.hasPrefix("$") || $0.isInout })
    else { return nil }
    var i = source.skipTrivia(closure.start + 1)
    if source[i] == 0x5B {  // capture list
      guard let end = source.skipGroup(i) else { return nil }
      i = source.skipTrivia(end)
    }
    let paramsStart = i
    var names: [String] = []
    var paramsEnd: Int
    if source[i] == 0x28 {  // (a, b)
      guard let end = source.skipGroup(i) else { return nil }
      paramsEnd = end
      var j = source.skipTrivia(i + 1)
      while j < end - 1 {
        guard let id = source.identifier(at: j) else { return nil }
        names.append(id.name)
        j = source.skipTrivia(id.end)
        if source[j] == 0x2C { j = source.skipTrivia(j + 1) } else if j != end - 1 { return nil }
      }
    } else {
      paramsEnd = i
      var j = i
      while true {
        guard let id = source.identifier(at: j), id.name != "in" else { return nil }
        names.append(id.name)
        paramsEnd = id.end
        j = source.skipTrivia(id.end)
        guard source[j] == 0x2C else { break }
        j = source.skipTrivia(j + 1)
      }
    }
    let inAt = source.skipTrivia(paramsEnd)
    guard source.keyword("in", at: inAt), names.count == closure.params.count else { return nil }
    for (written, param) in zip(names, closure.params) where written != "_" && written != param.name {
      return nil
    }
    var parts: [String] = []
    for (written, param) in zip(names, closure.params) {
      guard let type = types.spelling(param.type, maxLength: maxLength) else { return nil }
      parts.append("\(written): \(type)")
    }
    var text = "(" + parts.joined(separator: ", ") + ")"
    if let result = types.result(ofClosure: closure.type, maxLength: maxLength) { text += " -> \(result)" }
    return Edit(start: paramsStart, end: paramsEnd, text: text, line: source.line(at: paramsStart), kind: .closure)
  }

  /// `.onChange(of: x) { … }` → `.onChange(of: x) { _, _ in … }`. SwiftUI has the action both without parameters and
  /// with the old and new value, and called the same way. A closure without a parameter list fits both, and in a long
  /// modifier chain the type checker solves every combination of them, checking each closure's body again each time
  /// (Vijo's MediaSendScreen.body: 45,840 expression checks, 8.4 s → 2,886, 0.8 s). Two named parameters fit one.
  func onChangeEdit(for closure: ClosureNode) -> Edit? {
    guard source[closure.start] == 0x7B, closure.params.isEmpty else { return nil }
    // no signature of its own: `{ () in` fits one overload already
    let first = source.skipTrivia(closure.start + 1)
    if source[first] == 0x28 || source[first] == 0x5B { return nil }
    if let id = source.identifier(at: first) {
      let next = source.skipTrivia(id.end)
      if source.keyword("in", at: next) || source[next] == 0x2C { return nil }
    }
    // a trailing closure right after `.onChange(…)`
    var i = closure.start - 1
    while let c = source[i], c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D { i -= 1 }
    guard source[i] == 0x29 else { return nil }
    var depth = 0
    while let c = source[i] {
      if c == 0x29 { depth += 1 }
      if c == 0x28 {
        depth -= 1
        if depth == 0 { break }
      }
      i -= 1
    }
    let name = "onChange"
    let nameStart = i - name.utf8.count
    guard nameStart > 0, source[nameStart - 1] == 0x2E, source.text(nameStart..<i) == name else { return nil }
    return Edit(
      start: closure.start + 1, end: closure.start + 1, text: " _, _ in", line: source.line(at: closure.start),
      kind: .onChange)
  }

  /// `let name = value` → `let name: Type = value`, unless the value already names the type (`let a = Foo()`).
  func edit(for binding: BindingNode) -> Edit? {
    let start = binding.start
    guard source.keyword("let", at: start) || source.keyword("var", at: start) else { return nil }
    let at = source.skipTrivia(start + 3)
    guard let id = source.identifier(at: at), id.name == binding.name else { return nil }
    let eq = source.skipTrivia(id.end)
    guard source[eq] == 0x3D, source[eq + 1] != 0x3D else { return nil }  // `=`, not typed, not `==`
    guard let type = types.spelling(binding.type, maxLength: maxLength) else { return nil }
    let value = source.skipTrivia(eq + 1)
    let base = type.prefix { $0 != "<" && $0 != "?" && $0 != "!" }
    if !base.isEmpty, !base.hasPrefix("["), !base.hasPrefix("(") {
      let head = source.text(value..<min(value + base.utf8.count + 1, source.bytes.count))
      if head.hasPrefix(base), let next = head.dropFirst(base.count).first, "(.<".contains(next) { return nil }
    }
    return Edit(start: id.end, end: id.end, text: ": \(type)", line: source.line(at: id.end), kind: .binding)
  }
}

/// The file's bytes with `edits` applied (they must not overlap).
func apply(_ edits: [Edit], to bytes: [UInt8]) -> Data {
  var result = bytes
  for edit in edits.sorted(by: { $0.start > $1.start }) {
    result.replaceSubrange(edit.start..<edit.end, with: Array(edit.text.utf8))
  }
  return Data(result)
}
