import AVFoundation
import SwiftUI

/// The camera's picture with the found joints and object drawn on top.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let snapshot: CameraRelay.Snapshot
    let aspect: Double
    let rotation: Double

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView(frame: .zero)
        view.preview?.session = session
        view.preview?.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) { view.show(snapshot, aspect: aspect, rotation: rotation) }

    static func dismantleUIView(_ view: PreviewView, coordinator: ()) { view.preview?.session = nil }
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var preview: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }

    private let lines = CAShapeLayer()
    private let object = CAShapeLayer()

    private static let bones: [(BodyJoint, BodyJoint)] = [
        (.leftShoulder, .rightShoulder), (.leftHip, .rightHip), (.leftShoulder, .leftHip), (.rightShoulder, .rightHip),
        (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist), (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
        (.leftHip, .leftKnee), (.leftKnee, .leftAnkle), (.rightHip, .rightKnee), (.rightKnee, .rightAnkle)
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        for (shape, color) in [(lines, UIColor(Theme.accent)), (object, UIColor(Theme.success))] {
            shape.strokeColor = color.cgColor
            shape.fillColor = nil
            shape.lineWidth = 4
            shape.lineCap = .round
            shape.lineJoin = .round
            // Without this every change would fade in and trail behind.
            shape.actions = ["path": NSNull()]
            layer.addSublayer(shape)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    func show(_ snapshot: CameraRelay.Snapshot, aspect: Double, rotation: Double) {
        // The screen itself never turns, so its picture is always the portrait one.
        if let connection = preview?.connection, connection.isVideoRotationAngleSupported(90), connection.videoRotationAngle != 90 {
            connection.videoRotationAngle = 90
        }
        let path = UIBezierPath()
        for (a, b) in Self.bones {
            guard let from = snapshot.points[a], let to = snapshot.points[b] else { continue }
            path.move(to: place(from, aspect, rotation))
            path.addLine(to: place(to, aspect, rotation))
        }
        lines.path = path.cgPath
        let outline = UIBezierPath()
        if let held = snapshot.held, held.kind != .palm {
            let up = PicturePoint(cos(held.angle), sin(held.angle)) * (held.height / 2)
            let side = PicturePoint(sin(held.angle), -cos(held.angle)) * (held.width / 2)
            let corners = [held.center + up + side, held.center + up - side, held.center - up - side, held.center - up + side]
            outline.move(to: place(corners[0], aspect, rotation))
            corners.dropFirst().forEach { outline.addLine(to: place($0, aspect, rotation)) }
            outline.close()
        }
        object.path = outline.cgPath
    }

    /// From the upright picture through the sensor's own axes to the screen.
    private func place(_ p: PicturePoint, _ aspect: Double, _ rotation: Double) -> CGPoint {
        let u = 0.5 - p.x / aspect, v = 0.5 - p.y
        let point: CGPoint
        switch Int(rotation.rounded()) {
        case 0: point = CGPoint(x: u, y: v)
        case 180: point = CGPoint(x: 1 - u, y: 1 - v)
        case 270: point = CGPoint(x: 1 - v, y: u)
        default: point = CGPoint(x: v, y: 1 - u)
        }
        return preview?.layerPointConverted(fromCaptureDevicePoint: point) ?? .zero
    }
}
