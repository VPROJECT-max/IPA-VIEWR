// bench-app/Sources/MotionMetalBenchView.swift
import Metal
import MetalKit
import SwiftUI

final class LiveMetalRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let queue: MTLCommandQueue?
    private var pipeline: MTLRenderPipelineState?
    private var startTime = CACurrentMediaTime()
    var statusCallback: ((String) -> Void)?

    static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float3 color;
    };

    vertex VertexOut bench_vertex(uint vid [[vertex_id]], constant float &angle [[buffer(0)]]) {
        float2 base[3] = {
            float2( 0.0,  0.68),
            float2(-0.62, -0.52),
            float2( 0.62, -0.52)
        };
        float3 cols[3] = {
            float3(0.58, 0.28, 1.0),
            float3(0.12, 0.88, 0.95),
            float3(1.0,  0.32, 0.65)
        };
        float c = cos(angle);
        float s = sin(angle);
        float2 p = base[vid];
        float2 r = float2(p.x * c - p.y * s, p.x * s + p.y * c);
        VertexOut out;
        out.position = float4(r, 0.0, 1.0);
        out.color = cols[vid];
        return out;
    }

    fragment float4 bench_fragment(VertexOut in [[stage_in]]) {
        return float4(in.color, 1.0);
    }
    """

    init(device: MTLDevice, statusCallback: ((String) -> Void)?) {
        self.device = device
        self.queue = device.makeCommandQueue()
        self.statusCallback = statusCallback
        super.init()
        buildPipeline()
    }

    private func buildPipeline() {
        do {
            let lib = try device.makeLibrary(source: Self.shaderSource, options: nil)
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = lib.makeFunction(name: "bench_vertex")
            desc.fragmentFunction = lib.makeFunction(name: "bench_fragment")
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            self.pipeline = try device.makeRenderPipelineState(descriptor: desc)
            statusCallback?("PASS: Runtime MSL -> Vulkan compiled (\(device.name))")
        } catch {
            statusCallback?("FAIL: \(error.localizedDescription)")
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let pipeline = pipeline,
              let queue = queue,
              let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeRenderCommandEncoder(descriptor: pass) else { return }

        var angle = Float(CACurrentMediaTime() - startTime) * 1.6
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBytes(&angle, length: MemoryLayout<Float>.size, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        cmd.present(drawable)
        cmd.commit()
    }
}

struct LiveMetalTriangleView: UIViewRepresentable {
    @Binding var status: String

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MTKView {
        let mtk = MTKView()
        mtk.clearColor = MTLClearColor(red: 0.06, green: 0.06, blue: 0.11, alpha: 1.0)
        mtk.colorPixelFormat = .bgra8Unorm
        mtk.preferredFramesPerSecond = 60
        if let dev = MTLCreateSystemDefaultDevice() {
            mtk.device = dev
            let renderer = LiveMetalRenderer(device: dev) { msg in
                DispatchQueue.main.async { self.status = msg }
            }
            context.coordinator.renderer = renderer
            mtk.delegate = renderer
        } else {
            DispatchQueue.main.async { self.status = "FAIL: MTLCreateSystemDefaultDevice() == nil" }
        }
        return mtk
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}

    final class Coordinator {
        var renderer: LiveMetalRenderer?
    }
}

struct MotionMetalBenchView: View {
    @Namespace private var heroNS
    @State private var expandedHero = false
    @State private var particleCount: Int = 60
    @State private var metalStatus: String = "Compiling runtime MSL shader..."
    @State private var showGlassSheet = false
    @State private var showFullCover = false
    @State private var showAlert = false
    @State private var showDialog = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Motion, Modals & Metal GPU")
                    .font(.title2.bold())

                // 1. Live Runtime MSL -> Vulkan Shader MTKView
                VStack(alignment: .leading, spacing: 8) {
                    Text("1. Live Metal MTKView (Runtime MSL Shader)")
                        .font(.headline)
                    LiveMetalTriangleView(status: $metalStatus)
                        .frame(height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    Text(metalStatus)
                        .font(.caption.monospaced())
                        .foregroundStyle(metalStatus.hasPrefix("PASS") ? .green : .orange)
                }
                .padding(14)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))

                // 2. MatchedGeometryEffect Spring Hero Transition
                VStack(alignment: .leading, spacing: 8) {
                    Text("2. Spring & MatchedGeometryEffect")
                        .font(.headline)
                    if expandedHero {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Expanded Hero Card")
                                .font(.headline)
                                .matchedGeometryEffect(id: "heroTitle", in: heroNS)
                            Text("Tap to spring back into compact pill layout.")
                                .font(.caption)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .background(LinearGradient(colors: [.purple, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                        .matchedGeometryEffect(id: "heroBg", in: heroNS)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
                                expandedHero.toggle()
                            }
                        }
                    } else {
                        HStack {
                            Text("Compact Hero Pill (Tap to Morph)")
                                .font(.subheadline.bold())
                                .matchedGeometryEffect(id: "heroTitle", in: heroNS)
                            Spacer()
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                        }
                        .padding(12)
                        .background(Color.indigo)
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                        .matchedGeometryEffect(id: "heroBg", in: heroNS)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) {
                                expandedHero.toggle()
                            }
                        }
                    }
                }
                .padding(14)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))

                // 3. System Sheets, Alerts, Dialogs & ContextMenu
                VStack(alignment: .leading, spacing: 10) {
                    Text("3. System Sheets & Presentations")
                        .font(.headline)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        Button("Glass Sheet") { showGlassSheet = true }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("btn_glass_sheet")
                        Button("FullScreenCover") { showFullCover = true }
                            .buttonStyle(.bordered)
                        Button("Native Alert") { showAlert = true }
                            .buttonStyle(.bordered)
                        Button("Action Dialog") { showDialog = true }
                            .buttonStyle(.bordered)
                    }
                    Text("Long-press here to test iOS ContextMenu preview")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                        .padding(10)
                        .background(Color.purple.opacity(0.18), in: RoundedRectangle(cornerRadius: 10))
                        .contextMenu {
                            Button("Copy Action", systemImage: "doc.on.doc") {}
                            Button("Favorite", systemImage: "star.fill") {}
                            Button("Delete", systemImage: "trash", role: .destructive) {}
                        }
                }
                .padding(14)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))

                // 4. Canvas Particle Stress Test
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("4. 60Hz Canvas Stress")
                            .font(.headline)
                        Spacer()
                        Picker("Particles", selection: $particleCount) {
                            Text("Off").tag(0)
                            Text("60").tag(60)
                            Text("250").tag(250)
                            Text("600").tag(600)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 210)
                    }
                    TimelineView(.animation(paused: particleCount == 0)) { tl in
                        let t = tl.date.timeIntervalSinceReferenceDate
                        Canvas { ctx, size in
                            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.85)))
                            guard particleCount > 0 else { return }
                            for i in 0..<particleCount {
                                let fi = Double(i)
                                let x = (sin(t * 1.4 + fi * 0.37) * 0.45 + 0.5) * size.width
                                let y = (cos(t * 1.1 + fi * 0.53) * 0.42 + 0.5) * size.height
                                let rect = CGRect(x: x - 3, y: y - 3, width: 6, height: 6)
                                ctx.fill(Path(ellipseIn: rect), with: .color(Color(hue: (fi / Double(particleCount)), saturation: 0.85, brightness: 1.0)))
                            }
                        }
                    }
                    .frame(height: 110)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding(14)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
            }
            .padding(16)
        }
        .sheet(isPresented: $showGlassSheet) {
            VStack(spacing: 16) {
                Capsule().fill(Color.secondary.opacity(0.4)).frame(width: 40, height: 5).padding(.top, 8)
                Text("Blurred Detent Sheet")
                    .font(.title3.bold())
                Text("Tests presentationDetents([.medium, .large]) and .presentationBackground(.ultraThinMaterial).")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Button("Close Sheet") { showGlassSheet = false }
                    .buttonStyle(.borderedProminent)
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(.ultraThinMaterial)
        }
        .fullScreenCover(isPresented: $showFullCover) {
            ZStack {
                Color.indigo.ignoresSafeArea()
                VStack(spacing: 16) {
                    Text("FullScreenCover Active")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                    Button("Dismiss") { showFullCover = false }
                        .buttonStyle(.borderedProminent)
                        .tint(.black)
                }
            }
        }
        .alert("Native Alert Test", isPresented: $showAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("UIAlertController bridge renders natively.")
        }
        .confirmationDialog("Action Sheet Test", isPresented: $showDialog) {
            Button("Option A") {}
            Button("Destructive Action", role: .destructive) {}
            Button("Cancel", role: .cancel) {}
        }
    }
}
