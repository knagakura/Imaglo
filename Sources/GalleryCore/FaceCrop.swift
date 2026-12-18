import Foundation

public enum FaceCrop {
    /// Vision reports normalized boxes from the bottom left; CGImage crops from the top left.
    public static func square(in size: CGSize, faces: [CGRect]) -> CGRect {
        let side = min(size.width, size.height)
        let bounds = CGRect(origin: .zero, size: size)
        let boxes = faces.compactMap { face -> CGRect? in
            let box = CGRect(x: face.minX * size.width, y: (1 - face.maxY) * size.height,
                             width: face.width * size.width, height: face.height * size.height)
                .intersection(bounds)
            return box.isEmpty ? nil : box
        }
        func distance(_ box: CGRect) -> CGFloat {
            let x = box.midX - bounds.midX, y = box.midY - bounds.midY
            return x * x + y * y
        }
        var focus = boxes.reduce(CGRect.null) { $0.union($1) }
        if focus.isNull || focus.width > side || focus.height > side {
            focus = boxes.max { a, b in
                let first = a.width * a.height, second = b.width * b.height
                return first == second ? distance(a) > distance(b) : first < second
            } ?? bounds
        }
        let x = min(max(0, (focus.midX - side / 2).rounded()), size.width - side)
        let y = min(max(0, (focus.midY - side / 2).rounded()), size.height - side)
        return CGRect(x: x, y: y, width: side, height: side)
    }
}
