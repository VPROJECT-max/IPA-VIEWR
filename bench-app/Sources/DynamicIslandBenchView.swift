// bench-app/Sources/DynamicIslandBenchView.swift
import SwiftUI
import UIKit

enum IslandMode: String, CaseIterable {
    case compact = "Compact"
    case minimal = "Minimal"
    case expanded = "Expanded"
}

struct DynamicIslandBenchView: View {
    @State private var mode: IslandMode = .compact
    @State private var typedText: String = ""
    @FocusState private var fieldFocused: Bool

    var islandWidth: CGFloat {
        switch mode {
        case .minimal: return 136
        case .compact: return 228
        case .expanded: return 366
        }
    }

    var islandHeight: CGFloat {
        switch mode {
        case .minimal: return 37
        case .compact: return 37
        case .expanded: return 154
        }
    }

    var body: some View {
        GeometryReader { geo in
            let screen = UIScreen.main
            ScrollView {
                VStack(spacing: 18) {
                    // Simulated Dynamic Island Live Activity envelope
                    VStack(spacing: 10) {
                        ZStack {
                            RoundedRectangle(cornerRadius: mode == .expanded ? 38 : 20, style: .continuous)
                                .fill(Color.black)
                                .overlay(
                                    RoundedRectangle(cornerRadius: mode == .expanded ? 38 : 20, style: .continuous)
                                        .strokeBorder(Color.purple.opacity(0.65), lineWidth: 1.5)
                                )
                                .shadow(color: .purple.opacity(0.35), radius: 14, x: 0, y: 6)

                            if mode == .expanded {
                                VStack(spacing: 12) {
                                    HStack {
                                        Label("Live Render Active", systemImage: "waveform.path.ecg")
                                            .font(.subheadline.bold())
                                            .foregroundStyle(.purple)
                                        Spacer()
                                        Text("04:26")
                                            .font(.subheadline.monospacedDigit())
                                            .foregroundStyle(.green)
                                    }
                                    ProgressView(value: 0.72)
                                        .tint(.purple)
                                    HStack(spacing: 16) {
                                        Button("Collapse") {
                                            withAnimation(.spring(response: 0.38, dampingFraction: 0.74)) {
                                                mode = .compact
                                            }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(.purple)
                                        Spacer()
                                        Text("430x932 pt Envelope")
                                            .font(.caption2)
                                            .foregroundStyle(.white.opacity(0.7))
                                    }
                                }
                                .padding(18)
                            } else {
                                HStack(spacing: 8) {
                                    Image(systemName: "waveform")
                                        .foregroundStyle(.purple)
                                    if mode == .compact {
                                        Spacer()
                                        Text("Live Island")
                                            .font(.caption.bold())
                                            .foregroundStyle(.white)
                                    }
                                }
                                .padding(.horizontal, 14)
                            }
                        }
                        .frame(width: islandWidth, height: islandHeight)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.74)) {
                                mode = (mode == .expanded) ? .compact : .expanded
                            }
                        }

                        Picker("Island State", selection: $mode.animation(.spring(response: 0.38, dampingFraction: 0.74))) {
                            ForEach(IslandMode.allCases, id: \.self) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .pickerStyle(.segmented)
                    }
                    .padding(14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))

                    // Hardware Screen & Safe Area Metrics
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Display & Safe Area Geometry")
                            .font(.headline)
                        metricRow("Logical Bounds (pt)", "\(Int(screen.bounds.width)) x \(Int(screen.bounds.height))")
                        metricRow("Native Pixels (px)", "\(Int(screen.nativeBounds.width)) x \(Int(screen.nativeBounds.height))")
                        metricRow("Scale / NativeScale", String(format: "%.1fx / %.1fx", screen.scale, screen.nativeScale))
                        metricRow("Max Refresh Rate", "\(screen.maximumFramesPerSecond) Hz")
                        metricRow("View Container (pt)", "\(Int(geo.size.width)) x \(Int(geo.size.height))")
                        metricRow("Safe Insets (T/B/L/R)", String(format: "%.0f / %.0f / %.0f / %.0f", geo.safeAreaInsets.top, geo.safeAreaInsets.bottom, geo.safeAreaInsets.leading, geo.safeAreaInsets.trailing))
                    }
                    .padding(14)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))

                    // Keyboard Focus, Software Keyboard & Hardware Key Input Test
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Keyboard Avoidance & Input Latency")
                            .font(.headline)
                        TextField("Type with PC keyboard or iOS keyboard...", text: $typedText)
                            .textFieldStyle(.roundedBorder)
                            .focused($fieldFocused)
                            .accessibilityIdentifier("field_keyboard_test")
                        HStack {
                            Text("Chars: \(typedText.count)")
                                .font(.caption.monospaced())
                            Spacer()
                            Button(fieldFocused ? "Dismiss Keyboard" : "Focus Field") {
                                fieldFocused.toggle()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(14)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
                }
                .padding(16)
            }
        }
    }

    private func metricRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.bold().monospaced())
        }
    }
}
