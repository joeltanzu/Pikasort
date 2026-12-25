import CoreGraphics
import Foundation
import ImageIO

@main enum Checks {
  static let fm = FileManager.default
  static func require(_ condition: @autoclosure () throws -> Bool, line: Int = #line) throws {
    if try !condition() { throw Problem("Failed at line \(line)") }
  }
  static func rejects(_ body: () throws -> Void, line: Int = #line) throws {
    do { try body() } catch { return }
    throw Problem("Expected failure at line \(line)")
  }
  static func main() throws {
    let args = CommandLine.arguments
    if args.count == 4, args[1] == "--interrupt" {
      let folder = URL(fileURLWithPath: args[2], isDirectory: true)
      guard
        folder.deletingLastPathComponent().standardizedFileURL
          == fm.temporaryDirectory.standardizedFileURL,
        UUID(uuidString: folder.lastPathComponent) != nil
      else { throw Problem("Test directory required") }
      var plan = try Batch(Photo.scan(folder).reversed(), Naming(prefix: "p", digits: "1"))
      _ = try plan.run(
        folder,
        checkpoint: { phase, i in
          if phase.rawValue == args[3], i == 0 { _exit(42) }
        })
      throw Problem("Didn’t interrupt batch")
    }
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    func file(_ name: String) -> URL { root.appendingPathComponent(name) }
    func reset() throws {
      for u in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
        try fm.removeItem(at: u)
      }
    }
    func put(_ name: String, _ bytes: String) throws { try Data(bytes.utf8).write(to: file(name)) }
    func read(_ name: String) throws -> String {
      try String(contentsOf: file(name), encoding: .utf8)
    }
    try put("p1.jpg", "one")
    try put("p2.jpg", "two")
    let original = try Photo.scan(root)
    var config = Naming(prefix: "p", digits: "1")
    for bad in ["../", "/tmp/", ".secret", "", ":", String(repeating: "x", count: 256)] {
      try rejects { _ = try Batch(original, Naming(prefix: bad)) }
    }
    for width in ["0", "-2", "11", "9999999999999999999999"] {
      try rejects { _ = try Batch(original, Naming(digits: width)) }
    }
    let swap = try Batch(original.reversed(), config)
    for phase in [Batch.Phase.staging, .publishing] {
      for index in 0...1 {
        var test = swap
        try rejects {
          _ = try test.run(
            root,
            checkpoint: { stage, i in
              if stage == phase && i == index { throw Problem("Simulated interruption") }
            })
        }
        try require(try read("p1.jpg") == "one" && read("p2.jpg") == "two" && !Batch.pending(root))
      }
    }
    for phase in ["staging", "publishing"] {
      let child = Process()
      child.executableURL = URL(fileURLWithPath: args[0])
      child.arguments = ["--interrupt", root.path, phase]
      try child.run()
      child.waitUntilExit()
      try require(child.terminationStatus == 42 && Batch.pending(root))
      try rejects { try Batch.retryCleanup(root) }
      try Batch.recover(root)
      try require(try read("p1.jpg") == "one" && read("p2.jpg") == "two")
    }
    var locked = swap
    var checked = false
    do {
      _ = try locked.run(
        root,
        checkpoint: { _, _ in
          try require(!Batch.available(root))
          try rejects { try Batch.recover(root) }
          checked = true
          throw CancellationError()
        })
      throw Problem("Expected cancellation")
    } catch is CancellationError {}
    try require(checked && !Batch.pending(root))
    var unchanged = try Batch(original, config)
    try require(unchanged.changes.isEmpty)
    _ = try unchanged.run(root, checkpoint: { _, _ in fatalError("Moved unchanged file") })
    var successful = swap
    var steps = [Batch.Step]()
    var finished = false
    _ = try successful.run(root) { step, done, total in
      if steps.last != step { steps.append(step) }
      if done == total {
        precondition(step == .finishing && !Batch.pending(root))
        finished = true
      }
    }
    try require(finished && steps == [.preparing, .publishing, .verifying, .finishing])
    try require(try read("p1.jpg") == "two" && read("p2.jpg") == "one")
    try rejects { try swap.validate(root) }
    _ = try successful.undo(in: root)
    try require(try read("p1.jpg") == "one" && read("p2.jpg") == "two")
    try require(try Naming(start: "999").number(0, count: 2) == "0999")
    var obstructed = swap
    let blocker = Batch.location(root).appendingPathComponent("unexpected")
    let result = try obstructed.run(root, checkpoint: { phase, index in
      if phase == .publishing && index == 0 { try Data().write(to: blocker) }
    })
    try require(result.cleanupError != nil && obstructed.phase == .complete)
    try require(try read("p1.jpg") == "two" && read("p2.jpg") == "one")
    try rejects { try Batch.retryCleanup(root) }
    try fm.removeItem(at: blocker)
    try Batch.retryCleanup(root)
    _ = try obstructed.undo(in: root)
    try require(try read("p1.jpg") == "one" && read("p2.jpg") == "two")
    print("PASS progress, committed cleanup warning, retry and undo")
    let alias = file("Source")
    try fm.createSymbolicLink(at: alias, withDestinationURL: root)
    try rejects { try Batch(original, Naming(), destination: alias).validate(root) }
    try fm.removeItem(at: alias)
    let output = file("Copies")
    try fm.createDirectory(at: output, withIntermediateDirectories: false)
    var copies = try Batch([original[0]], Naming(), destination: output, subset: true)
    _ = try copies.run(root)
    let copy = output.appendingPathComponent("photo_001.jpg")
    try require(try read("p1.jpg") == "one" && String(contentsOf: copy, encoding: .utf8) == "one")
    try rejects { try copies.validate(root) }
    try Data("edited".utf8).write(to: copy)
    try rejects { _ = try copies.undo(in: root) }
    try require(try String(contentsOf: copy, encoding: .utf8) == "edited")
    print("PASS abrupt exits, lock, no-op, undo, padding, copies and edited output refusal")
    try put("OTHER1.jpg", "reserved")
    try rejects {
      try Batch(
        Photo.scan(root).filter { $0.name.hasPrefix("p") }, Naming(prefix: "other", digits: "1")
      ).validate(root)
    }
    try reset()
    try put("a.jpg", "one")
    try put("__ps_000000.jpg", "two")
    var collision = try Batch(Photo.scan(root), Naming(prefix: "__ps_", digits: "6"))
    _ = try collision.run(root)
    try require(try Set([read("__ps_000001.jpg"), read("__ps_000002.jpg")]) == ["one", "two"])
    try reset()
    try put("a.jpg", "a")
    var late = try Batch(Photo.scan(root), Naming())
    try rejects {
      _ = try late.run(
        root,
        checkpoint: { stage, _ in if stage == .staging { try put("photo_001.jpg", "external") } })
    }
    try require(
      try read("photo_001.jpg") == "external" && read("a.jpg") == "a" && !Batch.pending(root))
    print("PASS numbering, swaps, rollback, temporary names, stale files and conflicts")
    try reset()
    let canvas = CGContext(
      data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    func fixture(_ name: String, _ type: String, _ count: Int = 1) throws {
      let dest = CGImageDestinationCreateWithURL(file(name) as CFURL, type as CFString, count, nil)!
      for _ in 0..<count {
        CGImageDestinationAddImage(
          dest, canvas.makeImage()!,
          [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [
              kCGImagePropertyExifDateTimeOriginal: "2020:01:02 03:04:05"
            ],
          ] as CFDictionary)
      }
      try require(CGImageDestinationFinalize(dest))
    }
    try fixture("lost.png", "public.png")
    var lost = try Batch(Photo.scan(root), Naming(convert: ["png"]))
    try rejects {
      _ = try lost.run(
        root,
        checkpoint: { phase, _ in
          if phase == .publishing {
            try fm.moveItem(at: file("lost.png"), to: file("backup.png"))
            throw Problem("Simulated missing original")
          }
        })
    }
    try require(
      Images.thumbnail(Batch.location(root).appendingPathComponent("0.stage"), pixels: 32) != nil)
    try fm.moveItem(at: file("backup.png"), to: file("lost.png"))
    try Batch.recover(root)
    try require(!Batch.pending(root))
    try reset()
    try fixture("holiday.png", "public.png")
    try fixture("holiday.tiff", "public.tiff")
    config = Naming(convert: ["png", "tiff"])
    var same = try Batch(Photo.scan(root), config)
    _ = try same.run(root)
    try require(try Photo.scan(root).count == 4)
    for name in ["photo_001.jpg", "photo_002.jpg"] {
      try require(Images.thumbnail(file(name), pixels: 32) != nil)
      let src = Images.source(file(name))!
      let bitmap = CGImageSourceCreateImageAtIndex(src, 0, nil)!
      canvas.draw(bitmap, in: CGRect(x: 0, y: 0, width: 64, height: 32))
      try require(canvas.data!.load(as: UInt8.self) > 240)
    }
    let props =
      CGImageSourceCopyPropertiesAtIndex(Images.source(file("photo_002.jpg"))!, 0, nil)!
      as NSDictionary
    try require(props[kCGImagePropertyOrientation] as? Int == 6)
    try require(
      (props[kCGImagePropertyExifDictionary] as? NSDictionary)?[
        kCGImagePropertyExifDateTimeOriginal] as? String == "2020:01:02 03:04:05")
    try reset()
    try fixture("pages.tif", "public.tiff", 2)
    try fixture("animated.gif", "com.compuserve.gif", 2)
    try put("broken.png", "invalid")
    for p in try Photo.scan(root) {
      var invalid = try Batch([p], Naming(convert: [p.format], originals: .trash))
      try rejects { _ = try invalid.run(root) }
      try require(try Stamp(p.url) == p.stamp && !Batch.pending(root))
    }
    try reset()
    try fixture("keep.png", "public.png")
    var failed = try Batch(Photo.scan(root), Naming(convert: ["png"], originals: .trash))
    try rejects {
      _ = try failed.run(
        root, checkpoint: { stage, _ in if stage == .publishing { throw Problem("Fail") } })
    }
    try require(fm.fileExists(atPath: file("keep.png").path) && !Batch.pending(root))
    print(
      "PASS conversion, transparency, EXIF, same stems, multi-frame, corrupt input and retention")
    func checkDeletion(in parent: URL) throws {
      let bytes = try Data(contentsOf: file("keep.png"))
      for mode in ["cancel", "invalid", "changed", "editedJPEG", "delete", "copies"] {
        let dir = parent.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let first = dir.appendingPathComponent("first.png")
        let second = dir.appendingPathComponent("second.png")
        try bytes.write(to: first)
        try (mode == "invalid" ? Data("bad".utf8) : bytes).write(to: second)
        let config = Naming(prefix: "story_", convert: ["png"], originals: .delete)
        let target = mode == "copies" ? dir.appendingPathComponent("copies") : dir
        if mode == "copies" { try fm.createDirectory(at: target, withIntermediateDirectories: false) }
        var plan = try Batch([Photo(first), Photo(second)], config,
                             destination: mode == "copies" ? target : nil)
        try require(plan.deleting == (mode != "copies"))
        if plan.deleting {
          try rejects { _ = try plan.run(dir) }
          let decoded = try JSONDecoder().decode(Batch.self, from: JSONEncoder().encode(plan))
          try require(!decoded.deleting && !Batch.pending(dir))
        }
        if mode == "cancel" || mode == "invalid" {
          try rejects {
            _ = try plan.run(dir, confirmedDeletion: true, checkpoint: { phase, _ in
              if phase == .publishing && mode == "cancel" { throw CancellationError() }
            })
          }
          try require(try Data(contentsOf: first) == bytes && fm.fileExists(atPath: second.path))
          try require(!Batch.pending(dir) && !fm.fileExists(atPath: dir.appendingPathComponent("story_001.jpg").path))
          continue
        }
        var changed = false
        let edit = mode == "editedJPEG" ? dir.appendingPathComponent("story_002.jpg") : second
        let result = try plan.run(dir, confirmedDeletion: mode != "copies", progress: { step, _, _ in
          if (mode == "changed" || mode == "editedJPEG") && step == .finishing && !changed {
            let handle = try! FileHandle(forWritingTo: edit)
            try! handle.write(contentsOf: Data([0]))
            try! handle.close()
            changed = true
          }
        })
        try require(result.removed == (mode == "delete" ? 2 : 0))
        try require((result.deletionError != nil) == changed)
        if mode != "editedJPEG" { try require(!Batch.pending(target) && result.cleanupError == nil) }
        for row in plan.rows {
          try require(fm.fileExists(atPath: dir.appendingPathComponent(row.old).path) == (mode != "delete"))
          if mode != "editedJPEG" { try require(Images.thumbnail(target.appendingPathComponent(row.new), pixels: 32) != nil) }
        }
      }
      print("PASS confirmed deletion, cancellation, changed original, corrupt input and copies")
    }
    try checkDeletion(in: root)
    // Opt in with a mounted WebDAV folder. Only use a new, private test directory.
    if let path = ProcessInfo.processInfo.environment["PIKASORT_WEBDAV_TEST_DIR"] {
      let vault = URL(fileURLWithPath: path).appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(at: vault, withIntermediateDirectories: false)
      defer { try? fm.removeItem(at: vault) }
      try require(!Batch.hasTrash(vault))
      try checkDeletion(in: vault)
      let png = vault.appendingPathComponent("input.png")
      let jpg = vault.appendingPathComponent("story_001.jpg")
      let bytes = try Data(contentsOf: file("keep.png"))
      try bytes.write(to: png)
      let settings = Naming(prefix: "story_", convert: ["png"])
      var conflict = try Batch(Photo.scan(vault), settings)
      let external = Data("unrelated file".utf8)
      try rejects {
        _ = try conflict.run(vault, checkpoint: { phase, _ in
          if phase == .staging { try external.write(to: jpg) }
        })
      }
      try require(try Data(contentsOf: jpg) == external && !Batch.pending(vault))
      try fm.removeItem(at: jpg)
      var rollback = try Batch(Photo.scan(vault), settings)
      try rejects {
        _ = try rollback.run(vault, checkpoint: { phase, _ in
          if phase == .publishing { throw Problem("Test rollback") }
        })
      }
      try require(rollback.rows[0].stagedJPEG != nil && !fm.fileExists(atPath: jpg.path))
      try require(!Batch.pending(vault))
      var success = try Batch(Photo.scan(vault), settings)
      let result = try success.run(vault)
      try require(result.cleanupError == nil && !Batch.pending(vault))
      try require(try Data(contentsOf: png) == bytes && Stamp(jpg) == success.rows[0].output)
      try require(Images.thumbnail(jpg, pixels: 32) != nil)
      print("PASS WebDAV JPEG conversion, conflict, rollback and original retention")
      if ProcessInfo.processInfo.environment["PIKASORT_CRYPTOMATOR_TEST"] == "1" {
        try require(Batch.isCryptomator(vault) && !Batch.isCryptomator(root))
        let dir = vault.appendingPathComponent("mixed")
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        func item(_ name: String) -> URL { dir.appendingPathComponent(name) }
        let first = item("p1.jpg"), second = item("p2.jpg"), input = item("input.png")
        let jpeg = try Data(contentsOf: jpg)
        try fixture("other.jpg", "public.jpeg")
        let other = try Data(contentsOf: file("other.jpg"))
        try require(other != jpeg)
        try jpeg.write(to: first)
        try other.write(to: second)
        try bytes.write(to: input)
        func checkOriginals() throws {
          try require(try Data(contentsOf: first) == jpeg && Data(contentsOf: second) == other
            && Data(contentsOf: input) == bytes && !Batch.pending(dir))
        }
        let ordinary = Naming(prefix: "p", digits: "1")
        func photos() throws -> [Photo] { try [second, first, input].map { try Photo($0) } }
        var normal = try Batch(photos(), ordinary)
        _ = try normal.run(dir)
        try require(try Data(contentsOf: first) == other && Data(contentsOf: second) == jpeg
          && Data(contentsOf: item("p3.png")) == bytes)
        _ = try normal.undo(in: dir)
        try checkOriginals()
        let mixed = Naming(prefix: "p", digits: "1", convert: ["png"], originals: .delete)
        for phase in [Batch.Phase.staging, .publishing] {
          for index in 0...2 {
            var interrupted = try Batch(photos(), mixed)
            var reached = false
            try rejects {
              _ = try interrupted.run(dir, confirmedDeletion: true, checkpoint: { step, i in
                if step == phase && i == index {
                  reached = true
                  throw CancellationError()
                }
              })
            }
            try require(reached)
            try checkOriginals()
          }
        }
        var race = try Batch(photos(), Naming(prefix: "new"))
        let occupied = item("new002.jpg")
        try rejects {
          _ = try race.run(dir, checkpoint: { step, i in
            if step == .publishing && i == 0 { try external.write(to: occupied) }
          })
        }
        try require(try Data(contentsOf: occupied) == external)
        try checkOriginals()
        try fm.removeItem(at: occupied)
        var blocked = try Batch(photos(), ordinary)
        try rejects {
          _ = try blocked.run(dir, checkpoint: { step, i in
            if step == .staging && i == 0 {
              try external.write(to: second, options: .withoutOverwriting)
              throw CancellationError()
            }
          })
        }
        try require(try Batch.pending(dir) && Data(contentsOf: second) == external)
        try fm.removeItem(at: second)
        try Batch.recover(dir)
        try checkOriginals()
        for mode in [Naming.Originals.keep, .delete] {
          var options = mixed
          options.originals = mode
          var plan = try Batch(photos(), options)
          if mode == .delete { try rejects { _ = try plan.run(dir) } }
          let outcome = try plan.run(dir, confirmedDeletion: mode == .delete)
          try require(outcome.removed == (mode == .delete ? 1 : 0)
            && outcome.cleanupError == nil && !Batch.pending(dir))
          try require(Images.thumbnail(item("p3.jpg"), pixels: 32) != nil)
          try require(try Data(contentsOf: first) == other && Data(contentsOf: second) == jpeg)
          if mode == .keep {
            try fm.removeItem(at: item("p3.jpg"))
            // Only swap the two JPEGs back, leaving the retained input untouched.
            var reverse = try Batch(Array(photos().prefix(2)), ordinary, subset: true)
            _ = try reverse.run(dir)
            try checkOriginals()
          }
        }
        try require(!fm.fileExists(atPath: input.path))
        var again = try Batch(Photo.scan(dir), Naming(prefix: "again"))
        _ = try again.run(dir)
        _ = try again.undo(in: dir)
        try require(try Data(contentsOf: first) == other && Data(contentsOf: second) == jpeg)
        print("PASS Cryptomator mixed renames, undo, conflicts, rollback, keep/delete and all-JPEG rerun")
      }
    }
    if CommandLine.arguments.contains("--bench") {
      try reset()
      try fixture("00001.png", "public.png")
      for n in [10, 100, 1000, 10000] {
        let first = try Photo.scan(root).count
        for i in (first + 1)...n {
          try fm.copyItem(at: file("00001.png"), to: file(String(format: "%05d.png", i)))
        }
        let start = Date()
        let list = try Photo.scan(root)
        let scanned = Date()
        for p in list.prefix(24) { _ = Images.thumbnail(p.url, pixels: 420) }
        let decoded = Date()
        let plan = try Batch(list, Naming())
        try plan.validate(root)
        print(
          n, "scan", scanned.timeIntervalSince(start), "first 24",
          decoded.timeIntervalSince(scanned), "plan", Date().timeIntervalSince(decoded))
      }
    }
  }
}
