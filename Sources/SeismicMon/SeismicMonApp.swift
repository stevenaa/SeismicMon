import AppKit
import SwiftUI

private struct WindowFrameAutosaveView: NSViewRepresentable {
    let autosaveName: String

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window, window.frameAutosaveName != autosaveName {
                window.setFrameUsingName(autosaveName)
                window.setFrameAutosaveName(autosaveName)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private extension View {
    func autosaveWindowFrame(_ name: String) -> some View {
        background(WindowFrameAutosaveView(autosaveName: name))
    }
}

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
                .autosaveWindowFrame("SeismicMonMainWindow")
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

                Button("Station Database...") {
                    openWindow(id: "station-database")
                }
                .keyboardShortcut("d", modifiers: .command)

                Divider()

                Button("Clear Waveform Buffer") {
                    viewModel.clearBuffer()
                }
                .keyboardShortcut("l", modifiers: .command)

                Button("Clear Map Cache") {
                    viewModel.clearMapCache()
                }

                Divider()

                Button("Export Waveform CSV...") {
                    viewModel.exportWaveformCSV()
                }
                .keyboardShortcut("e", modifiers: .command)

                Button("Export Snapshot PNG...") {
                    viewModel.exportWindowSnapshotPNG()
                }
                .keyboardShortcut("s", modifiers: .command)
            }

            CommandMenu("View") {
                Button("Stations 1–4 Window") {
                    openWindow(id: "stations-1-4")
                }
                .keyboardShortcut("1", modifiers: [.command, .shift])

                Button("Stations 5–8 Window") {
                    openWindow(id: "stations-5-8")
                }
                .keyboardShortcut("2", modifiers: [.command, .shift])
                .disabled(viewModel.trackedStationCount <= 4)
            }

            CommandGroup(replacing: .help) {
                Button("Station Identification Guide...") {
                    openWindow(id: "station-help")
                }
                .keyboardShortcut("/", modifiers: .command)
            }
        }

        Window("Server Connection Data", id: "connection-inspector") {
            ConnectionInspectorView(vm: viewModel)
                .frame(minWidth: 720, minHeight: 460)
                .autosaveWindowFrame("SeismicMonConnectionInspector")
        }
        .defaultSize(width: 860, height: 540)

        Window("Station Database", id: "station-database") {
            StationDatabaseView(vm: viewModel)
                .frame(minWidth: 680, minHeight: 440)
                .autosaveWindowFrame("SeismicMonStationDatabase")
        }
        .defaultSize(width: 820, height: 520)

        Window("Station Identification Guide", id: "station-help") {
            StationHelpView(vm: viewModel)
                .frame(minWidth: 660, minHeight: 500)
                .autosaveWindowFrame("SeismicMonStationHelp")
        }
        .defaultSize(width: 740, height: 580)

        Window("Stations 1–4", id: "stations-1-4") {
            StationWindowView(vm: viewModel, stationRange: 0..<4)
                .frame(minWidth: 640, minHeight: 460)
                .autosaveWindowFrame("SeismicMonStations1to4")
        }
        .defaultSize(width: 920, height: 680)

        Window("Stations 5–8", id: "stations-5-8") {
            StationWindowView(vm: viewModel, stationRange: 4..<8)
                .frame(minWidth: 640, minHeight: 460)
                .autosaveWindowFrame("SeismicMonStations5to8")
        }
        .defaultSize(width: 920, height: 680)

        Settings {
            SettingsView(vm: viewModel)
        }
    }
}
