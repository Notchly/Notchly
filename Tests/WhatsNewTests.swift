import AppKit

@MainActor
func testWhatsNew() {
    let suite = "WhatsNewTests-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    let release = WhatsNewRelease.current
    let last = "lastPresentedWhatsNewVersion"
    let launched = "SUHasLaunchedBefore"
    let firstInstall = WhatsNewWindow(defaults: defaults)
    // Sparkle may set this flag after the controller captures the original value.
    defaults.set(true, forKey: launched)
    precondition(!firstInstall.recordLaunch(installedVersion: release.version))
    precondition(!WhatsNewWindow(defaults: defaults).recordLaunch(installedVersion: release.version))

    let upgrade = WhatsNewWindow(defaults: defaults)
    defaults.removeObject(forKey: last)
    precondition(!upgrade.recordLaunch(installedVersion: nil))
    precondition(!upgrade.recordLaunch(installedVersion: "1.2.3"))
    precondition(defaults.string(forKey: last) == nil)
    precondition(upgrade.recordLaunch(installedVersion: release.version))
    precondition(!upgrade.recordLaunch(installedVersion: release.version))
    defaults.set("1.2.0", forKey: last)
    precondition(upgrade.recordLaunch(installedVersion: release.version))
    precondition(defaults.string(forKey: last) == release.version)
    defaults.set("10.0.0", forKey: last)
    precondition(!upgrade.recordLaunch(installedVersion: release.version))
    precondition(defaults.string(forKey: last) == "10.0.0")

    _ = NSApplication.shared
    precondition(Set(release.sections.map(\.title)).count == release.sections.count)
    for section in release.sections {
        precondition(!section.features.isEmpty)
        precondition(Set(section.features.map(\.title)).count == section.features.count)
        for feature in section.features {
            precondition(NSImage(systemSymbolName: feature.symbolName, accessibilityDescription: nil) != nil,
                         "Missing What's New symbol: \(feature.symbolName)")
        }
    }

    let window = upgrade.makeWindow()
    precondition(!window.isVisible && !window.hidesOnDeactivate)
    precondition(window.level == .floating)
    precondition(window.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary, .canJoinAllApplications]))
    precondition(window.canBecomeKey && window.styleMask.contains([.closable, .miniaturizable]))
}
