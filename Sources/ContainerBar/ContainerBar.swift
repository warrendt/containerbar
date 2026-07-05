//===----------------------------------------------------------------------===//
// Copyright © 2025-2026 Apple Inc. and the container project authors.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//   https://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//===----------------------------------------------------------------------===//

import Foundation

#if canImport(AppKit)
import AppKit
import ServiceManagement

@MainActor
final class ContainerBarApp: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let commandRunner = ContainerCommandRunner()
    private let updateChecker = GitHubUpdateChecker()
    private let loginItemManager = LoginItemManager()
    private let settings = ContainerBarSettings()
    private var containers: [MenuContainer] = []
    private var statusMessage = "Loading…"
    private var activeCommandID: UUID?
    private var activeCommandTitle: String?
    private var commandProgressLines: [String] = []
    private var currentCommandLog = ""
    private var lastCommandTitle: String?
    private var lastCommandLog: String?
    private var refreshTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        installMainMenu()
        statusItem.button?.title = "▣"
        statusItem.button?.toolTip = "ContainerBar"
        rebuildMenu()
        refresh()
        checkForUpdatesAtLaunch()
        refreshTimer = Timer.scheduledTimer(
            timeInterval: 10,
            target: self,
            selector: #selector(refreshFromTimer),
            userInfo: nil,
            repeats: true
        )
    }

    @objc private func refreshFromTimer() {
        guard activeCommandID == nil else {
            return
        }
        refresh()
    }

    @objc private func refreshMenuItem() {
        refresh()
    }

    @objc private func startSystem() {
        runCommand(["system", "start"], successMessage: "Container services started")
    }

    @objc private func stopSystem() {
        runCommand(["system", "stop"], successMessage: "Container services stopped")
    }

    @objc private func loginDockerHub() {
        let alert = NSAlert()
        alert.messageText = "Log In to Docker Hub"
        alert.informativeText = "Enter your Docker Hub username and password or access token. The token is sent to container registry login via stdin and is not stored in the GUI log."
        alert.addButton(withTitle: "Log In")
        alert.addButton(withTitle: "Cancel")

        let stack = NSStackView(frame: NSRect(x: 0, y: 0, width: 360, height: 58))
        stack.orientation = .vertical
        stack.spacing = 8

        let username = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        username.placeholderString = "Docker Hub username"
        stack.addArrangedSubview(username)

        let password = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        password.placeholderString = "Password or access token"
        stack.addArrangedSubview(password)

        alert.accessoryView = stack

        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = username
        alert.window.makeFirstResponder(username)
        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        let user = username.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = password.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !user.isEmpty else {
            showMessage("Docker Hub username is required")
            return
        }
        guard !token.isEmpty else {
            showMessage("Docker Hub password or access token is required")
            return
        }

        runCommand(
            ["registry", "login", "--username", user, "--password-stdin", "docker.io"],
            standardInput: token,
            successMessage: "Docker Hub login succeeded"
        )
    }

    @objc private func runNewContainer() {
        let alert = NSAlert()
        alert.messageText = "Run Container"
        alert.informativeText = "Enter an OCI image or repository URL to run detached."
        alert.addButton(withTitle: "Run")
        alert.addButton(withTitle: "Cancel")

        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        input.placeholderString = "ghcr.io/example/image:latest"
        alert.accessoryView = input

        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = input
        alert.window.makeFirstResponder(input)
        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        let image = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !image.isEmpty else {
            showMessage("Image or repo URL is required")
            return
        }

        runCommand(["run", "--detach", image], successMessage: "Started \(image)")
    }

    @objc private func startContainer(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else {
            return
        }
        runCommand(["start", id], successMessage: "Started \(id)")
    }

    @objc private func stopContainer(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else {
            return
        }
        runCommand(["stop", id], successMessage: "Stopped \(id)")
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    @objc private func showAbout() {
        let alert = NSAlert()
        alert.icon = NSApp.applicationIconImage
        alert.messageText = "ContainerBar"
        alert.informativeText = """
        Written by Warren.

        Version \(Self.appVersion) (\(Self.appBuild))

        A macOS menu bar app for running and managing containers with the container CLI.
        """
        alert.addButton(withTitle: "Check for Updates")
        alert.addButton(withTitle: "Settings")
        alert.addButton(withTitle: "Close")

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            checkForUpdates()
        } else if response == .alertSecondButtonReturn {
            showSettings()
        }
    }

    @objc private func showSettings() {
        let alert = NSAlert()
        alert.messageText = "ContainerBar Settings"
        alert.informativeText = "Configure app startup behavior."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")

        let stack = NSStackView(frame: NSRect(x: 0, y: 0, width: 380, height: 64))
        stack.orientation = .vertical
        stack.spacing = 8

        let launchAtLogin = NSButton(checkboxWithTitle: "Run ContainerBar at startup", target: nil, action: nil)
        launchAtLogin.state = loginItemManager.isEnabled ? .on : .off
        stack.addArrangedSubview(launchAtLogin)

        let autoCheck = NSButton(checkboxWithTitle: "Check for updates when ContainerBar starts", target: nil, action: nil)
        autoCheck.state = settings.checkForUpdatesAtLaunch ? .on : .off
        stack.addArrangedSubview(autoCheck)

        alert.accessoryView = stack
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }

        do {
            try loginItemManager.setEnabled(launchAtLogin.state == .on)
        } catch {
            presentError(title: "Startup Setting Failed", message: loginItemManager.display(error))
            return
        }

        settings.checkForUpdatesAtLaunch = autoCheck.state == .on
        showMessage("Settings saved")
    }

    @objc private func checkForUpdates() {
        statusMessage = "Checking for updates…"
        rebuildMenu()

        Task {
            do {
                let release = try await updateChecker.latestRelease()
                await MainActor.run {
                    presentUpdateResult(release)
                }
            } catch {
                await MainActor.run {
                    if case UpdateCheckError.noReleases = error {
                        presentNoReleases()
                    } else {
                        showMessage("Update check failed")
                        presentError(title: "Update Check Failed", message: updateChecker.display(error))
                    }
                }
            }
        }
    }

    @objc private func openReleasePage() {
        guard let url = settings.lastReleaseURL else {
            checkForUpdates()
            return
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func showLastCommandLog() {
        guard let log = lastCommandLog else {
            showMessage("No command log available")
            return
        }

        let alert = NSAlert()
        alert.messageText = lastCommandTitle ?? "Last Command Log"
        alert.informativeText = "Command output and errors from the most recent menu-bar action."
        alert.addButton(withTitle: "Close")

        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = false

        let textView = NSTextView(frame: scrollView.bounds)
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        textView.string = log
        scrollView.documentView = textView
        alert.accessoryView = scrollView

        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func copyLastCommandLog() {
        guard let log = lastCommandLog else {
            showMessage("No command log available")
            return
        }

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(log, forType: .string)
        showMessage("Copied last command log")
    }

    private func checkForUpdatesAtLaunch() {
        guard settings.checkForUpdatesAtLaunch else {
            return
        }

        Task {
            do {
                let release = try await updateChecker.latestRelease()
                await MainActor.run {
                    if updateChecker.isNewer(latestTag: release.tagName, currentVersion: Self.appVersion) {
                        presentUpdateResult(release)
                    }
                }
            } catch {
                await MainActor.run {
                    if case UpdateCheckError.noReleases = error {
                        statusMessage = "No ContainerBar releases yet"
                        rebuildMenu()
                    } else {
                        statusMessage = "Update check failed"
                        rebuildMenu()
                    }
                }
            }
        }
    }

    private func presentNoReleases() {
        statusMessage = "No ContainerBar releases yet"
        rebuildMenu()

        let alert = NSAlert()
        alert.messageText = "No ContainerBar releases yet"
        alert.informativeText = "ContainerBar checks warrendt/containerbar GitHub Releases for updates, but there is no published latest release yet."
        alert.addButton(withTitle: "Open Releases")
        alert.addButton(withTitle: "Close")

        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(updateChecker.releasesPageURL)
        }
    }

    private func presentUpdateResult(_ release: GitHubRelease) {
        settings.lastReleaseURL = release.htmlURL
        let isNewer = updateChecker.isNewer(latestTag: release.tagName, currentVersion: Self.appVersion)
        statusMessage = isNewer ? "Update available: \(release.tagName)" : "ContainerBar is up to date"
        rebuildMenu()

        let alert = NSAlert()
        alert.messageText = isNewer ? "ContainerBar \(release.tagName) is available" : "ContainerBar is up to date"
        alert.informativeText = """
        Current version: \(Self.appVersion)
        Latest GitHub release: \(release.tagName)

        \(release.name ?? "Open the GitHub release to download or install the update.")
        """
        alert.addButton(withTitle: isNewer ? "Open Release" : "View Release")
        alert.addButton(withTitle: "Close")

        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(release.htmlURL)
        }
    }

    private func presentError(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    private func refresh(preservingStatus preservedStatus: String? = nil) {
        guard activeCommandID == nil else {
            rebuildMenu()
            return
        }

        statusMessage = preservedStatus ?? "Refreshing…"
        rebuildMenu()

        Task {
            do {
                let statusResult = try await commandRunner.run(["system", "status", "--format", "json"])
                let systemStatus = SystemStatus(json: statusResult.stdout).status
                let listResult = try await commandRunner.run(["list", "--all", "--format", "json"])
                let decoded = try JSONDecoder().decode([MenuContainer].self, from: Data(listResult.stdout.utf8))

                await MainActor.run {
                    containers = decoded.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
                    statusMessage = preservedStatus ?? "System: \(systemStatus)"
                    updateStatusTitle()
                    rebuildMenu()
                }
            } catch {
                await MainActor.run {
                    containers = []
                    statusMessage = preservedStatus ?? "System: not running"
                    updateStatusTitle()
                    rebuildMenu(error: commandRunner.display(error))
                }
            }
        }
    }

    private func runCommand(_ arguments: [String], standardInput: String? = nil, successMessage: String) {
        let commandID = UUID()
        let commandTitle = commandStatusTitle(for: arguments)
        let commandLine = commandDisplay(arguments)
        activeCommandID = commandID
        activeCommandTitle = commandTitle
        commandProgressLines = []
        currentCommandLog = "Command: \(commandLine)\n\n"
        lastCommandTitle = commandTitle
        lastCommandLog = currentCommandLog
        statusMessage = "\(commandTitle)…"
        rebuildMenu()

        Task {
            do {
                let result = try await commandRunner.run(arguments, standardInput: standardInput) { [commandID, commandTitle] line in
                    Task { @MainActor in
                        self.updateCommandProgress(line, commandID: commandID, commandTitle: commandTitle)
                    }
                }
                await MainActor.run {
                    let message = "Finished: \(successMessage)"
                    if finishCommand(
                        commandID: commandID,
                        message: message,
                        finalLog: commandLog(
                            commandLine: commandLine,
                            status: "Succeeded",
                            result: result
                        )
                    ) {
                        refresh(preservingStatus: message)
                    }
                }
            } catch {
                await MainActor.run {
                    let message = commandRunner.display(error)
                    if finishCommand(
                        commandID: commandID,
                        message: message,
                        finalLog: commandLog(
                            commandLine: commandLine,
                            status: "Failed",
                            error: error
                        )
                    ) {
                        refresh(preservingStatus: message)
                    }
                }
            }
        }
    }

    private func updateStatusTitle() {
        let runningCount = containers.filter { $0.isRunning }.count
        statusItem.button?.title = runningCount > 0 ? "▣ \(runningCount)" : "▣"
    }

    private func rebuildMenu(error: String? = nil) {
        let menu = NSMenu()
        statusItem.button?.toolTip = statusMessage

        let title = NSMenuItem(title: "ContainerBar", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)

        let status = NSMenuItem(title: statusMessage, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        if let error {
            let errorItem = NSMenuItem(title: error, action: nil, keyEquivalent: "")
            errorItem.isEnabled = false
            menu.addItem(errorItem)
        }

        if activeCommandTitle != nil {
            for line in commandProgressLines.suffix(4) {
                let progress = NSMenuItem(title: "  \(line)", action: nil, keyEquivalent: "")
                progress.isEnabled = false
                menu.addItem(progress)
            }
        }

        menu.addItem(.separator())
        menu.addItem(sectionItem(title: "Auth", submenu: authMenu()))
        menu.addItem(sectionItem(title: "Logs", submenu: logsMenu()))
        menu.addItem(sectionItem(title: "Run", submenu: runMenu()))
        menu.addItem(sectionItem(title: "About", submenu: aboutMenu()))

        menu.addItem(.separator())
        menu.addItem(actionItem(title: "Quit", action: #selector(quit), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    private func authMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(actionItem(title: "Log In to Docker Hub…", action: #selector(loginDockerHub)))
        return menu
    }

    private func logsMenu() -> NSMenu {
        let menu = NSMenu()
        let showLog = actionItem(title: "Show Last Command Log…", action: #selector(showLastCommandLog))
        showLog.isEnabled = lastCommandLog != nil
        menu.addItem(showLog)

        let copyLog = actionItem(title: "Copy Last Command Log", action: #selector(copyLastCommandLog))
        copyLog.isEnabled = lastCommandLog != nil
        menu.addItem(copyLog)
        return menu
    }

    private func runMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(actionItem(title: "Run Image/Repo URL…", action: #selector(runNewContainer)))
        menu.addItem(actionItem(title: "Refresh", action: #selector(refreshMenuItem), keyEquivalent: "r"))
        menu.addItem(.separator())
        menu.addItem(actionItem(title: "Start Services", action: #selector(startSystem)))
        menu.addItem(actionItem(title: "Stop Services", action: #selector(stopSystem)))
        menu.addItem(.separator())

        if containers.isEmpty {
            let empty = NSMenuItem(title: "No containers", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for container in containers {
                menu.addItem(menuItem(for: container))
            }
        }

        return menu
    }

    private func aboutMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(actionItem(title: "About ContainerBar…", action: #selector(showAbout)))
        menu.addItem(actionItem(title: "Settings…", action: #selector(showSettings)))
        menu.addItem(.separator())
        menu.addItem(actionItem(title: "Check for Updates…", action: #selector(checkForUpdates)))
        let openRelease = actionItem(title: "Open Latest Release", action: #selector(openReleasePage))
        openRelease.isEnabled = settings.lastReleaseURL != nil
        menu.addItem(openRelease)
        return menu
    }

    private func sectionItem(title: String, submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    private func menuItem(for container: MenuContainer) -> NSMenuItem {
        let item = NSMenuItem(title: container.title, action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        let image = NSMenuItem(title: container.imageReference, action: nil, keyEquivalent: "")
        image.isEnabled = false
        submenu.addItem(image)

        let state = NSMenuItem(title: "Status: \(container.status.state)", action: nil, keyEquivalent: "")
        state.isEnabled = false
        submenu.addItem(state)
        submenu.addItem(.separator())

        let start = actionItem(title: "Start", action: #selector(startContainer(_:)))
        start.representedObject = container.id
        start.isEnabled = !container.isRunning
        submenu.addItem(start)

        let stop = actionItem(title: "Stop", action: #selector(stopContainer(_:)))
        stop.representedObject = container.id
        stop.isEnabled = container.isRunning
        submenu.addItem(stop)

        item.submenu = submenu
        return item
    }

    private func actionItem(title: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    private func showMessage(_ message: String) {
        statusMessage = message
        rebuildMenu()
    }

    private func updateCommandProgress(_ line: String, commandID: UUID, commandTitle: String) {
        guard activeCommandID == commandID else {
            return
        }

        let summary = Self.truncated(line, maxLength: 96)
        currentCommandLog += "\(line)\n"
        lastCommandLog = currentCommandLog
        commandProgressLines.append(summary)
        commandProgressLines = Array(commandProgressLines.suffix(6))
        statusMessage = "\(commandTitle): \(summary)"
        rebuildMenu()
    }

    private func finishCommand(commandID: UUID, message: String, finalLog: String) -> Bool {
        guard activeCommandID == commandID else {
            return false
        }

        activeCommandID = nil
        activeCommandTitle = nil
        commandProgressLines = []
        currentCommandLog = ""
        lastCommandLog = finalLog
        showMessage(message)
        return true
    }

    private func commandStatusTitle(for arguments: [String]) -> String {
        if arguments.starts(with: ["run", "--detach"]), arguments.count >= 3 {
            return "Running \(arguments[2])"
        }
        if arguments.starts(with: ["start"]), let id = arguments.dropFirst().first {
            return "Starting \(id)"
        }
        if arguments.starts(with: ["stop"]), let id = arguments.dropFirst().first {
            return "Stopping \(id)"
        }
        if arguments == ["system", "start"] {
            return "Starting services"
        }
        if arguments == ["system", "stop"] {
            return "Stopping services"
        }
        if arguments.starts(with: ["registry", "login"]) {
            return "Logging in to Docker Hub"
        }
        return "Running \(arguments.joined(separator: " "))"
    }

    private func commandDisplay(_ arguments: [String]) -> String {
        (["container"] + arguments).map(Self.shellQuoted).joined(separator: " ")
    }

    private func commandLog(
        commandLine: String,
        status: String,
        result: CommandResult? = nil,
        error: Error? = nil
    ) -> String {
        var sections = [
            "Command: \(commandLine)",
            "Status: \(status)",
        ]

        if let result {
            if !result.stdout.isEmpty {
                sections.append("stdout:\n\(result.stdout)")
            }
            if !result.stderr.isEmpty {
                sections.append("stderr:\n\(result.stderr)")
            }
        }

        if let error {
            sections.append("error:\n\(commandRunner.display(error))")
            if let commandError = error as? CommandError {
                if !commandError.stdout.isEmpty {
                    sections.append("stdout:\n\(commandError.stdout)")
                }
                if !commandError.stderr.isEmpty {
                    sections.append("stderr:\n\(commandError.stderr)")
                }
            } else if !currentCommandLog.isEmpty {
                sections.append("output:\n\(currentCommandLog)")
            }
        }

        return sections.joined(separator: "\n\n")
    }

    private static func truncated(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else {
            return text
        }
        return "\(text.prefix(maxLength - 1))…"
    }

    private static func shellQuoted(_ value: String) -> String {
        guard !value.isEmpty, value.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            return "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
        }
        return value
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(actionItem(title: "Quit ContainerBar", action: #selector(quit), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(responderItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(responderItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(responderItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(.separator())
        editMenu.addItem(responderItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func responderItem(title: String, action: Selector, keyEquivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = nil
        return item
    }

    private static var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    private static var appBuild: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
    }
}

@main
@MainActor
enum ContainerBarMain {
    private static let appDelegate = ContainerBarApp()

    static func main() {
        let app = NSApplication.shared
        app.delegate = appDelegate
        app.run()
    }
}
#else
@main
enum ContainerBarUnavailable {
    static func main() {
        FileHandle.standardError.write(Data("containerbar requires macOS with AppKit.\n".utf8))
    }
}
#endif

private struct MenuContainer: Decodable {
    let id: String
    let configuration: Configuration
    let status: Status

    var isRunning: Bool {
        status.state == "running"
    }

    var imageReference: String {
        configuration.image.reference
    }

    var title: String {
        "\(isRunning ? "●" : "○") \(id)"
    }

    struct Configuration: Decodable {
        let image: Image
    }

    struct Image: Decodable {
        let reference: String
    }

    struct Status: Decodable {
        let state: String
    }
}

private struct SystemStatus: Decodable {
    let status: String

    init(json: String) {
        guard
            let data = json.data(using: .utf8),
            let decoded = try? JSONDecoder().decode(SystemStatus.self, from: data)
        else {
            status = "unknown"
            return
        }
        status = decoded.status
    }
}

private final class ContainerBarSettings {
    private enum Key {
        static let checkForUpdatesAtLaunch = "checkForUpdatesAtLaunch"
        static let lastReleaseURL = "lastReleaseURL"
    }

    private let defaults = UserDefaults.standard

    var checkForUpdatesAtLaunch: Bool {
        get {
            defaults.bool(forKey: Key.checkForUpdatesAtLaunch)
        }
        set {
            defaults.set(newValue, forKey: Key.checkForUpdatesAtLaunch)
        }
    }

    var lastReleaseURL: URL? {
        get {
            defaults.url(forKey: Key.lastReleaseURL)
        }
        set {
            defaults.set(newValue, forKey: Key.lastReleaseURL)
        }
    }
}

private struct LoginItemManager {
    var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
        } else if SMAppService.mainApp.status == .enabled {
            try SMAppService.mainApp.unregister()
        }
    }

    func display(_ error: Error) -> String {
        let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        return message.isEmpty ? "Unable to update startup setting" : message
    }
}

private struct GitHubRelease: Decodable, Sendable {
    let tagName: String
    let name: String?
    let htmlURL: URL

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case htmlURL = "html_url"
    }
}

private enum UpdateCheckError: LocalizedError {
    case invalidURL
    case unexpectedResponse
    case noReleases
    case githubStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "The configured GitHub repository is not valid."
        case .unexpectedResponse:
            return "GitHub returned an unexpected response."
        case .noReleases:
            return "No GitHub releases have been published for warrendt/containerbar yet."
        case let .githubStatus(status):
            return "GitHub update check failed with HTTP \(status)."
        }
    }
}

private struct GitHubUpdateChecker: Sendable {
    private static let owner = "warrendt"
    private static let repository = "containerbar"

    var releasesPageURL: URL {
        URL(string: "https://github.com/\(Self.owner)/\(Self.repository)/releases")!
    }

    func latestRelease() async throws -> GitHubRelease {
        guard let url = URL(string: "https://api.github.com/repos/\(Self.owner)/\(Self.repository)/releases/latest") else {
            throw UpdateCheckError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ContainerBar", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw UpdateCheckError.unexpectedResponse
        }
        if httpResponse.statusCode == 404 {
            throw UpdateCheckError.noReleases
        }
        guard (200..<300).contains(httpResponse.statusCode) else {
            throw UpdateCheckError.githubStatus(httpResponse.statusCode)
        }

        return try JSONDecoder().decode(GitHubRelease.self, from: data)
    }

    func isNewer(latestTag: String, currentVersion: String) -> Bool {
        compareVersions(latestTag, currentVersion) == .orderedDescending
    }

    func display(_ error: Error) -> String {
        let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        return message.isEmpty ? "Update check failed" : message
    }

    private func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = versionComponents(lhs)
        let right = versionComponents(rhs)
        let count = max(left.count, right.count)
        for index in 0..<count {
            let l = index < left.count ? left[index] : 0
            let r = index < right.count ? right[index] : 0
            if l > r {
                return .orderedDescending
            }
            if l < r {
                return .orderedAscending
            }
        }
        return .orderedSame
    }

    private func versionComponents(_ version: String) -> [Int] {
        let trimmed = version.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
        let allowed = CharacterSet.decimalDigits.inverted
        return trimmed
            .components(separatedBy: allowed)
            .compactMap { $0.isEmpty ? nil : Int($0) }
    }
}

private struct CommandResult {
    let stdout: String
    let stderr: String
}

private typealias CommandProgressHandler = @Sendable (String) -> Void

private enum CommandError: LocalizedError {
    case failed(arguments: [String], status: Int32, stdout: String, stderr: String)

    var stdout: String {
        switch self {
        case let .failed(_, _, stdout, _):
            return stdout
        }
    }

    var stderr: String {
        switch self {
        case let .failed(_, _, _, stderr):
            return stderr
        }
    }

    var errorDescription: String? {
        switch self {
        case let .failed(arguments, status, stdout, stderr):
            let message = stderr.isEmpty ? stdout : stderr
            return "\(arguments.joined(separator: " ")) failed (\(status)): \(message)"
        }
    }
}

private struct ContainerCommandRunner {
    func run(
        _ arguments: [String],
        standardInput: String? = nil,
        onProgress: CommandProgressHandler? = nil
    ) async throws -> CommandResult {
        try await Task.detached {
            let process = Process()
            let stdout = Pipe()
            let stderr = Pipe()
            let stdin = standardInput.map { input in
                let pipe = Pipe()
                pipe.fileHandleForWriting.write(Data(input.utf8))
                pipe.fileHandleForWriting.closeFile()
                return pipe
            }
            let command = Self.command(arguments)

            process.executableURL = command.executable
            process.arguments = command.arguments
            process.standardOutput = stdout
            process.standardError = stderr
            if let stdin {
                process.standardInput = stdin
            }

            try process.run()
            async let stdoutText = Self.readOutput(from: stdout.fileHandleForReading, onProgress: onProgress)
            async let stderrText = Self.readOutput(from: stderr.fileHandleForReading, onProgress: onProgress)
            process.waitUntilExit()

            let result = CommandResult(
                stdout: try await stdoutText.trimmingCharacters(in: .whitespacesAndNewlines),
                stderr: try await stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
            )

            guard process.terminationStatus == 0 else {
                throw CommandError.failed(
                    arguments: arguments,
                    status: process.terminationStatus,
                    stdout: result.stdout,
                    stderr: result.stderr
                )
            }
            return result
        }.value
    }

    func display(_ error: Error) -> String {
        let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
        return message.isEmpty ? "Command failed" : message
    }

    private static func command(_ arguments: [String]) -> (executable: URL, arguments: [String]) {
        if let override = ProcessInfo.processInfo.environment["CONTAINER_CLI_PATH"],
            FileManager.default.isExecutableFile(atPath: override)
        {
            return (URL(fileURLWithPath: override), arguments)
        }

        let executableDirectory = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        let sibling = executableDirectory.appendingPathComponent("container").path
        if FileManager.default.isExecutableFile(atPath: sibling) {
            return (URL(fileURLWithPath: sibling), arguments)
        }

        for path in ["/usr/local/bin/container", "/opt/homebrew/bin/container"] {
            if FileManager.default.isExecutableFile(atPath: path) {
                return (URL(fileURLWithPath: path), arguments)
            }
        }

        return (URL(fileURLWithPath: "/usr/bin/env"), ["container"] + arguments)
    }

    private static func readOutput(
        from fileHandle: FileHandle,
        onProgress: CommandProgressHandler?
    ) async throws -> String {
        var output = Data()
        var fragment = Data()

        for try await byte in fileHandle.bytes {
            output.append(byte)
            if byte == 10 || byte == 13 {
                emitProgress(fragment, onProgress: onProgress)
                fragment.removeAll(keepingCapacity: true)
            } else {
                fragment.append(byte)
            }
        }

        emitProgress(fragment, onProgress: onProgress)
        return String(data: output, encoding: .utf8) ?? ""
    }

    private static func emitProgress(_ data: Data, onProgress: CommandProgressHandler?) {
        guard let message = progressMessage(from: data) else {
            return
        }
        onProgress?(message)
    }

    private static func progressMessage(from data: Data) -> String? {
        let text = String(data: data, encoding: .utf8) ?? ""
        let withoutANSI = text.replacingOccurrences(
            of: "\u{001B}\\[[0-9;?]*[ -/]*[@-~]",
            with: "",
            options: .regularExpression
        )
        let printableScalars = withoutANSI.unicodeScalars.filter { scalar in
            scalar.value == 9 || scalar.value >= 32
        }
        let printable = String(String.UnicodeScalarView(printableScalars))
        let trimmed = printable.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
