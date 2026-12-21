// bench-app/Sources/CapabilityAuditView.swift
import AVFoundation
import CoreHaptics
import CryptoKit
import LocalAuthentication
import Metal
import Security
import SwiftUI
import UIKit

struct AuditItem: Identifiable, Codable {
    var id: String { name }
    let name: String
    let status: String // PASS, WARN, FAIL
    let durationMs: Double
    let detail: String
}

struct AuditReportPayload: Codable {
    let timestamp: String
    let systemVersion: String
    let deviceModel: String
    let currentFps: Int
    let avgFrameMs: Double
    let items: [AuditItem]
}

struct CapabilityAuditView: View {
    @EnvironmentObject var monitor: FPSMonitor
    @State private var results: [AuditItem] = []
    @State private var running = false
    @State private var savedPaths: String = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Automated iOS Audit")
                            .font(.title2.bold())
                        Text("12 subsystem probes (GPU, Blur, Crypto, Keychain, APFS, Auth, Net)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Button {
                    Task { await runAllAudits() }
                } label: {
                    HStack {
                        if running {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "play.fill")
                        }
                        Text(running ? "Running Probes..." : "Run Full 12-Point Audit")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(.purple)
                .disabled(running)
                .accessibilityIdentifier("btn_run_audit")

                if !savedPaths.isEmpty {
                    Text(savedPaths)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.green)
                }

                ForEach(results) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Text(item.status)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(badgeColor(item.status).opacity(0.22))
                            .foregroundStyle(badgeColor(item.status))
                            .clipShape(Capsule())

                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(item.name)
                                    .font(.subheadline.bold())
                                Spacer()
                                Text(String(format: "%.1f ms", item.durationMs))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .background(Color.secondary.opacity(0.11), in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .padding(16)
        }
    }

    private func badgeColor(_ status: String) -> Color {
        switch status {
        case "PASS": return .green
        case "WARN": return .yellow
        default: return .red
        }
    }

    @MainActor
    private func runAllAudits() async {
        running = true
        results = []

        var out: [AuditItem] = []

        // 1. Metal Device & Command Queue
        out.append(measure("1. Metal Device & Queue") {
            guard let dev = MTLCreateSystemDefaultDevice() else {
                return ("FAIL", "MTLCreateSystemDefaultDevice() returned nil")
            }
            guard let q = dev.makeCommandQueue(), let cmd = q.makeCommandBuffer() else {
                return ("FAIL", "Failed to create MTLCommandQueue/Buffer on \(dev.name)")
            }
            cmd.commit()
            cmd.waitUntilCompleted()
            return ("PASS", "GPU='\(dev.name)' unifiedMem=\(dev.hasUnifiedMemory)")
        })

        // 2. Metal Runtime MSL Shader + Offscreen Pixel Readback
        out.append(measure("2. Metal Offscreen Shader & Readback") {
            guard let dev = MTLCreateSystemDefaultDevice(),
                  let q = dev.makeCommandQueue() else {
                return ("FAIL", "No Metal device")
            }
            let src = """
            #include <metal_stdlib>
            using namespace metal;
            vertex float4 v_full(uint vid [[vertex_id]]) {
                float2 p[3] = { float2(-1,-1), float2(3,-1), float2(-1,3) };
                return float4(p[vid], 0, 1);
            }
            fragment float4 f_solid() { return float4(0.25, 0.75, 0.5, 1.0); }
            """
            do {
                let lib = try dev.makeLibrary(source: src, options: nil)
                let pDesc = MTLRenderPipelineDescriptor()
                pDesc.vertexFunction = lib.makeFunction(name: "v_full")
                pDesc.fragmentFunction = lib.makeFunction(name: "f_solid")
                pDesc.colorAttachments[0].pixelFormat = .rgba8Unorm
                let pipe = try dev.makeRenderPipelineState(descriptor: pDesc)

                let tDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 32, height: 32, mipmapped: false)
                tDesc.usage = [.renderTarget, .shaderRead]
                tDesc.storageMode = .shared
                guard let tex = dev.makeTexture(descriptor: tDesc) else {
                    return ("FAIL", "Could not allocate shared texture")
                }
                let rp = MTLRenderPassDescriptor()
                rp.colorAttachments[0].texture = tex
                rp.colorAttachments[0].loadAction = .clear
                rp.colorAttachments[0].storeAction = .store
                rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

                guard let cmd = q.makeCommandBuffer(),
                      let enc = cmd.makeRenderCommandEncoder(descriptor: rp) else {
                    return ("FAIL", "Encoder creation failed")
                }
                enc.setRenderPipelineState(pipe)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
                cmd.commit()
                cmd.waitUntilCompleted()

                var px = [UInt8](repeating: 0, count: 4)
                tex.getBytes(&px, bytesPerRow: 32 * 4, from: MTLRegionMake2D(16, 16, 1, 1), mipmapLevel: 0)
                let ok = px[0] > 40 && px[1] > 160 && px[2] > 100 && px[3] == 255
                return (ok ? "PASS" : "WARN", "RGBA readback=(\(px[0]),\(px[1]),\(px[2]),\(px[3]))")
            } catch {
                return ("FAIL", error.localizedDescription)
            }
        })

        // 3. UIKit Blur Snapshot
        out.append(measure("3. UIKit UIVisualEffectView Snapshot") {
            let container = UIView(frame: CGRect(x: 0, y: 0, width: 160, height: 160))
            container.backgroundColor = .systemPurple
            let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
            blur.frame = container.bounds
            container.addSubview(blur)
            let renderer = UIGraphicsImageRenderer(size: container.bounds.size)
            let img = renderer.image { _ in
                container.drawHierarchy(in: container.bounds, afterScreenUpdates: true)
            }
            return (img.size.width == 160 ? "PASS" : "FAIL", "Rendered \(Int(img.size.width))x\(Int(img.size.height)) blur hierarchy")
        })

        // 4. SwiftUI ImageRenderer
        out.append(measure("4. SwiftUI ImageRenderer Rasterizer") {
            let sample = ZStack {
                LinearGradient(colors: [.purple, .cyan], startPoint: .top, endPoint: .bottom)
                Text("Bench").font(.headline).padding(8).background(.ultraThinMaterial)
            }.frame(width: 120, height: 80)
            let renderer = ImageRenderer(content: sample)
            renderer.scale = 2.0
            if let uiImg = renderer.uiImage {
                return ("PASS", "Rasterized \(Int(uiImg.size.width))x\(Int(uiImg.size.height)) pt @ 2x")
            }
            return ("FAIL", "ImageRenderer returned nil")
        })

        // 5. CoreAnimation Live FPS Check
        out.append(AuditItem(
            name: "5. CoreAnimation Frame Pacing",
            status: monitor.fps >= 30 ? "PASS" : (monitor.fps >= 15 ? "WARN" : "FAIL"),
            durationMs: monitor.avgFrameMs,
            detail: "Live FPS=\(monitor.fps), avg=\(String(format: "%.1f", monitor.avgFrameMs))ms, max=\(String(format: "%.1f", monitor.worstFrameMs))ms (BGAnim=\(monitor.animatedBackdrop))"
        ))

        // 6. CryptoKit AES-GCM 4 MB Throughput
        out.append(measure("6. CryptoKit AES-GCM (4 MB)") {
            let plain = Data(repeating: 0xA5, count: 4 * 1024 * 1024)
            let key = SymmetricKey(size: .bits256)
            do {
                let sealed = try AES.GCM.seal(plain, using: key)
                let opened = try AES.GCM.open(sealed, using: key)
                return (opened.count == plain.count ? "PASS" : "FAIL", "4 MB AES-256-GCM seal+open verified")
            } catch {
                return ("FAIL", error.localizedDescription)
            }
        })

        // 7. Keychain SecItem CRUD
        out.append(measure("7. Keychain Services (securityd)") {
            let service = "com.vproject.ioscapabilitybench.audit"
            let account = "test_key"
            let secret = Data("vphone-keychain-ok".utf8)
            let baseQuery: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account
            ]
            SecItemDelete(baseQuery as CFDictionary)
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = secret
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                return ("FAIL", "SecItemAdd OSStatus=\(addStatus)")
            }
            var readQuery = baseQuery
            readQuery[kSecReturnData as String] = true
            readQuery[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let readStatus = SecItemCopyMatching(readQuery as CFDictionary, &item)
            SecItemDelete(baseQuery as CFDictionary)
            if readStatus == errSecSuccess, let data = item as? Data, data == secret {
                return ("PASS", "SecItemAdd + CopyMatching + Delete succeeded")
            }
            return ("FAIL", "SecItemCopyMatching OSStatus=\(readStatus)")
        })

        // 8. APFS Sandbox File Write + Fsync (8 MB)
        out.append(measure("8. APFS Disk Write + Fsync (8 MB)") {
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let fileURL = docs.appendingPathComponent("io_bench.bin")
            let buf = Data(repeating: 0x5A, count: 8 * 1024 * 1024)
            do {
                try buf.write(to: fileURL, options: .atomic)
                let fh = try FileHandle(forUpdating: fileURL)
                try fh.synchronize()
                try fh.close()
                let readBack = try Data(contentsOf: fileURL)
                try? FileManager.default.removeItem(at: fileURL)
                return (readBack.count == buf.count ? "PASS" : "FAIL", "8 MB atomic write + fsync + readback ok")
            } catch {
                return ("FAIL", error.localizedDescription)
            }
        })

        // 9. Biometrics / LocalAuthentication
        out.append(measure("9. Biometrics (LAContext)") {
            let ctx = LAContext()
            var err: NSError?
            let bio = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
            var passErr: NSError?
            let owner = ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &passErr)
            if bio {
                return ("PASS", "Biometrics available (\(ctx.biometryType.rawValue))")
            }
            return ("WARN", "Biometrics=\(bio) (\(err?.localizedDescription ?? "none")); PasscodeAuth=\(owner)")
        })

        // 10. CoreHaptics & AVAudioSession
        out.append(measure("10. Haptics & AudioSession") {
            let haptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
            let audio = CHHapticEngine.capabilitiesForHardware().supportsAudio
            do {
                try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default)
                try AVAudioSession.sharedInstance().setActive(true)
                return ("PASS", "AVAudioSession active | HW Haptics=\(haptics), Audio=\(audio)")
            } catch {
                return ("WARN", "AudioSession error: \(error.localizedDescription) | Haptics=\(haptics)")
            }
        })

        // 11. UIPasteboard Clipboard
        out.append(measure("11. UIPasteboard Clipboard") {
            let token = "bench-clip-\(Int.random(in: 1000...9999))"
            UIPasteboard.general.string = token
            let got = UIPasteboard.general.string
            return (got == token ? "PASS" : "WARN", "Clipboard roundtrip='\(got ?? "nil")'")
        })

        // 12. URLSession HTTPS Networking
        let netStart = CACurrentMediaTime()
        var netItem: AuditItem
        do {
            var req = URLRequest(url: URL(string: "https://www.apple.com")!)
            req.httpMethod = "HEAD"
            req.timeoutInterval = 8
            let (_, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let ms = (CACurrentMediaTime() - netStart) * 1000.0
            netItem = AuditItem(name: "12. URLSession HTTPS TLS", status: (200..<400).contains(code) ? "PASS" : "WARN", durationMs: ms, detail: "HEAD https://www.apple.com -> HTTP \(code)")
        } catch {
            let ms = (CACurrentMediaTime() - netStart) * 1000.0
            netItem = AuditItem(name: "12. URLSession HTTPS TLS", status: "FAIL", durationMs: ms, detail: error.localizedDescription)
        }
        out.append(netItem)

        self.results = out
        saveAuditReport(out)
        running = false
    }

    private func measure(_ name: String, block: () -> (String, String)) -> AuditItem {
        let t0 = CACurrentMediaTime()
        let (status, detail) = block()
        let ms = (CACurrentMediaTime() - t0) * 1000.0
        return AuditItem(name: name, status: status, durationMs: ms, detail: detail)
    }

    private func saveAuditReport(_ items: [AuditItem]) {
        let payload = AuditReportPayload(
            timestamp: ISO8601DateFormatter().string(from: Date()),
            systemVersion: UIDevice.current.systemVersion,
            deviceModel: UIDevice.current.model,
            currentFps: monitor.fps,
            avgFrameMs: monitor.avgFrameMs,
            items: items
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(payload) else { return }

        var written: [String] = []
        let docsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ios_bench_audit.json")
        if (try? data.write(to: docsURL, options: .atomic)) != nil {
            written.append("Documents/ios_bench_audit.json")
        }
        let tmpURL = URL(fileURLWithPath: "/tmp/ios_bench_audit.json")
        if (try? data.write(to: tmpURL, options: .atomic)) != nil {
            written.append("/tmp/ios_bench_audit.json")
        }
        savedPaths = "Saved report: " + written.joined(separator: ", ")
    }
}
