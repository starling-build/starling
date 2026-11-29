// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// Insert > Picture on iPad: the system's own sources instead of an in-app list over the sandbox.
// A sheet offers the Photo Library (PHPicker: no permission prompt, reads only what the user picks) and
// Files (the document picker: iCloud Drive, On My iPad, other apps' folders). Either way the picture
// is copied into a temporary file the editors read as an ordinary path; HEIC and other formats the
// image codec does not decode are re-encoded as JPEG on the way (orientation baked in).

#if os(iOS)
import UIKit
import PhotosUI
import UniformTypeIdentifiers

/// One pick in flight: it is the delegate of whichever picker the user chose, and keeps itself alive until done.
/// `media` nil picks a picture; otherwise the types of a video or sound clip, copied as they are.
final class PicturePick: NSObject, PHPickerViewControllerDelegate, UIDocumentPickerDelegate,
                         UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private let dir: URL
    private let media: [UTType]?
    private var finish: ((String?) -> Void)?
    private var keep: PicturePick?

    init(media: [UTType]? = nil, finish: @escaping (String?) -> Void) {
        self.media = media
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(media == nil ? "Pictures" : "Media", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        self.finish = finish
        super.init()
        keep = self
    }

    private func end(_ path: String?) {
        let f = finish
        finish = nil
        keep = nil
        DispatchQueue.main.async { f?(path) }
    }

    /// `url` (a file we may read now) copied to the temp directory under `name`, converted if the codec can't read it.
    private func take(_ url: URL, name: String) -> String? {
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let ext = (name as NSString).pathExtension.lowercased()
            // (A photo whose EXIF turns it, an iPhone's as a rule, is redrawn upright: see `upright`.)
            let turned = ["jpg", "jpeg"].contains(ext) && media == nil
                ? UIImage(contentsOfFile: url.path).flatMap { $0.imageOrientation == .up ? nil : $0 } : nil
            if turned == nil, media != nil || ["png", "jpg", "jpeg", "gif", "bmp", "webp"].contains(ext) {
                let to = dir.appendingPathComponent(name)
                try FileManager.default.copyItem(at: url, to: to)
                return to.path
            }
            guard let image = turned ?? UIImage(contentsOfFile: url.path), let jpeg = upright(image).jpegData(compressionQuality: 0.92) else { return nil }
            let to = dir.appendingPathComponent(((name as NSString).deletingPathExtension) + ".jpg")
            try jpeg.write(to: to)
            return to.path
        } catch {
            return nil
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let item = results.first?.itemProvider else { end(nil); return }
        // A video from Photos comes as a QuickTime movie (.mov), which Slides plays and PowerPoint keeps.
        item.loadFileRepresentation(forTypeIdentifier: (media == nil ? UTType.image : UTType.movie).identifier) { url, _ in
            // The file is the system's, and gone when this block returns: copy it here. The block holds the pick
            // strongly: it may be the only owner once the picker is gone, and end() lets it go.
            guard let url else { self.end(nil); return }
            self.end(self.take(url, name: url.lastPathComponent))
        }
    }

    /// A picture (or clip) dragged in from another app: the same copy-and-convert as a pick.
    func receive(_ provider: NSItemProvider, type: UTType = .image) {
        provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
            // Strong on purpose: a drop's pick has no other owner while the file loads.
            guard let url else { self.end(nil); return }
            self.end(self.take(url, name: url.lastPathComponent))
        }
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { end(nil); return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        end(take(url, name: url.lastPathComponent))
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { end(nil) }

    /// The image redrawn with its pixels upright. `jpegData` alone keeps the sensor's pixels and writes the turn as an
    /// EXIF orientation, which the editors' decoder does not apply (a photo showed upside down); the shared insert
    /// code turns such a JPEG too (PictureOrientation), this is the native way on the iPad.
    private func upright(_ image: UIImage) -> UIImage {
        guard image.imageOrientation != .up else { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }
    }

    // The camera: the photo comes back as an image, saved upright as a JPEG.
    func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        picker.dismiss(animated: true)
        guard let image = info[.originalImage] as? UIImage, let jpeg = upright(image).jpegData(compressionQuality: 0.92) else { end(nil); return }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let to = dir.appendingPathComponent("Photo.jpg")
            try jpeg.write(to: to)
            end(to.path)
        } catch {
            end(nil)
        }
    }
    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true)
        end(nil)
    }

    func presentCamera(over presenter: UIViewController) {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier]
        picker.delegate = self
        presenter.present(picker, animated: true)
    }
    func cancel() { end(nil) }

    func presentPhotos(over presenter: UIViewController) {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = media == nil ? .images : .videos
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    func presentFiles(over presenter: UIViewController) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: media ?? [.image], asCopy: true)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }
}

/// A picture dropped on the editor (from Photos, Files, Safari, any app that drags an image, in Split View or
/// Slide Over beside this one): copied to a temporary file and handed to `onPicture`. A video or sound clip goes to
/// `onMedia` the same way, while `takesMedia` says the open editor plays them (Slides).
final class PictureDropDelegate: NSObject, UIDropInteractionDelegate {
    private let onPicture: (String) -> Void
    private let takesMedia: () -> Bool
    private let onMedia: (String) -> Void
    private static let mediaTypes: [UTType] = [.movie, .audio]
    init(onPicture: @escaping (String) -> Void, takesMedia: @escaping () -> Bool = { false }, onMedia: @escaping (String) -> Void = { _ in }) {
        self.onPicture = onPicture
        self.takesMedia = takesMedia
        self.onMedia = onMedia
    }

    func dropInteraction(_ interaction: UIDropInteraction, canHandle session: UIDropSession) -> Bool {
        session.hasItemsConforming(toTypeIdentifiers: [UTType.image.identifier])
            || (takesMedia() && session.hasItemsConforming(toTypeIdentifiers: Self.mediaTypes.map(\.identifier)))
    }

    func dropInteraction(_ interaction: UIDropInteraction, sessionDidUpdate session: UIDropSession) -> UIDropProposal {
        UIDropProposal(operation: .copy)
    }

    func dropInteraction(_ interaction: UIDropInteraction, performDrop session: UIDropSession) {
        if let item = session.items.first(where: { $0.itemProvider.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) {
            PicturePick(finish: { [onPicture] path in if let path { onPicture(path) } }).receive(item.itemProvider)
            return
        }
        guard takesMedia() else { return }
        for item in session.items {
            guard let type = Self.mediaTypes.first(where: { item.itemProvider.hasItemConformingToTypeIdentifier($0.identifier) }) else { continue }
            PicturePick(media: Self.mediaTypes, finish: { [onMedia] path in if let path { onMedia(path) } }).receive(item.itemProvider, type: type)
            return
        }
    }
}

enum PicturePicker {
    /// Asks the user where the picture comes from, then calls `done` with the path of a temporary copy (nil if
    /// cancelled or it could not be read). `anchor` is the view the sheet points at on iPad.
    static func choose(over presenter: UIViewController, anchor: CGRect, done: @escaping (String?) -> Void) {
        let pick = PicturePick(finish: done)
        let sheet = UIAlertController(title: "Insert Picture", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Photo Library", style: .default) { _ in pick.presentPhotos(over: presenter) })
        sheet.addAction(UIAlertAction(title: "Files", style: .default) { _ in pick.presentFiles(over: presenter) })
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            sheet.addAction(UIAlertAction(title: "Camera", style: .default) { _ in pick.presentCamera(over: presenter) })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in pick.cancel() })
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = presenter.view
            pop.sourceRect = anchor
        }
        presenter.present(sheet, animated: true)
    }

    /// Insert > Video: the Photo Library or Files; Insert > Audio: Files (Photos holds no sounds). `done` gets the
    /// path of a temporary copy, the clip's own bytes and name (nil if cancelled).
    static func chooseMedia(video: Bool, over presenter: UIViewController, anchor: CGRect, done: @escaping (String?) -> Void) {
        let pick = PicturePick(media: video ? [.movie, .video] : [.audio], finish: done)
        guard video else { pick.presentFiles(over: presenter); return }
        let sheet = UIAlertController(title: "Insert Video", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Photo Library", style: .default) { _ in pick.presentPhotos(over: presenter) })
        sheet.addAction(UIAlertAction(title: "Files", style: .default) { _ in pick.presentFiles(over: presenter) })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in pick.cancel() })
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = presenter.view
            pop.sourceRect = anchor
        }
        presenter.present(sheet, animated: true)
    }
}
#endif
