@preconcurrency import AVFoundation
import AppKit
import CoreGraphics
import OpenSkyDiveCore
import SwiftUI

/// Borderless rounded-rectangle floating webcam preview window shown when `isCameraPreviewOpen == true`.
/// Wraps a live `AVCaptureVideoPreviewLayer` inside a clean rounded container with hover upper-left `×` close button
/// and dynamic multi-display positioning following `orchestrator.activeDisplayID`.
@MainActor
public final class CameraPreviewPanel: NSPanel {
    private var hostingView: NSHostingView<AnyView>?
    private var targetDisplayID: CGDirectDisplayID = 0

    public init() {
        let w: CGFloat = 296 + DesignTokens.Geometry.panelShadowPaddingH * 2
        let h: CGFloat = 222 + DesignTokens.Geometry.panelShadowPaddingV * 2
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: w, height: h),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        configureWindowProperties()
    }

    private func configureWindowProperties() {
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle
        ]
        sharingType = .readOnly
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func present(
        session: AVCaptureSession?,
        displayID: CGDirectDisplayID = CGMainDisplayID(),
        onClose: @escaping () -> Void
    ) {
        let view = CameraPreviewCardView(session: session, onClose: onClose)
        let wrapped = AnyView(view)
        if let hosting = hostingView {
            hosting.rootView = wrapped
        } else {
            let hosting = NSHostingView(rootView: wrapped)
            hosting.wantsLayer = true
            hosting.layer?.backgroundColor = NSColor.clear.cgColor
            hosting.frame = NSRect(origin: .zero, size: frame.size)
            contentView = hosting
            hostingView = hosting
        }

        let displayChanged = (displayID != 0 && targetDisplayID != displayID)
        if !isVisible || displayChanged {
            targetDisplayID = displayID
            positionBottomRight(on: displayID)
        }
        orderFrontRegardless()
    }

    public func updateDisplay(_ displayID: CGDirectDisplayID) {
        guard displayID != 0, displayID != targetDisplayID else { return }
        targetDisplayID = displayID
        if isVisible {
            positionBottomRight(on: displayID)
        }
    }

    public func dismiss() {
        orderOut(nil)
    }

    private func positionBottomRight(on displayID: CGDirectDisplayID) {
        guard let screen = SpatialOverlayPanel.screen(for: displayID) ?? NSScreen.main ?? NSScreen.screens.first else {
            return
        }
        let visible = screen.visibleFrame
        let margin: CGFloat = 24
        let origin = NSPoint(
            x: visible.maxX - frame.width + DesignTokens.Geometry.panelShadowPaddingH - margin,
            y: visible.minY - DesignTokens.Geometry.panelShadowPaddingV + margin
        )
        setFrameOrigin(origin)
    }
}

private struct CameraPreviewCardView: View {
    let session: AVCaptureSession?
    let onClose: () -> Void
    @State private var isHovered: Bool = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack {
                Color(red: 0.08, green: 0.09, blue: 0.12)
                if let session {
                    CameraLayerBridge(session: session)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "video.fill")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                        Text(L10n.t("实时镜头", "Camera Preview"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
            }
            .frame(width: 296, height: 222)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 1.2)
            )
            .shadow(color: Color.black.opacity(0.36), radius: 18, x: 0, y: 8)

            // Hover upper-left circular `×` close button (exact Skydive dismissal pattern)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.black.opacity(0.72)))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 1))
                    .shadow(color: .black.opacity(0.3), radius: 4, x: 0, y: 2)
            }
            .buttonStyle(.plain)
            .offset(x: -7, y: -7)
            .opacity(isHovered ? 1.0 : 0.0)
            .allowsHitTesting(isHovered)
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .help(L10n.t("关闭实时镜头", "Close camera preview"))
        }
        .onHover { isHovered = $0 }
        .padding(.horizontal, DesignTokens.Geometry.panelShadowPaddingH)
        .padding(.vertical, DesignTokens.Geometry.panelShadowPaddingV)
    }
}

private struct CameraLayerBridge: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> CameraPreviewHostNSView {
        let view = CameraPreviewHostNSView()
        view.setSession(session)
        return view
    }

    func updateNSView(_ nsView: CameraPreviewHostNSView, context: Context) {
        nsView.setSession(session)
    }
}

@MainActor
private final class CameraPreviewHostNSView: NSView {
    private var previewLayer: AVCaptureVideoPreviewLayer?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
    }

    func setSession(_ session: AVCaptureSession) {
        if let existing = previewLayer, existing.session === session {
            return
        }
        previewLayer?.removeFromSuperlayer()
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = bounds
        layer?.addSublayer(preview)
        previewLayer = preview
    }

    override func layout() {
        super.layout()
        previewLayer?.frame = bounds
    }
}
