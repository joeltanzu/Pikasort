import CryptoKit
import Foundation

struct Naming: Equatable {
  var prefix = "photo_"
  var start = "1"
  var digits = "3"
  var convert = Set<String>()
  enum Originals { case keep, trash, delete }
  var originals = Originals.keep

  func number(_ index: Int, count: Int) throws -> String {
    let lastIndex = max(index, count - 1)
    guard !start.isEmpty, start.utf8.allSatisfy({ (48...57).contains($0) }) else {
      throw Problem("Enter a whole number of 0 or more.")
    }
    guard index >= 0, let startNumber = Int(start),
      startNumber <= Int.max - lastIndex
    else {
      throw Problem("Choose a smaller start number for this many photos.")
    }
    guard let width = Int(digits), (1...10).contains(width) else {
      throw Problem("Use 1 to 10 digits.")
    }
    let number = String(startNumber + index)
    // Use the same width for the whole set so 0999 sorts before 1000.
    let batchWidth = max(width, String(startNumber + lastIndex).count)
    return String(repeating: "0", count: batchWidth - number.count) + number
  }

  func name(_ index: Int, _ photo: Photo, count: Int) throws -> String {
    guard !prefix.isEmpty else { throw Problem("Enter a filename prefix.") }
    guard !prefix.hasPrefix("."), !prefix.contains("/"), !prefix.contains(":"),
      prefix.rangeOfCharacter(from: .controlCharacters) == nil
    else {
      throw Problem("Remove any leading dot, slash, colon or control character from the prefix.")
    }
    let ext = convert.contains(photo.format) ? "jpg" : photo.ext
    let result = try prefix + number(index, count: count) + "." + ext
    guard result.utf8.count <= 255 else {
      throw Problem("Shorten the prefix. The filename exceeds 255 bytes.")
    }
    return result
  }
}

/// One row in both the review table and the on-disk recovery record.
/// The row ID also names its private staging slot, even during a filename swap.
struct Entry: Codable, Identifiable {
  let id: Int
  let old: String
  let new: String
  let original: Stamp
  let convert: Bool
  var output: Stamp?
  // A copied JPEG has a different identity from its staging file.
  var stagedJPEG: Stamp?
  var slot: String { String(id) + ".stage" }
}

/// A batch doubles as its recovery journal. Keep encoded keys and phase values
/// compatible with interrupted operations from earlier builds.
struct Batch: Codable {
  enum Phase: String, Codable { case preparing, staging, publishing, restoring, complete }
  var rows: [Entry]
  let trash: Bool
  // Neither deletion intent nor approval survives decoding a recovery journal.
  private enum CodingKeys: String, CodingKey {
    case rows, trash, phase, destination, source, subset, trashed
  }
  private var originals = [Int: SHA256.Digest]()
  private var encoded = [Int: SHA256.Digest]()
  var deleting: Bool { !originals.isEmpty }
  var conversionCount: Int { rows.filter(\.convert).count }

  private static func digest(_ url: URL) throws -> SHA256.Digest {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var hash = SHA256()
    while let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty {
      try Task.checkCancellation()
      hash.update(data: chunk)
    }
    return hash.finalize()
  }
  var phase = Phase.preparing
  // Optional fields keep earlier 2.0 recovery journals readable.
  var destination: URL?
  var source: URL?
  var subset: Bool?
  var trashed: [String: URL]?
  var copying: Bool { destination != nil }
  var changes: [Entry] { rows.filter { copying || $0.convert || $0.old != $0.new } }
  private init(reverse: [Entry]) {
    rows = reverse
    trash = false
    subset = true
  }

  static let directory = ".pikka-recovery"
  static let fm = FileManager.default
  static func location(_ folder: URL) -> URL {
    folder.appendingPathComponent(directory, isDirectory: true)
  }
  static func pending(_ folder: URL) -> Bool { fm.fileExists(atPath: location(folder).path) }

  init(_ photos: [Photo], _ config: Naming, destination: URL? = nil, subset: Bool = false) throws {
    guard !photos.isEmpty else { throw Problem("Select a folder with photos.") }
    self.destination = destination
    self.source = destination == nil ? nil : photos[0].url.deletingLastPathComponent()
    self.subset = subset
    trash = config.originals == .trash && destination == nil
    rows = try photos.enumerated().map { i, p in
      let convert = p.format != "jpg" && config.convert.contains(p.format)
      return Entry(
        id: i, old: p.name, new: try config.name(i, p, count: photos.count), original: p.stamp,
        convert: convert,
        output: convert ? nil : p.stamp)
    }
    if destination == nil && config.originals == .delete {
      for row in rows where row.convert {
        originals[row.id] = try Self.digest(photos[row.id].url)
      }
    }
  }

  func validate(_ folder: URL) throws {
    let target = destination ?? folder
    if copying {
      // Directory names can differ by case or resolve through a symlink.
      var origin = stat()
      var output = stat()
      guard stat(folder.path, &origin) == 0, stat(target.path, &output) == 0 else {
        throw Problem("Check that both folders are available.")
      }
      guard origin.st_dev != output.st_dev || origin.st_ino != output.st_ino else {
        throw Problem("Choose a different folder for the copies.")
      }
    }
    let expected = Set(rows.map(\.old))
    let moving = Set(rows.filter { !$0.convert }.map(\.old))
    let disk = Set(try Self.fm.contentsOfDirectory(atPath: folder.path))
    let names = try
      (copying ? Set(Self.fm.contentsOfDirectory(atPath: target.path)) : disk.subtracting(moving))
      .map { $0.lowercased() }
    var reserved = Set(names)
    for row in rows {
      try Task.checkCancellation()
      guard try Stamp(folder.appendingPathComponent(row.old)) == row.original else {
        throw Problem("\(row.old) changed. Reload before renaming.")
      }
      guard reserved.insert(row.new.lowercased()).inserted else {
        throw Problem("\(row.new) already exists. Change the prefix or starting number.")
      }
    }
    if subset == true { return }
    for name in disk.subtracting(expected)
    where !name.hasPrefix(".")
      && Photo.formats.contains((name as NSString).pathExtension.lowercased())
    {
      if (try? Stamp(folder.appendingPathComponent(name))) != nil {
        throw Problem("The folder changed. Reload before renaming.")
      }
    }
  }

  // MARK: - Journal and file operations

  private func record(_ stage: URL) throws {
    try JSONEncoder().encode(self).write(
      to: stage.appendingPathComponent("batch.json"), options: .atomic)
  }

  // Recognise the live local Cryptomator listener, not just a volume name or
  // any localhost WebDAV share. Never persist this decision in the journal.
  static func isCryptomator(_ folder: URL) -> Bool {
    var info = statfs()
    guard statfs(folder.path, &info) == 0,
      withUnsafeBytes(of: &info.f_fstypename, { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }) == "webdav",
      let url = try? folder.resourceValues(forKeys: [.volumeURLForRemountingKey]).volumeURLForRemounting,
      url.scheme == "http", ["localhost", "127.0.0.1", "[::1]"].contains(url.host ?? ""),
      let port = url.port, (1...65535).contains(port)
    else { return false }
    let listener = Process()
    listener.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
    listener.arguments = ["-nP", "+c", "0", "-a", "-iTCP:\(port)", "-sTCP:LISTEN",
                          "-c", "/^Cryptomator$/", "-Fc"]
    listener.standardOutput = FileHandle.nullDevice
    listener.standardError = FileHandle.nullDevice
    do { try listener.run() } catch { return false }
    listener.waitUntilExit()
    return listener.terminationStatus == 0
  }

  private static func move(_ source: URL, _ dest: URL, _ stamp: Stamp?,
                           cryptomator: Bool = false) throws {
    guard let stamp, try Stamp(source) == stamp else {
      throw Problem("File changed before moving to \(dest.lastPathComponent). Reload the folder.")
    }
    if renamex_np(source.path, dest.path, UInt32(RENAME_EXCL)) == 0 { return }
    let code = errno
    guard code == ENOTSUP || code == EOPNOTSUPP else { throw moveError(dest, code) }
    guard cryptomator else { throw MoveFailure.unsupported }

    // Unlike RENAME_EXCL, this cannot exclude another writer between lstat
    // and rename. Reject even dangling links and fail closed on lookup errors.
    var existing = stat()
    guard lstat(dest.path, &existing) != 0 else { throw moveError(dest, EEXIST) }
    guard errno == ENOENT else { throw moveError(dest, errno) }
    guard rename(source.path, dest.path) == 0 else { throw moveError(dest, errno) }
    guard try Stamp(dest) == stamp else {
      throw Problem("File changed while moving to \(dest.lastPathComponent). Check the folder.")
    }
  }

  private enum MoveFailure: LocalizedError {
    case unsupported
    var errorDescription: String? {
      "This drive doesn’t support safe renaming. Save to a local folder instead."
    }
  }

  private static func moveError(_ dest: URL, _ code: Int32) -> Problem {
    if code == EEXIST { return Problem("\(dest.lastPathComponent) already exists. Choose another name.") }
    return Problem("Couldn’t create \(dest.lastPathComponent). \(String(cString: strerror(code))) (\(code))")
  }

  private mutating func publish(_ row: Entry, in target: URL, stage: URL, cryptomator: Bool) throws {
    let slot = stage.appendingPathComponent(row.slot)
    let dest = target.appendingPathComponent(row.new)
    do {
      try Self.move(slot, dest, row.output, cryptomator: cryptomator && !row.convert && !copying)
    } catch MoveFailure.unsupported where row.convert {
      // WebDAV lacks RENAME_EXCL. Only duplicate generated JPEGs, never
      // replace an existing destination or emulate a move by deleting an original.
      guard copyfile(slot.path, dest.path, nil, copyfile_flags_t(COPYFILE_DATA | COPYFILE_EXCL)) == 0
      else {
        let code = errno
        throw Self.moveError(dest, code)
      }
      let published = try Stamp(dest)
      guard Self.fm.contentsEqual(atPath: slot.path, andPath: dest.path),
        try Stamp(slot) == row.output, try Stamp(dest) == published
      else { throw Problem("Couldn’t verify \(row.new). Check the copy before retrying.") }
      rows[row.id].stagedJPEG = row.output
      rows[row.id].output = published
      try record(stage)
    }
  }

  static func hasTrash(_ folder: URL) -> Bool {
    // Local volumes may create Trash on first use.
    if (try? folder.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) != false { return true }
    return (try? fm.url(for: .trashDirectory, in: .userDomainMask, appropriateFor: folder, create: false)) != nil
  }

  // Directory locks survive journal replacement and are released by the OS on process exit.
  private static func locked<T>(_ folder: URL, _ body: () throws -> T) throws -> T {
    let fd = Darwin.open(folder.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
    guard fd >= 0 else { throw Problem("Can’t access \(folder.path).") }
    defer { close(fd) }
    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
      throw Problem(
        "Can’t lock \(folder.lastPathComponent). Another batch may be running or the volume may not support locking."
      )
    }
    return try body()
  }
  static func available(_ folder: URL) -> Bool { (try? locked(folder) { true }) == true }

  // MARK: - Batch execution

  struct Outcome {
    var removed = 0
    var deletionError: String?
    var retained: [String] = []
    var cleanupError: String?
  }

  enum Step { case preparing, publishing, verifying, finishing }

  // Stage files before renaming to handle filename swaps without overwriting existing files.
  mutating func run(
    _ folder: URL, confirmedDeletion: Bool = false, progress: (Step, Int, Int) -> Void = { _, _, _ in },
    checkpoint: (Phase, Int) throws -> Void = { _, _ in }
  ) throws -> Outcome {
    guard !deleting || (confirmedDeletion && !copying && !trash && phase == .preparing) else {
      throw Problem("Review and confirm permanent deletion first.")
    }
    let target = destination ?? folder
    return try Self.locked(target) {
      if copying {
        guard !Self.pending(folder) else { throw Problem("Recover the source folder first.") }
        try validate(folder)
        return try Self.locked(folder) { try execute(folder, target, progress, checkpoint) }
      }
      return try execute(folder, target, progress, checkpoint)
    }
  }

  private mutating func execute(
    _ folder: URL, _ target: URL, _ progress: (Step, Int, Int) -> Void,
    _ checkpoint: (Phase, Int) throws -> Void
  ) throws -> Outcome {
    try validate(folder)
    guard !changes.isEmpty else { return Outcome() }
    let cryptomator = !copying && changes.contains { !$0.convert } && Self.isCryptomator(target)
    let stage = Self.location(target)
    try Self.fm.createDirectory(
      at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    // Reserve the last step for commit and cleanup.
    let outputCount = copying ? rows.count : rows.filter(\.convert).count
    let total = changes.count * 2 + outputCount + rows.count + 1
    var step = Step.preparing
    var done = 0
    func tick() {
      done += 1
      progress(step, done, total)
    }
    do {
      try record(stage)
      try prepareOutputs(from: folder, in: stage, didPrepare: tick)
      // Encoding can take minutes. Recheck the sources before moving originals.
      try validate(folder)
      phase = .staging
      try record(stage)
      for row in changes {
        try Task.checkCancellation()
        if !copying && !row.convert {
          try Self.move(
            folder.appendingPathComponent(row.old), stage.appendingPathComponent(row.slot),
            row.original, cryptomator: cryptomator)
        }
        try checkpoint(phase, row.id)
        tick()
      }
      try Task.checkCancellation()
      phase = .publishing
      try record(stage)
      step = .publishing
      progress(step, done, total)
      for row in changes {
        try Task.checkCancellation()
        try publish(row, in: target, stage: stage, cryptomator: cryptomator)
        try checkpoint(phase, row.id)
        tick()
      }
      step = .verifying
      progress(step, done, total)
      for row in rows {
        try Task.checkCancellation()
        guard try Stamp(target.appendingPathComponent(row.new)) == row.output else {
          throw Problem("Couldn’t verify \(row.new).")
        }
        tick()
      }
      try Task.checkCancellation()
      // Once this record is durable, recovery only cleans up. Cancellation
      // after this point could otherwise roll back a verified batch.
      phase = .complete
      try record(stage)
    } catch {
      let cause = error is CancellationError ? "Cancelled." : error.localizedDescription
      do { try Self.restore(target) } catch {
        throw Problem("\(cause) Recovery is pending. \(error.localizedDescription)")
      }
      if error is CancellationError { throw CancellationError() }
      throw Problem(cause)
    }
    step = .finishing
    progress(step, done, total)
    var outcome = Outcome(retained: trashConvertedOriginals(in: folder))
    if deleting { removeConfirmedOriginals(in: folder, outcome: &outcome) }
    // A cleanup failure cannot undo the commit. Keep the batch available for Undo.
    do {
      try cleanCommitted(target)
      tick()
    } catch {
      outcome.cleanupError = error.localizedDescription
    }
    return outcome
  }

  private mutating func prepareOutputs(
    from folder: URL, in stage: URL, didPrepare: () -> Void
  ) throws {
    for index in rows.indices where copying || rows[index].convert {
      try Task.checkCancellation()
      let row = rows[index]
      let stagedOutput = stage.appendingPathComponent(row.slot)
      let input = folder.appendingPathComponent(row.old)
      if row.convert {
        if deleting, try Self.digest(input) != originals[row.id] {
          throw Problem("\(row.old) changed. Reload the folder.")
        }
        try autoreleasepool { try Images.jpeg(input, to: stagedOutput) }
        if deleting { encoded[row.id] = try Self.digest(stagedOutput) }
      } else {
        try Self.fm.copyItem(at: input, to: stagedOutput)
      }
      rows[index].output = try Stamp(stagedOutput)
      didPrepare()
    }
  }

  // WebDAV timestamps can miss same-size edits. Check all pairs before the
  // first unlink, then check each pair again immediately before removal.
  private func removeConfirmedOriginals(in folder: URL, outcome: inout Outcome) {
    let converted = rows.filter(\.convert)
    func check(_ row: Entry) throws {
      try Task.checkCancellation()
      let input = folder.appendingPathComponent(row.old)
      let jpeg = folder.appendingPathComponent(row.new)
      guard try Stamp(jpeg) == row.output, try Self.digest(jpeg) == encoded[row.id],
        try Stamp(input) == row.original, try Self.digest(input) == originals[row.id],
        try Stamp(jpeg) == row.output, try Stamp(input) == row.original
      else { throw Problem("Check \(row.old) and \(row.new). A file changed.") }
    }
    do {
      for row in converted { try check(row) }
      for row in converted {
        try check(row)
        try Task.checkCancellation()
        guard unlink(folder.appendingPathComponent(row.old).path) == 0 else {
          throw Problem("Couldn’t delete \(row.old). Check the folder permissions.")
        }
        outcome.removed += 1
      }
    } catch {
      outcome.deletionError = "Deletion stopped. " + error.localizedDescription
    }
  }

  // A failed Trash request leaves the original in place. Report those names
  // separately because the new files have already been verified and committed.
  private mutating func trashConvertedOriginals(in folder: URL) -> [String] {
    var kept: [String] = []
    guard trash else { return [] }
    for row in rows where row.convert {
      let original = folder.appendingPathComponent(row.old)
      do {
        guard try Stamp(original) == row.original,
          try Stamp(folder.appendingPathComponent(row.new)) == row.output
        else { throw Problem("Changed file") }
        var url: NSURL?
        try Self.fm.trashItem(at: original, resultingItemURL: &url)
        if let url {
          if trashed == nil { trashed = [:] }
          trashed?[row.old] = url as URL
        }
      } catch { kept.append(row.old) }
    }
    return kept
  }

  // MARK: - Recovery after interruption

  private static func clean(_ stage: URL) throws {
    guard try fm.contentsOfDirectory(atPath: stage.path).allSatisfy({ $0 == "batch.json" }) else {
      throw Problem("Check unexpected files in \(stage.path).")
    }
    let journal = stage.appendingPathComponent("batch.json")
    if fm.fileExists(atPath: journal.path), unlink(journal.path) != 0 {
      throw Problem("Couldn’t clear the recovery record.")
    }
    guard rmdir(stage.path) == 0 else { throw Problem("Check unexpected files in \(stage.path).") }
  }

  private func cleanCommitted(_ folder: URL) throws {
    let stage = Self.location(folder)
    for row in rows where row.stagedJPEG != nil {
      let slot = stage.appendingPathComponent(row.slot)
      guard Self.fm.fileExists(atPath: slot.path) else { continue }
      guard row.convert, try Stamp(slot) == row.stagedJPEG,
        try Stamp(folder.appendingPathComponent(row.new)) == row.output, unlink(slot.path) == 0
      else { throw Problem("Check \(row.new) and its staged JPEG before cleanup.") }
    }
    try Self.clean(stage)
  }

  static func retryCleanup(_ folder: URL) throws {
    try locked(folder) {
      guard pending(folder) else { return }
      let stage = location(folder)
      guard try stage.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
        throw Problem("Invalid recovery directory.")
      }
      // Another batch may have started since the warning appeared.
      let contents = try fm.contentsOfDirectory(atPath: stage.path)
      if !contents.isEmpty {
        let data = try Data(contentsOf: stage.appendingPathComponent("batch.json"))
        let batch = try JSONDecoder().decode(Self.self, from: data)
        guard batch.phase == .complete else {
          throw Problem("Open the output folder to recover its unfinished batch.")
        }
        return try restore(folder)
      }
      try clean(stage)
    }
  }

  static func recover(_ folder: URL) throws {
    try locked(folder) { try restore(folder) }
  }

  private static func restore(_ folder: URL) throws {
    let stage = location(folder)
    guard try stage.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
      throw Problem("Invalid recovery directory.")
    }
    if try fm.contentsOfDirectory(atPath: stage.path).isEmpty {
      try clean(stage)
      return
    }
    var batch = try JSONDecoder().decode(
      Self.self, from: Data(contentsOf: stage.appendingPathComponent("batch.json")))
    for (i, row) in batch.rows.enumerated() {
      guard i == row.id,
        [row.old, row.new].allSatisfy({
          !$0.isEmpty && !$0.hasPrefix(".") && !$0.contains("/") && !$0.contains("\0")
        })
      else {
        throw Problem("Invalid recovery record.")
      }
    }
    if batch.phase == .complete { return try batch.cleanCommitted(folder) }
    // Older journals staged unchanged names too.
    let staged = batch.subset == nil ? batch.rows : batch.changes
    let cryptomator = !batch.copying && isCryptomator(folder)
    if batch.phase == .publishing {
      // Undo publication first, so swaps and cycles are safe on a repeated recovery.
      for row in staged {
        let slot = stage.appendingPathComponent(row.slot)
        if let stagedStamp = row.stagedJPEG {
          let dest = folder.appendingPathComponent(row.new)
          guard row.convert, try Stamp(slot) == stagedStamp else { throw Problem("Check \(slot.path).") }
          if fm.fileExists(atPath: dest.path) {
            let original = (batch.source ?? folder).appendingPathComponent(row.old)
            guard original.isFileURL, try Stamp(original) == row.original,
              fm.contentsEqual(atPath: slot.path, andPath: dest.path),
              try Stamp(dest) == row.output, unlink(dest.path) == 0
            else { throw Problem("Check \(row.new) before recovery.") }
          }
        } else if !fm.fileExists(atPath: slot.path) {
          try move(folder.appendingPathComponent(row.new), slot, row.output, cryptomator: cryptomator && !row.convert)
        }
      }
      batch.phase = .restoring
      try batch.record(stage)
    }
    if batch.phase != .complete {
      for row in staged where !batch.copying && !row.convert {
        let slot = stage.appendingPathComponent(row.slot)
        if fm.fileExists(atPath: slot.path) {
          try move(slot, folder.appendingPathComponent(row.old), row.original, cryptomator: cryptomator)
        } else if try Stamp(folder.appendingPathComponent(row.old)) != row.original {
          throw Problem("Check \(row.old) before continuing.")
        }
      }
      // Only discard generated data when the original is still present.
      // During preparation a partial output may have no recorded stamp yet.
      for row in staged where batch.copying || row.convert {
        let slot = stage.appendingPathComponent(row.slot)
        if fm.fileExists(atPath: slot.path) {
          let original = (batch.source ?? folder).appendingPathComponent(row.old)
          guard original.isFileURL, (try? Stamp(original)) == row.original else {
            throw Problem(
              "Original missing or changed. Keep \(slot.path) until you’ve recovered \(row.old).")
          }
          guard batch.phase == .preparing || (try? Stamp(slot)) == (row.stagedJPEG ?? row.output),
            unlink(slot.path) == 0
          else { throw Problem("Check \(slot.path).") }
        }
      }
    }
    try clean(stage)
  }

  // MARK: - Undo a completed batch

  // Undo uses the same journal for cycles. Generated files get unique visible names
  // before going to Trash, so a failed Trash operation cannot strand them in staging.
  func undo(in folder: URL) throws -> Outcome {
    guard phase == .complete else { throw Problem("This batch hasn’t finished.") }
    let target = destination ?? folder
    return try Self.locked(target) {
      if copying {
        return try Self.locked(folder) { try undoLocked(folder, target) }
      }
      return try undoLocked(folder, target)
    }
  }

  private func undoLocked(_ folder: URL, _ target: URL) throws -> Outcome {
    guard !Self.pending(folder), !Self.pending(target) else {
      throw Problem("Finish recovery first.")
    }
    var reverse = [Entry]()
    var extras = [Entry]()
    var restore = [(URL, URL, Stamp)]()
    for row in changes {
      guard let output = row.output, try Stamp(target.appendingPathComponent(row.new)) == output
      else {
        throw Problem("Cannot undo. \(row.new) has changed.")
      }
      let generated = copying || row.convert
      if generated {
        let original = folder.appendingPathComponent(row.old)
        if (try? Stamp(original)) != row.original {
          guard let saved = trashed?[row.old], (try? Stamp(saved)) == row.original,
            !Self.fm.fileExists(atPath: original.path)
          else {
            throw Problem("Restore the unchanged original \(row.old) before undoing this batch.")
          }
          restore.append((saved, original, row.original))
        }
      }
      let entry = Entry(
        id: reverse.count, old: row.new,
        new: generated
          ? "Recovered-\(UUID().uuidString).\((row.new as NSString).pathExtension)" : row.old,
        original: output, convert: false, output: output)
      reverse.append(entry)
      if generated { extras.append(entry) }
    }
    var inverse = Batch(reverse: reverse)
    try inverse.validate(target)
    for (saved, original, stamp) in restore { try Self.move(saved, original, stamp) }
    var outcome = try inverse.execute(target, target, { _, _, _ in }, { _, _ in })
    for item in extras {
      let url = target.appendingPathComponent(item.new)
      do {
        guard try Stamp(url) == item.original else { throw Problem("File changed.") }
        try Self.fm.trashItem(at: url, resultingItemURL: nil)
      } catch { outcome.retained.append(item.new) }
    }
    return outcome
  }
}
