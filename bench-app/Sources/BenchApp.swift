// bench-app/Sources/BenchApp.swift
import SwiftUI

@main
struct IOSCapabilityBenchApp: App {
    @StateObject private var monitor = FPSMonitor()

    var body: some Scene {
        WindowGroup {
            RootBenchView()
                .environmentObject(monitor)
                .preferredColorScheme(monitor.darkMode ? .dark : .light)
        }
    }
}

struct RootBenchView: View {
    @EnvironmentObject var monitor: FPSMonitor
    @State private var selectedTab: Int = 0

    var fpsColor: Color {
        if monitor.fps >= 45 { return .green }
        if monitor.fps >= 24 { return .yellow }
        return .red
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(fpsColor)
                        .frame(width: 8, height: 8)
                    Text("\(monitor.fps) FPS")
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                    Text(String(format: "%.1fms (max %.0f)", monitor.avgFrameMs, monitor.worstFrameMs))
                        .font(.system(size: 11, weight: .regular, design: .monospaced))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    monitor.animatedBackdrop.toggle()
                } label: {
                    Text(monitor.animatedBackdrop ? "BG:Anim" : "BG:Static")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(monitor.animatedBackdrop ? Color.purple.opacity(0.28) : Color.gray.opacity(0.22))
                        .clipShape(Capsule())
                }
                .accessibilityIdentifier("btn_toggle_bg")

                Button {
                    monitor.darkMode.toggle()
                } label: {
                    Image(systemName: monitor.darkMode ? "moon.fill" : "sun.max.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(6)
                        .background(Color.gray.opacity(0.22))
                        .clipShape(Circle())
                }
                .accessibilityIdentifier("btn_toggle_theme")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(.ultraThinMaterial)

            TabView(selection: $selectedTab) {
                MaterialsBenchView()
                    .tabItem {
                        Label("Blur & Glass", systemImage: "sparkles.rectangle.stack")
                    }
                    .tag(0)

                DynamicIslandBenchView()
                    .tabItem {
                        Label("Island", systemImage: "capsule.portrait")
                    }
                    .tag(1)

                MotionMetalBenchView()
                    .tabItem {
                        Label("Motion & GPU", systemImage: "cube.transparent")
                    }
                    .tag(2)

                ControlsGestureBenchView()
                    .tabItem {
                        Label("UX & Input", systemImage: "hand.tap")
                    }
                    .tag(3)

                CapabilityAuditView()
                    .tabItem {
                        Label("Auto-Audit", systemImage: "checkmark.shield")
                    }
                    .tag(4)
            }
        }
    }
}
