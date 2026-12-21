// bench-app/Sources/ControlsGestureBenchView.swift
import SwiftUI
import UniformTypeIdentifiers

struct ControlsGestureBenchView: View {
    @State private var touchPos: CGPoint = CGPoint(x: 160, y: 65)
    @State private var gestureLog: String = "Touch or drag inside arena"
    @State private var tapCount: Int = 0
    @State private var pinchScale: CGFloat = 1.0
    @State private var segmentChoice: Int = 0
    @State private var sliderVal: Double = 0.5
    @State private var toggleVal: Bool = true
    @State private var stepperVal: Int = 3
    @State private var pickedColor: Color = .purple
    @State private var pickedDate: Date = Date()
    @State private var showFolderImporter: Bool = false
    @State private var importerResult: String = "Not tested yet"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Gestures, Controls & Pickers")
                    .font(.title2.bold())

                // 1. Multi-Gesture Touch & Drag Tracking Arena
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("1. Touch & Drag Arena")
                            .font(.headline)
                        Spacer()
                        Text("Taps: \(tapCount)")
                            .font(.caption.monospaced())
                    }
                    ZStack {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.black.opacity(0.82))
                        Circle()
                            .fill(Color.purple)
                            .frame(width: 28 * pinchScale, height: 28 * pinchScale)
                            .shadow(color: .purple, radius: 8)
                            .position(touchPos)
                        Text(String(format: "(%.1f, %.1f) | %@", touchPos.x, touchPos.y, gestureLog))
                            .font(.caption2.monospaced())
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                            .padding(8)
                    }
                    .frame(height: 130)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { val in
                                touchPos = val.location
                                gestureLog = String(format: "Drag dx=%.0f dy=%.0f", val.translation.width, val.translation.height)
                            }
                            .onEnded { _ in
                                gestureLog = "Touch ended"
                            }
                    )
                    .simultaneousGesture(
                        TapGesture(count: 2).onEnded {
                            tapCount += 2
                            gestureLog = "Double-tap!"
                        }
                    )
                    .simultaneousGesture(
                        TapGesture(count: 1).onEnded {
                            tapCount += 1
                        }
                    )
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { val in
                                pinchScale = min(2.5, max(0.5, val))
                                gestureLog = String(format: "Pinch %.2fx", pinchScale)
                            }
                    )
                }
                .padding(14)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))

                // 2. Files / Folder DocumentPicker (tests NoirVault "Choose USB folder" path!)
                VStack(alignment: .leading, spacing: 8) {
                    Text("2. Files / Folder Importer (UIDocumentPicker)")
                        .font(.headline)
                    HStack {
                        Button("Open Folder / File Picker") {
                            showFolderImporter = true
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.purple)
                        .accessibilityIdentifier("btn_open_file_picker")

                        ShareLink(item: "iOS Capability Bench Share Test") {
                            Label("ShareSheet", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                    }
                    Text("Result: \(importerResult)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))

                // 3. Standard Native Controls
                VStack(alignment: .leading, spacing: 12) {
                    Text("3. Native UIKit / SwiftUI Controls")
                        .font(.headline)

                    Picker("Mode", selection: $segmentChoice) {
                        Text("Alpha").tag(0)
                        Text("Beta").tag(1)
                        Text("Gamma").tag(2)
                    }
                    .pickerStyle(.segmented)

                    Toggle("Haptic / Switch Toggle", isOn: $toggleVal)
                    Stepper("Stepper Value: \(stepperVal)", value: $stepperVal, in: 0...20)

                    HStack {
                        Text("Slider")
                            .font(.subheadline)
                        Slider(value: $sliderVal)
                        Text(String(format: "%.2f", sliderVal))
                            .font(.caption.monospaced())
                    }

                    ColorPicker("System ColorPicker", selection: $pickedColor)
                    DatePicker("Compact DatePicker", selection: $pickedDate, displayedComponents: [.date, .hourAndMinute])
                }
                .padding(14)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 18))
            }
            .padding(16)
        }
        .fileImporter(
            isPresented: $showFolderImporter,
            allowedContentTypes: [.folder, .item],
            allowsMultipleSelection: false
        ) { res in
            switch res {
            case .success(let urls):
                importerResult = "Selected: \(urls.first?.lastPathComponent ?? "none")"
            case .failure(let err):
                importerResult = "Error: \(err.localizedDescription)"
            }
        }
    }
}
