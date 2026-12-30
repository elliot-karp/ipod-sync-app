import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let idx = CommandLine.arguments.firstIndex(of: "--snapshot"),
           idx + 1 < CommandLine.arguments.count {
            let outDir = URL(fileURLWithPath: CommandLine.arguments[idx + 1], isDirectory: true)
            NSApplication.shared.setActivationPolicy(.accessory)
            Task { @MainActor in
                await SnapshotHarness.run(outputDir: outDir)
                NSApplication.shared.terminate(nil)
            }
            return
        }
        NSApplication.shared.setActivationPolicy(.regular)
        let savedRaw = UserDefaults.standard.string(forKey: ThemePreference.defaultsKey) ?? ThemePreference.system.rawValue
        let pref = ThemePreference(rawValue: savedRaw) ?? .system
        NSApplication.shared.appearance = pref.nsAppearance
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !CommandLine.arguments.contains("--snapshot")
    }
}

@main
struct IPodSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var coordinator = AppCoordinator(snapshotMode: CommandLine.arguments.contains("--snapshot"))

    var body: some Scene {
        WindowGroup("iPod Sync") {
            MainWindowView()
                .environmentObject(coordinator)
                .preferredColorScheme(coordinator.themePreference.preferredColorScheme)
                .frame(minWidth: 940, idealWidth: 1120, minHeight: 620, idealHeight: 720)
                .ignoresSafeArea(.container, edges: .top)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSizeCompat(width: 1120, height: 720)
        .commands {
            CommandMenu("Appearance") {
                ForEach(ThemePreference.allCases) { pref in
                    Button(pref.fullLabel) {
                        coordinator.themePreference = pref
                    }
                }
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    coordinator.openSettings(tab: .updates)
                    coordinator.checkForAppUpdatesNow()
                }
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    if coordinator.isSettingsPresented {
                        coordinator.closeSettings()
                    } else {
                        coordinator.openSettings()
                    }
                }
                .keyboardShortcut(",", modifiers: [.command])
            }

            CommandGroup(replacing: .newItem) {
                Button("Add Audio Files…") {
                    coordinator.promptAndImportLocalFiles(asPodcast: false)
                }
                .keyboardShortcut("o", modifiers: [.command])

                Button("Add Bookmarked Podcasts…") {
                    coordinator.promptAndImportLocalFiles(asPodcast: true)
                }
                .keyboardShortcut("o", modifiers: [.command, .shift])

                Button("New Custom Playlist…") {
                    coordinator.showNewPlaylistSheet = true
                }
                .keyboardShortcut("n", modifiers: [.command])
            }

            CommandMenu("Playback") {
                Button(coordinator.player.isPlaying ? "Pause" : "Play") {
                    coordinator.player.togglePlayPause()
                }
                .keyboardShortcut("p", modifiers: [.command])
                .disabled(coordinator.player.currentTrack == nil)

                Button("Next Track") {
                    coordinator.player.playNext()
                }
                .keyboardShortcut(.rightArrow, modifiers: [.command])
                .disabled(coordinator.player.currentTrack == nil)

                Button("Previous Track") {
                    coordinator.player.playPrevious()
                }
                .keyboardShortcut(.leftArrow, modifiers: [.command])
                .disabled(coordinator.player.currentTrack == nil)

                Divider()

                Button("Stop Playback") {
                    coordinator.player.stop()
                }
                .disabled(coordinator.player.currentTrack == nil)
            }

            CommandMenu("iPod") {
                Button("Rescan Connected iPods") {
                    coordinator.deviceMonitor.rescan()
                }
                .keyboardShortcut("r", modifiers: [.command])

                Button("Safe Eject iPod") {
                    coordinator.ejectActiveIPod()
                }
                .keyboardShortcut("e", modifiers: [.command])
                .disabled(coordinator.activeDevice == nil)

                Divider()

                Button("Restore Playlists from Mac Library…") {
                    coordinator.openRestoreFromMacLibraryPicker()
                }
                .disabled(coordinator.activeDevice == nil || coordinator.activeSync != nil || coordinator.activeBackup != nil)

                Button("Restore from Another Backup Folder…") {
                    coordinator.promptAndRestoreFromMacBackup()
                }
                .disabled(coordinator.activeDevice == nil || coordinator.activeSync != nil || coordinator.activeBackup != nil)

                Divider()

                Button("Check for App Updates…") {
                    coordinator.openSettings(tab: .updates)
                    coordinator.checkForAppUpdatesNow()
                }

                Button("Check for YouTube Engine Updates") {
                    coordinator.checkOrUpdateYtDlp()
                }
            }
        }
    }
}

private extension Scene {
    func defaultSizeCompat(width: CGFloat, height: CGFloat) -> some Scene {
        if #available(macOS 13.0, *) {
            return self.defaultSize(width: width, height: height)
        } else {
            return self
        }
    }
}
