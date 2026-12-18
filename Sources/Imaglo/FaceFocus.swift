import GalleryCore
import Vision

actor FaceFocus {
    static let shared = FaceFocus()
    // Keep results only for a small set of decoded thumbnails, never by file path.
    private let crops = NSCache<CGImage, CGImage>()

    private init() {
        crops.totalCostLimit = 16 * 1024 * 1024
    }

    func square(_ image: CGImage) -> CGImage? {
        guard !Task.isCancelled else { return nil }
        if let crop = crops.object(forKey: image) { return crop }
        let request = VNDetectFaceRectanglesRequest()
        request.preferBackgroundProcessing = true
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up)
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        let size = CGSize(width: image.width, height: image.height)
        let rect = FaceCrop.square(in: size, faces: request.results?.map(\.boundingBox) ?? [])
        guard !Task.isCancelled, let result = image.cropping(to: rect) else { return nil }
        crops.setObject(result, forKey: image, cost: image.bytesPerRow * image.height)
        return result
    }
}
