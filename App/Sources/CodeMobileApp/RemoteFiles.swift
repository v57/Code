import CodeActions
import CodeHighlighting
import CodeIcons
import ComponentKit
import SSHKit
import SwiftUI

/// A folder of the project on the device it was read from, listed over SFTP (folders first, hidden files left out)
/// in one card under the kit's bar.
struct RemoteFolderView: View {
  let session: ProjectSession
  let path: String
  let title: String
  /// The project's own folder: the bar says where it is ("studio-mac · ~/Developer/Atlas").
  var isRoot = false
  @State private var entries: [SFTPFileInfo]?
  @State private var error: String?
  /// The file or folder a row pushed.
  @State private var pushed: SFTPFileInfo?

  var body: some View {
    Group {
      if let entries, entries.isEmpty {
        EmptyState(systemImage: "folder", title: "Empty Folder", message: "\(title) has nothing to show here.")
      } else if let entries {
        ScrollView {
          KitSection(
            "Files", meta: [
              String(localized: "\(entries.count) items"),
              String(localized: "over SFTP"),
            ],
            systemImage: "folder", hue: .blue
          ) {
            ForEach(entries, id: \.path) { entry in
              fileRow(entry)
            }
          }
          .padding(.horizontal, KitMetrics.gutter + 4)
          .padding(.top, 4)
          .padding(.bottom, 24)
        }
      } else if let error {
        EmptyState(systemImage: "exclamationmark.triangle", title: String(localized: "Couldn’t List \(title)"), message: error, status: .failed(nil))
      } else {
        EmptyState(systemImage: "folder", title: "Listing \(title)", status: .working)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.kitWindow)
    .kitPane(.content)
    .kitToolbar(title, title: {
      KitTitle(title, meta: meta, systemImage: "folder", hue: .blue)
    }) {}
    .navigationBarBackButtonHidden(true)
    .navigationDestination(item: $pushed) { entry in
      if entry.isDirectory {
        RemoteFolderView(session: session, path: entry.path, title: entry.name)
      } else {
        RemoteFileView(session: session, entry: entry)
      }
    }
    .task {
      do {
        let listed = try await session.fileClient().list(path)
        // Folders first, then by name as Finder sorts.
        entries = listed.filter { !$0.name.hasPrefix(".") }.sorted {
          $0.isDirectory != $1.isDirectory
            ? $0.isDirectory : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
      } catch {
        self.error = ProjectSession.describe(error)
      }
    }
  }

  /// A file or folder in the card: the kit's row with its icon (CodeIcons) and name; a tap pushes it.
  private func fileRow(_ entry: SFTPFileInfo) -> some View {
    SidebarRow(entry.name) {
      FileIconView(FileIcon(fileName: entry.name, isDirectory: entry.isDirectory), size: 17)
        .foregroundStyle(entry.isDirectory ? AnyShapeStyle(Hue.blue.fill) : AnyShapeStyle(.kitSecondary))
    }
    .pushes()
    .action { pushed = entry }
  }

  private var meta: [String] {
    let device = session.source?.name ?? ""
    return [device, isRoot ? RemoteFolderView.abbreviated(path) : session.relativePath(of: path)]
  }

  /// `/Users/aiko/Developer/Atlas` as `~/Developer/Atlas`.
  static func abbreviated(_ path: String) -> String {
    let parts = path.split(separator: "/", omittingEmptySubsequences: true)
    guard parts.count > 2, parts[0] == "Users" || parts[0] == "home" else { return path }
    return "~/" + parts.dropFirst(2).joined(separator: "/")
  }
}

/// A file there, read-only, coloured by its language (CodeHighlighting), with no gutter. Opened for an issue, it
/// shows the issue over the text and scrolls to its line, marked in the issue's colour.
struct RemoteFileView: View {
  let session: ProjectSession
  let entry: SFTPFileInfo
  var issue: BuildIssue?
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.kitIdiom) private var idiom
  /// The file's lines, coloured (`CodeLine.lines`).
  @State private var lines: [CodeLine]?
  /// A file that isn't text: the kit's preview (a picture, a PDF, or its kind and size).
  @State private var data: Data?
  @State private var error: String?

  /// Bigger files aren't opened here.
  static let limit: UInt64 = 2 << 20

  var body: some View {
    Group {
      if let lines {
        VStack(alignment: .leading, spacing: 8) {
          if let issue, issue.line != nil { issueBanner(issue) }
          CodeLinesView(
            lines: lines, marked: issue?.line,
            hue: issue?.severity == .error ? .red : .orange)
        }
      } else if let data {
        KitFilePreview(name: entry.name, data: data)
      } else if let error {
        EmptyState(systemImage: "doc", title: "Couldn’t Open \(entry.name)", message: error, status: .failed(nil))
      } else {
        EmptyState(systemImage: "doc.text", title: "Reading \(entry.name)", status: .working)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(.kitWindow)
    .kitPane(.content)
    .kitToolbar(entry.name, title: {
      RichHeader(Text(entry.name), size: .title) {
        FileTitleIcon(name: entry.name)
      } meta: {
        MetaLine((idiom == .phone ? [] : [folder]) + [session.source?.name ?? "", String(localized: "read-only")])
      } accessory: {
        EmptyView()
      }
    }) {}
    .navigationBarBackButtonHidden(true)
    .task(id: colorScheme) {
      guard entry.size <= Self.limit else {
        error = String(
          localized: "It’s \(ByteCountFormatter.string(fromByteCount: Int64(entry.size), countStyle: .file)): too big to show here.")
        return
      }
      do {
        let data = try await session.fileClient().read(entry.path)
        guard let code = String(data: data, encoding: .utf8) else {
          self.data = data
          return
        }
        lines = CodeLine.lines(of: Self.highlighted(code, name: entry.name, dark: colorScheme == .dark))
      } catch {
        self.error = ProjectSession.describe(error)
      }
    }
  }

  /// The issue the file was opened for, over its text.
  private func issueBanner(_ issue: BuildIssue) -> some View {
    let isError = issue.severity == .error
    return Banner(
      issue.message, message: issue.line.map { String(localized: "Line \($0)") },
      systemImage: isError ? "xmark.octagon" : "exclamationmark.triangle", hue: isError ? .red : .orange
    ) {}
    .padding(.horizontal, KitMetrics.gutter + 4)
    .padding(.top, 4)
  }

  /// The file's folder in the project ("Sources/Atlas").
  private var folder: String {
    session.relativePath(of: (entry.path as NSString).deletingLastPathComponent)
  }

  static func highlighted(_ code: String, name: String, dark: Bool) -> AttributedString {
    let firstLine = code.prefix { $0 != "\n" }
    let spec = Language.detect(url: URL(fileURLWithPath: name), firstLine: String(firstLine))
    var text = AttributedString(code)
    guard let spec else { return text }
    let scheme = CodeColorScheme.systemAware(isDark: dark)
    let utf16 = code.utf16
    for token in CodeHighlighter.tokens(in: code, language: spec.name) {
      guard
        let start = utf16.index(utf16.startIndex, offsetBy: token.range.location, limitedBy: utf16.endIndex),
        let end = utf16.index(start, offsetBy: token.range.length, limitedBy: utf16.endIndex),
        let lower = AttributedString.Index(start, within: text), let upper = AttributedString.Index(end, within: text)
      else { continue }
      text[lower..<upper].foregroundColor = Color(rgb: scheme.color(for: token.kind))
    }
    return text
  }
}

/// A file's icon on the title's tile: CodeIcons' glyph in its colour, on the kit's soft tile.
private struct FileTitleIcon: View {
  let name: String

  var body: some View {
    let icon = FileIcon(fileName: name)
    Tile(hue: icon.symbol == "swift" ? .orange : .gray, size: 32) { FileIconView(icon, size: 16) }
  }
}

/// A line of a file as `CodeLinesView` shows it: its indentation in columns (a tab to the next stop of 4) and the
/// coloured text after it.
struct CodeLine {
  var indent: Int
  var text: AttributedString

  /// Columns between tab stops.
  static let tabWidth = 4

  /// A highlighted text's lines, without their line breaks (an empty line stays one line), each without its
  /// indentation.
  static func lines(of text: AttributedString) -> [CodeLine] {
    var lines: [CodeLine] = []
    let characters = text.characters
    var start = characters.startIndex
    while true {
      var index = start
      var indent = 0
      while index < characters.endIndex, characters[index] == " " || characters[index] == "\t" {
        indent = characters[index] == "\t" ? (indent / tabWidth + 1) * tabWidth : indent + 1
        index = characters.index(after: index)
      }
      // "\r\n" is one Character.
      let end = characters[index...].firstIndex { $0 == "\n" || $0 == "\r\n" || $0 == "\r" } ?? characters.endIndex
      lines.append(CodeLine(indent: indent, text: AttributedString(text[index..<end])))
      guard end < characters.endIndex else { break }
      start = characters.index(after: end)
    }
    return lines
  }
}

/// A file's lines, read-only, wrapped as the Mac's editor wraps them: a line wider than the screen goes on in rows
/// under its own indentation plus four columns (Xcode's continuation indent), so nothing is cut at the screen's edge
/// and nothing scrolls sideways. `marked` (from 1) has `hue` behind it and is scrolled to.
struct CodeLinesView: View {
  let lines: [CodeLine]
  var marked: Int?
  var hue: Hue = .red
  @Environment(\.kitIdiom) private var idiom
  /// A column of the code font, measured (the font is monospaced and follows Dynamic Type).
  @State private var column: CGFloat = 7.2
  @State private var width: CGFloat = 0

  /// Columns a continuation row starts in from its line's indentation, as on the Mac.
  static let continuation = 4

  var body: some View {
    let inset: CGFloat = idiom == .phone ? 14 : 16
    let hanging = CGFloat(Self.continuation) * column
    // Deep indentation keeps at least half the row for the text.
    let maxIndent = max(0, (width - inset * 2) / 2 - hanging)
    ScrollViewReader { proxy in
      ScrollView(.vertical) {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(lines.indices, id: \.self) { index in
            Text(lines[index].text)
              .kitFont(.code)
              .lineSpacing(idiom == .phone ? 2 : 3)
              .modifier(ContinuationIndent(width: hanging))
              .padding(.leading, min(CGFloat(lines[index].indent) * column, maxIndent))
              .padding(.horizontal, inset)
              .padding(.vertical, idiom == .phone ? 1 : 1.5)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(index + 1 == marked ? AnyShapeStyle(hue.fill.opacity(0.18)) : AnyShapeStyle(.clear))
              .id(index + 1)
          }
        }
        .textSelection(.enabled)
        .padding(.vertical, 12)
      }
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
      // The text stops at the bar, as in an editor: dense lines scrolling on under the bar's fade read through the
      // file's name and meta there.
      .clipped()
      .onAppear {
        if let marked { proxy.scrollTo(marked, anchor: UnitPoint(x: 0, y: 0.3)) }
      }
    }
    .background(alignment: .topLeading) {
      Text(verbatim: "0000000000")
        .kitFont(.code)
        .fixedSize()
        .hidden()
        .onGeometryChange(for: CGFloat.self) { $0.size.width / 10 } action: { column = $0 }
    }
  }
}

/// Moves a text's rows after its first `width` to the right: the text is laid out `width` narrower, so the moved
/// rows still end inside its padded frame. Without text renderers (before iOS 18, off Apple's platforms) the rows go on under the line's text.
private struct ContinuationIndent: ViewModifier {
  var width: CGFloat

  func body(content: Content) -> some View {
    #if canImport(Darwin)
      if #available(iOS 18, macOS 15, *) {
        content
          .textRenderer(ContinuationRenderer(width: width))
          .padding(.trailing, width)
      } else {
        content
      }
    #else
      content
    #endif
  }
}

#if canImport(Darwin)
  @available(iOS 18, macOS 15, *)
  private struct ContinuationRenderer: TextRenderer {
    var width: CGFloat

    // No `displayPadding` for the moved rows: it also widens the layout, which then broke rows `width` later than the
    // frame was measured for (rows past the edge, an empty row at the end).
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
      for (index, line) in layout.enumerated() {
        if index == 0 {
          context.draw(line)
        } else {
          var shifted = context
          shifted.translateBy(x: width, y: 0)
          shifted.draw(line)
        }
      }
    }
  }
#endif
