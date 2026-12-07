import Foundation

/// How a name a line uses is colored once the declarations are known.
public enum NameUse: UInt8, Sendable {
  /// A capitalized name, or an attribute that names a type (`@ViewBuilder`): a project type or another type.
  case type
  /// A member reached through a dot (`self.state`, `.offset`): a project member or another member.
  case member
  /// An unqualified name that is no local (`backgroundView`): a project member, else plain.
  case bare
  /// An unqualified name that is called (`withAnimation(…)`): a project member or type, else another function.
  case call
}

/// A name a line uses, colored when the line's tokens are read (`SwiftNames.kind(of:in:)`). An argument label
/// carries its callee's name and use, so `Image(…, bundle:)` colors `bundle` as `Image` is colored, as Xcode does.
public struct NameRef: Equatable, Sendable {
  public var range: NSRange
  public var name: String
  public var use: NameUse
}

/// A name a line declares: a type (`struct`, `class`, `typealias`, …) or a member (a property, a function, an enum
/// case). Locals aren't declarations here.
public struct NameDecl: Equatable, Hashable, Sendable {
  public var name: String
  public var isType: Bool
}

/// What the Swift name pass carries from the end of one line to the start of the next: the open scopes (a type's
/// body, a body of code with its locals, a call's parentheses with its callee, a function's parameter list) and what
/// the next `{` opens.
public struct NameContext: Equatable, Sendable {
  struct Callee: Equatable, Sendable {
    var name: String
    var use: NameUse
  }

  enum Frame: Equatable, Sendable {
    /// A type's body (`struct S {`): `let` and `var` there declare properties.
    case typeBody
    /// A function's, accessor's, closure's or statement's body, with the locals declared in it so far.
    case codeBody(locals: [String])
    /// A call's (or a tuple's) parentheses: a label inside takes the callee's color.
    case paren(callee: Callee?)
    /// A function's parameter list: 0 before a parameter's names, 1 after its first name, 2 in its type.
    case signature(phase: UInt8)
    case bracket
  }

  var frames: [Frame] = []
  /// The next `{` opens a type's body (`struct S: P` … `{`).
  var pendingType = false
  /// The next `(` is a declaration's parameter list (`func f`, `init`, `subscript`).
  var pendingSignature = false
  /// Names the next `{` declares: parameters, `if let` and `for` bindings, `catch`'s `error`.
  var pendingLocals: [String] = []
  /// The statement binds into the body it opens (`if let`, `while let`, `for`, `catch`), not the current one.
  var conditional = false
  /// Between `for` and `in`: every name is a binding.
  var forBinding = false

  public init() {}

  static let maxFrames = 100
  static let maxLocals = 256
}

/// The names a file's module declares in its other files (`SyntaxHighlighter.setProjectNames`).
public struct ProjectNames: Equatable, Sendable {
  /// Top-level types.
  public var types: Set<String>
  /// Members at any depth, which an unqualified name may mean (`render()` in an extension of its type elsewhere).
  /// After a dot a name alone says too little (a project's `offset` property beside SwiftUI's `.offset(x:)`): there a
  /// member is the project's only once the model confirms it (`SyntaxHighlighter.memberQueries()`).
  public var members: Set<String>
  /// The members any of the project's modules declares (`members` and an imported module's): after a dot, the names
  /// the model is asked about.
  public var allMembers: Set<String>

  public init(types: Set<String> = [], members: Set<String> = [], allMembers: Set<String>? = nil) {
    self.types = types
    self.members = members
    self.allMembers = allMembers ?? members
  }
}

/// A place a member's name follows a dot, for the language model to tell what it is
/// (`SyntaxHighlighter.memberQueries()`). Line and character from 0, the character in UTF-16 units.
public struct MemberQuery: Hashable, Sendable {
  public var line: Int
  public var character: Int
  public var name: String

  public init(line: Int, character: Int, name: String) {
    self.line = line
    self.character = character
    self.name = name
  }
}

/// What the language model found a member after a dot to be (`SyntaxHighlighter.setMemberVerdicts`).
public enum MemberVerdict: UInt8, Sendable {
  /// The project's declaration: `projectMember`.
  case project
  /// Another module's: `otherMember`.
  case other
  /// Nothing declares it (a tuple's element, `item.title`): plain, as Xcode leaves it.
  case plain
}

/// A member after a dot within its line: its name, and which of the line's members of that name it is. It holds while
/// the line is edited elsewhere.
struct MemberPlace: Hashable, Sendable {
  var name: String
  var occurrence: Int
}

/// The table names resolve against: the file's own declarations, counted per line so an edit can take a line's back,
/// and the project's, set by the editor.
public struct NameTable: Sendable {
  var typeCounts: [String: Int] = [:]
  var memberCounts: [String: Int] = [:]
  var project = ProjectNames()
  /// What the model found each name after a dot to be, where all its places agree (`setMemberVerdicts`): for the
  /// places it wasn't asked about, and labels, which take their callee's.
  var verdicts: [String: MemberVerdict] = [:]

  public init() {}

  func isType(_ name: String) -> Bool { typeCounts[name] != nil || project.types.contains(name) }
  func isMember(_ name: String) -> Bool { memberCounts[name] != nil || project.members.contains(name) }
  /// A name after a dot: as the model found it, else the file's members are the project's.
  func memberKind(_ name: String, verdict: MemberVerdict?) -> SyntaxKind {
    switch verdict ?? verdicts[name] {
    case .project: return .projectMember
    case .other: return .otherMember
    case .plain: return .plainText
    case nil: return memberCounts[name] != nil ? .projectMember : .otherMember
    }
  }

  /// Adds (`by: 1`) or takes back (`by: -1`) declarations; names the file now declares or no longer declares go
  /// into `changed`.
  mutating func count(_ decls: [NameDecl], by delta: Int, changed: inout Set<String>) {
    for decl in decls {
      let was = (decl.isType ? typeCounts[decl.name] : memberCounts[decl.name]) != nil
      if decl.isType {
        let n = (typeCounts[decl.name] ?? 0) + delta
        typeCounts[decl.name] = n > 0 ? n : nil
      } else {
        let n = (memberCounts[decl.name] ?? 0) + delta
        memberCounts[decl.name] = n > 0 ? n : nil
      }
      if was != ((decl.isType ? typeCounts[decl.name] : memberCounts[decl.name]) != nil) { changed.insert(decl.name) }
    }
  }
}

/// Colors Swift names as Xcode does, from source alone: a pass over each line's code after the scanner, following
/// scopes across lines (`NameContext`).
///
/// - A property's, function's, parameter's (its first name) and enum case's name is a member declaration; a local's
///   (`let` in a body, `if let`, `for`, a closure's parameters, a parameter's own name) is plain.
/// - A name the file declares is the project's (`self.state`, `backgroundView`, `ItemView`), any other one is
///   another module's (`View`, `.offset`, `withAnimation`); an unknown unqualified name that isn't called stays plain.
/// - An argument label is colored as its callee; a tuple's labels stay plain.
/// - `@ViewBuilder` is a type, `@State` (a macro since the 2026 SDKs) a member, `@escaping` an attribute; an
///   import's module is plain.
///
/// The names are resolved when a line's tokens are read, against a `NameTable`, so a property declared further down
/// colors the lines above that use it.
public enum SwiftNames {
  /// Capitalized attributes that are built in, not types.
  static let builtinAttributes: Set<String> = [
    "IBAction", "IBOutlet", "IBDesignable", "IBInspectable", "IBSegueAction", "NSManaged", "NSCopying",
    "NSApplicationMain", "UIApplicationMain", "GKInspectable", "Sendable",
  ]
  /// Attached macros of Apple's SDKs and swift-testing, colored as members (Xcode colors a macro as a function).
  static let macroAttributes: Set<String> = [
    "State", "Observable", "ObservationIgnored", "ObservationTracked", "Model", "Attribute", "Relationship",
    "Transient", "Unique", "Entry", "Previewable", "Test", "Suite", "DebugDescription", "Generable", "Guide",
  ]
  /// After a `{`: a closure's capture list, then its parameters, then `in`.
  static let closureHeader = RegexCache.regex(
    #"\s*(?:\[([^\]]*)\]\s*)?(?:\(([^()]*)\)|([A-Za-z_][A-Za-z0-9_]*(?:\s*,\s*[A-Za-z_][A-Za-z0-9_]*)*))?\s*(?:(?:async|throws|rethrows)\b\s*)*(?:\([^()]*\)\s*)?(?:->\s*[^{}]*?)?\s*\bin\b"#
  )!

  /// The place of a member after a dot within its line (`MemberPlace`), counting `occurrences` as the line's refs go
  /// by in order; nil for anything else (a label carries its callee's name, not its own).
  static func memberPlace(of ref: NameRef, occurrences: inout [String: Int]) -> MemberPlace? {
    guard ref.use == .member, ref.range.length == ref.name.utf16.count else { return nil }
    let occurrence = occurrences[ref.name, default: 0]
    occurrences[ref.name] = occurrence + 1
    return MemberPlace(name: ref.name, occurrence: occurrence)
  }

  /// How `ref` is colored against `names`; `verdict`: what the model found at its place, for a member after a dot.
  public static func kind(of ref: NameRef, in names: NameTable, verdict: MemberVerdict? = nil) -> SyntaxKind {
    switch ref.use {
    case .type: return names.isType(ref.name) ? .projectType : .otherType
    case .member: return names.memberKind(ref.name, verdict: verdict)
    case .bare: return names.isMember(ref.name) ? .projectMember : .plainText
    case .call:
      if names.isMember(ref.name) { return .projectMember }
      return names.isType(ref.name) ? .projectType : .otherMember
    }
  }

  /// Tokens with each line's references resolved against `names` and the line's `verdicts`, in order.
  static func merge(
    _ tokens: [CodeToken], _ refs: [NameRef], shift: Int, names: NameTable, verdicts: [MemberPlace: MemberVerdict] = [:]
  ) -> [CodeToken] {
    var resolved: [CodeToken] = []
    resolved.reserveCapacity(refs.count)
    var occurrences: [String: Int] = [:]
    for ref in refs {
      var verdict: MemberVerdict?
      if !verdicts.isEmpty, let place = memberPlace(of: ref, occurrences: &occurrences) { verdict = verdicts[place] }
      let kind = kind(of: ref, in: names, verdict: verdict)
      if kind != .plainText {
        resolved.append(CodeToken(range: NSRange(location: ref.range.location + shift, length: ref.range.length), kind: kind))
      }
    }
    let shifted =
      shift == 0
      ? tokens
      : tokens.map { CodeToken(range: NSRange(location: $0.range.location + shift, length: $0.range.length), kind: $0.kind) }
    if resolved.isEmpty { return shifted }
    var merged: [CodeToken] = []
    merged.reserveCapacity(shifted.count + resolved.count)
    var a = 0
    var b = 0
    while a < shifted.count || b < resolved.count {
      if b == resolved.count || (a < shifted.count && shifted[a].range.location <= resolved[b].range.location) {
        merged.append(shifted[a])
        a += 1
      } else {
        merged.append(resolved[b])
        b += 1
      }
    }
    return merged
  }

  /// The pass over one line. `tokens` are the scanner's for it (offsets from `base`); the result's tokens replace
  /// them, without the ones a name now colors, and `refs` are what's left to resolve. `context` goes from the
  /// line's start state to its end state.
  static func scan(
    line text: NSString, base: Int, tokens: [CodeToken], keywords: Set<String>, context: inout NameContext
  ) -> (tokens: [CodeToken], refs: [NameRef], decls: [NameDecl]) {
    var pass = LinePass(text: text, base: base, keywords: keywords, context: context)
    // What isn't code: strings (less their interpolations, the plain tokens over them), comments, numbers.
    let interpolations = tokens.filter { $0.kind == .plainText }.map {
      NSRange(location: $0.range.location - base, length: $0.range.length)
    }
    for token in tokens {
      let range = NSRange(location: token.range.location - base, length: token.range.length)
      switch token.kind {
      case .string:
        var from = range.location
        for hole in interpolations where hole.location >= from && NSMaxRange(hole) <= NSMaxRange(range) {
          pass.skips.append(NSRange(location: from, length: hole.location - from))
          from = NSMaxRange(hole)
        }
        pass.skips.append(NSRange(location: from, length: NSMaxRange(range) - from))
      case .comment, .prose, .link, .number, .preprocessor:
        pass.skips.append(range)
      default:
        break
      }
    }
    pass.skips.sort { $0.location < $1.location }
    pass.run()
    context = pass.context
    // Drop the scanner's tokens a name now colors (`.state` from `self.state`, `@ViewBuilder`), keep the rest.
    let named = pass.fixed.map(\.range) + pass.refs.map(\.range)
    var kept = tokens.filter { token in
      if token.kind == .string || token.kind == .plainText { return true }  // a literal under an interpolation
      let local = NSRange(location: token.range.location - base, length: token.range.length)
      return !named.contains { NSIntersectionRange($0, local).length > 0 }
    }
    let fixed = pass.fixed.filter { $0.kind != .plainText }.map {
      CodeToken(range: NSRange(location: $0.range.location + base, length: $0.range.length), kind: $0.kind)
    }
    if !fixed.isEmpty {
      kept += fixed
      // Stable, so a literal stays before the interpolation tokens over it.
      kept = kept.enumerated().sorted {
        ($0.element.range.location, $0.offset) < ($1.element.range.location, $1.offset)
      }.map(\.element)
    }
    let refs = pass.refs.map {
      NameRef(range: NSRange(location: $0.range.location + base, length: $0.range.length), name: $0.name, use: $0.use)
    }
    return (kept, refs, pass.decls)
  }
}

/// One line's walk. Ranges are line-local.
private struct LinePass {
  enum Prev {
    case start, open, comma, value, keyword
    /// A name, with what a following `(` calls (nil: a local or a declaration).
    case name(NameContext.Callee?)
  }

  enum Pending {
    case type, extended, member, property, binding, enumCase
  }

  let text: NSString
  let base: Int
  let keywords: Set<String>
  var context: NameContext
  var skips: [NSRange] = []
  var fixed: [CodeToken] = []
  var refs: [NameRef] = []
  var decls: [NameDecl] = []

  private var prev = Prev.start
  private var pending: Pending?
  /// `let (a, b)`: names until the `)` are all declared.
  private var tuplePattern = false
  private var afterImport = false
  private var enumCaseLine = false

  init(text: NSString, base: Int, keywords: Set<String>, context: NameContext) {
    self.text = text
    self.base = base
    self.keywords = keywords
    self.context = context
  }

  mutating func run() {
    let n = text.length
    var i = 0
    var s = 0
    while i < n {
      while s < skips.count, NSMaxRange(skips[s]) <= i { s += 1 }
      if s < skips.count, skips[s].location <= i {
        i = NSMaxRange(skips[s])
        s += 1
        prev = .value
        continue
      }
      let c = text.character(at: i)
      if c == 0x20 || c == 0x09 {
        i += 1
        continue
      }
      if c == 0x40, i + 1 < n, isIdentStart(text.character(at: i + 1)) {  // @attribute
        let end = identEnd(from: i + 1)
        attribute(NSRange(location: i, length: end - i), name: text.substring(with: NSRange(location: i + 1, length: end - i - 1)))
        i = end
        continue
      }
      if c == 0x23 || c == 0x24 {  // #word, $0 / $projected
        i = identEnd(from: i + 1)
        prev = c == 0x24 ? .name(nil) : .value
        continue
      }
      if c == 0x60 {  // `escaped`
        var j = i + 1
        while j < n, text.character(at: j) != 0x60 { j += 1 }
        i = min(j + 1, n)
        prev = .name(nil)
        continue
      }
      if isIdentStart(c) {
        let end = identEnd(from: i)
        word(NSRange(location: i, length: end - i))
        i = end
        continue
      }
      if c == 0x2E, i + 1 < n, isIdentStart(text.character(at: i + 1)) {  // .member
        let end = identEnd(from: i + 1)
        member(NSRange(location: i + 1, length: end - i - 1))
        i = end
        continue
      }
      punctuation(c, at: i)
      i += 1
    }
  }

  // MARK: Names

  private mutating func word(_ range: NSRange) {
    let name = text.substring(with: range)
    let next = nextSignificant(after: NSMaxRange(range))
    // A parameter's names, keywords included (`func f(in x: Int)`).
    if case .signature(let phase)? = context.frames.last, phase < 2 {
      if phase == 0 {
        if name != "_" { fix(range, .memberDeclaration) }
        context.pendingLocals.append(name)
        setSignaturePhase(1)
      } else {
        fix(range, .plainText)
        if !context.pendingLocals.isEmpty { context.pendingLocals[context.pendingLocals.count - 1] = name }
      }
      prev = .name(nil)
      return
    }
    // An argument label (`f(in: x)` too): its callee's color.
    if next.0 == 0x3A, next.1 != 0x3A, case .paren(let callee)? = context.frames.last {
      switch prev {
      case .open, .comma:
        if let callee {
          refs.append(NameRef(range: range, name: callee.name, use: callee.use))
        } else {
          fix(range, .plainText)
        }
        prev = .start
        return
      default: break
      }
    }
    if keywords.contains(name) {
      keyword(name, range)
      return
    }
    if afterImport {
      fix(range, .plainText)
      prev = .value
      return
    }
    if let kind = pending {
      declare(kind, name, range)
      prev = .name(nil)
      return
    }
    if context.forBinding {
      fix(range, .plainText)
      context.pendingLocals.append(name)
      prev = .name(nil)
      return
    }
    if name == "_" {
      prev = .start
      return
    }
    if let first = name.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first) {
      refs.append(NameRef(range: range, name: name, use: .type))
      prev = .name(.init(name: name, use: .type))
      return
    }
    if isLocal(name) {
      fix(range, .plainText)
      prev = .name(nil)
      return
    }
    let use: NameUse = next.0 == 0x28 ? .call : .bare
    refs.append(NameRef(range: range, name: name, use: use))
    prev = .name(.init(name: name, use: use))
  }

  private mutating func member(_ range: NSRange) {
    let name = text.substring(with: range)
    if keywords.contains(name) {
      if ["self", "init", "Type", "Protocol"].contains(name) { fix(range, .keyword) }
      prev = .value
      return
    }
    if afterImport {  // import Foo.Bar
      fix(range, .plainText)
      return
    }
    refs.append(NameRef(range: range, name: name, use: .member))
    prev = .name(.init(name: name, use: .member))
  }

  private mutating func attribute(_ range: NSRange, name: String) {
    prev = .value
    guard let first = name.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first),
      !SwiftNames.builtinAttributes.contains(name)
    else { return }  // @escaping, @available: the scanner's attribute
    if SwiftNames.macroAttributes.contains(name) {
      fix(range, .otherMember)
    } else {
      refs.append(NameRef(range: range, name: name, use: .type))
    }
  }

  private mutating func declare(_ kind: Pending, _ name: String, _ range: NSRange) {
    if !tuplePattern { pending = nil }
    switch kind {
    case .type:
      fix(range, .typeDeclaration)
      decls.append(NameDecl(name: name, isType: true))
    case .extended:
      refs.append(NameRef(range: range, name: name, use: .type))
    case .member, .property, .enumCase:
      fix(range, .memberDeclaration)
      decls.append(NameDecl(name: name, isType: false))
    case .binding:
      fix(range, .plainText)
      addLocal(name)
    }
  }

  private mutating func keyword(_ name: String, _ range: NSRange) {
    prev = .keyword
    switch name {
    case "import":
      afterImport = true
    case "struct", "enum", "protocol", "actor":
      startType(.type)
    case "class":
      if let next = nextWord(after: NSMaxRange(range)), keywords.contains(next) { break }  // class func
      startType(.type)
    case "extension":
      startType(.extended)
    case "typealias", "associatedtype":
      pending = .type
    case "func":
      pending = .member
      context.pendingSignature = true
      context.pendingLocals = []
    case "init", "subscript":
      context.pendingSignature = true
      context.pendingLocals = []
    case "deinit":
      context.pendingLocals = []
    case "let", "var":
      if inCode {
        pending = .binding
      } else {
        pending = .property
        context.pendingLocals = []
      }
    case "case":
      if case .typeBody? = innermostBody {
        pending = .enumCase
        enumCaseLine = true
      }
    case "for":
      context.forBinding = true
      context.conditional = true
    case "in":
      context.forBinding = false
    case "if", "while":
      context.conditional = true
    case "guard":
      context.conditional = false
    case "catch":
      context.conditional = true
      let next = nextWord(after: NSMaxRange(range))
      if next != "let" && next != "var" { context.pendingLocals.append("error") }
    case "set", "willSet":
      context.pendingLocals.append("newValue")
    case "didSet":
      context.pendingLocals.append("oldValue")
    case "self", "super", "Self":
      prev = .value
    default:
      break
    }
  }

  private mutating func startType(_ kind: Pending) {
    pending = kind
    context.pendingType = true
    context.pendingSignature = false
    context.pendingLocals = []
  }

  // MARK: Punctuation

  private mutating func punctuation(_ c: unichar, at i: Int) {
    switch c {
    case 0x28:  // (
      if context.pendingSignature {
        context.pendingSignature = false
        push(.signature(phase: 0))
      } else {
        if pending == .binding || pending == .property { tuplePattern = true }
        var callee: NameContext.Callee?
        if case .name(let c) = prev { callee = c }
        push(.paren(callee: callee))
      }
      prev = .open
    case 0x29:  // )
      pop { if case .paren = $0 { return true }; if case .signature = $0 { return true }; return false }
      if tuplePattern {
        tuplePattern = false
        pending = nil
      }
      prev = .value
    case 0x5B:  // [
      push(.bracket)
      prev = .start
    case 0x5D:  // ]
      pop { $0 == .bracket }
      prev = .value
    case 0x7B:  // {
      if context.pendingType {
        push(.typeBody)
      } else {
        var locals = context.pendingLocals
        locals += closureParameters(after: i + 1)
        push(.codeBody(locals: Array(locals.suffix(NameContext.maxLocals))))
      }
      context.pendingType = false
      context.pendingSignature = false
      context.pendingLocals = []
      context.conditional = false
      context.forBinding = false
      pending = nil
      enumCaseLine = false
      prev = .start
    case 0x7D:  // }
      if let index = context.frames.lastIndex(where: { $0 == .typeBody || $0.isCode }) {
        context.frames.removeSubrange(index...)
      }
      context.conditional = false
      context.forBinding = false
      prev = .value
    case 0x2C:  // ,
      if case .signature? = context.frames.last { setSignaturePhase(0) }
      if enumCaseLine, context.frames.last == .typeBody { pending = .enumCase }
      prev = .comma
    case 0x3A:  // :
      if case .signature(let phase)? = context.frames.last, phase < 2 { setSignaturePhase(2) }
      prev = .start
    case 0x3B:  // ;
      context.conditional = false
      enumCaseLine = false
      pending = nil
      prev = .start
    default:
      prev = .start
    }
  }

  // MARK: Scopes

  private var innermostBody: NameContext.Frame? {
    context.frames.last { $0 == .typeBody || $0.isCode }
  }

  private var inCode: Bool { innermostBody?.isCode ?? false }

  private func isLocal(_ name: String) -> Bool {
    if context.pendingLocals.contains(name) { return true }
    for frame in context.frames.reversed() {
      switch frame {
      case .codeBody(let locals): if locals.contains(name) { return true }
      case .typeBody: return false
      default: continue
      }
    }
    return false
  }

  private mutating func addLocal(_ name: String) {
    if context.conditional {
      context.pendingLocals.append(name)
      return
    }
    guard let index = context.frames.lastIndex(where: { $0 == .typeBody || $0.isCode }),
      case .codeBody(var locals) = context.frames[index]
    else { return }
    locals.append(name)
    context.frames[index] = .codeBody(locals: Array(locals.suffix(NameContext.maxLocals)))
  }

  private mutating func push(_ frame: NameContext.Frame) {
    if context.frames.count >= NameContext.maxFrames { context.frames.removeFirst() }
    context.frames.append(frame)
  }

  /// Pops up to and including the innermost frame `matches` accepts, never past a body.
  private mutating func pop(_ matches: (NameContext.Frame) -> Bool) {
    for index in context.frames.indices.reversed() {
      let frame = context.frames[index]
      if matches(frame) {
        context.frames.removeSubrange(index...)
        return
      }
      if frame == .typeBody || frame.isCode { return }
    }
  }

  private mutating func setSignaturePhase(_ phase: UInt8) {
    guard case .signature? = context.frames.last else { return }
    context.frames[context.frames.count - 1] = .signature(phase: phase)
  }

  // MARK: Text

  private mutating func fix(_ range: NSRange, _ kind: SyntaxKind) {
    fixed.append(CodeToken(range: range, kind: kind))
  }

  private func isIdentStart(_ c: unichar) -> Bool {
    (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == 0x5F || c >= 0x80
  }

  private func identEnd(from start: Int) -> Int {
    var i = start
    while i < text.length {
      let c = text.character(at: i)
      guard isIdentStart(c) || (c >= 0x30 && c <= 0x39) else { break }
      i += 1
    }
    return i
  }

  /// The first two characters after `i` that aren't spaces (0 at the line's end).
  private func nextSignificant(after i: Int) -> (unichar, unichar) {
    var j = i
    while j < text.length, text.character(at: j) == 0x20 || text.character(at: j) == 0x09 { j += 1 }
    let first = j < text.length ? text.character(at: j) : 0
    let second = j + 1 < text.length ? text.character(at: j + 1) : 0
    return (first, second)
  }

  private func nextWord(after i: Int) -> String? {
    var j = i
    while j < text.length, text.character(at: j) == 0x20 || text.character(at: j) == 0x09 { j += 1 }
    let end = identEnd(from: j)
    return end > j ? text.substring(with: NSRange(location: j, length: end - j)) : nil
  }

  /// A closure's parameters and captured names after its `{`, when its `in` is on this line.
  private func closureParameters(after i: Int) -> [String] {
    guard i < text.length,
      let m = SwiftNames.closureHeader.firstMatch(
        in: text as String, options: .anchored, range: NSRange(location: i, length: text.length - i))
    else { return [] }
    func group(_ n: Int) -> String? {
      let r = m.range(at: n)
      return r.location == NSNotFound ? nil : text.substring(with: r)
    }
    func firstName(_ part: Substring) -> String? {
      part.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") }).first.map(String.init)
    }
    var names: [String] = []
    if let captures = group(1) {
      for part in captures.split(separator: ",") {
        let name = part.split(separator: "=").first.flatMap { $0.split(separator: " ").last }
        if let name, name != "self" { names.append(String(name).trimmingCharacters(in: .whitespaces)) }
      }
    }
    if let parameters = group(2) ?? group(3) {
      for part in parameters.split(separator: ",") {
        if let name = firstName(part), name != "_" { names.append(name) }
      }
    }
    return names
  }
}

extension NameContext.Frame {
  var isCode: Bool {
    if case .codeBody = self { return true }
    return false
  }
}
