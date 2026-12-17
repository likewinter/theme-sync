import AppKit
import SwiftUI

// A standalone test executable has its own preferences domain. Never start the
// theme observer or register a login item while exercising the native views.
@main
struct SettingsTests {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let defaults = UserDefaults.standard
        let keys = [DefaultsKeys.darkPath, DefaultsKeys.darkArgs, DefaultsKeys.lightPath,
                    DefaultsKeys.lightArgs, DefaultsKeys.lastRun, DefaultsKeys.forgetReports]
        func reset() { keys.forEach { defaults.removeObject(forKey: $0) } }
        reset()
        defer { reset() }
        let delegate = AppDelegate()
        let watcher = delegate.watcher
        let menu = delegate.makeMenu()
        let dark = menu.item(withTitle: "Run Dark Script")!
        let light = menu.item(withTitle: "Run Light Script")!
        let hosting = NSHostingController(rootView: SettingsView(watcher: watcher) { _ in }
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentViewController: hosting)
        window.appearance = NSAppearance(named: .aqua)
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }

        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            hosting.view.layoutSubtreeIfNeeded()
        }
        func checkLayout(_ name: String) {
            let deadline = Date().addingTimeInterval(4)
            while watcher.isTesting && Date() < deadline { settle() }
            precondition(!watcher.isTesting, "Test run failed to finish")
            settle()
            let view = hosting.view
            precondition(view.bounds.width == 580 && view.fittingSize.height <= view.bounds.height + 1)
            if let directory = ProcessInfo.processInfo.environment["THEMESYNC_PREVIEWS"] {
                let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let file = URL(fileURLWithPath: directory).appendingPathComponent(name + ".png")
                try! bitmap.representation(using: .png, properties: [:])!.write(to: file)
            }
            print("PASS \(name) \(view.bounds.size)")
        }
        checkLayout("empty")
        precondition(!delegate.validateMenuItem(dark) && !delegate.validateMenuItem(light))
        watcher.runForMode(isDark: true)
        precondition(!watcher.isTesting && watcher.lastRun == nil)
        defaults.set("/bin/echo", forKey: DefaultsKeys.darkPath)
        defaults.set("sample", forKey: DefaultsKeys.darkArgs)
        precondition(delegate.validateMenuItem(dark) && !delegate.validateMenuItem(light))
        watcher.runForMode(isDark: true)
        precondition(!delegate.validateMenuItem(dark))
        checkLayout("success")
        precondition(watcher.lastRun?.output == "sample\n")
        precondition(ThemeWatcher().lastRun == watcher.lastRun)
        watcher.runForMode(isDark: false)
        precondition(watcher.lastRun?.succeeded == true)
        window.appearance = NSAppearance(named: .darkAqua)
        defaults.set("/usr/bin/false", forKey: DefaultsKeys.lightPath)
        watcher.runForMode(isDark: false)
        checkLayout("failure")
        precondition(watcher.lastRun?.exitCode == 1)
        delegate.menuNeedsUpdate(menu)
        precondition(menu.item(withTitle: "Last run: Light · failed") != nil)
        watcher.setSaveHistory(false)
        precondition(defaults.data(forKey: DefaultsKeys.lastRun) == nil && watcher.lastRun != nil)
        watcher.setSaveHistory(true)
        precondition(ThemeWatcher().lastRun == watcher.lastRun)
        watcher.clearHistory()
        precondition(watcher.lastRun == nil && watcher.testStates.isEmpty && ThemeWatcher().lastRun == nil)
        watcher.setSaveHistory(false)
        defaults.set("/missing/theme.sh", forKey: DefaultsKeys.lightPath)
        watcher.runForMode(isDark: true)
        checkLayout("validation")
        precondition(watcher.lastRun?.succeeded == true && ThemeWatcher().lastRun == nil)
        precondition(defaults.data(forKey: DefaultsKeys.lastRun) == nil)
    }
}
