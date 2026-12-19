import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct IPodSyncApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var coordinator = AppCoordinator()

    var body: some Scene {
        WindowGroup("iPod Sync") {
            MainWindowView()
                .environmentObject(coordinator)
                .frame(minWidth: 940, minHeight: 620)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 700)
        .commands {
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
