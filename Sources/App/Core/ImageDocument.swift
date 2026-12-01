import Foundation
import CoreGraphics

/// The image being viewed/edited. Edits replace `image` and are undoable; the file on disk is untouched until saved.
public final class ImageDocument {
    public private(set) var url: URL?
    public private(set) var info: ImageInfo
    public private(set) var image: CGImage
    public let undoManager: UndoManager
    public private(set) var isModified = false
    /// True for images that do not come from a file yet (pasted); Save goes to Save As.
    public internal(set) var isUntitled = false
    /// Set when an edit has changed pixels in a way that needs re-encoding (used to warn about lossy JPEG re-saves).
    public var onChange: (() -> Void)?

    public init(decoded: DecodedImage, undoLevels: Int = 20) {
        url = decoded.info.url
        info = decoded.info
        image = decoded.cgImage
        undoManager = UndoManager()
        undoManager.levelsOfUndo = undoLevels
        undoManager.groupsByEvent = false
    }

    public var pixelWidth: Int { image.width }
    public var pixelHeight: Int { image.height }

    /// Applies a pixel transform as one undoable step. Returns false if the transform failed.
    @discardableResult
    public func apply(_ actionName: String, _ transform: (CGImage) -> CGImage?) -> Bool {
        guard let result = transform(image) else { return false }
        replace(with: result, actionName: actionName, modified: true)
        return true
    }

    func replace(with newImage: CGImage, actionName: String, modified: Bool) {
        let previous = image, wasModified = isModified
        undoManager.beginUndoGrouping()
        undoManager.registerUndo(withTarget: self) { doc in
            doc.replace(with: previous, actionName: actionName, modified: wasModified)
        }
        undoManager.setActionName(actionName)
        undoManager.endUndoGrouping()
        image = newImage
        isModified = modified
        onChange?()
    }

    /// Called after a successful save: the document now matches the file at `url`.
    public func markSaved(to newURL: URL, info newInfo: ImageInfo?) {
        url = newURL
        info = newInfo ?? info
        isModified = false
        isUntitled = false
        onChange?()
    }
}
