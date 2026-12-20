import UIKit

final class ChatStarRainView: UIView {
    static func matches(_ text: String) -> Bool {
        return text.contains("想你了") || text.contains("我想你") || text.range(of: "I miss you", options: .caseInsensitive) != nil
    }

    static func play(in host: UIView, frame: CGRect) {
        guard !UIAccessibility.isReduceMotionEnabled, frame.height > 0, frame.width > 0 else { return }
        let rain: ChatStarRainView
        if let current = host.subviews.compactMap({ $0 as? ChatStarRainView }).first {
            rain = current
            rain.frame = frame
        } else {
            rain = ChatStarRainView(frame: frame)
            rain.isUserInteractionEnabled = false
            rain.clipsToBounds = true
            rain.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            host.addSubview(rain)
        }
        rain.scatter()
    }

    private func scatter() {
        let sparkle = "✨" as NSString
        let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 30)]
        let image = UIGraphicsImageRenderer(size: CGSize(width: 44, height: 44)).image { _ in
            let size = sparkle.size(withAttributes: attributes)
            sparkle.draw(at: CGPoint(x: (44 - size.width) / 2, y: (44 - size.height) / 2), withAttributes: attributes)
        }

        let start = self.layer.convertTime(CACurrentMediaTime(), from: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let stars = (0 ..< 36).map { _ in CALayer() }
        CATransaction.setCompletionBlock { [weak self] in
            stars.forEach { $0.removeFromSuperlayer() }
            if self?.layer.sublayers?.isEmpty != false {
                self?.removeFromSuperview()
            }
        }
        for (i, star) in stars.enumerated() {
            let size = CGFloat.random(in: 20 ... 44)
            star.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            star.contents = image.cgImage
            star.contentsScale = image.scale
            star.opacity = 0
            self.layer.addSublayer(star)

            let x = (CGFloat(i) + 0.5) * self.bounds.width / 36
            let drift = CGFloat.random(in: -34 ... 34)
            let fall = CAKeyframeAnimation(keyPath: "position")
            let height = self.bounds.height + 40
            fall.values = (0 ... 30).map { step -> NSValue in
                let t = CGFloat(step) / 30
                let y = height * (0.62 * t + 0.38 * t * t) - 20
                return NSValue(cgPoint: CGPoint(x: x + drift * sin(t * 2 * .pi), y: y))
            }
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = CGFloat.random(in: -4 ... 4)
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.1, 0.81, 1]
            let group = CAAnimationGroup()
            group.duration = Double.random(in: 1.65 ... 2.45)
            group.beginTime = start + Double.random(in: 0 ... 0.85)
            for animation in [fall, spin, fade] {
                animation.duration = group.duration
            }
            group.animations = [fall, spin, fade]
            star.add(group, forKey: "rain")
        }
        CATransaction.commit()
    }
}
