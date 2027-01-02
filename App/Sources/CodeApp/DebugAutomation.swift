#if DEBUG && os(macOS)
  import AppKit
  import CodeKit
  import CodeSimulator
  import ComponentKit
  import SSHKit
  import SwiftUI
  import VaultKit

  /// Drives a window from the command line in Debug builds, for testing
  /// without clicking:
  ///
  ///     swift -e 'import Foundation; DistributedNotificationCenter.default()
  ///       .postNotificationName(.init("dev.v57.code.debug"), object: "open:/path/File.swift:12")'
  ///
  /// Commands: `open:<path>[:line]`, `perform:run|build|test|clean`, `stop`,
  /// `scheme:<name>`, `destination:<name or id>`, `definition` (at the
  /// caret), `breakpoint` (toggle at the caret), `save`, `insert:<text>`,
  /// `console:on|off`, `issues`, `back`, `quickhelp`, `commandhover[:off|release]`, `symbolrow:<index>|off` (highlights a
  /// row of the symbol menu), `editormenu[:space|off|<row id>]` (a right click at the caret, or a pick),
  /// `renamesymbol[:<name>|type:<name>|cancel]`, `type:<text>` (as if typed: completions open), `complete` (Esc),
  /// `key:up|down|return|tab|esc|cmdup|optreturn`,
  /// `hidden:on|off` (Show Hidden Files), `choose:on|off` (Choose Visible
  /// Files), `setvisible:<relative path>:on|off`, `quickopen:<query>|off`,
  /// `quickopenhidden:on|off`, `scroll:<lines>` (a scroll-wheel event over
  /// the editor; negative scrolls down), `find:<query>` (Find in Project),
  /// `findmode:containing|matchingWord|regularExpression`, `findcase:on|off`,
  /// `findopen:<file index>:<match index>` (opens a result),
  /// `replacemode:on|off` (Find in Project's Replace mode), `replace:<text>` (Replace mode with that replacement),
  /// `replaceone:<file index>[:<match index>]` (Replace on a result: one match, or the file's), `replaceall[:ask]`
  /// (Replace All without asking, or its dialog), `undo[:<path>]` (the selected editor's Undo; writes the action's name to the path),
  /// `dependency:<folder path>` (expands it under Package Dependencies),
  /// `select:<path>` (selects a navigator row, as a click does),
  /// `folder:<relative path>:on|off` (expands or collapses a tree folder),
  /// `focus` (the editor takes the keyboard), `menu:project|buildFrom|container|scheme|destination|off` (opens a kit menu),
  /// `buildfrom:<source>`, `machine:<json>`, `machineoff:<id>`, `startruntime:<id>`, `refreshsources` (Build From),
  /// `navigator:on|off`, `size:<width>x<height>` (the window's content size), `newfile[:folder]` (New File or
  /// New Folder's prompt), `rename:<path>` (renames a navigator row in place), `drop:<path>` (Welcome takes the
  /// folder as if it was dropped on it), `savepreset[:off]` (Save Preset…'s popover), `presetsave:file|vault` (saves the
  /// toolbar's Run as a preset without the popover), `presetrun:<n>` (⌘n), `presetvault:<n>` (Keep in Vault),
  /// `presetedit:<n>` (Edit…), `presettoolbar:<n>` (Use in Toolbar), `presetremove:<n>`, `presetmove:<n>:<m>` (drags
  /// the n-th before the m-th).
  ///
  /// Launched with `-DebugAutomationName <name>`, the app listens for that
  /// name instead, so other Debug instances ignore the commands.
  @MainActor enum DebugAutomation {
    private static var observer: NSObjectProtocol?
    /// `drop:<path>`: Welcome takes the folder as if it was dropped on it (`WelcomeScreen`).
    static let welcomeDrop = Notification.Name("dev.v57.code.debug.welcomeDrop")

    static func start() {
      guard observer == nil else { return }
      observer = DistributedNotificationCenter.default().addObserver(
        forName: Notification.Name(UserDefaults.standard.string(forKey: "DebugAutomationName") ?? "dev.v57.code.debug"),
        object: nil, queue: .main
      ) { note in
        guard let command = note.object as? String else { return }
        MainActor.assumeIsolated { run(command) }
      }
    }

    static func run(_ command: String) {
      if command.hasPrefix("window:") {
        let name = String(command.dropFirst("window:".count))
        AppState.shared.debugModel =
          AppState.shared.debugModels.compactMap(\.model).first { $0.workspace.name == name }
        return
      }
      if command.hasPrefix("drop:") {
        NotificationCenter.default.post(
          name: welcomeDrop, object: URL(fileURLWithPath: String(command.dropFirst("drop:".count))))
        return
      }
      guard let model = AppState.shared.debugModel else { return }
      let services = model.services
      let (name, argument) = split(command)
      let document = model.workspace.selectedDocument
      switch name {
      case "open":
        var path = argument
        var line = 1
        if let colon = argument.lastIndex(of: ":"), let number = Int(argument[argument.index(after: colon)...]) {
          path = String(argument[..<colon])
          line = number
        }
        services.open(URL(fileURLWithPath: path), line: line)
      case "perform":
        if let kind = ActionKind(rawValue: argument) { model.perform(kind) }
      case "stop": services.actions.stop()
      case "stack":
        // stack:hover:<n>|open:<n>|off|esc|click:<x>:<y>, the editor’s process stack (circles from the top, from 0).
        let parts = argument.split(separator: ":")
        let index = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        switch parts.first {
        case "esc":
          // A real Esc key event through the window (a card open on the stack closes).
          guard let window = document?.textView?.window else { break }
          for type in [NSEvent.EventType.keyDown, .keyUp] {
            if let event = NSEvent.keyEvent(
              with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
              windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
              charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)
            {
              window.sendEvent(event)
            }
          }
        case "click":
          // stack:click:<x>:<y>, a real click at a point of the window (top-left origin), through the window.
          guard let window = document?.textView?.window, parts.count > 2, let x = Double(parts[1]),
            let y = Double(parts[2]), let height = window.contentView?.bounds.height
          else { break }
          // Key, so the click isn't taken as the one that brings the window forward.
          window.makeKey()
          for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
              with: type, location: NSPoint(x: x, y: height - y), modifierFlags: [],
              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
              eventNumber: 0, clickCount: 1, pressure: 1)
            {
              window.sendEvent(event)
            }
          }
        case "hover": model.processStackDebug = ProcessStackDebug(action: .hover(index))
        case "open": model.processStackDebug = ProcessStackDebug(action: .open(index))
        default: model.processStackDebug = ProcessStackDebug(action: .off)
        }
      case "back": services.goBack()
      case "forward": services.goForward()
      case "tab":
        if let tab = model.workspace.tabs.first(where: { $0.name == argument }) {
          model.workspace.selectedTabID = tab.id
        }
      case "notarization": model.notarizationSetup = NotarizationSetupRequest()
      case "trust":
        // trust:allow|cancel answers the trust question; trust asks it, as the status bar's button does.
        switch argument {
        case "allow": model.trustRequest?.allow(in: model); model.trustRequest = nil
        case "cancel": model.trustRequest = nil
        default: model.askForTrust()
        }
      case "container":
        // container:<file name> picks it, as the toolbar's menu does.
        if let container = services.actions.containers.first(where: { $0.fileName == argument }) {
          services.actions.selectContainer(container)
        }
      case "buildfrom":
        // buildfrom:<source name or id> picks it, as the toolbar's menu does.
        if let source = services.actions.buildSources.first(where: { $0.name == argument || $0.id == argument }) {
          services.actions.selectBuildSource(source)
        }
      case "startruntime":
        // startruntime:<id> is the Build From menu's Start item.
        if let runtime = services.actions.containerRuntimes.first(where: { $0.id == argument }) {
          services.actions.startRuntime(runtime)
        }
      case "refreshsources": services.actions.refreshBuildSources()
      case "machine":
        // machine:{"id","name","host","port","user","directory","key"} lists a machine under Build From, signing in
        // with a private key file, or with `ssh` without one. An empty directory has Build From look for the project.
        struct Machine: Decodable {
          var id: String
          var name: String
          var host: String
          var port: Int?
          var user: String?
          var directory: String?
          var key: String?
        }
        if let machine = try? JSONDecoder().decode(Machine.self, from: Data(argument.utf8)) {
          let actions = services.actions
          actions.machineTargets.removeAll { $0.id == machine.id }
          actions.machineTargets.append(
            SSHExecutor.Target(
              id: machine.id, name: machine.name, host: machine.host, port: machine.port ?? 22, user: machine.user ?? "",
              directory: machine.directory ?? "", detail: "SSH"))
          if let path = machine.key, let text = try? String(contentsOfFile: path, encoding: .utf8) {
            // A test machine this debug command named.
            let login = try? SSHServer(
              host: machine.host, user: machine.user ?? NSUserName(), key: SSHKey(importing: text), trust: .ask { _ in true })
            actions.remoteLogin = { _ in login }
          }
        }
      case "machineoff": services.actions.machineTargets.removeAll { $0.id == argument }
      case "scheme":
        if let scheme = services.actions.schemes.first(where: { $0.name == argument }) {
          services.actions.selectedSchemeID = scheme.id
        }
      case "destination":
        if let destination = services.actions.destinations.first(where: {
          $0.name == argument || $0.id == argument
        }) {
          services.actions.selectedDestinationID = destination.id
        }
      case "definition":
        if let document, let textView = document.textView {
          services.jumpToDefinition(in: document, at: textView.selectedRange().location)
        }
      case "quickhelp":
        if let document, let textView = document.textView {
          services.showQuickHelp(in: document, at: textView.selectedRange().location)
        }
      case "commandhover":
        // ⌘ held over the symbol at the caret (`off`: ended; `release`: ⌘ let go, then the pointer moves off).
        if let textView = document?.textView {
          if argument == "release" {
            release(in: textView)
          } else {
            textView.commandHover(at: argument == "off" ? nil : textView.selectedRange().location)
          }
        }
      case "breakpoint":
        if let textView = document?.textView {
          textView.toggleBreakpoint(atLine: textView.currentSelection.line - 1)
        }
      case "column":
        // Moves the caret to a column of its line (from 1).
        if let textView = document?.textView, let column = Int(argument) {
          textView.goTo(line: textView.currentSelection.line, column: column)
        }
      case "type":
        // Typed one character at a time, as from the keyboard.
        if let textView = document?.textView {
          for character in argument {
            textView.insertText(String(character), replacementRange: textView.selectedRange())
            textView.onTyping?(String(character))
          }
        }
      case "complete": document?.textView?.complete(nil)
      case "focus":
        // The editor takes the keyboard, as after opening a file.
        if let textView = document?.textView { textView.window?.makeFirstResponder(textView) }
      case "scroll":
        // A line-based wheel event, as from a mouse, sent through the scroll view.
        if let scrollView = document?.textView?.enclosingScrollView, let lines = Int32(argument),
          let cgEvent = CGEvent(
            scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0),
          let event = NSEvent(cgEvent: cgEvent)
        {
          scrollView.scrollWheel(with: event)
        }
      case "key":
        let selectors: [String: Selector] = [
          "up": #selector(NSResponder.moveUp(_:)), "down": #selector(NSResponder.moveDown(_:)),
          "return": #selector(NSResponder.insertNewline(_:)), "tab": #selector(NSResponder.insertTab(_:)),
          "backtab": #selector(NSResponder.insertBacktab(_:)), "esc": #selector(NSResponder.cancelOperation(_:)),
          "delete": #selector(NSResponder.deleteBackward(_:)),
          // The symbol menu's ⌘↑ and ⌥↩, as the editor's key bindings send them.
          "cmdup": #selector(NSResponder.moveToBeginningOfDocument(_:)),
          "optreturn": #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)),
        ]
        if let selector = selectors[argument] { document?.textView?.doCommand(by: selector) }
      case "editormenu":
        // editormenu: a right click on the character at the caret (`space`: past its line's end; `off`: closes it);
        // editormenu:<row id> picks a row of the open menu (`definition`, `rename`, `cut`, `comment`…).
        if argument == "off" {
          services.hideEditorMenu()
        } else if !argument.isEmpty, argument != "space", let menu = services.editorMenu {
          if let row = menu.content.rows.first(where: { $0.id == argument }) {
            menu.pick(row)
            services.hideEditorMenu()
          }
        } else if let textView = document?.textView, let window = textView.window {
          let caret = textView.selectedRange()
          let onScreen = textView.firstRect(forCharacterRange: NSRange(location: caret.location, length: argument == "space" ? 0 : 1), actualRange: nil)
          let rect = textView.convert(window.convertFromScreen(onScreen), from: nil)
          let point = NSPoint(x: rect.midX + (argument == "space" ? 200 : 0), y: rect.midY)
          // A real right click's event, handed to the text view (a posted one doesn't reach a background window).
          if let event = NSEvent.mouseEvent(
            with: .rightMouseDown, location: textView.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
          {
            textView.rightMouseDown(with: event)
          }
        }
      case "renamesymbol":
        // renamesymbol: Rename… for the symbol at the caret; renamesymbol:<name> types the new name and renames;
        // renamesymbol:type:<name> only types it; renamesymbol:cancel.
        if argument.isEmpty {
          if let document, let textView = document.textView { services.beginRename(in: document, at: textView.selectedRange().location) }
        } else if argument == "cancel" {
          services.cancelRename()
        } else if let request = services.renameRequest {
          if argument.hasPrefix("type:") {
            request.newName = String(argument.dropFirst(5))
          } else {
            request.newName = argument
            services.commitRename(request)
          }
        }
      case "symbolrow":
        // symbolrow:<index> highlights a row of the symbol menu, as the pointer does (`off`: none).
        if let menu = services.symbolMenu {
          let index = Int(argument)
          menu.highlighted = index.flatMap { menu.content.rows.indices.contains($0) ? menu.content.rows[$0].id : nil }
        }
      case "save": document?.save()
      // ⌘W on the selected tab (asks with saving off), and the answer to the question about unsaved changes.
      case "closetab": model.workspace.selectedDocument.map { model.closeTab($0) }
      case "unsaved":
        let question = model.unsavedQuestion
        model.unsavedQuestion = nil
        question?.answer(argument == "save" ? .save : argument == "discard" ? .discard : .cancel)
      // The window losing the focus, as when another window or app takes it.
      case "losefocus": model.workspace.windowLostFocus()
      case "projectgroup":
        // projectgroup:<name>:on|off opens or closes a group of the Projects card, as a click on its row does (a
        // group of any account: which are closed is Code's own, the same in every window).
        let vaults = Vaults.shared
        if let colon = argument.lastIndex(of: ":"),
          let group = vaults.allAccounts.compactMap(vaults.vault(for:)).lazy
            .compactMap({ $0.localProjectTree.groups.first(where: { $0.name == String(argument[..<colon]) }) }).first
        {
          var collapsed = KitIDSet(rawValue: UserDefaults.standard.string(forKey: "welcome.collapsedGroups") ?? "")
          if argument[argument.index(after: colon)...] == "off" { collapsed.ids.insert(group.id) } else { collapsed.ids.remove(group.id) }
          withAnimation(.kit) { UserDefaults.standard.set(collapsed.rawValue, forKey: "welcome.collapsedGroups") }
        }
      case "projects":
        // The sidebar's Projects card: projects:on|off, animated as its header's click is.
        // Both keys: the list folded above a vault project, the card closed above another folder.
        withKitAnimation {
          UserDefaults.standard.set(argument != "off", forKey: ProjectsList.expandedKey)
          UserDefaults.standard.set(argument != "off", forKey: ProjectsList.listOpenKey)
        }
      case "findbar":
        // The editor's find bar (⌘F): findbar:off closes it.
        let action: NSTextFinder.Action = argument == "off" ? .hideFindInterface : .showFindInterface
        let item = NSMenuItem()
        item.tag = action.rawValue
        document?.textView?.performFindPanelAction(item)
      case "insert": document?.textView?.insertText(argument, replacementRange: document!.textView!.selectedRange())
      case "preview":
        // preview:on|off, the card over the editor's corner; preview:min|open fold it into its capsule and back,
        // preview:window|attach move it to its own window and back, preview:width:<points> sizes a simulator's
        // picture, preview:corner:<bottomTrailing|bottomLeading|topTrailing|topLeading> moves it; preview:home|lock
        // press the simulator's buttons, preview:tap:<x>,<y> touches it (0…1 of its screen), preview:shot:<path>
        // writes its picture.
        switch argument {
        case "off": model.preview.setVisible(false)
        case "min": model.preview.isMinimized = true
        case "open": model.preview.isMinimized = false
        case "window": model.detachPreview()
        case "attach": model.attachPreview()
        case _ where argument.hasPrefix("width:"):
          if let width = Double(argument.dropFirst(6)) { model.preview.width = CGFloat(width) }
        case _ where argument.hasPrefix("corner:"):
          if let corner = KitPreviewCorner(rawValue: String(argument.dropFirst(7))) { model.preview.corner = corner }
        case "home": model.preview.screen?.press(.home)
        case "lock": model.preview.screen?.press(.lock)
        case _ where argument.hasPrefix("tap:"):
          let parts = argument.dropFirst(4).split(separator: ",").compactMap { Double($0) }
          if parts.count == 2, let screen = model.preview.screen {
            let point = CGPoint(x: parts[0], y: parts[1])
            screen.touch(.down, at: point)
            Task {
              try? await Task.sleep(for: .milliseconds(120))
              screen.touch(.up, at: point)
            }
          }
        case _ where argument.hasPrefix("shot:"):
          model.preview.screen?.writePNG(to: URL(fileURLWithPath: String(argument.dropFirst(5))))
        default: model.preview.setVisible(true)
        }
      case "console":
        // console:on|off under the title, console:window in its own window, console:attach back.
        switch argument {
        case "off": model.hideConsole()
        case "window": model.detachConsole()
        case "attach": model.attachConsole()
        default: model.showConsole()
        }
      case "settings":
        if !argument.isEmpty { UserDefaults.standard.set(argument, forKey: "settings.tab") }
        AppState.shared.debugOpenSettings?()
      case "issues": model.isIssuesPresented.toggle()
      case "menu": model.openMenu = ChromeMenu(rawValue: argument)
      case "navigator": model.setNavigatorVisible(argument != "off")
      case "size":
        // size:<width>x<height>, the window's content size.
        let sides = argument.split(separator: "x").compactMap { Double($0) }
        if sides.count == 2, let window = NSApp.windows.first(where: { $0.title == model.workspace.name }) {
          window.setContentSize(NSSize(width: sides[0], height: sides[1]))
        }
      case "hidden":
        // The navigator's Show Hidden Files: hidden:on|off.
        model.workspace.visibility.showsHiddenFiles = argument != "off"
      case "choose":
        // Choose Visible Files: choose:on|off.
        model.isChoosingVisibleFiles = argument != "off"
      case "setvisible":
        // setvisible:<relative path>:on|off.
        if let colon = argument.lastIndex(of: ":") {
          let url = model.workspace.root.appendingPathComponent(String(argument[..<colon]))
          model.workspace.tree.reveal(url)
          model.workspace.setVisible(url, argument[argument.index(after: colon)...] != "off")
        }
      case "quickopen":
        // Opens Open Quickly with a query; quickopen:off closes it.
        model.isQuickOpenPresented = argument != "off"
        if argument != "off" { model.quickOpenQuery = argument }
      case "quickopenhidden": model.quickOpenIncludesHiddenFiles = argument != "off"
      case "find":
        model.findInProject()
        model.find.text = argument
        model.find.search(in: model.workspace)
      case "findinproject":
        // The menu's ⇧⌘F (findinproject:replace: ⌥⇧⌘F), the query kept.
        model.findInProject(replacing: argument == "replace")
      case "findmode":
        if let mode = SearchQuery.Mode(rawValue: argument) { model.find.mode = mode }
      case "findcase": model.find.isCaseSensitive = argument != "off"
      case "replacemode": model.find.isReplacing = argument != "off"
      case "replace":
        model.find.isReplacing = true
        model.find.replacement = argument
      case "replaceone":
        let parts = argument.split(separator: ":").compactMap { Int($0) }
        if let index = parts.first, model.find.results.indices.contains(index) {
          let selection = FindSelection(path: model.find.results[index].path, match: parts.count > 1 ? parts[1] : nil)
          model.find.replace(selection, in: model.workspace)
        }
      case "replaceall":
        if argument == "ask" { model.find.isConfirmingReplaceAll = true } else { model.find.replaceAll(in: model.workspace) }
      case "undo":
        // The selected editor's Undo, writing what it undid ("Replace") to the dump's path.
        if let undoManager = document?.textView?.undoManager {
          let name = undoManager.undoActionName
          undoManager.undo()
          try? name.write(toFile: argument.isEmpty ? "/tmp/code-debug-undo.txt" : argument, atomically: true, encoding: .utf8)
        }
      case "findopen":
        let parts = argument.split(separator: ":").compactMap { Int($0) }
        if parts.count == 2, model.find.results.indices.contains(parts[0]) {
          let file = model.find.results[parts[0]]
          if file.matches.indices.contains(parts[1]) {
            let match = file.matches[parts[1]]
            services.open(
              model.workspace.root.appendingPathComponent(file.path), line: match.line,
              column: match.column + 1, length: match.length)
          }
        }
      case "dependency":
        model.expandedDependencyFolders.insert(URL(fileURLWithPath: argument))
      case "select": model.sidebarSelection = URL(fileURLWithPath: argument)
      case "newfile": model.ask(argument == "folder" ? .newFolder(in: model.targetFolder) : .newFile(in: model.targetFolder))
      case "rename": model.rename(URL(fileURLWithPath: argument))
      case "folder":
        if let colon = argument.lastIndex(of: ":"),
          let node = model.workspace.tree.node(
            for: model.workspace.root.appendingPathComponent(String(argument[..<colon])))
        {
          let open = argument[argument.index(after: colon)...] != "off"
          withKitAnimation { model.workspace.tree.setExpanded(node, open) }
        }
      case "quick":
        // The Projects list's quick actions: quick:<run|install|export|upload|preset name>:<folder>.
        guard let colon = argument.firstIndex(of: ":") else { break }
        let name = String(argument[..<colon])
        let folder = URL(fileURLWithPath: String(argument[argument.index(after: colon)...]), isDirectory: true)
        let action: ProjectQuickAction? =
          ActionKind(rawValue: name).map { .action($0) }
          ?? (AppState.shared.liveModel(for: folder)?.presets.items ?? RunPresets.items(in: folder, vault: Vault.shared))
          .first { $0.preset.name == name }.map { .preset($0) }
        if let action {
          AppState.shared.perform(action, in: folder, name: folder.lastPathComponent, host: model) {
            AppState.shared.debugToasts.append($0)
          }
        }
      case "switchproject":
        // The sidebar's Projects card: switchproject:<folder> shows it in this window.
        model.switchProject(URL(fileURLWithPath: argument, isDirectory: true))
      case "newwindow":
        // Open in New Window: the selected document, or newwindow:<path>.
        if !argument.isEmpty {
          model.openInNewWindow(URL(fileURLWithPath: argument))
        } else if let document {
          model.openInNewWindow(document)
        }
      case "back": services.goBack()
      case "continue": services.debugger?.continueRunning()
      case "step": services.debugger?.stepOver()
      case "savepreset": if argument == "off" { model.presetDraft = nil } else { model.savePreset() }
      case "presetsave":
        model.presets.add(services.actions.presetFromToolbar(.run), inVault: argument == "vault")
      case "presetrun": if let n = Int(argument) { model.runPreset(at: n - 1) }
      case "presetvault", "presetedit", "presettoolbar", "presetremove", "presetmove":
        let items = model.presets.items
        let numbers = argument.split(separator: ":").compactMap { Int($0) }
        guard let n = numbers.first, items.indices.contains(n - 1) else { break }
        let item = items[n - 1]
        switch name {
        case "presetvault": model.presets.toggleVault(item)
        case "presetedit": model.presetDraft = PresetDraft(preset: item.preset, editing: item)
        case "presettoolbar": Task { await services.actions.useInToolbar(item.preset) }
        case "presetremove": model.presets.remove(item)
        default:
          let target = numbers.count > 1 && items.indices.contains(numbers[1] - 1) ? items[numbers[1] - 1] : nil
          model.presets.move(item, before: target)
        }
      case "dump":
        // Writes the window's state for checking from the shell.
        let actions = services.actions
        var lines = [
          "buildfrom: \(actions.selectedBuildSource.id) \(actions.selectedBuildSourceStatus)",
          "buildsources: " + actions.buildSources.map { "\($0.name)[\($0.id)]\($0.detail.map { " " + $0 } ?? "")" }.joined(separator: ", "),
          "schemes: " + actions.schemes.map { "\($0.name)[\($0.toolchain.rawValue)]" }.joined(separator: ", "),
          "scheme: \(actions.selectedScheme?.name ?? "-")",
          "containers: " + actions.containers.map(\.fileName).joined(separator: ", "),
          "container: \(actions.selectedContainer?.fileName ?? "-")",
          "console: \(model.isConsoleVisible ? "visible" : "hidden")",
          "preview: \(model.preview.debugDescription)",
          "destinations: " + actions.destinations.map { "\($0.name)[\($0.kind.rawValue)]" }.joined(separator: ", "),
          "destination: \(actions.selectedDestination?.name ?? "-")",
          "state: \(actions.state)",
          "progress: \(actions.progress.map { "\($0.fraction.map { String(format: "%.2f", $0) } ?? "-") \($0.remaining.map { String(format: "%.0fs left", $0) } ?? "") \($0.message)" } ?? "-")",
          "issues: \(services.issues.count) (errors \(services.errorCount), warnings \(services.warningCount))",
          "servers: \(services.languageServers.states)",
          "document: \(document?.url.path ?? "-") line \(document?.textView?.currentSelection.line ?? 0)",
          "annotations: \(document.map { services.annotations(for: $0.url).map { "\($0.line + 1): \($0.message)" } } ?? [])",
          "breakpoints: \(services.breakpoints)",
          "execution: \(String(describing: services.executionLocation))",
          "debugger: \(String(describing: services.debugger?.state))",
          "status: \(services.statusMessage ?? "-")",
          "completions: \(document?.completion?.shownItems.prefix(15).map { $0.label + ($0.labelDetail ?? "") }.joined(separator: ", ") ?? "-")",
          "selection: \(document?.textView.map { NSStringFromRange($0.selectedRange()) } ?? "-")",
          "line text: \(document?.textView.map { view in let text = view.string as NSString; return text.substring(with: text.lineRange(for: view.selectedRange())) } ?? "-")",
        ]
        lines += services.issues.prefix(20).map { "  issue: \($0.url?.lastPathComponent ?? "-"):\($0.line ?? 0) \($0.message)" }
        if let textView = document?.textView {
          var view: NSView? = textView
          while let current = view {
            lines.append("  view \(type(of: current)) frame \(current.frame) hidden \(current.isHidden) alpha \(current.alphaValue)")
            view = current.superview
          }
          lines.append("  text length \(textView.string.count) visible \(textView.visibleRect) clip \(textView.enclosingScrollView?.contentView.bounds ?? .zero) container \(textView.textContainer?.size ?? .zero) inset \(textView.textContainerInset) origin \(textView.textContainerOrigin)")
        }
        lines.append("symbol menu:\n" + (services.symbolMenu?.summary ?? "-"))
        lines.append("editor menu:\n" + (services.editorMenu.map { "at \(Int($0.point.x)),\(Int($0.point.y))\n" + $0.summary } ?? "-"))
        lines.append(
          "rename: "
            + (services.renameRequest.map { "\($0.name) -> \($0.newName) | \($0.status) | can \($0.canRename) | anchor \($0.anchor)" } ?? "-"))
        lines.append("tabs: \(model.workspace.tabs.map(\.name))")
        lines.append("presets file error: \(model.presets.fileError ?? "-")")
        lines += model.presets.items.map { item in
          "  preset \(item.id): \(item.preset.name) [\(item.preset.action.rawValue) \(item.preset.parts)] "
            + "\(item.isInVault ? "vault" : "file") state \(model.presets.state(of: item)) running \(model.presets.isRunning(item))"
        }
        lines.append("running: \(actions.runningScheme?.name ?? "-") on \(actions.runningDestination?.name ?? "-") tag \(actions.runningTag ?? "-")")
        lines.append("history: back \(services.canGoBack) forward \(services.canGoForward)")
        lines.append("background: \(AppState.shared.debugBackgroundSummary)")
        lines.append("toasts: \(AppState.shared.debugToasts)")
        lines.append(
          "unsaved: \(model.workspace.unsavedDocuments.map(\.name)) autosave \(model.workspace.autoSave.rawValue) question \(model.unsavedQuestion.map { "\($0.title) quitting \($0.isQuitting)" } ?? "-")")
        lines.append("sheets: upload \(model.appStoreUpload.map { "\($0.scheme.name) for \($0.target?.workspace.name ?? "this")" } ?? "-") notarization \(model.notarizationSetup.map { $0.target?.workspace.name ?? "this" } ?? "-")")
        lines.append("trust: \(services.isTrusted) question \(model.trustRequest.map { "for \($0.target?.workspace.name ?? "this"), \($0.actions.count) waiting" } ?? "-")")
        lines.append(
          "detached: "
            + model.workspace.detachedDocuments.map { document in
              let window = document.textView?.window
              return "\(document.name) window \(window?.title ?? "-") level \(window?.level.rawValue ?? -1)"
            }.joined(separator: ", "))
        lines.append(
          "dependencies: "
            + model.workspace.dependencies.map { "\($0.name) \($0.detail) \($0.location?.path ?? "-")" }
            .joined(separator: ", "))
        let find = model.find
        lines.append(
          "find: \(find.text) searching \(find.isSearching) \(find.matchCount) in \(find.results.count) files: "
            + find.results.prefix(8).map { "\($0.path)×\($0.matches.count)" }.joined(separator: ", "))
        lines.append(
          "replace: \(find.isReplacing ? "on" : "off") \"\(find.replacement)\" busy \(find.isReplacingFiles) "
            + (find.replaceSummary ?? "-"))
        let index = model.workspace.index
        lines.append("index: \(index.paths.count) visible, \(index.hiddenPaths.count) hidden")
        lines.append(
          "quick open: "
            + index.search(model.quickOpenQuery, includingHidden: model.quickOpenIncludesHiddenFiles, limit: 10)
            .map { $0.path + ($0.isHidden ? " (hidden)" : "") }.joined(separator: ", "))
        lines.append(
          "runs: "
            + actions.runs.map {
              "\($0.title) \($0.phase)\($0.isDismissed ? " dismissed" : "") step \($0.stepTitle ?? "-") "
                + "\($0.progress?.message ?? "-") tests \($0.testsRun)"
            }.joined(separator: "; "))
        lines.append(
          "stack: "
            + ProcessStack.runs(around: model).map { "\($0.run.title) (\($0.project ?? "own")) \($0.run.phase)" }
            .joined(separator: "; "))
        lines.append(
          "responder: \(document?.textView?.window?.firstResponder.map { String(describing: type(of: $0)) } ?? "-")"
            + ((document?.textView?.window?.firstResponder as? NSTextView)?.isFieldEditor == true ? " (field editor)" : ""))
        lines.append("log tail:")
        lines += actions.log.entries.suffix(15).map { "  " + $0.text }
        try? lines.joined(separator: "\n").write(
          toFile: argument.isEmpty ? "/tmp/code-debug-state.txt" : argument, atomically: true, encoding: .utf8)
      default: break
      }
    }

    /// The document's editor is in a window.
    static func isShown(_ document: TextDocument) -> Bool { document.textView?.window != nil }

    /// ⌘ let go over the editor, then the pointer moving 40pt down, as the events come.
    private static func release(in textView: NSTextView) {
      guard let window = textView.window else { return }
      let point = window.mouseLocationOutsideOfEventStream
      let flags = NSEvent.keyEvent(
        with: .flagsChanged, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
        isARepeat: false, keyCode: 55)
      if let flags { textView.flagsChanged(with: flags) }
      let caret = textView.firstRect(forCharacterRange: textView.selectedRange(), actualRange: nil)
      let away = window.convertPoint(fromScreen: NSPoint(x: caret.midX, y: caret.minY - 40))
      let moved = NSEvent.mouseEvent(
        with: .mouseMoved, location: away, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
      if let moved { textView.mouseMoved(with: moved) }
    }

    private static func split(_ command: String) -> (String, String) {
      guard let colon = command.firstIndex(of: ":") else { return (command, "") }
      return (String(command[..<colon]), String(command[command.index(after: colon)...]))
    }
  }
#endif
