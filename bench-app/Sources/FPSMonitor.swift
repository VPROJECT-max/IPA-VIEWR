// bench-app/Sources/FPSMonitor.swift
import Foundation
import QuartzCore
import SwiftUI

final class FPSMonitor: NSObject, ObservableObject {
    @Published var fps: Int = 60
    @Published var avgFrameMs: Double = 16.7
    @Published var worstFrameMs: Double = 16.7
    @Published var animatedBackdrop: Bool = true
    @Published var darkMode: Bool = true

    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var windowStart: CFTimeInterval = 0
    private var frameCount: Int = 0
    private var maxDeltaMs: Double = 0

    override init() {
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        self.displayLink = link
    }

    deinit {
        displayLink?.invalidate()
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        if lastTimestamp == 0 {
            lastTimestamp = now
            windowStart = now
            return
        }
        let dtMs = (now - lastTimestamp) * 1000.0
        lastTimestamp = now
        frameCount += 1
        if dtMs > maxDeltaMs {
            maxDeltaMs = dtMs
        }
        let elapsed = now - windowStart
        if elapsed >= 0.5 {
            let computedFps = Int(round(Double(frameCount) / elapsed))
            let computedAvg = (elapsed * 1000.0) / Double(max(1, frameCount))
            self.fps = computedFps
            self.avgFrameMs = computedAvg
            self.worstFrameMs = maxDeltaMs
            self.frameCount = 0
            self.maxDeltaMs = 0
            self.windowStart = now
        }
    }
}
