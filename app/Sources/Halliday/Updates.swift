// Updates, through Sparkle (https://sparkle-project.org, MIT; tools/fetch-sparkle.sh), and only if
// the person asks for them: setup asks once whether to check automatically (off until they say
// yes; the Ready step), and the companion's Overview has the switch and "Check for updates" at
// any time. A check asks GitHub for the latest release's `appcast.xml` (Info.plist `SUFeedURL`);
// Sparkle's system profile is off (`SUEnableSystemProfiling`), so nothing about the Mac goes with
// it. An update must carry Sparkle's EdDSA signature (`SUPublicEDKey`) and Halliday's own
// Developer ID signature to be installed, and nothing is installed without the person's yes.
//
// Sparkle shows its window where Halliday's active window is: in VR, the headset's display,
// where nobody can see it. So a scheduled check that finds an update while the headset is in use
// leaves the showing to Halliday (`standardUserDriverShouldHandleShowingScheduledUpdate`): a notice
// in the headset and the companion's Overview say an update is ready, and "Install…" there brings
// the companion forward on the Mac's screen first, as permission requests do.
//
// What changed: each release's notes are in the feed itself (`make appcast NOTES=FILE`, Markdown),
// so Sparkle's window shows them, the companion shows them beside a waiting update, and the notes
// of the update being installed are kept (UserDefaults `installedUpdateNotes`) to say, at the
// next launch, what the new version brought. Nothing more is fetched for them.

import AppKit
import Sparkle

@MainActor
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    static let shared = Updates()

    /// A newer version found by a scheduled check while the headset was in use (shown by Halliday).
    @Published private(set) var waiting: String?
    /// That update's notes (Markdown or plain text), when the feed has them.
    @Published private(set) var waitingNotes: String?
    /// Just updated: the version now running and its notes, until the person has seen them.
    @Published private(set) var whatsNew: (version: String, notes: String)?
    nonisolated private static let notesKey = "installedUpdateNotes"
    @Published private(set) var automatic = false
    private var controller: SPUStandardUpdaterController?
    var available: Bool {
        Bundle.main.object(forInfoDictionaryKey: "HallidayDevelopmentBuild") as? Bool != true
            && Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String != nil
    }

    /// True while the headset is connected, where Sparkle's window would not be seen (AppDelegate).
    var onHeadset: (() -> Bool)?
    /// Brings the companion forward on the Mac's screen (AppDelegate; the same as for permissions).
    var bringForward: (() -> Void)?
    /// A notice in the headset (AppDelegate).
    var notify: ((String) -> Void)?

    /// Starts Sparkle, except in test runs (nothing is checked then; it only checks by itself when
    /// automatic checks are on, and Info.plist's `SUEnableAutomaticChecks` keeps them off at first).
    func start(testRun: Bool) {
        guard controller == nil, !testRun, available else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        automatic = controller?.updater.automaticallyChecksForUpdates ?? false
        lookForWhatsNew()
    }

    /// The notes kept when an update was installed: if this is the version they are for, it was
    /// just installed, and the companion (and a notice in the headset) say what it brought.
    private func lookForWhatsNew() {
        let defaults = UserDefaults.standard
        guard let saved = defaults.dictionary(forKey: Self.notesKey) as? [String: String],
              let savedVersion = saved["version"] else { return }
        guard savedVersion == version, let notes = saved["notes"], !notes.isEmpty else {
            // An older version's notes, or none: nothing to say.
            if savedVersion != version { defaults.removeObject(forKey: Self.notesKey) }
            return
        }
        whatsNew = (version, notes)
        log("[updates] updated to \(version): its notes are in the companion")
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            self?.notify?("Updated to Halliday \(self?.version ?? ""): see what's new in the companion on your Mac")
        }
    }

    /// The person has read what the new version brought.
    func dismissWhatsNew() {
        whatsNew = nil
        UserDefaults.standard.removeObject(forKey: Self.notesKey)
    }

    /// An update's notes as text to show, when the feed has them in a format that reads as text.
    nonisolated private static func notes(of item: SUAppcastItem) -> String? {
        guard let text = item.itemDescription?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let format = item.itemDescriptionFormat ?? "html"
        return format == "markdown" || format == "plain-text" ? text : nil
    }

    var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// Whether Halliday checks GitHub for a newer release once a day by itself.
    func setAutomatic(_ on: Bool) {
        guard available else { automatic = false; return }
        controller?.updater.automaticallyChecksForUpdates = on
        automatic = on
        log("[updates] automatic checks \(on ? "on" : "off")")
    }

    /// The person asked: Sparkle's own window, on the Mac's screen.
    func checkNow() {
        guard let controller else { return }
        bringForward?()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            controller.checkForUpdates(nil)
            log("[updates] checking, as asked")
        }
    }

    // MARK: Sparkle's user driver

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        MainActor.assumeIsolated { !(onHeadset?() ?? false) }
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        let found = update.displayVersionString, notes = Self.notes(of: update)
        MainActor.assumeIsolated {
            guard !handleShowingUpdate else { return }
            waiting = found
            waitingNotes = notes
            log("[updates] Halliday \(found) is available (said in the headset)")
            notify?("Halliday \(found) is available: install it from the companion on your Mac")
        }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        MainActor.assumeIsolated { waiting = nil; waitingNotes = nil }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { waiting = nil; waitingNotes = nil }
    }

    // MARK: Sparkle's updater

    /// The update is about to be put in place: its notes are kept for the version's first launch.
    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        let version = item.displayVersionString, notes = Self.notes(of: item) ?? ""
        UserDefaults.standard.set(["version": version, "notes": notes], forKey: Self.notesKey)
        log("[updates] installing Halliday \(version)")
    }
}
