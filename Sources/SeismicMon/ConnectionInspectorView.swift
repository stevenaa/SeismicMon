import AppKit
import SwiftUI

struct ConnectionInspectorView: View {
    var vm: SeismicMonitorViewModel

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Top summary bar
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Server Connection Inspector")
                        .font(.title3.bold())
                    Text("\(vm.host):\(vm.portString) · \(vm.activeStreamTitle)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    copyDiagnostics()
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }

                Button {
                    vm.clearLogs()
                } label: {
                    Label("Clear", systemImage: "trash")
                }
            }

            // Connection stats grid
            HStack(spacing: 10) {
                statBox("Status", value: vm.connectionState.label)
                statBox("Packets", value: "\(vm.packetCount)")
                statBox("Samples", value: "\(vm.totalSamplesReceived)")
                statBox("Bytes Rx", value: formatBytes(vm.totalBytesReceived))
                statBox("Encoding", value: vm.encodingName)
                statBox("Latency", value: vm.latencySeconds.map { String(format: "%.2fs", $0) } ?? "—")
            }

            if !vm.serverBanner.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SERVER BANNER")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    Text(vm.serverBanner)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                }
            }

            HSplitView {
                // Left: Protocol & Connection Transcript
                VStack(alignment: .leading, spacing: 6) {
                    Text("PROTOCOL & SERVER TRANSCRIPT")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)

                    List(vm.logs, id: \.self) { line in
                        Text(line)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(lineColor(for: line))
                            .textSelection(.enabled)
                    }
                    .listStyle(.bordered)
                }
                .frame(minWidth: 280)

                // Right: Decoded miniSEED Packet Feed
                VStack(alignment: .leading, spacing: 6) {
                    Text("RECENT INCOMING PACKETS (520B SEEDLINK / 512B MINISEED)")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)

                    if vm.recentPackets.isEmpty {
                        VStack(spacing: 8) {
                            Spacer()
                            Text("No data packets received yet.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
                    } else {
                        List(vm.recentPackets) { pkt in
                            HStack(spacing: 8) {
                                Text("SL\(pkt.sequenceHex)")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.cyan)
                                    .frame(width: 72, alignment: .leading)

                                Text(pkt.streamCode)
                                    .font(.system(size: 11, design: .monospaced))
                                    .frame(width: 115, alignment: .leading)

                                Text("\(pkt.sampleCount) smp")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 62, alignment: .trailing)

                                Text(pkt.encoding)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 58, alignment: .leading)

                                Spacer()

                                Text(Self.timeFormatter.string(from: pkt.recordStartTime) + "Z")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .listStyle(.bordered)
                    }
                }
                .frame(minWidth: 360)
            }
        }
        .padding(16)
        .preferredColorScheme(vm.appTheme.colorScheme)
    }

    private func statBox(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(.callout, design: .monospaced).bold())
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
    }

    private func lineColor(for line: String) -> Color {
        if line.contains("] > ") { return .cyan }
        if line.contains("] < ") { return .green }
        if line.contains("Error:") || line.contains("ERROR") { return .red }
        return .primary
    }

    private func formatBytes(_ bytes: Int) -> String {
        if bytes >= 1_048_576 {
            return String(format: "%.2f MB", Double(bytes) / 1_048_576.0)
        } else if bytes >= 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        }
        return "\(bytes) B"
    }

    private func copyDiagnostics() {
        let header = """
        Server: \(vm.host):\(vm.portString)
        Stream: \(vm.activeStreamTitle)
        Status: \(vm.connectionState.label)
        Banner: \(vm.serverBanner)
        Packets: \(vm.packetCount), Samples: \(vm.totalSamplesReceived), Bytes: \(vm.totalBytesReceived)
        --- Transcript ---
        """
        let body = vm.logs.reversed().joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(header + "\n" + body, forType: .string)
    }
}
