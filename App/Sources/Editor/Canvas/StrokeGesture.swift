import UIKit
import UIKit.UIGestureRecognizerSubclass

/// One finger drawing or dragging. Keeps every touch from the very first one, so lines start exactly where the finger did,
/// and steps aside as soon as a second finger lands, because two fingers zoom.
final class StrokeGesture: UIGestureRecognizer {
    struct Sample { let point: CGPoint; let time: TimeInterval }
    private(set) var samples: [Sample] = []
    var start: CGPoint { samples.first?.point ?? .zero }
    var latest: CGPoint { samples.last?.point ?? .zero }
    /// How far the finger moves before it counts as a drag. At zero it counts from the moment it lands,
    /// nothing else can take the finger away, and other fingers change nothing.
    var slop: CGFloat = 5
    private var finger: UITouch?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if finger == nil, touches.count == 1 || slop == 0, let touch = touches.first {
            finger = touch
            samples = [sample(touch)]
            if slop == 0 { state = .began }
            return
        }
        if slop > 0 {
            if state == .possible { state = .failed; return }
            // A second finger right after the first means a zoom was intended all along.
            if let first = samples.first, let last = samples.last, last.time - first.time < 0.2 { state = .cancelled; return }
        }
        for t in touches { ignore(t, for: event) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        // Fast strokes have more touches than frames.
        for t in event.coalescedTouches(for: finger) ?? [finger] { samples.append(sample(t)) }
        if state == .possible {
            let d = hypot(latest.x - start.x, latest.y - start.y)
            if d >= slop { state = .began }
        } else { state = .changed }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        state = state == .possible ? .failed : .ended
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let finger, touches.contains(finger) else { return }
        state = state == .possible ? .failed : .cancelled
    }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { slop > 0 && super.canBePrevented(by: other) }
    override func reset() { finger = nil; samples = [] }
    private func sample(_ t: UITouch) -> Sample { Sample(point: t.preciseLocation(in: view), time: t.timestamp) }
}
