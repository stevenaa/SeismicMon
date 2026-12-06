import SwiftUI

struct StationHelpView: View {
    @Bindable var vm: SeismicMonitorViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                nslcBreakdownSection
                networkExamplesSection
                locationCodesSection
                channelBreakdownSection
            }
            .padding(20)
        }
        .frame(minWidth: 660, minHeight: 500)
        .preferredColorScheme(vm.appTheme.colorScheme)
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Station Identification Guide (NSLC)")
                .font(.title2.bold())
            Text("SeismicMon identifies every SeedLink stream using the standard FDSN 4-part NSLC code: Network . Station . Location . Channel.")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                nslcPill("IU", label: "Network", color: .cyan)
                Text(".").font(.title3.bold().monospaced()).foregroundStyle(.secondary)
                nslcPill("ANMO", label: "Station", color: .green)
                Text(".").font(.title3.bold().monospaced()).foregroundStyle(.secondary)
                nslcPill("00", label: "Location", color: .orange)
                Text(".").font(.title3.bold().monospaced()).foregroundStyle(.secondary)
                nslcPill("BHZ", label: "Channel", color: .purple)

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("Examples:")
                        .font(.caption2.bold())
                        .foregroundStyle(.secondary)
                    Text("IU.ANMO.00.BHZ  ·  GE.RGN.--.HHZ  ·  BK.BL88.00.HNZ")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var nslcBreakdownSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("1. NSLC Components")
                .font(.headline)

            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                partRow(
                    code: "NET",
                    title: "Network (1–2 chars)",
                    desc: "Organization or seismic network operating the station (e.g., IU, US, BK, GE)."
                )
                Divider()
                partRow(
                    code: "STA",
                    title: "Station (3–5 chars)",
                    desc: "Unique site code for the physical observatory (e.g., ANMO = Albuquerque, COLA = College Outpost, RGN = Rügen)."
                )
                Divider()
                partRow(
                    code: "LOC",
                    title: "Location (2 chars or --)",
                    desc: "Distinguishes multiple instruments or depths at the same station. \"--\" means blank/unspecified."
                )
                Divider()
                partRow(
                    code: "CHAN",
                    title: "Channel (3 chars)",
                    desc: "Encodes Band/Sample Rate + Instrument Type + Orientation (e.g., BHZ, HHZ, HNZ)."
                )
            }
            .padding(12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var networkExamplesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("2. Common Network Codes")
                .font(.headline)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                codeCard("IU", "Global Seismograph Network (IRIS / USGS)")
                codeCard("US", "USGS National Seismic Network")
                codeCard("II", "IRIS / IDA Global Network")
                codeCard("BK", "Berkeley Digital Seismic Network (Northern CA)")
                codeCard("CI", "Caltech / USGS Southern California Network")
                codeCard("NC", "USGS Northern California Seismic Network")
                codeCard("UW", "Pacific Northwest Seismic Network")
                codeCard("AK", "Alaska Regional Seismic Network")
                codeCard("GE", "GEOFON Global Network (GFZ Potsdam)")
                codeCard("CX", "IPOC Integrated Plate Boundary Observatory (Chile)")
            }
        }
    }

    private var locationCodesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("3. Location Codes")
                .font(.headline)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                codeCard("00", "Primary surface or vault sensor")
                codeCard("10", "Secondary, co-located, or borehole sensor")
                codeCard("01 / 02", "Additional backup or alternate depth sensors")
                codeCard("-- (blank)", "No location code assigned (common on GEOFON / regional arrays)")
            }
        }
    }

    private var channelBreakdownSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("4. Channel Code Breakdown (e.g. B H Z)")
                .font(.headline)

            HStack(alignment: .top, spacing: 12) {
                channelColumn(
                    title: "1st: Band / Rate",
                    items: [
                        ("H", "High Broad Band (100+ Hz)"),
                        ("B", "Broad Band (20–40 Hz)"),
                        ("E", "Extremely Short (80+ Hz)"),
                        ("S", "Short Period (20–50 Hz)"),
                        ("L", "Long Period (1 Hz)"),
                        ("V", "Very Long Period (0.1 Hz)")
                    ]
                )
                channelColumn(
                    title: "2nd: Sensor Type",
                    items: [
                        ("H", "High-Gain Seismometer (velocity)"),
                        ("L", "Low-Gain Seismometer"),
                        ("N", "Accelerometer (strong motion)"),
                        ("G", "Gravimeter / Geophone")
                    ]
                )
                channelColumn(
                    title: "3rd: Orientation",
                    items: [
                        ("Z", "Vertical (Up / Down)"),
                        ("N", "North – South"),
                        ("E", "East – West"),
                        ("1 / 2", "Orthogonal horizontal axes")
                    ]
                )
            }
        }
    }

    private func nslcPill(_ code: String, label: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Text(code)
                .font(.system(.title3, design: .monospaced).bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(color)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func partRow(code: String, title: String, desc: String) -> some View {
        GridRow {
            Text(code)
                .font(.system(.caption, design: .monospaced).bold())
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.cyan.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                .foregroundStyle(.cyan)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func codeCard(_ code: String, _ desc: String) -> some View {
        HStack(spacing: 8) {
            Text(code)
                .font(.system(.caption, design: .monospaced).bold())
                .frame(minWidth: 54, alignment: .leading)
                .foregroundStyle(.cyan)
            Text(desc)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
    }

    private func channelColumn(title: String, items: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            ForEach(items, id: \.0) { item in
                HStack(alignment: .top, spacing: 6) {
                    Text(item.0)
                        .font(.system(.caption, design: .monospaced).bold())
                        .frame(width: 34, alignment: .leading)
                        .foregroundStyle(.cyan)
                    Text(item.1)
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }
}
