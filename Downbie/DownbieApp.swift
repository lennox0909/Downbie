import AppKit
import SwiftUI

final class DownbieAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        let settings = AppSettings.shared
        if settings.enableMCPServer {
            LocalMCPServer.shared.start(port: UInt16(clamping: settings.mcpPort))
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            DownloadManager.shared.enqueue(urls: urls)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        LocalMCPServer.shared.stop()
        DownloadManager.shared.prepareForTermination()
    }
}

@main
struct DownbieApp: App {
    @NSApplicationDelegateAdaptor(DownbieAppDelegate.self) private var appDelegate

    @State private var manager = DownloadManager.shared
    @State private var settings = AppSettings.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("Downbie", id: "main") {
            ContentView(manager: manager, settings: settings)
        }
        .defaultSize(width: 820, height: 540)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新增下載網址…") {
                    NotificationCenter.default.post(name: .downbieOpenAddSheet, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("貼上網址並下載") {
                    manager.enqueueFromPasteboard()
                }
                .keyboardShortcut("v", modifiers: [.command, .shift])

                Divider()

                Button("開啟內建瀏覽器（UGE 媒體嗅探）") {
                    openWindow(id: "uge-browser")
                }
                .keyboardShortcut("b", modifiers: .command)
            }
        }

        Window("使用者引導提取（UGE）", id: "uge-browser") {
            UGEBrowserView(manager: manager)
        }
        .defaultSize(width: 1080, height: 680)

        MenuBarExtra(isInserted: $settings.showInMenuBar) {
            MenuBarView(manager: manager, settings: settings)
        } label: {
            if manager.activeCount > 0 {
                Label("\(Int(manager.overallProgress * 100))%", systemImage: "arrow.down.circle.fill")
            } else {
                Label("Downbie", systemImage: "arrow.down.circle")
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(manager: manager, settings: settings)
        }
    }
}
