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
        hasShadow = false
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
            let rect = NSRect(x: 0, y: 0, width: 416, height: 158)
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
        let y = visible.minY + max(84, visible.height * 0.14)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

struct OverlayHUDView: View {
    @ObservedObject var appState: AppState
    @State private var isPulsing = false

    var body: some View {
        ZStack {
            AdaptiveGlassContainer(spacing: 10) {
                switch appState.phase {
                case .recording:
                    recordingGlassCluster
                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                case .processing:
                    processingGlassPill
                        .transition(.scale(scale: 0.90).combined(with: .opacity))
                case .copiedToast(let msg):
                    toastGlassPill(
                        icon: "checkmark.circle.fill",
                        tint: Color.green.opacity(0.22),
                        iconColor: .green,
                        text: msg
                    )
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                case .errorToast(let msg):
                    toastGlassPill(
                        icon: "exclamationmark.triangle.fill",
                        tint: Color.orange.opacity(0.24),
                        iconColor: .orange,
                        text: msg
                    )
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                case .idle:
                    EmptyView()
                }
            }
            .animation(.spring(duration: 0.28, bounce: 0.16), value: appState.phase)
        }
        .frame(width: 416, height: 158)
    }

    /// Zgodny z Apple Liquid Glass HIG: brak zagnieżdżonego szkła na szkle -
    /// oddzielna kapsuła z falą u góry i rząd pływających, interaktywnych szklanych pigułek pod spodem.
    private var recordingGlassCluster: some View {
        VStack(spacing: 8) {
            WaveformBarsView(bars: appState.waveformBars)
                .frame(width: 326, height: 48)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .liquidGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: Color.black.opacity(0.16), radius: 20, x: 0, y: 8)

            HStack(spacing: 8) {
                Button(action: { appState.cycleMode() }) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 7, height: 7)
                            .scaleEffect(isPulsing ? 1.25 : 0.85)
                            .opacity(isPulsing ? 1.0 : 0.55)
                        Text(appState.activeMode.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .liquidGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                .help("Kliknij, aby przełączyć tryb dyktowania")

                Spacer(minLength: 8)

                Button(action: { appState.stopRecording() }) {
                    HStack(spacing: 4) {
                        Text("Stop")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        KeyCap(label: "⌥")
                        KeyCap(label: "Space")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .liquidGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)

                Button(action: { appState.cancelDictation() }) {
                    HStack(spacing: 4) {
                        Text("Anuluj")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        KeyCap(label: "esc")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .liquidGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
            }
            .frame(width: 362)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.75).repeatForever(autoreverses: true)) {
                isPulsing = true
            }
        }
        .onDisappear {
            isPulsing = false
        }
    }

    private var processingGlassPill: some View {
        ProcessingWaveView()
            .frame(width: 78, height: 24)
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .liquidGlass(in: Capsule(), tint: Color.accentColor.opacity(0.14))
            .shadow(color: Color.black.opacity(0.16), radius: 18, x: 0, y: 8)
    }

    private func toastGlassPill(icon: String, tint: Color, iconColor: Color, text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(iconColor)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .liquidGlass(in: Capsule(), tint: tint)
        .shadow(color: Color.black.opacity(0.16), radius: 18, x: 0, y: 8)
    }
}

struct WaveformBarsView: View {
    let bars: [CGFloat]

    var body: some View {
        GeometryReader { geo in
            let count = max(1, bars.count)
            let spacing: CGFloat = 3
            let barWidth = max(2.2, (geo.size.width - spacing * CGFloat(count - 1)) / CGFloat(count))
            let maxHeight = geo.size.height

            HStack(alignment: .center, spacing: spacing) {
                ForEach(0..<count, id: \.self) { idx in
                    let normPos = abs(CGFloat(idx) - CGFloat(count - 1) / 2.0) / (CGFloat(count) / 2.0)
                    let envelope = max(0.28, 1.0 - normPos * 0.66)
                    let h = max(3.5, bars[idx] * envelope * maxHeight)

                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(0.32 + Double(bars[idx]) * 0.68))
                        .frame(width: barWidth, height: h)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

struct ProcessingWaveView: View {
    private let barCount = 7
    @State private var phase: Double = 0
    private let timer = Timer.publish(every: 0.055, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            ForEach(0..<barCount, id: \.self) { idx in
                let offset = Double(idx) * 0.65
                let wave = (sin(phase - offset) + 1.0) * 0.5 // 0...1
                let centerWeight = 1.0 - abs(Double(idx) - Double(barCount - 1) / 2.0) / Double(barCount) * 0.45
                let height = 6.0 + wave * 18.0 * centerWeight

                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.35 + wave * 0.60))
                    .frame(width: 4.5, height: height)
            }
        }
        .onReceive(timer) { _ in
            withAnimation(.easeInOut(duration: 0.14)) {
                phase += 0.42
            }
        }
    }
}

struct KeyCap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary.opacity(0.88))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
