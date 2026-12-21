// bench-app/Sources/MaterialsBenchView.swift
import SwiftUI
import UIKit

struct UIKitBlurRepresentable: UIViewRepresentable {
    let style: UIBlurEffect.Style

    func makeUIView(context: Context) -> UIVisualEffectView {
        UIVisualEffectView(effect: UIBlurEffect(style: style))
    }

    func updateUIView(_ uiView: UIVisualEffectView, context: Context) {
        uiView.effect = UIBlurEffect(style: style)
    }
}

struct AnimatedOrbsBackdrop: View {
    let animate: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !animate)) { timeline in
            let t = animate ? timeline.date.timeIntervalSinceReferenceDate : 1.2
            Canvas { ctx, size in
                let rect = CGRect(origin: .zero, size: size)
                ctx.fill(
                    Path(rect),
                    with: .linearGradient(
                        Gradient(colors: [
                            Color(red: 0.08, green: 0.05, blue: 0.18),
                            Color(red: 0.03, green: 0.12, blue: 0.22)
                        ]),
                        startPoint: .zero,
                        endPoint: CGPoint(x: size.width, y: size.height)
                    )
                )

                let orbs: [(Color, Double, Double, CGFloat)] = [
                    (.purple, 0.9, 0.7, 130),
                    (.cyan, 1.3, 1.1, 120),
                    (.pink, 0.7, 1.4, 110),
                    (.orange, 1.1, 0.8, 100),
                    (.mint, 1.5, 0.6, 95)
                ]

                for (idx, orb) in orbs.enumerated() {
                    let phase = Double(idx) * 1.35
                    let cx = size.width * (0.5 + 0.36 * cos(t * orb.1 + phase))
                    let cy = size.height * (0.5 + 0.38 * sin(t * orb.2 + phase))
                    let r = orb.3
                    let circle = Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                    ctx.fill(
                        circle,
                        with: .radialGradient(
                            Gradient(colors: [orb.0.opacity(0.88), orb.0.opacity(0.0)]),
                            center: CGPoint(x: cx, y: cy),
                            startRadius: 4,
                            endRadius: r
                        )
                    )
                }
            }
        }
    }
}

struct MaterialsBenchView: View {
    @EnvironmentObject var monitor: FPSMonitor
    @State private var gaussianRadius: Double = 8.0
    @State private var symbolValue: Double = 0.65

    var body: some View {
        ZStack {
            AnimatedOrbsBackdrop(animate: monitor.animatedBackdrop)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Blur, Materials & Vibrancy")
                        .font(.title2.bold())
                    Text("Toggle BG:Anim / BG:Static above to measure live backdrop blur GPU cost in metal2vulkan.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    // 1. SwiftUI Materials Grid
                    Text("1. SwiftUI Material Tiers")
                        .font(.headline)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        materialCard("UltraThin", material: .ultraThinMaterial)
                        materialCard("Thin", material: .thinMaterial)
                        materialCard("Regular", material: .regularMaterial)
                        materialCard("Thick", material: .thickMaterial)
                        materialCard("UltraThick", material: .ultraThickMaterial)
                        materialCard("Bar Material", material: .bar)
                    }

                    // 2. UIKit UIVisualEffectView Styles
                    Text("2. UIKit UIVisualEffectView")
                        .font(.headline)

                    HStack(spacing: 10) {
                        uikitBlurCard("Chrome", style: .systemChromeMaterial)
                        uikitBlurCard("Prominent", style: .prominent)
                        uikitBlurCard("Glass Thin", style: .systemUltraThinMaterial)
                    }

                    // 3. Real-time Gaussian Blur & Blend Modes
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("3. Real-Time Gaussian Blur")
                                .font(.headline)
                            Spacer()
                            Text(String(format: "r = %.1f pt", gaussianRadius))
                                .font(.caption.monospaced())
                        }
                        HStack(spacing: 14) {
                            RoundedRectangle(cornerRadius: 14)
                                .fill(LinearGradient(colors: [.pink, .purple, .cyan], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(height: 68)
                                .overlay(Text("Blurred Layer").font(.subheadline.bold()).foregroundStyle(.white))
                                .blur(radius: gaussianRadius)

                            RoundedRectangle(cornerRadius: 14)
                                .fill(LinearGradient(colors: [.orange, .yellow], startPoint: .top, endPoint: .bottom))
                                .frame(height: 68)
                                .blendMode(.plusLighter)
                                .shadow(color: .orange.opacity(0.7), radius: 12, x: 0, y: 6)
                                .overlay(Text("PlusLighter + Shadow").font(.caption.bold()).foregroundStyle(.black))
                        }
                        Slider(value: $gaussianRadius, in: 0...25)
                    }
                    .padding(14)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))

                    // 4. SF Symbols Rendering Modes
                    VStack(alignment: .leading, spacing: 10) {
                        Text("4. SF Symbols Vector Rendering")
                            .font(.headline)
                        HStack(spacing: 22) {
                            VStack {
                                Image(systemName: "wifi", variableValue: symbolValue)
                                    .symbolRenderingMode(.hierarchical)
                                    .font(.system(size: 28))
                                    .foregroundStyle(.cyan)
                                Text("Variable").font(.caption2)
                            }
                            VStack {
                                Image(systemName: "cloud.sun.rain.fill")
                                    .symbolRenderingMode(.multicolor)
                                    .font(.system(size: 28))
                                Text("Multicolor").font(.caption2)
                            }
                            VStack {
                                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.green, .purple)
                                    .font(.system(size: 28))
                                Text("Palette").font(.caption2)
                            }
                            VStack {
                                Image(systemName: "lock.doc.fill")
                                    .symbolRenderingMode(.monochrome)
                                    .foregroundStyle(.indigo)
                                    .font(.system(size: 28))
                                Text("Mono").font(.caption2)
                            }
                        }
                        Slider(value: $symbolValue, in: 0...1)
                    }
                    .padding(14)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                }
                .padding(16)
            }
        }
    }

    private func materialCard<S: ShapeStyle>(_ title: String, material: S) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.bold())
            Text("Translucent backdrop sample")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(material, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
        )
    }

    private func uikitBlurCard(_ title: String, style: UIBlurEffect.Style) -> some View {
        ZStack {
            UIKitBlurRepresentable(style: style)
            Text(title)
                .font(.caption.bold())
        }
        .frame(height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.white.opacity(0.2), lineWidth: 1)
        )
    }
}
