import AppKit
import SwiftUI

final class DictationPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class OverlayWindowController {
    private var panel: DictationPanel?
    private let appState: AppState

    init(appState: AppState) {
        self.appState = appState
    }

    func update(for phase: DictationPhase) {
        switch phase {
        case .idle:
            hide()
        case .recording, .processing, .copiedToast, .errorToast:
            show()
        }
    }

    private func show() {
        if panel == nil {
            let rect = NSRect(x: 0, y: 0, width: 356, height: 108)
            let p = DictationPanel(contentRect: rect)
            let hosting = NSHostingView(rootView: OverlayHUDView(appState: appState))
            hosting.frame = rect
            hosting.autoresizingMask = [.width, .height]
            p.contentView = hosting
            self.panel = p
        }

        guard let panel = panel else { return }
        positionPanelOnActiveScreen(panel)
        panel.orderFrontRegardless()
    }

    private func hide() {
        panel?.orderOut(nil)
    }

    private func positionPanelOnActiveScreen(_ panel: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        guard let screen = screen else { return }

        let visible = screen.visibleFrame
        let size = panel.frame.size
        let x = visible.midX - size.width / 2
        // Pozycja elegancko nieco powyżej dolnej krawędzi, dobrze widoczna i nie zasłania środka
        let y = visible.minY + max(96, visible.height * 0.16)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

struct OverlayHUDView: View {
    @ObservedObject var appState: AppState
    @State private var pulsePhase: CGFloat = 0

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(red: 0.10, green: 0.10, blue: 0.12).opacity(0.94))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 1)
                )

            switch appState.phase {
            case .recording:
                recordingContent
            case .processing(let status):
                processingContent(status: status)
            case .copiedToast(let msg):
                toastContent(icon: "checkmark.circle.fill", color: Color(red: 0.30, green: 0.85, blue: 0.55), text: msg)
            case .errorToast(let msg):
                toastContent(icon: "exclamationmark.triangle.fill", color: Color(red: 1.0, green: 0.55, blue: 0.25), text: msg)
            case .idle:
                EmptyView()
            }
        }
        .frame(width: 356, height: 108)
    }

    private var recordingContent: some View {
        VStack(spacing: 0) {
            // Fala dźwiękowa inspirowana Superwhisper
            WaveformBarsView(bars: appState.waveformBars, tint: .white)
                .frame(height: 54)
                .padding(.horizontal, 18)
                .padding(.top, 10)

            Divider()
                .background(Color.white.opacity(0.08))
                .padding(.top, 4)

            HStack(spacing: 10) {
                Button(action: { appState.cycleMode() }) {
                    HStack(spacing: 6) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color(red: 0.96, green: 0.35, blue: 0.35))
                        Text(appState.activeMode.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.92))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Kliknij, aby przełączyć tryb dyktowania")

                Spacer()

                Button(action: { appState.stopRecording() }) {
                    HStack(spacing: 4) {
                        Text("Stop")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.65))
                        KeyCap(label: "⌥")
                        KeyCap(label: "Space")
                    }
                }
                .buttonStyle(.plain)

                Button(action: { appState.cancelDictation() }) {
                    HStack(spacing: 4) {
                        Text("Anuluj")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.65))
                        KeyCap(label: "esc")
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func processingContent(status: String) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text(status)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.white.opacity(0.92))
            }
            Text("\(appState.activeMode.name)  •  \(appState.friendlyModelName(for: appState.effectiveSTTModel))")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.50))
                .lineLimit(1)
        }
        .padding(.horizontal, 18)
    }

    private func toastContent(icon: String, color: Color, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(color)
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white.opacity(0.95))
                .multilineTextAlignment(.leading)
                .lineLimit(2)
        }
        .padding(.horizontal, 20)
    }
}

struct WaveformBarsView: View {
    let bars: [CGFloat]
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let count = max(1, bars.count)
            let spacing: CGFloat = 3
            let barWidth = max(2, (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            let maxHeight = geo.size.height

            HStack(alignment: .center, spacing: spacing) {
                ForEach(0..<count, id: \.self) { idx in
                    // Lekka kopuła w środku (wyższe słupki pośrodku, delikatniejsze na brzegach jak w Superwhisper)
                    let normPos = abs(CGFloat(idx) - CGFloat(count - 1) / 2.0) / (CGFloat(count) / 2.0)
                    let envelope = max(0.28, 1.0 - normPos * 0.68)
                    let h = max(3, bars[idx] * envelope * maxHeight)

                    Capsule(style: .continuous)
                        .fill(tint.opacity(0.35 + Double(bars[idx]) * 0.65))
                        .frame(width: barWidth, height: h)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct KeyCap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundColor(.white.opacity(0.85))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.white.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}
