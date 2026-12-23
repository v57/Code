#if canImport(AppKit)
  import AppKit
  import CodeHighlighting
  import SwiftUI

  /// The code editor as a SwiftUI view over a string, for apps that only
  /// need an editor. (CodeKit's `CodeEditorView` edits a workspace's
  /// documents instead, with autosave.) On iPhone and iPad it is the UIKit
  /// `CodeTextView`, with the same API.
  public struct CodeTextEditor: NSViewRepresentable {
    @Binding public var text: String
    public var language: LanguageSpec?
    public var configuration: EditorConfiguration
    public var onSelectionChange: @MainActor (EditorSelection) -> Void

    public init(
      text: Binding<String>, language: LanguageSpec?,
      configuration: EditorConfiguration = EditorConfiguration(),
      onSelectionChange: @escaping @MainActor (EditorSelection) -> Void = { _ in }
    ) {
      _text = text
      self.language = language
      self.configuration = configuration
      self.onSelectionChange = onSelectionChange
    }

    public final class Coordinator {
      /// The text last pushed into or read from the editor: the binding is
      /// pushed only when the host changed it.
      var appliedText = ""
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeNSView(context: Context) -> CodeEditorScrollView {
      let editor = CodeEditorScrollView(text: text, language: language, configuration: configuration)
      context.coordinator.appliedText = text
      return editor
    }

    public func updateNSView(_ editor: CodeEditorScrollView, context: Context) {
      let textView = editor.textView
      let coordinator = context.coordinator
      textView.configuration = configuration
      textView.setLanguage(language, highlightsSyntax: true)
      textView.onEdit = { [binding = $text] in
        coordinator.appliedText = textView.string
        binding.wrappedValue = coordinator.appliedText
      }
      textView.onSelectionChange = { selection in
        Task { @MainActor in onSelectionChange(selection) }
      }
      if text != coordinator.appliedText {
        coordinator.appliedText = text
        textView.replaceAllText(text)
      }
    }
  }
#elseif canImport(UIKit)
  import CodeHighlighting
  import SwiftUI
  import UIKit

  /// The code editor as a SwiftUI view over a string, for apps that only
  /// need an editor: the UIKit `CodeTextView` on iPhone and iPad, with the
  /// Mac's API.
  public struct CodeTextEditor: UIViewRepresentable {
    @Binding public var text: String
    public var language: LanguageSpec?
    public var configuration: EditorConfiguration
    public var onSelectionChange: @MainActor (EditorSelection) -> Void

    public init(
      text: Binding<String>, language: LanguageSpec?,
      configuration: EditorConfiguration = EditorConfiguration(),
      onSelectionChange: @escaping @MainActor (EditorSelection) -> Void = { _ in }
    ) {
      _text = text
      self.language = language
      self.configuration = configuration
      self.onSelectionChange = onSelectionChange
    }

    public final class Coordinator {
      /// The text last pushed into or read from the editor: the binding is
      /// pushed only when the host changed it.
      var appliedText = ""
    }

    public func makeCoordinator() -> Coordinator { Coordinator() }

    public func makeUIView(context: Context) -> CodeTextView {
      let textView = CodeTextView(text: text, spec: language, highlightsSyntax: true, configuration: configuration)
      context.coordinator.appliedText = text
      return textView
    }

    public func updateUIView(_ textView: CodeTextView, context: Context) {
      let coordinator = context.coordinator
      textView.configuration = configuration
      textView.setLanguage(language, highlightsSyntax: true)
      textView.onEdit = { [binding = $text, weak textView] in
        guard let textView else { return }
        coordinator.appliedText = textView.string
        binding.wrappedValue = coordinator.appliedText
      }
      textView.onSelectionChange = { selection in
        Task { @MainActor in onSelectionChange(selection) }
      }
      if text != coordinator.appliedText {
        coordinator.appliedText = text
        textView.replaceAllText(text)
      }
    }
  }
#else
  import CodeHighlighting
  import SwiftUI

  /// The code editor as a SwiftUI view over a string, where neither AppKit nor UIKit is around: SwiftUI's text editor
  /// with the theme's font and syntax colors, line numbers where it has them, and the Mac's API. The selection isn't
  /// reported.
  public struct CodeTextEditor: View {
    @Binding public var text: String
    public var language: LanguageSpec?
    public var configuration: EditorConfiguration
    public var onSelectionChange: @MainActor (EditorSelection) -> Void
    @Environment(\.colorScheme) private var colorScheme

    public init(
      text: Binding<String>, language: LanguageSpec?,
      configuration: EditorConfiguration = EditorConfiguration(),
      onSelectionChange: @escaping @MainActor (EditorSelection) -> Void = { _ in }
    ) {
      _text = text
      self.language = language
      self.configuration = configuration
      self.onSelectionChange = onSelectionChange
    }

    public var body: some View {
      let theme = configuration.theme(isDark: colorScheme == .dark)
      TextEditor(text: configuration.isEditable ? $text : .constant(text))
        .textEditorStyle(.plain)
        .font(
          configuration.fontName.map { Font.custom($0, size: configuration.fontSize) }
            ?? .system(size: configuration.fontSize, design: .monospaced))
        .foregroundStyle(Self.color(theme.syntax.plainText))
        .textEditorLineNumbers(configuration.showLineNumbers ? .visible : .hidden)
        .textEditorHighlighting([theme.id, language?.name ?? ""]) { [language] in Self.runs($0, language: language, scheme: theme.syntax) }
        .autocorrectionDisabled()
        .background { if configuration.drawsBackground { Self.color(theme.background) } }
    }

    /// Files longer than this keep the plain text color (each edit colors the whole text again).
    private static let highlightLimit = 400_000

    static func runs(_ text: String, language: LanguageSpec?, scheme: CodeColorScheme) -> [TextEditorRun] {
      guard let language, text.utf8.count <= highlightLimit else { return [] }
      var scanner = CodeScanner(code: text, spec: language)
      var colors: [UInt32: Color] = [:]
      return scanner.scan().compactMap { token in
        guard token.kind != .plainText else { return nil }
        let hex = scheme.color(for: token.kind)
        let color = colors[hex] ?? Self.color(hex)
        colors[hex] = color
        return TextEditorRun(range: token.range.location..<(token.range.location + token.range.length), color: color)
      }
    }

    /// A 0xRRGGBB theme color.
    private static func color(_ hex: UInt32) -> Color {
      Color(
        red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
  }
#endif
