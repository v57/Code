import Foundation

/// Incremental syntax highlighting for an editor buffer.
///
/// Keeps, for every line, the scanner state the line starts in and the line's
/// tokens. After an edit only the touched lines are rescanned, then following
/// lines until one ends in the state the next line already starts in. Typing
/// usually rescans one line; opening a block comment rescans until it closes.
///
/// Rescanning can stop early at a line budget (so a keystroke stays fast in a
/// long file): the first line that still needs a rescan goes to `pending`, and
/// `continuePending` picks it up later. Platform-neutral; the AppKit editor
/// turns the rescanned lines into colors.
public struct SyntaxHighlighter: Sendable {
  public let spec: LanguageSpec
  public private(set) var lines: LineIndex
  /// The state each line starts in; `startStates[0] == .normal`.
  private var startStates: [LineState]
  /// Each line's tokens, with ranges relative to the line start.
  private var lineTokens: [[CodeToken]]
  /// Lines whose start state changed but that were not rescanned yet.
  public private(set) var pending: [Int] = []
  /// The first line never scanned (`lines.count` once all were): its start state is a placeholder, so a rescan
  /// doesn't stop at it.
  private var unscannedFrom: Int
  private let scanner: CodeScanner
  /// Swift's name pass (`LanguageSpec.resolvesSwiftNames`): each line's start context, the names it uses and
  /// declares, and the table they resolve against. Empty for other languages.
  private let resolvesNames: Bool
  private var startContexts: [NameContext] = []
  private var lineRefs: [[NameRef]] = []
  private var lineDecls: [[NameDecl]] = []
  /// What the model found the members after a dot on each line to be (`setMemberVerdicts`).
  private var lineVerdicts: [[MemberPlace: MemberVerdict]] = []
  private var names = NameTable()
  private var changedNames: Set<String> = []
  /// Lines outside the rescanned ones whose colors changed because a name they use was declared or removed
  /// elsewhere (or `setProjectNames` changed). An editor re-colors them with `takeStaleLines()` after each edit.
  public private(set) var staleLines: [Int] = []

  /// Scans all of `text`.
  public init(text: NSString, spec: LanguageSpec) {
    self.init(text: text, spec: spec, scanningLines: .max)
  }

  /// Scans the first `limit` lines of `text`; the rest is `pending`, for `continuePending` (an editor colors what it
  /// shows first and the rest a batch at a time).
  public init(text: NSString, spec: LanguageSpec, scanningLines limit: Int) {
    self.spec = spec
    scanner = CodeScanner(spec: spec)
    lines = LineIndex(text)
    startStates = Array(repeating: .normal, count: lines.count)
    lineTokens = Array(repeating: [], count: lines.count)
    resolvesNames = spec.resolvesSwiftNames
    if resolvesNames {
      startContexts = Array(repeating: NameContext(), count: lines.count)
      lineRefs = Array(repeating: [], count: lines.count)
      lineDecls = Array(repeating: [], count: lines.count)
      lineVerdicts = Array(repeating: [:], count: lines.count)
    }
    let scanned = min(max(1, limit), lines.count)
    unscannedFrom = 0
    var end = LineEnd(state: .normal, context: NameContext())
    for line in 0..<scanned {
      setStart(end, of: line)
      end = scan(line, in: text)
    }
    if scanned < lines.count {
      setStart(end, of: scanned)
      pending = [scanned]
    }
    changedNames = []
  }

  /// What a line ends in: the scanner's state and, for Swift, the name pass's context.
  private struct LineEnd: Equatable {
    var state: LineState
    var context: NameContext
  }

  private func start(of line: Int) -> LineEnd {
    LineEnd(state: startStates[line], context: resolvesNames ? startContexts[line] : NameContext())
  }

  private mutating func setStart(_ end: LineEnd, of line: Int) {
    startStates[line] = end.state
    if resolvesNames { startContexts[line] = end.context }
  }

  /// Tokens of `line`, with document offsets.
  public func tokens(ofLine line: Int) -> [CodeToken] {
    let start = lines.starts[line]
    if resolvesNames, !lineRefs[line].isEmpty {
      return SwiftNames.merge(lineTokens[line], lineRefs[line], shift: start, names: names, verdicts: lineVerdicts[line])
    }
    return lineTokens[line].map {
      CodeToken(range: NSRange(location: start + $0.range.location, length: $0.range.length), kind: $0.kind)
    }
  }

  /// Every token, with document offsets.
  public var allTokens: [CodeToken] { (0..<lines.count).flatMap { tokens(ofLine: $0) } }

  public func startState(ofLine line: Int) -> LineState { startStates[line] }

  /// The names the file's module declares in its other files: `ItemView` is a project type, a bare `render()` a
  /// project member. The lines whose colors change go to `staleLines`.
  public mutating func setProjectNames(_ project: ProjectNames) {
    guard resolvesNames, project != names.project else { return }
    changedNames.formUnion(project.types.symmetricDifference(names.project.types))
    changedNames.formUnion(project.members.symmetricDifference(names.project.members))
    names.project = project
    collectStaleLines(except: 0..<0)
  }

  /// Where a member the file or the project declares follows a dot (`.stormbucks`, `item.title`), for the model to
  /// tell what each is (`setMemberVerdicts`): a name alone says too little (SwiftUI's `.offset(x:)` beside a project's
  /// `offset` property, a tuple's `title` beside a type's). At most `perName` places for each name, `limit` in all.
  public func memberQueries(perName: Int = 8, limit: Int = 300) -> [MemberQuery] {
    guard resolvesNames else { return [] }
    var queries: [MemberQuery] = []
    var counts: [String: Int] = [:]
    for line in 0..<lines.count {
      // A label carries its callee's name; only the name itself is asked about.
      for ref in lineRefs[line] where ref.use == .member && ref.range.length == ref.name.utf16.count {
        guard names.memberCounts[ref.name] != nil || names.project.allMembers.contains(ref.name) else { continue }
        let count = counts[ref.name, default: 0]
        guard count < perName else { continue }
        counts[ref.name] = count + 1
        queries.append(MemberQuery(line: line, character: ref.range.location, name: ref.name))
        if queries.count >= limit { return queries }
      }
    }
    return queries
  }

  /// What the model found the members at `memberQueries()` places to be. A place keeps its verdict while its line is
  /// edited elsewhere; a name's places that agree color its other places and its labels too. The lines whose colors
  /// change go to `staleLines`.
  public mutating func setMemberVerdicts(_ verdicts: [MemberQuery: MemberVerdict]) {
    guard resolvesNames else { return }
    var byLine: [Int: [Int: MemberVerdict]] = [:]
    var byName: [String: MemberVerdict?] = [:]
    for (query, verdict) in verdicts where query.line < lines.count {
      byLine[query.line, default: [:]][query.character] = verdict
      if let known = byName[query.name] {
        if known != verdict { byName[query.name] = .some(nil) }
      } else {
        byName[query.name] = verdict
      }
    }
    var stale = Set(staleLines)
    for line in 0..<lines.count {
      var places: [MemberPlace: MemberVerdict] = [:]
      if let found = byLine[line] {
        var occurrences: [String: Int] = [:]
        for ref in lineRefs[line] {
          guard let place = SwiftNames.memberPlace(of: ref, occurrences: &occurrences) else { continue }
          if let verdict = found[ref.range.location] { places[place] = verdict }
        }
      }
      if places != lineVerdicts[line] {
        lineVerdicts[line] = places
        stale.insert(line)
      }
    }
    staleLines = stale.sorted()
    let named = byName.compactMapValues { $0 }
    for name in Set(named.keys).union(names.verdicts.keys) where named[name] != names.verdicts[name] {
      changedNames.insert(name)
    }
    names.verdicts = named
    collectStaleLines(except: 0..<0)
  }

  /// The lines to re-color besides the rescanned ones (`staleLines`), emptying the list.
  public mutating func takeStaleLines() -> [Int] {
    defer { staleLines = [] }
    return staleLines
  }

  private mutating func collectStaleLines(except rescanned: Range<Int>) {
    guard !changedNames.isEmpty else { return }
    var stale = Set(staleLines)
    for line in 0..<lines.count where !rescanned.contains(line) && !stale.contains(line) {
      if lineRefs[line].contains(where: { changedNames.contains($0.name) }) { stale.insert(line) }
    }
    staleLines = stale.sorted()
    changedNames = []
  }
  /// Updates the highlighting after the characters in `range` (old
  /// coordinates) were replaced with `replacementLength` characters; `text`
  /// is the new text. Rescans at most `budget` lines past the edited ones.
  /// Returns the rescanned lines, whose colors need to be re-applied.
  @discardableResult
  public mutating func edit(
    range: NSRange, replacementLength: Int, in text: NSString, budget: Int = .max
  ) -> Range<Int> {
    let oldCount = lines.count
    let changed = lines.apply(edit: range, replacementLength: replacementLength, in: text)
    let lineDelta = lines.count - oldCount
    let oldChangedEnd = changed.upperBound - lineDelta
    // The changed lines get placeholders; their first line keeps its start
    // state (nothing before it changed).
    let first = start(of: changed.lowerBound)
    startStates.replaceSubrange(
      changed.lowerBound..<oldChangedEnd, with: Array(repeating: .normal, count: changed.count))
    lineTokens.replaceSubrange(
      changed.lowerBound..<oldChangedEnd, with: Array(repeating: [], count: changed.count))
    if resolvesNames {
      for line in changed.lowerBound..<oldChangedEnd {
        names.count(lineDecls[line], by: -1, changed: &changedNames)
      }
      startContexts.replaceSubrange(
        changed.lowerBound..<oldChangedEnd, with: Array(repeating: NameContext(), count: changed.count))
      lineRefs.replaceSubrange(
        changed.lowerBound..<oldChangedEnd, with: Array(repeating: [], count: changed.count))
      lineDecls.replaceSubrange(
        changed.lowerBound..<oldChangedEnd, with: Array(repeating: [], count: changed.count))
      // An edited line keeps its places' verdicts (by name and occurrence) until the model is asked again.
      var kept = Array(repeating: [MemberPlace: MemberVerdict](), count: changed.count)
      for i in 0..<min(changed.count, oldChangedEnd - changed.lowerBound) { kept[i] = lineVerdicts[changed.lowerBound + i] }
      lineVerdicts.replaceSubrange(changed.lowerBound..<oldChangedEnd, with: kept)
    }
    setStart(first, of: changed.lowerBound)
    pending = pending.compactMap { line in
      if line < changed.lowerBound { return line }
      if line >= oldChangedEnd { return line + lineDelta }
      return nil
    }
    staleLines = staleLines.compactMap { line in
      if line < changed.lowerBound { return line }
      if line >= oldChangedEnd { return line + lineDelta }
      return nil
    }
    if unscannedFrom >= oldChangedEnd {
      unscannedFrom += lineDelta
    } else if unscannedFrom > changed.lowerBound {
      unscannedFrom = changed.lowerBound
    }
    let rescanned = rescan(from: changed.lowerBound, through: changed.upperBound - 1, in: text, budget: budget)
    collectStaleLines(except: rescanned)
    return rescanned
  }

  /// Rescans from the first pending line, at most `budget` lines. Returns the
  /// rescanned lines, or nil when nothing was pending.
  public mutating func continuePending(in text: NSString, budget: Int = .max) -> Range<Int>? {
    guard let first = pending.min() else { return nil }
    let rescanned = rescan(from: first, through: first, in: text, budget: budget)
    collectStaleLines(except: rescanned)
    return rescanned
  }

  /// Rescans `first...last`, then on until a line ends in the state the next
  /// line starts in (and that line is not pending), or the budget runs out.
  private mutating func rescan(from first: Int, through last: Int, in text: NSString, budget: Int)
    -> Range<Int>
  {
    var line = first
    var scannedPastLast = 0
    while true {
      pending.removeAll { $0 == line }
      let end = scan(line, in: text)
      let next = line + 1
      if next >= lines.count { break }
      if next > last {
        if start(of: next) == end && !pending.contains(next) && next < unscannedFrom { break }
        if scannedPastLast >= budget {
          setStart(end, of: next)
          if !pending.contains(next) { pending.append(next) }
          break
        }
        scannedPastLast += 1
      }
      setStart(end, of: next)
      line = next
    }
    return first..<(line + 1)
  }

  /// Scans `line` from its stored start state; stores its tokens and returns
  /// its end state.
  private mutating func scan(_ line: Int, in text: NSString) -> LineEnd {
    let range = lines.contentRange(ofLine: line, in: text)
    let content = text.substring(with: range) as NSString
    let result = scanner.scanLine(content, at: 0, state: startStates[line])
    // Only in order: a line scanned past a stretch never scanned (an edit there) leaves the stretch unscanned.
    if line == unscannedFrom { unscannedFrom += 1 }
    guard resolvesNames else {
      lineTokens[line] = result.tokens
      return LineEnd(state: result.end, context: NameContext())
    }
    var context = startContexts[line]
    let named = SwiftNames.scan(
      line: content, base: 0, tokens: result.tokens, keywords: spec.keywords, context: &context)
    lineTokens[line] = named.tokens
    lineRefs[line] = named.refs
    if named.decls != lineDecls[line] {
      names.count(lineDecls[line], by: -1, changed: &changedNames)
      names.count(named.decls, by: 1, changed: &changedNames)
      lineDecls[line] = named.decls
    }
    return LineEnd(state: result.end, context: context)
  }
}
