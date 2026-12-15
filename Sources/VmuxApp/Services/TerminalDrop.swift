import AppKit
import UniformTypeIdentifiers

/// What can be dropped on a terminal pane, and how it is turned into something to paste.
enum TerminalDrop {
    enum Payload: Equatable {
        /// Files on disk, pasted as their paths.
        case files([URL])
        /// Text, or a web link, pasted as it is.
        case text(String)
    }

    /// Reports each step of a drag over a pane to the event log (set by the app).
    @MainActor static var log: ((String) -> Void)?

    /// The operation to offer: one the dragging app allows, so the drop is not refused.
    static func operation(for sender: any NSDraggingInfo) -> NSDragOperation {
        let allowed = sender.draggingSourceOperationMask
        for op: NSDragOperation in [.copy, .generic, .link, .move] where allowed.contains(op) { return op }
        return .copy
    }

    /// A short description of what a drag carries, for the event log.
    static func describe(_ pasteboard: NSPasteboard) -> String {
        let types = (pasteboard.types ?? []).map(\.rawValue)
            .map { $0.replacingOccurrences(of: "public.", with: "").replacingOccurrences(of: "com.apple.", with: "") }
        return types.prefix(6).joined(separator: ", ") + (types.count > 6 ? ", …" : "")
    }

    /// Image formats accepted as raw data, for drags that carry an image but no file.
    static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff, NSPasteboard.PasteboardType(UTType.jpeg.identifier),
        NSPasteboard.PasteboardType(UTType.heic.identifier), NSPasteboard.PasteboardType(UTType.gif.identifier)
    ]

    static var acceptedTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, .URL, .string] + imageTypes + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }
    }

    /// Where dropped images and promised files are written: a folder only this user can read.
    static var dropFolder: URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vmux-drops", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Reads a drop that needs no waiting: files, image data, links and text, in that order
    /// of preference. Nil when the drop holds none of them (or only promised files).
    static func read(_ pasteboard: NSPasteboard, imageFolder: URL = dropFolder, now: Date = Date()) -> Payload? {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            return .files(urls)
        }
        for type in imageTypes {
            guard let data = pasteboard.data(forType: type), let png = pngData(from: data) else { continue }
            let stamp = Int(now.timeIntervalSince1970 * 1000)
            let url = imageFolder.appendingPathComponent("dropped-image-\(stamp).png")
            guard (try? png.write(to: url)) != nil else { continue }
            return .files([url])
        }
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           let web = urls.first(where: { !$0.isFileURL }) {
            return .text(web.absoluteString + " ")
        }
        if let text = pasteboard.string(forType: .string), !text.isEmpty {
            return .text(text)
        }
        return nil
    }

    static func pngData(from data: Data) -> Data? {
        if let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) { return png }
        guard let image = NSImage(data: data), let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// Files another app promises rather than hands over (Mail attachments, Photos, some
    /// screenshot tools): they are written into the drop folder, then `done` gets them.
    static func receivePromises(_ pasteboard: NSPasteboard, done: @escaping @MainActor ([URL]) -> Void) -> Bool {
        guard let receivers = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
              !receivers.isEmpty else { return false }
        let folder = dropFolder.appendingPathComponent(UUID().uuidString.prefix(8).lowercased(), isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let queue = OperationQueue()
        let group = DispatchGroup()
        let lock = NSLock()
        var received: [URL] = []
        for receiver in receivers {
            group.enter()
            receiver.receivePromisedFiles(atDestination: folder, options: [:], operationQueue: queue) { url, error in
                if error == nil { lock.lock(); received.append(url); lock.unlock() }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            let urls = received.sorted { $0.path < $1.path }
            MainActor.assumeIsolated { if !urls.isEmpty { done(urls) } }
        }
        return true
    }
}
