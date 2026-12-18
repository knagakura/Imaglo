import Foundation
import GalleryCore
import Testing

@Test func squareCropUsesUprightFaceCoordinates() {
    let portrait = CGSize(width: 100, height: 400)
    let high = CGRect(x: 0.4, y: 0.7, width: 0.2, height: 0.1)
    #expect(FaceCrop.square(in: portrait, faces: [high]) == CGRect(x: 0, y: 50, width: 100, height: 100))
    #expect(FaceCrop.square(in: portrait, faces: []).minY == 150)
    let square = CGSize(width: 300, height: 300)
    #expect(FaceCrop.square(in: square, faces: [high]) == CGRect(origin: .zero, size: square))
}

@Test func squareCropPrioritizesGroupThenLargestThenNearest() {
    let wide = CGSize(width: 400, height: 100)
    func crop(_ boxes: CGRect...) -> CGFloat { FaceCrop.square(in: wide, faces: boxes).minX }
    let right = CGRect(x: 0.9, y: 0.2, width: 0.1, height: 0.4)
    let center = CGRect(x: 0.5, y: 0.2, width: 0.1, height: 0.4)
    let nearby = CGRect(x: 0.65, y: 0.1, width: 0.05, height: 0.2)
    let left = CGRect(x: 0, y: 0.1, width: 0.15, height: 0.4)
    #expect(crop(right) == 300)
    #expect(crop(center, nearby) == 190)
    #expect(crop(center, right) == 170)
    #expect(crop(right, center, left) == 0)
    #expect(crop(.zero) == 150)
}
