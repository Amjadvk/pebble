import AppKit
import CryptoKit

/// One cursor as the window server stores it.
struct CursorImage {
    var size: CGSize
    var hotSpot: CGPoint
    var frames: Int
    var duration: CGFloat
    var images: [CGImage]
}

/// Replaces system cursors through private window-server calls. macOS has no public API for this.
enum CursorEngine {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias CopyImages = @convention(c) (
        Int32, UnsafePointer<CChar>, UnsafeMutablePointer<CGSize>, UnsafeMutablePointer<CGPoint>,
        UnsafeMutablePointer<Int>, UnsafeMutablePointer<CGFloat>, UnsafeMutablePointer<Unmanaged<CFArray>?>) -> Int32
    private typealias RegisterImages = @convention(c) (
        Int32, UnsafePointer<CChar>, Bool, Bool, CGSize, CGPoint, Int, CGFloat, CFArray,
        UnsafeMutablePointer<Int32>) -> Int32
    private typealias Remove = @convention(c) (Int32, UnsafePointer<CChar>, Bool) -> Int32
    private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
    private typealias SetSystemCursor = @convention(c) (Int32, Int32) -> Int32

    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }
    private static let connection = symbol("CGSMainConnectionID", MainConnection.self)?() ?? 0
    private static let copyImages = symbol("CGSCopyRegisteredCursorImages", CopyImages.self)
    private static let registerImages = symbol("CGSRegisterCursorWithImages", RegisterImages.self)
    private static let removeCursor = symbol("CGSRemoveRegisteredCursor", Remove.self)

    /// Tests set this to work on throwaway names instead of the real cursors.
    static var testPrefix = ""
    /// Where originals and imported pictures are kept. Tests point it elsewhere.
    static var folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Pebble")

    /// macOS 26+ draws from the names ending in S and silently ignores changes to the older ones.
    static func name(_ kind: CursorKind) -> String {
        let options: [String]
        switch kind {
        case .arrow: options = ["com.apple.coregraphics.ArrowS", "com.apple.coregraphics.Arrow"]
        case .beam: options = ["com.apple.coregraphics.IBeamS", "com.apple.coregraphics.IBeam"]
        case .hand: options = ["com.apple.cursor.13"]
        }
        let names = options.map { testPrefix + $0 }
        // Reading a cursor copies all its images, so look each name up only once.
        if names.count == 1 { return names[0] }
        if let known = foundNames[names[0]] { return known }
        guard let found = names.first(where: { read($0) != nil }) else { return names[names.count - 1] }
        foundNames[names[0]] = found
        return found
    }
    private static var foundNames: [String: String] = [:]

    static func read(_ name: String) -> CursorImage? {
        guard let copyImages else { return nil }
        var size = CGSize.zero, hot = CGPoint.zero, frames = 0, duration: CGFloat = 0
        var array: Unmanaged<CFArray>?
        guard copyImages(connection, name, &size, &hot, &frames, &duration, &array) == 0,
              let images = array?.takeRetainedValue() as? [CGImage], !images.isEmpty else { return nil }
        return CursorImage(size: size, hotSpot: hot, frames: frames, duration: duration, images: images)
    }

    /// Registers a cursor, then reads it back: a success code alone does not mean it changed.
    @discardableResult
    static func write(_ cursor: CursorImage, to name: String) -> Bool {
        guard let registerImages else { return false }
        var seed: Int32 = 0
        guard registerImages(connection, name, true, true, cursor.size, cursor.hotSpot, cursor.frames,
                             cursor.duration, cursor.images as CFArray, &seed) == 0,
              let now = read(name) else { return false }
        return abs(now.size.width - cursor.size.width) < 0.1 && abs(now.size.height - cursor.size.height) < 0.1
            && abs(now.hotSpot.x - cursor.hotSpot.x) < 0.1 && abs(now.hotSpot.y - cursor.hotSpot.y) < 0.1
    }

    /// Identifies a registered cursor by its pixels. Size alone isn't enough: ours can match Apple's.
    static func fingerprint(_ c: CursorImage) -> String {
        var hash = SHA256()
        hash.update(data: Data("\(c.size.width) \(c.size.height) \(c.images.count)".utf8))
        if let image = c.images.first, let data = image.dataProvider?.data { hash.update(data: data as Data) }
        return hash.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Originals

    private static func backupURL(_ kind: CursorKind) -> URL { folder.appendingPathComponent("original-\(kind.rawValue).plist") }

    /// True if the cursor has colour in it. The standard ones are black and white, so colour means
    /// macOS still holds the version tinted by a custom pointer colour.
    static func isTinted(_ cursor: CursorImage) -> Bool {
        guard let image = cursor.images.first else { return false }
        let rep = NSBitmapImageRep(cgImage: image)
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.9 else { continue }
                let parts = [c.redComponent, c.greenComponent, c.blueComponent]
                if parts.max()! - parts.min()! > 0.15 { return true }
            }
        }
        return false
    }

    /// Saves the system's own cursor before it is replaced. The hand doesn't need it: see `restore`.
    static func backup(_ c: CursorImage, _ kind: CursorKind) -> Bool {
        let pngs = c.images.compactMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        guard pngs.count == c.images.count else { return false }
        let plist: [String: Any] = [
            "w": c.size.width, "h": c.size.height, "x": c.hotSpot.x, "y": c.hotSpot.y,
            "frames": c.frames, "duration": c.duration, "images": pngs]
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
                .write(to: backupURL(kind), options: .atomic)
            return true
        } catch { return false }
    }

    /// Puts the system's own cursor back.
    static func restore(_ kind: CursorKind) -> Bool {
        // macOS registers the hand the first time it's needed, so removing ours is enough.
        if kind == .hand { return removeCursor?(connection, name(kind), true) == 0 && read(name(kind)) == nil }
        guard let data = try? Data(contentsOf: backupURL(kind)),
              let d = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let w = d["w"] as? CGFloat, let h = d["h"] as? CGFloat,
              let x = d["x"] as? CGFloat, let y = d["y"] as? CGFloat,
              let frames = d["frames"] as? Int, let duration = d["duration"] as? CGFloat,
              let images = (d["images"] as? [Data])?.compactMap({ NSBitmapImageRep(data: $0)?.cgImage }),
              !images.isEmpty else { return false }
        return write(CursorImage(size: CGSize(width: w, height: h), hotSpot: CGPoint(x: x, y: y),
                                 frames: frames, duration: duration, images: images), to: name(kind))
    }

    /// Shows a newly registered cursor straight away instead of at the next pointer change, but only
    /// if the pointer on screen is the one that was just replaced.
    static func refresh(_ kind: CursorKind, ifShowing old: CursorImage?) {
        guard testPrefix.isEmpty, let old, let live = NSCursor.currentSystem, live.image.size == old.size,
              abs(live.hotSpot.x - old.hotSpot.x) < 0.05, abs(live.hotSpot.y - old.hotSpot.y) < 0.05 else { return }
        let id: Int32 = kind == .arrow ? 0 : kind == .beam ? 1 : 13
        _ = symbol("CGSSetConnectionProperty", SetProperty.self)?(
            connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
        _ = symbol("CoreCursorSet", SetSystemCursor.self)?(connection, id)
    }
}
