import Foundation
import Testing

@testable import CodeHighlighting

/// The colors Xcode 27 draws for this file (Vijo's `End animation.swift`), read from a screenshot of it.
private let endAnimation = """
  import VijoSwiftUI

  public struct EndAnimation: View {
    let state: Int
    let values: [Int]
    public init(state: Int, values: [Int]) {
      self.state = state
      self.values = values
    }
    public var body: some View {
      ZStack {
        backgroundView
        currentItem
      }
    }
    @ViewBuilder private var backgroundView: some View {
      if state > 0 {
        Image("Game score background", bundle: .module).transition(
          .asymmetric(insertion: .offset(x: 1000), removal: .offset(x: -1000)))
      }
    }
    @ViewBuilder private var currentItem: some View {
      if let item = currentItemData {
        ItemView(title: item.title, value: item.value, icon: item.icon)
      } else {
        EmptyView()
      }
    }
    private var currentItemData: (title: LocalizedStringKey, value: String, icon: Icon?)? {
      switch state {
      case 1: return ("your score", "\\(values[0])", nil)
      case 2: return ("your place", placeText, nil)
      case 3: return ("Your reward", rewardText, .stormbucksSquare)
      default: return nil
      }
    }
    private var placeText: String { values[1] == 0 ? "#" : "#\\(values[1])" }
    struct Preview: View {
      @State var a: Int = 0
      var state: Int { a % 4 }
      var body: some View {
        EndAnimation(state: state, values: []).task {
          for index in 0..<3 { print(index) }
          withAnimation(.slowBouncy) { a += 1 }
        }
      }
    }
  }
  struct ItemView: View {
    let title: LocalizedStringKey
    let value: String
    var icon: Icon?
    var body: some View { Text(title) }
  }
  """

/// The kind of the `occurrence`th (from 1) `word` in `code` that stands as a whole word.
private func kind(_ code: String, _ word: String, _ occurrence: Int = 1) -> SyntaxKind? {
  let text = code as NSString
  var search = NSRange(location: 0, length: text.length)
  var seen = 0
  while true {
    let found = text.range(of: word, options: [], range: search)
    guard found.location != NSNotFound else { return nil }
    search = NSRange(location: NSMaxRange(found), length: text.length - NSMaxRange(found))
    func isWord(_ i: Int) -> Bool {
      guard i >= 0, i < text.length, let scalar = Unicode.Scalar(text.character(at: i)) else { return false }
      return CharacterSet.alphanumerics.contains(scalar) || scalar == "_"
    }
    if isWord(found.location - 1) || isWord(NSMaxRange(found)) { continue }
    seen += 1
    if seen == occurrence {
      let tokens = CodeHighlighter.tokens(in: code, language: "swift")
      return tokens.last { NSLocationInRange(found.location, $0.range) }?.kind ?? .plainText
    }
  }
}

@Suite struct SwiftNamesTests {
  @Test func declarationsAndLocals() {
    #expect(kind(endAnimation, "VijoSwiftUI") == .plainText)
    #expect(kind(endAnimation, "EndAnimation") == .typeDeclaration)
    #expect(kind(endAnimation, "state", 1) == .memberDeclaration)  // let state
    #expect(kind(endAnimation, "state", 2) == .memberDeclaration)  // init(state:
    #expect(kind(endAnimation, "values", 2) == .memberDeclaration)
    #expect(kind(endAnimation, "state", 3) == .projectMember)  // self.state
    #expect(kind(endAnimation, "state", 4) == .plainText)  // = state (the parameter)
    #expect(kind(endAnimation, "body") == .memberDeclaration)
    #expect(kind(endAnimation, "backgroundView", 2) == .memberDeclaration)
    #expect(kind(endAnimation, "item") == .plainText)  // if let item
    #expect(kind(endAnimation, "item", 2) == .plainText)  // item.title
    #expect(kind(endAnimation, "index", 2) == .plainText)  // for index in
    #expect(kind(endAnimation, "Preview") == .typeDeclaration)
    #expect(kind(endAnimation, "a") == .memberDeclaration)
  }

  @Test func projectAndOtherNames() {
    #expect(kind(endAnimation, "View") == .otherType)
    #expect(kind(endAnimation, "ZStack") == .otherType)
    #expect(kind(endAnimation, "backgroundView") == .projectMember)  // used above its declaration
    #expect(kind(endAnimation, "currentItem") == .projectMember)
    #expect(kind(endAnimation, "state", 5) == .projectMember)  // if state > 0
    #expect(kind(endAnimation, "currentItemData") == .projectMember)
    #expect(kind(endAnimation, "ItemView") == .projectType)
    #expect(kind(endAnimation, "transition") == .otherMember)
    #expect(kind(endAnimation, "asymmetric") == .otherMember)
    #expect(kind(endAnimation, "placeText") == .projectMember)
    #expect(kind(endAnimation, "a", 2) == .projectMember)  // { a % 4 }
    #expect(kind(endAnimation, "state", 7) == .memberDeclaration)  // var state: Int { a % 4 }
    #expect(kind(endAnimation, "withAnimation") == .otherMember)
    #expect(kind(endAnimation, "print") == .otherMember)
    #expect(kind(endAnimation, "EndAnimation", 2) == .projectType)
  }

  @Test func labelsTakeTheCalleesColor() {
    #expect(kind(endAnimation, "bundle") == .otherType)  // Image(…, bundle:)
    #expect(kind(endAnimation, "insertion") == .otherMember)  // .asymmetric(insertion:)
    #expect(kind(endAnimation, "x") == .otherMember)  // .offset(x:)
    #expect(kind(endAnimation, "title", 1) == .projectType)  // ItemView(title:)
    #expect(kind(endAnimation, "title", 3) == .plainText)  // a tuple's label
    #expect(kind(endAnimation, "state", 8) == .projectType)  // EndAnimation(state:
  }

  @Test func attributesAndInterpolation() {
    #expect(kind(endAnimation, "@ViewBuilder") == .otherType)
    #expect(kind(endAnimation, "@State") == .otherMember)
    #expect(kind("func f(_ g: @escaping () -> Void) {}", "@escaping") == .attribute)
    #expect(kind("@available(iOS 17, *) struct S {}", "@available") == .attribute)
    #expect(kind("@MainActor final class Store {}", "@MainActor") == .otherType)
    #expect(kind(endAnimation, "values", 5) == .projectMember)  // "\(values[0])"
    #expect(kind(endAnimation, "0", 2) == .number)
    let code = #"let s = "a\(flag ? "b" : "c")d" + x"#
    #expect(kind(code, "flag") == .plainText)
    #expect(kind(code, "b") == .string)
    #expect(kind(code, "d") == .string)
    #expect(kind(code, "x") == .plainText)
  }

  @Test func classModifiersAndFunctions() {
    let code = """
      class Box {
        class func make(from source: Int, in: Int) -> Box { Box() }
        func use() { let b = Box.make(from: 1, in: 2); b.use() }
        enum Kind { case small, large }
      }
      """
    #expect(kind(code, "func") == .keyword)
    #expect(kind(code, "make") == .memberDeclaration)
    #expect(kind(code, "from") == .memberDeclaration)
    #expect(kind(code, "source") == .plainText)
    #expect(kind(code, "in") == .memberDeclaration)  // a keyword as a parameter's label
    #expect(kind(code, "make", 2) == .projectMember)
    #expect(kind(code, "from", 2) == .projectMember)
    #expect(kind(code, "b", 2) == .plainText)
    #expect(kind(code, "small") == .memberDeclaration)
    #expect(kind(code, "large") == .memberDeclaration)
  }

  @Test func closureParametersAreLocals() {
    let code = """
      struct S {
        var items: [Int] = []
        func f() {
          items.map { item in item + 1 }
          items.forEach { [weak self] (value: Int) in print(value, self as Any) }
        }
      }
      """
    #expect(kind(code, "items", 2) == .projectMember)
    #expect(kind(code, "item", 2) == .plainText)
    #expect(kind(code, "value", 2) == .plainText)
  }

  @Test func projectNamesFromOutside() {
    var highlighter = SyntaxHighlighter(text: endAnimation as NSString, spec: LanguageCatalog.swift)
    let line = (endAnimation as NSString).substring(to: (endAnimation as NSString).range(of: ".stormbucksSquare").location)
      .components(separatedBy: "\n").count - 1
    func squareKind() -> SyntaxKind? {
      let at = (endAnimation as NSString).range(of: "stormbucksSquare").location
      return highlighter.tokens(ofLine: line).last { NSLocationInRange(at, $0.range) }?.kind
    }
    #expect(squareKind() == .otherMember)
    // A member after a dot waits for the model (SwiftUI's `.offset` beside a project's `offset`)…
    highlighter.setProjectNames(ProjectNames(members: ["stormbucksSquare", "offset"]))
    #expect(squareKind() == .otherMember)
    _ = highlighter.takeStaleLines()
    let queries = highlighter.memberQueries()
    // The file's own names after a dot are asked about too (`self.state`, `item.title`).
    #expect(queries.contains(MemberQuery(line: line, character: 48, name: "stormbucksSquare")))
    #expect(queries.filter { $0.name == "offset" }.count == 2)
    #expect(queries.contains { $0.name == "title" })
    // …which tells each place.
    let title = queries.first { $0.name == "title" }!
    highlighter.setMemberVerdicts([
      MemberQuery(line: line, character: 48, name: "stormbucksSquare"): .project, title: .plain,
    ])
    #expect(highlighter.takeStaleLines().contains(line))
    #expect(squareKind() == .projectMember)
    let titleAt = (endAnimation as NSString).range(of: "item.title").location + 5
    #expect(highlighter.tokens(ofLine: title.line).last { NSLocationInRange(titleAt, $0.range) }?.kind ?? .plainText == .plainText)
    // A verdict holds while its line is edited before it.
    let text = NSMutableString(string: endAnimation)
    var edited = SyntaxHighlighter(text: text, spec: LanguageCatalog.swift)
    edited.setMemberVerdicts([MemberQuery(line: line, character: 48, name: "stormbucksSquare"): .project])
    let at = text.range(of: ".stormbucksSquare").location
    text.replaceCharacters(in: NSRange(location: at - 1, length: 0), with: "  ")
    _ = edited.edit(range: NSRange(location: at - 1, length: 0), replacementLength: 2, in: text)
    #expect(edited.tokens(ofLine: line).last { NSLocationInRange(at + 3, $0.range) }?.kind == .projectMember)
    // A bare name needs no confirming.
    var bare = SyntaxHighlighter(text: "func f() { render() }" as NSString, spec: LanguageCatalog.swift)
    bare.setProjectNames(ProjectNames(members: ["render"]))
    #expect(bare.tokens(ofLine: 0).last { $0.range.location == 11 }?.kind == .projectMember)
    #expect(bare.memberQueries().isEmpty)
  }

  @Test func aDeclarationRecolorsTheLinesThatUseIt() {
    let text = NSMutableString(string: "struct S {\n  func f() { g() }\n  func h() {}\n}\n")
    var highlighter = SyntaxHighlighter(text: text, spec: LanguageCatalog.swift)
    let g = text.range(of: "g()").location
    #expect(highlighter.tokens(ofLine: 1).last { NSLocationInRange(g, $0.range) }?.kind == .otherMember)
    let h = text.range(of: "h()")
    text.replaceCharacters(in: NSRange(location: h.location, length: 1), with: "g")
    highlighter.edit(range: NSRange(location: h.location, length: 1), replacementLength: 1, in: text)
    #expect(highlighter.takeStaleLines() == [1])
    #expect(highlighter.tokens(ofLine: 1).last { NSLocationInRange(g, $0.range) }?.kind == .projectMember)
  }
}
