import AVFoundation
import SwiftUI
import UIKit

/// The live picture with the outline of the page on it.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let quad: ScanQuad?
    /// 0 to 1 while the page is held still.
    let progress: Double
    func makeUIView(context: Context) -> CameraPreviewView {
        let v = CameraPreviewView()
        v.preview.session = session
        return v
    }
    func updateUIView(_ v: CameraPreviewView, context: Context) { v.show(quad, progress: progress) }
}

final class CameraPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    private let outline = CAShapeLayer()
    private var quad: ScanQuad?
    private var progress = 0.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        preview.videoGravity = .resizeAspectFill
        outline.lineWidth = 2.5
        outline.lineJoin = .round
        outline.strokeColor = UIColor(Theme.crimsonFill).cgColor
        preview.addSublayer(outline)
        isAccessibilityElement = true
        accessibilityLabel = "Camera picture"
        accessibilityTraits = .image
    }
    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    func show(_ q: ScanQuad?, progress: Double) {
        quad = q; self.progress = progress
        accessibilityValue = q == nil ? "No page in view" : "Page in view"
        redraw()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        if let c = preview.connection, c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
        redraw()
    }
    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        outline.frame = bounds
        guard let quad, bounds.width > 0 else { outline.path = nil; return }
        let path = UIBezierPath()
        for (i, p) in quad.corners.enumerated() {
            // The outline is in the camera's own coordinates, which is what this expects.
            let at = preview.layerPointConverted(fromCaptureDevicePoint: p)
            if i == 0 { path.move(to: at) } else { path.addLine(to: at) }
        }
        path.close()
        outline.path = path.cgPath
        outline.fillColor = UIColor(Theme.crimsonFill).withAlphaComponent(0.08 + 0.18 * CGFloat(progress)).cgColor
    }
}
