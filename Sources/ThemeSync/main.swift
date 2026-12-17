import SwiftUI
import AppKit
import ServiceManagement
import os.log

final class ThemeWatcher: ObservableObject {
    @Published private(set) var lastRun: ScriptRunReport? = {
        guard !UserDefaults.standard.bool(forKey: DefaultsKeys.forgetReports),
              let data = UserDefaults.standard.data(forKey: DefaultsKeys.lastRun) else { return nil }
        return try? JSONDecoder().decode(ScriptRunReport.self, from: data)
    }()
    @Published private(set) var testStates: [Bool: ScriptTestState] = [:]
    @Published private(set) var isTesting = false

    private var observer: NSObjectProtocol?
    private let logger = Logger(subsystem: "com.likewinter.theme-sync", category: "ThemeWatcher")
    private let runner = ScriptRunner()
    private lazy var scheduler = ThemeScriptScheduler { [weak self] isDark, configuration in
        self?.executeScript(isDark: isDark, configuration: configuration)
    }

    var onModeChange: ((Bool) -> Void)?

    func start() {
        let isDark = isDarkMode()
        onModeChange?(isDark)
        scheduler.start(isDark: isDark)

        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.updateAndRunIfNeeded()
        }
    }

    deinit {
        if let observer = observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    private func updateAndRunIfNeeded() {
        let isDark = isDarkMode()
        onModeChange?(isDark)
        scheduler.themeDidChange(isDark: isDark)
    }

    func canRun(isDark: Bool) -> Bool {
        !isTesting && ScriptConfiguration(isDark: isDark).isConfigured
    }

    func setSaveHistory(_ save: Bool) {
        UserDefaults.standard.set(!save, forKey: DefaultsKeys.forgetReports)
        if save, let report = lastRun {
            saveReport(report)
        } else {
            UserDefaults.standard.removeObject(forKey: DefaultsKeys.lastRun)
        }
    }

    private func saveReport(_ report: ScriptRunReport) {
        if !UserDefaults.standard.bool(forKey: DefaultsKeys.forgetReports),
           let data = try? JSONEncoder().encode(report) {
            UserDefaults.standard.set(data, forKey: DefaultsKeys.lastRun)
        }
    }

    func clearHistory() {
        UserDefaults.standard.removeObject(forKey: DefaultsKeys.lastRun)
        lastRun = nil
        testStates = testStates.filter { _, state in
            if case .finished = state { return false }
            return true
        }
    }

    func runForMode(isDark: Bool) {
        guard canRun(isDark: isDark) else { return }
        isTesting = true
        testStates[isDark] = .queued
        scheduler.runManually(isDark: isDark) { [weak self] configuration in
            guard let self else { return }
            DispatchQueue.main.async { self.testStates[isDark] = .running }
            let report = self.runner.run(configuration: configuration, isDark: isDark)
            self.publish(report, isTest: true)
        }
    }

    private func isDarkMode() -> Bool {
        let appearance = NSApp.effectiveAppearance
        let match = appearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua
    }

    private func executeScript(isDark: Bool, configuration: ScriptConfiguration) {
        guard configuration.isConfigured else {
            logger.debug("No script path configured for \(isDark ? "dark" : "light") mode")
            return
        }

        logger.info("Running \(isDark ? "dark" : "light") mode script: \(configuration.path)")
        publish(runner.run(configuration: configuration, isDark: isDark), isTest: false)
    }

    private func publish(_ report: ScriptRunReport, isTest: Bool) {
        if report.succeeded {
            logger.info("Script completed: \(report.path)")
        } else {
            logger.error("Script did not succeed: \(report.summary)")
        }
        DispatchQueue.main.async {
            self.saveReport(report)
            self.lastRun = report
            if isTest {
                self.testStates[report.isDark] = .finished(report)
                self.isTesting = false
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    let watcher = ThemeWatcher()
    private let modeItem = NSMenuItem()
    private var lastRunItem: NSMenuItem?
    private var darkRunItem: NSMenuItem?
    private var lightRunItem: NSMenuItem?
    private var detailsPopover: NSPopover?

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        setupMenuBar()
        watcher.onModeChange = { [weak self] isDark in
            self?.updateIcon(isDark: isDark)
        }
        watcher.start()
        let defaults = UserDefaults.standard
        let isFirstLaunch = !defaults.bool(forKey: DefaultsKeys.hasLaunched)
        defaults.set(true, forKey: DefaultsKeys.hasLaunched)
        if isFirstLaunch && !ScriptConfiguration(isDark: true).isConfigured && !ScriptConfiguration(isDark: false).isConfigured {
            openSettings()
        }
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit ThemeSync", action: #selector(quitApp), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupMenuBar() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.title = UserDefaults.standard.bool(forKey: DefaultsKeys.showInitials) ? "TS" : ""
            button.imagePosition = .imageLeft
        }
        item.isVisible = true

        item.menu = makeMenu()
        statusItem = item
    }

    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(modeItem)
        let lastRun = NSMenuItem(title: "No script has run yet", action: #selector(showLastRun), keyEquivalent: "")
        lastRun.target = self
        menu.addItem(lastRun)
        lastRunItem = lastRun
        menu.addItem(.separator())
        let darkRun = NSMenuItem(title: "Run Dark Script", action: #selector(runDarkScript), keyEquivalent: "")
        let lightRun = NSMenuItem(title: "Run Light Script", action: #selector(runLightScript), keyEquivalent: "")
        darkRun.target = self
        lightRun.target = self
        menu.addItem(darkRun)
        menu.addItem(lightRun)
        darkRunItem = darkRun
        lightRunItem = lightRun
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(NSMenuItem(title: "Quit ThemeSync", action: #selector(quitApp), keyEquivalent: "q"))

        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        lastRunItem?.title = watcher.lastRun?.menuTitle ?? "No script has run yet"
    }

    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem === lastRunItem { return watcher.lastRun != nil }
        if menuItem === darkRunItem { return watcher.canRun(isDark: true) }
        if menuItem === lightRunItem { return watcher.canRun(isDark: false) }
        return true
    }

    @objc private func showLastRun() {
        guard let report = watcher.lastRun, let button = statusItem?.button else { return }
        detailsPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: RunDetailsView(report: report))
        popover.contentSize = NSSize(width: 460, height: 280)
        detailsPopover = popover
        // Let the menu finish closing before presenting the transient popover.
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func updateIcon(isDark: Bool) {
        modeItem.title = isDark ? "Dark Mode" : "Light Mode"
        let symbolName = isDark ? "moon.fill" : "sun.max.fill"
        statusItem?.button?.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "ThemeSync, " + modeItem.title)
    }

    @objc private func runDarkScript() {
        watcher.runForMode(isDark: true)
    }

    @objc private func runLightScript() {
        watcher.runForMode(isDark: false)
    }

    @objc private func openSettings() {
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(watcher: watcher) { [weak self] show in
            self?.statusItem?.button?.title = show ? "TS" : ""
        })
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 520),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.contentViewController = hosting
        window.title = "ThemeSync"
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = window
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}

private struct RunDetailsView: View {
    let report: ScriptRunReport

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("\(report.modeName) script · \(report.status)")
                .font(.headline)
            ScrollView {
                Text(report.details)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 220)
        }
        .padding(16)
        .frame(width: 460)
    }
}

#if !UI_TESTS
@main
struct MainApp {
    static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

#endif

struct SettingsView: View {
    @AppStorage(DefaultsKeys.showInitials) private var showInitials = false
    @AppStorage(DefaultsKeys.forgetReports) private var forgetReports = false
    @ObservedObject var watcher: ThemeWatcher
    @AppStorage(DefaultsKeys.darkPath) private var scriptPathDark: String = ""
    @AppStorage(DefaultsKeys.lightPath) private var scriptPathLight: String = ""
    @AppStorage(DefaultsKeys.darkArgs) private var scriptArgsDark: String = ""
    @AppStorage(DefaultsKeys.lightArgs) private var scriptArgsLight: String = ""
    let updateInitials: (Bool) -> Void
    @State private var loginEnabled = false
    @State private var loginError: String?
    @State private var loginNeedsApproval = false

    private let logger = Logger(subsystem: "com.likewinter.theme-sync", category: "Settings")

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Run a script automatically when your Mac switches to Dark or Light Mode.")
                .foregroundColor(.secondary)
            ScriptConfigurationView(watcher: watcher, isDark: true, path: $scriptPathDark, arguments: $scriptArgsDark)
            ScriptConfigurationView(watcher: watcher, isDark: false, path: $scriptPathLight, arguments: $scriptArgsLight)
            Text("Scripts receive THEME_MODE=dark or THEME_MODE=light.")
                .font(.caption)
                .foregroundColor(.secondary)
            Divider()
            Toggle("Launch at Login", isOn: Binding(
                get: { loginEnabled },
                set: updateLaunchAtLogin
            ))
            if let loginError {
                Label(loginError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if loginNeedsApproval {
                HStack(alignment: .firstTextBaseline) {
                    Text("Allow ThemeSync in System Settings to enable launch at login.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Button("Open System Settings") { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.link)
                }
            }
            Toggle("Show TS beside the menu bar icon", isOn: $showInitials)
                .onChange(of: showInitials, perform: updateInitials)
            HStack {
                Toggle("Keep last run and output between launches", isOn: Binding(
                    get: { !forgetReports },
                    set: watcher.setSaveHistory
                ))
                Spacer()
                Button("Clear History") { watcher.clearHistory() }
                    .disabled(watcher.lastRun == nil)
            }
        }
        .padding(20)
        .frame(width: 580)
        .onAppear(perform: refreshLoginStatus)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLoginStatus()
        }
    }

    private func refreshLoginStatus() {
        let status = SMAppService.mainApp.status
        loginEnabled = status == .enabled || status == .requiresApproval
        loginNeedsApproval = status == .requiresApproval
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        loginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            loginError = "Could not update launch at login: \(error.localizedDescription)"
            logger.error("Failed to update launch at login: \(error.localizedDescription)")
        }
        refreshLoginStatus()
    }
}

private struct ScriptConfigurationView: View {
    @ObservedObject var watcher: ThemeWatcher
    let isDark: Bool
    @Binding var path: String
    @Binding var arguments: String
    @State private var checked: ScriptConfiguration?
    @State private var problem: String?
    @State private var showingDetails = false

    private var mode: String { isDark ? "Dark" : "Light" }

    var body: some View {
        let config = ScriptConfiguration(path: path, arguments: arguments)
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("\(mode) Mode", systemImage: isDark ? "moon.fill" : "sun.max.fill")
                        .font(.headline)
                    Spacer()
                    Button { watcher.runForMode(isDark: isDark) } label: {
                        Label("Test", systemImage: "play.fill")
                    }
                    .disabled(watcher.isTesting || !config.isConfigured)
                    .help("Run the script without changing system appearance.")
                    .accessibilityLabel("Test \(mode) script")
                }
                HStack {
                    Text("Script").frame(width: 76, alignment: .leading)
                    TextField("Path to executable", text: $path)
                        .accessibilityLabel("\(mode) script path")
                    Button("Choose…") { path = pickScriptPath(current: path) }
                        .accessibilityLabel("Choose \(mode) script")
                }
                HStack {
                    Text("Arguments").frame(width: 76, alignment: .leading)
                    TextField("Optional", text: $arguments)
                        .accessibilityLabel("\(mode) script arguments")
                }
                feedback(config)
                    .font(.caption)
                    .padding(.leading, 84)
                    .frame(minHeight: 18)
            }
            .padding(6)
        }
        .task(id: config) {
            checked = nil
            guard config.isConfigured else { return }
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            let result = await Task.detached(priority: .utility) { config.problem }.value
            guard !Task.isCancelled else { return }
            problem = result
            checked = config
        }
    }

    @ViewBuilder
    private func feedback(_ config: ScriptConfiguration) -> some View {
        switch watcher.testStates[isDark] {
        case .queued:
            Label("Waiting for the current script…", systemImage: "clock")
        case .running:
            HStack {
                ProgressView().controlSize(.small)
                Text("Running \(mode) script…")
            }
        case .finished(let report) where report.path == path && report.arguments == arguments:
            HStack {
                Label(report.summary, systemImage: report.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundColor(report.succeeded ? .secondary : .red)
                    .fixedSize(horizontal: false, vertical: true)
                Button("View Details") { showingDetails = true }
                    .buttonStyle(.link)
                    .fixedSize()
                    .popover(isPresented: $showingDetails) { RunDetailsView(report: report) }
            }
        default:
            if !config.isConfigured {
                Text("Choose an executable script.").foregroundColor(.secondary)
            } else if checked != config {
                Text("Checking script…").foregroundColor(.secondary)
            } else if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundColor(.red)
            } else {
                Label("Ready", systemImage: "checkmark.circle").foregroundColor(.secondary)
            }
        }
    }

    private func pickScriptPath(current: String) -> String {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = "Choose Script"
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.shellScript, .executable]

        if !current.isEmpty {
            let url = URL(fileURLWithPath: current)
            panel.directoryURL = url.deletingLastPathComponent()
        }

        let response = panel.runModal()
        guard response == .OK, let url = panel.url else { return current }

        return url.path
    }
}
