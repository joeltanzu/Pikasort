import CoreGraphics
import Foundation
import ImageIO

struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

/// A fast change check using filesystem metadata. This survives renaming
/// within a volume. It does not hash the file contents.
struct Stamp: Hashable, Codable {
  let volume: Int32
  let inode: UInt64
  let bytes: Int64
  let seconds: Int
  let nanos: Int

  init(_ url: URL) throws {
    var s = stat()
    guard lstat(url.path, &s) == 0, s.st_mode & S_IFMT == S_IFREG,
      s.st_flags & UInt32(UF_HIDDEN) == 0
    else {
      throw Problem("Can’t read \(url.lastPathComponent). Reload the folder.")
    }
    volume = s.st_dev
    inode = s.st_ino
    bytes = s.st_size
    seconds = s.st_mtimespec.tv_sec
    nanos = s.st_mtimespec.tv_nsec
  }
}

struct Photo: Identifiable, Hashable {
  static let formats: Set<String> = [
    "jpg", "jpeg", "png", "heic", "webp", "tif", "tiff", "gif", "bmp",
  ]
  let id = UUID()
  let url: URL
  let stamp: Stamp
  var name: String { url.lastPathComponent }
  var ext: String { url.pathExtension.lowercased() }
  var format: String { ext == "tif" ? "tiff" : ext == "jpeg" ? "jpg" : ext }
  init(_ url: URL) throws {
    self.url = url
    stamp = try Stamp(url)
  }
  // Folder checks compare filenames and metadata without sorting the entire folder.
  static func snapshot(_ folder: URL, names: Set<String>?) throws -> [String: Stamp] {
    var values = [String: Stamp]()
    for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
      if name.hasPrefix(".") || names?.contains(name) == false { continue }
      guard formats.contains((name as NSString).pathExtension.lowercased()) else { continue }
      let file = folder.appendingPathComponent(name, isDirectory: false)
      if let stamp = try? Stamp(file) { values[name] = stamp }
    }
    return values
  }
  static func scan(_ folder: URL, names filter: Set<String>? = nil) throws -> [Photo] {
    let urls = try FileManager.default.contentsOfDirectory(
      at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
      options: .skipsHiddenFiles)
    var names = Set<String>()
    let result = try urls.compactMap { url -> Photo? in
      try Task.checkCancellation()
      if url.lastPathComponent.hasPrefix(".") { return nil }
      if let filter, !filter.contains(url.lastPathComponent) { return nil }
      guard formats.contains(url.pathExtension.lowercased()) else { return nil }
      let flags = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
      guard flags.isRegularFile == true, flags.isSymbolicLink != true else { return nil }
      guard names.insert(url.lastPathComponent).inserted else {
        throw Problem(
          "Two filenames are indistinguishable. Rename one in Finder before continuing.")
      }
      return try Photo(url)
    }
    try Task.checkCancellation()
    return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
  }
}

enum Images {
  static func source(_ url: URL) -> CGImageSource? {
    CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
  }
  static func thumbnail(_ url: URL, pixels: Int) -> CGImage? {
    guard let src = source(url) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(
      src, 0,
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: pixels,
      ] as CFDictionary)
  }
  static func taken(_ photo: Photo, formatter: DateFormatter) -> TimeInterval? {
    if let src = source(photo.url),
      let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
      let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any],
      let value =
        (exif[kCGImagePropertyExifDateTimeOriginal as String]
        ?? exif[kCGImagePropertyExifDateTimeDigitized as String]) as? String,
      let date = formatter.date(from: value)
    {
      return date.timeIntervalSince1970
    }
    return nil
  }

  static func jpeg(_ input: URL, to output: URL) throws {
    // Release the source bitmap before decoding the finished JPEG for verification.
    let dimensions = try autoreleasepool { try encode(input, to: output) }
    guard let check = source(output),
      let decoded = CGImageSourceCreateImageAtIndex(
        check, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
      (decoded.width, decoded.height) == dimensions,
      CGImageSourceGetStatusAtIndex(check, 0) == .statusComplete
    else { throw Problem("Couldn’t verify JPEG for \(input.lastPathComponent).") }
  }

  private static func encode(_ input: URL, to output: URL) throws -> (Int, Int) {
    let failure = Problem(
      "Couldn’t convert \(input.lastPathComponent). Check the image and available space.")
    guard let src = source(input), CGImageSourceGetCount(src) == 1 else {
      throw Problem(
        "Can’t convert \(input.lastPathComponent). Only readable, single-frame images can be converted."
      )
    }
    guard
      let image = CGImageSourceCreateImageAtIndex(
        src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
      CGImageSourceGetStatusAtIndex(src, 0) == .statusComplete
    else { throw failure }
    let rgb: CGImage
    if image.colorSpace?.model == .rgb
      && [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
      && image.bitsPerComponent == 8
    {
      rgb = image
    } else {
      let space =
        image.colorSpace?.model == .rgb ? image.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
      let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
      guard
        let canvas = CGContext(
          data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { throw failure }
      // JPEG has no alpha channel. Match the white background promised in Review.
      canvas.setFillColor(gray: 1, alpha: 1)
      canvas.fill(rect)
      canvas.draw(image, in: rect)
      guard let flattened = canvas.makeImage() else { throw failure }
      rgb = flattened
    }
    let original = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] ?? [:]
    var options: [String: Any] = [kCGImageDestinationLossyCompressionQuality as String: 0.95]
    for key in [
      kCGImagePropertyOrientation, kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary,
      kCGImagePropertyIPTCDictionary,
    ] {
      options[key as String] = original[key as String]
    }
    guard
      let dest = CGImageDestinationCreateWithURL(output as CFURL, "public.jpeg" as CFString, 1, nil)
    else { throw failure }
    CGImageDestinationAddImage(dest, rgb, options as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { throw failure }
    return (image.width, image.height)
  }
}
