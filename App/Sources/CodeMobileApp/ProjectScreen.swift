import CodeActions
import CodeActionsUI
import CodeIcons
import ComponentKit
import SSHKit
import SwiftUI
import VaultKit

/// A project under the kit's bar: its live title says what it is doing; Build, Test, Clean and Stop, its scheme and
/// the device it runs on (one of those that have it), and its files there a push away. Under it, the log as run
/// blocks or the issues. On iPad the actions lead the bar as on the Mac; on iPhone they sit in the bottom bar and the
/// scheme › device under the title.
struct ProjectScreen: View {
  let project: RemoteProject
  /// The session lives with this screen's state, not its appearance (`ProjectSessionLifetime`).
  @State private var lifetime: ProjectSessionLifetime
  private var session: ProjectSession { lifetime.session }
  @State private var pane = Pane.log
  @State private var showsFiles = false
  /// A file pushed straight from here: an issue's, at its line (Debug: `CODE_DEBUG_SHOW=file:<path>`).
  @State private var shownFile: ShownFile?
  @State private var hidesUnreadable = false
  #if DEBUG
    /// `CODE_DEBUG_SHOW` is shown once, not on every return.
    @State private var debugShown = false
  #endif
  /// Where the projects sidebar finds this project's session, and asks for the log or the issues.
  @Environment(ShownProject.self) private var shownProject
  @Environment(\.kitIdiom) private var idiom

  enum Pane: Hashable {
    case log, issues
  }

  init(project: RemoteProject, vault: Vault) {
    self.project = project
    _lifetime = State(initialValue: ProjectSessionLifetime(project: project, vault: vault))
  }

  var body: some View {
    Group {
      switch session.phase {
      case .loading(let message):
        EmptyState(systemImage: "chevron.left.forwardslash.chevron.right", title: message, status: .working)
      case .failed(let message):
        EmptyState(
          systemImage: "exclamationmark.triangle", title: String(localized: "Couldn’t Open \(project.name)"), message: message,
          status: .failed(nil)
        ) {
          Button("Try Again", systemImage: "arrow.clockwise") { Task { await session.open() } }
            .buttonStyle(.kit)
        }
      case .ready:
        if let controller = session.controller { content(controller) }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(.kitWindow)
    .kitPane(.content)
    .kitToolbar(project.name, title: {
      HStack(spacing: KitMetrics.gutter) {
        if idiom != .phone, let controller = session.controller { ActionTools(controller: controller) }
        ProjectTitle(project: project, session: session, showsDevice: idiom != .phone)
      }
    }) {
      if idiom != .phone, let controller = session.controller { SchemeTools(controller: controller, session: session) }
      if let source = session.source {
        ToolGroup(iconOnly: true) {
          Button("Files on \(source.name)", systemImage: "folder") { showsFiles = true }
        }
      }
    }
    .modifier(PhoneActionBar(controller: idiom == .phone ? session.controller : nil))
    .navigationBarBackButtonHidden(true)
    .navigationDestination(isPresented: $showsFiles) {
      if let source = session.source {
        RemoteFolderView(session: session, path: source.directory, title: project.name, isRoot: true)
      }
    }
    .navigationDestination(item: $shownFile) { shown in
      RemoteFileView(session: session, entry: shown.entry, issue: shown.issue)
    }
    .modifier(RetryAfterPrompt(session: session))
    // Again on every return from Files: opens only the first time.
    .onChange(of: shownProject.requestedPane) { _, requested in
      guard let requested else { return }
      pane = requested
      shownProject.requestedPane = nil
    }
    .task {
      shownProject.session = session
      await session.openOnce()
      #if DEBUG
        if !debugShown {
          debugShown = true
          await debugShow()
        }
      #endif
    }
  }

  #if DEBUG
    /// `CODE_DEBUG_SHOW`: `issues`, `files`, or `file:<path in the project>`.
    private func debugShow() async {
      if let command = DebugLaunch.run, let source = session.source,
        let login = try? RemoteProjects.login(for: source, vault: session.vault)
      {
        await DebugLaunch.run(command, on: source, login: login)
      }
      guard let show = DebugLaunch.show, let source = session.source else { return }
      if show == "issues" { pane = .issues }
      if show == "files" { showsFiles = true }

      if show.hasPrefix("file:") {
        let path = source.directory + "/" + show.dropFirst(5)
        shownFile = (try? await session.fileClient().stat(path))?.map { ShownFile(entry: $0) }
      }
    }
  #endif

  /// The folders and files the device wouldn't let Code read: skipped, so the project opened without them.
  private var unreadableBanner: some View {
    let paths = session.unreadable.map { session.relativePath(of: $0) }
    return Banner(
      paths.count == 1
        ? String(localized: "Couldn’t read \(paths[0])") : String(localized: "Couldn’t read \(paths.count) items"),
      message: String(
        localized: "\(paths.joined(separator: ", ")) on \(session.source?.name ?? project.name) can’t be read by this login, so Code skipped it. Schemes in it aren’t listed."
      ),
      systemImage: "lock", hue: .orange, onDismiss: { hidesUnreadable = true }
    ) {}
  }

  @ViewBuilder private func content(_ controller: ActionController) -> some View {
    // The log and the issues scroll on under the tools, the window's ground fading behind them.
    Group {
      switch pane {
      case .log: LogView(controller: controller)
      case .issues:
        IssuesView(controller: controller, device: session.source?.name) { issue in
          Task {
            if let entry = await session.file(of: issue) { shownFile = ShownFile(entry: entry, issue: issue) }
          }
        }
      }
    }
    .padding(.horizontal, KitMetrics.gutter + 4)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .kitEdgeBar(.top) {
      VStack(alignment: .leading, spacing: 12) {
        if !session.unreadable.isEmpty, !hidesUnreadable { unreadableBanner }
        if idiom == .phone { SchemeTools(controller: controller, session: session) }
        // The project's presets kept in the vault, as on the Mac, wrapping.
        PresetBar(projectID: project.id, controller: controller, vault: session.vault)
        KitSegmented(
          selection: $pane,
          segments: [
            KitSegment("Log", value: .log),
            KitSegment("Issues", value: .issues, count: controller.issues.isEmpty ? nil : controller.issues.count),
          ]
        )
        .kitSegmentedStyle(idiom == .phone ? .wide : .automatic)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, KitMetrics.gutter + 4)
      .padding(.top, 8)
      .padding(.bottom, 12)
    }
  }
}

/// The project's name over what it is doing ("Testing: Compiling AtlasTests…", "Test failed: 2 errors"), the
/// action's state in the live icon, and the kit's success or failure effect as it ends.
struct ProjectTitle: View {
  let project: RemoteProject
  let session: ProjectSession
  /// iPad adds the device to a finished action's line ("on studio-mac").
  var showsDevice: Bool

  var body: some View {
    KitTitle(
      project.name, meta: meta, systemImage: "chevron.left.forwardslash.chevron.right", hue: .orange, status: status)
      .status(status)
  }

  private var status: WorkStatus {
    switch session.phase {
    case .loading: return .working
    case .failed: return .failed(nil)
    case .ready: break
    }
    guard let controller = session.controller else { return .idle }
    switch controller.state {
    case .idle: return controller.isScanning ? .working : .idle
    case .running: return .working(progress: controller.progress?.fraction)
    case .succeeded: return .done
    case .failed(_, _, let message): return .failed(message)
    case .stopped: return .paused()
    }
  }

  private var meta: [String] {
    switch session.phase {
    case .loading(let message): return [message]
    case .failed: return [String(localized: "Couldn’t open")]
    case .ready: break
    }
    guard let controller = session.controller else { return [] }
    let device = showsDevice ? controller.selectedDestination.map { String(localized: "on \($0.name)") } : nil
    switch controller.state {
    case .idle:
      if controller.isScanning { return [String(localized: "Reading the project…")] }
      return [controller.schemes.isEmpty ? String(localized: "No schemes") : String(localized: "Ready")]
    case .running(let kind):
      // "Building: Compiling Trip.swift", never "Building: Build" or "Building: Building Atlas".
      let detail = controller.progress?.message ?? controller.stepTitle ?? ""
      let title = kind.progressTitle
      if detail.isEmpty || detail == kind.title { return [title] }
      return [detail.hasPrefix(title) ? detail : "\(title): \(detail)"]
    case .succeeded(let kind, _):
      return [String(localized: "\(kind.title) succeeded")] + [device].compactMap { $0 }
    case .failed(let kind, _, let summary):
      // A test's summary says it already: "Test: 1 of 2 failed", not "Test failed: 1 of 2 failed".
      let line = summary.hasSuffix("failed")
        ? String(localized: "\(kind.title): \(summary)") : String(localized: "\(kind.title) failed: \(summary)")
      return [line] + [device].compactMap { $0 }
    case .stopped(let kind, _):
      return [String(localized: "\(kind.title) stopped")]
    }
  }
}

/// Build, Test and Clean, then Stop (red) while one runs: icons in one tool group, as the Mac's ▶ ■.
struct ActionTools: View {
  let controller: ActionController

  var body: some View {
    ToolGroup(iconOnly: true) {
      ForEach([ActionKind.build, .test, .clean], id: \.self) { kind in
        Button(kind.title, systemImage: kind.symbolName) { controller.perform(kind) }
          .disabled(!controller.canPerform(kind) || controller.selectedDestination == nil || controller.isRunning)
      }
      if controller.isRunning { StopButton(controller: controller) }
    }
  }
}

/// Stop, its square in red.
struct StopButton: View {
  let controller: ActionController

  var body: some View {
    Button {
      controller.stop()
    } label: {
      Label {
        Text("Stop")
      } icon: {
        Image(systemName: "stop.fill").foregroundStyle(Hue.red.fill)
      }
    }
  }
}

/// iPhone: Build, Test and Clean in the bottom bar, and Stop while one runs.
private struct PhoneActionBar: ViewModifier {
  let controller: ActionController?

  func body(content: Content) -> some View {
    if let controller {
      content.kitBottomBar(searchText: nil) {
        ForEach([ActionKind.build, .test, .clean], id: \.self) { kind in
          Button(kind.title, systemImage: kind.symbolName) { controller.perform(kind) }
            .disabled(!controller.canPerform(kind) || controller.selectedDestination == nil || controller.isRunning)
        }
        if controller.isRunning { StopButton(controller: controller).labelStyle(.iconOnly) }
      }
    } else {
      content
    }
  }
}

/// "Scheme › Device": two of the kit's menus in one tool group. The devices are the user's others that have the
/// project.
struct SchemeTools: View {
  let controller: ActionController
  let session: ProjectSession
  @State private var showsSchemes = false
  @State private var showsDevices = false
  /// The Mac whose login password Login Keychain asks for, having none saved.
  @State private var passwordTarget: SSHExecutor.Target?
  @State private var asksPassword = false
  @State private var password = ""

  var body: some View {
    ToolGroup {
      Button {
        showsSchemes = true
      } label: {
        Label(
          controller.selectedScheme?.name ?? (controller.isScanning ? String(localized: "Finding Schemes…") : String(localized: "No Scheme")),
          systemImage: controller.selectedScheme?.toolchain.symbolName ?? "square.dashed")
      }
      .disabled(controller.schemes.isEmpty)
      .kitMenu(isPresented: $showsSchemes) {
        ForEach(controller.schemes) { scheme in
          Button {
            controller.selectedSchemeID = scheme.id
          } label: {
            Label(
              scheme.name,
              systemImage: controller.selectedScheme?.id == scheme.id ? "checkmark" : scheme.toolchain.symbolName)
          }
        }
      }
      ToolSeparator()
      Button {
        showsDevices = true
      } label: {
        Label(
          controller.selectedDestination?.name ?? String(localized: "No Device"),
          systemImage: controller.selectedDestination?.symbolName ?? "questionmark.app.dashed")
      }
      .disabled(controller.destinations.isEmpty)
      .kitMenu(isPresented: $showsDevices) {
        KitMenuSection("Other Machines") {
          ForEach(controller.destinations) { destination in
            Button {
              controller.selectedDestinationID = destination.id
            } label: {
              Label(
                destination.detail.map { "\(destination.name) (\($0))" } ?? destination.name,
                systemImage: controller.selectedDestination?.id == destination.id ? "checkmark" : destination.symbolName)
            }
            .disabled(!destination.isAvailable)
          }
        }
        if let target = controller.remoteTarget(for: controller.selectedDestination),
          controller.selectedScheme?.toolchain == .xcode
        {
          KitMenuSection("Signing") {
            ForEach(RemoteSigning.allCases, id: \.self) { signing in
              Button {
                pick(signing, for: target)
              } label: {
                Label(
                  signing.title,
                  systemImage: (target.signing ?? .unsigned) == signing ? "checkmark" : signing.symbolName)
              }
            }
          }
        }
      }
    }
    .lineLimit(1)
    // Login Keychain's password: the Mac user's own, saved in the vault (iCloud Keychain) for the host, which Code
    // sends to unlock the login keychain before each signed build there.
    .kitPrompt(
      String(localized: "Login Keychain"), isPresented: $asksPassword, text: $password, message: passwordTarget?.name,
      systemImage: RemoteSigning.loginKeychain.symbolName, hue: .indigo,
      field: .secure(
        placeholder: String(localized: "Mac password"),
        help: passwordTarget.flatMap { $0.user.isEmpty ? nil : String(localized: "\($0.user) on \($0.name)") }),
      footnote:
        VaultICloud.isSupported
        ? String(
          localized:
            "An SSH session can’t use the login keychain until it’s unlocked. Code unlocks it with this password before each build, and keeps it in iCloud Keychain."
        )
        : String(
          localized:
            "An SSH session can’t use the login keychain until it’s unlocked. Code unlocks it with this password before each build, and keeps it encrypted on this device."
        ),
      confirm: String(localized: "Save")
    ) { password in
      guard let target = passwordTarget else { return }
      try RemoteProjects.setLoginPassword(password, for: target)
      session.setSigning(.loginKeychain, for: target)
    }
  }

  private func pick(_ signing: RemoteSigning, for target: SSHExecutor.Target) {
    switch signing {
    case .unsigned, .desktopSession:
      session.setSigning(signing, for: target)
    case .loginKeychain:
      if session.hasLoginPassword(for: target) {
        session.setSigning(signing, for: target)
      } else {
        passwordTarget = target
        password = ""
        asksPassword = true
      }
    }
  }
}

/// The action's output as the kit's run blocks, one per command it ran, following the end.
struct LogView: View {
  let controller: ActionController

  var body: some View {
    let runs = ActionRuns.runs(from: controller)
    if runs.isEmpty {
      EmptyState(
        systemImage: "terminal", title: "No Output",
        message: "Build, test or clean the project to see what it prints here.")
    } else {
      ScrollView {
        RunBlocks {
          ForEach(runs) { run in
            RunBlock(
              run.name, command: run.command, id: run.id, systemImage: run.systemImage, status: run.status,
              progress: run.progress, warnings: run.warnings, output: run.output,
              stop: run.status.isWorking
                ? { controller.runs.first { $0.id == run.runID }.map(controller.stop) } : nil)
          }
        }
        .padding(.bottom, KitMetrics.gutter)
      }
      .kitFollowsEnd()
    }
  }
}

/// A file a project pushes over itself, and the issue it was opened for.
struct ShownFile: Hashable {
  var entry: SFTPFileInfo
  var issue: BuildIssue?
}

/// The issues the last action found, in one card: the counts and the device in its header, each issue its
/// severity, message and file:line; a tap opens the file there at the issue's line.
struct IssuesView: View {
  let controller: ActionController
  let device: String?
  var open: (BuildIssue) -> Void = { _ in }

  var body: some View {
    let issues = controller.issues
    if issues.isEmpty {
      EmptyState(
        systemImage: "checkmark.circle", title: "No Issues",
        message: "Errors, warnings and failed tests from the last build or test show here.")
    } else {
      let errors = issues.filter { $0.severity == .error }.count
      let warnings = issues.filter { $0.severity == .warning }.count
      ScrollView {
        KitSection(
          "Issues",
          meta: [
            errors == 0 ? "" : String(localized: "\(errors) errors"),
            warnings == 0
              ? "" : String(localized: "\(warnings) warnings"),
            device.map { String(localized: "from \($0)") } ?? "",
          ],
          systemImage: errors > 0 ? "xmark.octagon" : "exclamationmark.triangle", hue: errors > 0 ? .red : .orange
        ) {
          ForEach(issues) { issue in
            if issue.url != nil {
              Button { open(issue) } label: { IssueRow(issue: issue, opens: true) }
                .buttonStyle(.plain)
            } else {
              IssueRow(issue: issue)
            }
          }
        }
        .padding(.bottom, KitMetrics.gutter)
      }
    }
  }
}

/// An issue: its severity on the kit's row tile, the whole message (it wraps), and its file:line.
struct IssueRow: View {
  let issue: BuildIssue
  /// A tap opens its file: a chevron says so, and the text isn't selectable.
  var opens = false

  var body: some View {
    if opens { row } else { row.textSelection(.enabled) }
  }

  private var row: some View {
    HStack(alignment: .top, spacing: 10) {
      RowTile(
        systemImage: issue.severity == .error ? "xmark.octagon" : "exclamationmark.triangle",
        hue: issue.severity == .error ? .red : .orange)
      VStack(alignment: .leading, spacing: 2) {
        Text(issue.message)
          .kitFont(.body)
          .fixedSize(horizontal: false, vertical: true)
        if let url = issue.url {
          Text(url.lastPathComponent + (issue.line.map { ":\($0)" } ?? ""))
            .kitFont(.monoSmall)
            .foregroundStyle(.kitSecondary)
        }
      }
      Spacer(minLength: 0)
      if opens {
        Image(systemName: "chevron.right")
          .kitFont(.caption)
          .foregroundStyle(.kitTertiary)
          .padding(.top, 4)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .contentShape(.rect)
    .accessibilityElement(children: .combine)
  }
}

/// The project's run presets kept in the vault (Code on a Mac saved them), as the Mac's cards, wrapping under the
/// project's header. A tap runs one on its machine: the project's own for "local", else the one it names. A Run on a
/// device (an iPhone at the Mac) is left to the Mac.
struct PresetBar: View {
  let projectID: String
  let controller: ActionController
  let vault: Vault

  /// The vault's presets for the project, with their record ids.
  private var presets: [(String, RunPreset)] {
    var presets = vault.presets(of: projectID).compactMap { record -> (String, RunPreset)? in
      guard let action = ActionKind(rawValue: record.action) else { return nil }
      return (
        record.id,
        RunPreset(
          name: record.name, action: action, from: record.from, project: record.project, scheme: record.scheme,
          target: record.target)
      )
    }
    #if DEBUG
      presets += DebugLaunch.presets(of: projectID)
    #endif
    return presets
  }

  var body: some View {
    let presets = presets
    if !presets.isEmpty {
      KitFlowLayout(spacing: 6) {
        ForEach(presets, id: \.0) { id, preset in
          let reason = reason(preset)
          let run = controller.run(tag: id)
          let isRunning = run != nil
          Button {
            controller.perform(preset: preset, tag: id)
          } label: {
            RunPresetCard(
              preset, inVault: true,
              status: run.map { .working(progress: $0.progress?.fraction) } ?? .idle,
              isAvailable: reason == nil)
          }
          .buttonStyle(KitRowButtonStyle(cornerRadius: 9))
          // While one runs the others wait (as the bar's actions do); the running one stays lit, and a tap starts it
          // over, as on the Mac.
          .disabled(reason != nil || (controller.isRunning && !isRunning))
          .kitHelp(preset.name, meta: reason ?? preset.parts, systemImage: RunPresetCard.symbol(preset.action))
        }
      }
    }
  }

  /// Why it can't run from here, if it can't.
  private func reason(_ preset: RunPreset) -> String? {
    if preset.action == .run, !["", RunDestination.localName, preset.from].contains(preset.target) {
      return "Runs on \(preset.target) from the Mac it’s connected to."
    }
    return controller.state(of: preset).reason
  }
}

/// Opens the project again once a system prompt that interrupted the first try is answered. The first connection on
/// the local network asks for Local Network access, and until the user answers, iOS fails the dial ("the host name
/// mac.local couldn't be found", "No route to host"): without this the screen says it couldn't open the project and
/// waits for Try Again, though Allow was just tapped. While a prompt shows, the scene is inactive, so a try that failed
/// with the scene interrupted runs once more when it's active again. A refused prompt fails the second try too, and
/// the error stays.
private struct RetryAfterPrompt: ViewModifier {
  let session: ProjectSession
  @Environment(\.scenePhase) private var scenePhase
  /// The scene left the front while the project was opening.
  @State private var interrupted = false

  func body(content: Content) -> some View {
    content
      .onChange(of: scenePhase) { _, phase in
        if phase != .active, case .loading = session.phase { interrupted = true }
        retryIfAnswered()
      }
      .onChange(of: session.phase) { _, phase in
        if phase == .ready { interrupted = false }
        retryIfAnswered()
      }
  }

  private func retryIfAnswered() {
    guard interrupted, scenePhase == .active, case .failed = session.phase else { return }
    interrupted = false
    Task { await session.open() }
  }
}
