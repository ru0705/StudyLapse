import UIKit

public struct ScrollCalendarMemory: Identifiable, Hashable {
    public let id: UUID
    public let date: Date
    public let image: UIImage?
    public let videoURL: URL?

    public init(id: UUID = UUID(), date: Date, image: UIImage?) {
        self.init(id: id, date: date, image: image, videoURL: nil)
    }

    public init(id: UUID = UUID(), date: Date, image: UIImage?, videoURL: URL?) {
        self.id = id
        self.date = date
        self.image = image
        self.videoURL = videoURL
    }

    public init(id: UUID = UUID(), date: Date, imageName: String, in bundle: Bundle = .main) {
        self.init(id: id, date: date, image: UIImage(named: imageName, in: bundle, compatibleWith: nil))
    }

    public init(id: UUID = UUID(), date: Date, videoURL: URL, thumbnail: UIImage? = nil) {
        self.init(id: id, date: date, image: thumbnail, videoURL: videoURL)
    }

    public static func == (lhs: ScrollCalendarMemory, rhs: ScrollCalendarMemory) -> Bool {
        lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
