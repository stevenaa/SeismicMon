import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

@main
struct SeismicMonApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let viewModel = SeismicMonitorViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup("SeismicMon — Real-Time Seismometer") {
            ContentView(vm: viewModel)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1180, height: 740)
        .commands {
            CommandMenu("Connection") {
                Button(viewModel.connectionState.isActive ? "Disconnect" : "Connect & Stream") {
                    viewModel.toggleConnection()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Server Connection Data") {
                    openWindow(id: "connection-inspector")
                }
                .keyboardShortcut("i", modifiers: .command)

                Divider()

                Button("Clear Waveform Buffer") {
                    viewModel.clearBuffer()
                }
                .keyboardShortcut("l", modifiers: .command)
            }
        }

        Window("Server Connection Data", id: "connection-inspector") {
            ConnectionInspectorView(vm: viewModel)
                .frame(minWidth: 720, minHeight: 460)
        }
        .defaultSize(width: 860, height: 540)

        Settings {
            SettingsView(vm: viewModel)
        }
    }
}
