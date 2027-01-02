# Privacy and Security

What runs when you open a folder, how Code signs in to your Macs, and everything Code can contact over the network,
and when.

## Trusting a folder

A project's own files can contain code that an editor would run: a language server's build settings, a formatter
installed in the project, or the build itself. Opening a folder never asks you about it:

- **A clone from GitHub, GitLab or Bitbucket** is trusted. Code looks at the address of the repository's `origin`
  (`github.com`, `gitlab.com` or `bitbucket.org`, over HTTPS or SSH). Its language servers and formatters work at once.
- **Any other folder** opens with Code's own tools. The first time you build, test or run it, Code asks **Trust
  “*folder*”?** **Trust and Continue** starts what you chose, and the folder's language servers and formatters. Code asks
  once for a folder. To turn them on without building, click **Trust Folder…** in the status bar.

Code can't tell whether a repository is safe: anyone can publish on those sites, and a clone from them can run its own
code as soon as you open it. Before you open code from someone you don't trust, read it on the site.

Until a folder is trusted:

- Only Code's built-in language server runs. It runs inside Code and contacts nothing.
- Formatters come only from your PATH, never from inside the project, and a formatter whose config is code (a
  JavaScript Prettier config, Prettier plugins, a `prettier` key in `package.json`, or `mix format`) doesn't run.
- Code doesn't ask Xcode about the project, and no packages are resolved. Code still finds Xcode schemes from the
  project's scheme files.
- On the Mac, Swift reads `Package.swift` to find the package's targets. Swift runs it in a sandbox, where it can't
  change files or use the network. On Linux and Windows there is no such sandbox, so it isn't read.

A folder inside a trusted folder is trusted too. The folders you trust are kept in Code's item in this Mac's
keychain. They aren't synced to your other devices.

Trusting a folder doesn't make Build, Test or Run automatic: those still run only when you choose them, and they run
the project's own commands.

Code on the Mac isn't sandboxed, because it runs build tools, language servers, formatters, simulators, devices and
LLDB for you. Trust only folders whose authors you trust.

## Signing in to your Macs from iPhone and iPad

- Code signs in with this device's own SSH key, kept in its Secure Enclave. A Mac lets it in only after you turn on
  **Can Sign In** for this device on that Mac (Code's or the Vault app's **Remote** settings).
- Before the first connection to a Mac whose key your vault doesn't know, Code asks **Trust this server's key?** and
  sends nothing until you answer. If a Mac's key changes, Code refuses to connect without asking.
- If this device's key requires it, Face ID or Touch ID asks before Code signs in.
- **Login Keychain** signing keeps your Mac password in iCloud Keychain and sends it to that Mac only, to unlock the
  login keychain before each signed build. It's never written to the build log. **Don’t Sign** and
  **Desktop Session** need no password.

## What Code sends over the network

Code contacts no server on its own. Here's everything it can contact, and when.

### When you open a folder

- **A folder that isn't trusted**: nothing. Reading and editing files, the built-in language server and the scanner stay on
  your Mac.
- **A trusted folder**, which every clone from GitHub, GitLab or Bitbucket is: listing an Xcode project's schemes fetches nothing. Code reads them from the project's files,
  or asks Xcode only when every package the project pins is already checked out on this Mac. When you pick an Xcode
  scheme, Xcode reads its build settings for the Swift language server, and that fetches every Swift package the
  project names, as Xcode does. Language servers may download toolchains or dependencies, depending on the server.

### Only when you choose it

- **Run**, **Build**, **Test**, **Clean**, **Install** and **Export**: the project's own commands, which may fetch
  dependencies.
- **Other Machines** and **Containers** destinations, and **Build From**: building, testing or running there signs
  in to that machine over SSH, or starts a container, which may download its image first. Picking a machine under
  **Build From**, or its **Refresh**, asks that machine what it can build; the machines listed under
  **Find on Another Machine** aren't contacted until you pick one.
- **Install** in Settings ▸ Languages or Settings ▸ Formatting: runs the shown command (Homebrew, npm, gem and so on),
  which downloads the tool from its source.
- **Export…** and **Upload to App Store**: send the app to Apple for notarization or to App Store Connect.
  **Check with Apple** in Notarization Settings asks Apple's notary service.
- **The preview** of an app running on another machine: Code connects to v57's Remote on that machine to show the
  app's window.
- **Check for Updates…**: asks GitHub for Code's latest release, which shows GitHub your IP address. **Check for
  Updates Automatically** is off at first; when you turn it on, Code asks once a day.
- On iPhone and iPad, opening a project, building and reading files: an SSH connection to your own Mac, directly or
  through your Hub.

### While iCloud is on

Your vault's records (projects, devices and hosts) sync through your own iCloud account, as in every v57 app. Turn
**Use iCloud** off in **Settings ▸ Privacy** (on iPhone and iPad, the hand button) to keep them on this device.
