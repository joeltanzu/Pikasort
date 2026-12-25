import Combine
import SwiftUI

enum Order: String, CaseIterable {
  case name = "Name"
  case modified = "Date Modified"
  case taken = "Date Taken"
  case size = "Size"
  case custom = "Custom Order"
}

/// Manages the photos and editing state for one window. Background tasks work from snapshots.
@MainActor final class Library: ObservableObject {
  // MARK: - Loaded photos and display options

  @Published var folder: URL?
  @Published var hasTrash = true
  // nil tracks the whole folder. Explicit filenames keep unrelated photos out
  // of a dropped selection, including after conversion or a folder reload.
  @Published var subset: Set<String>?
  @Published var photos = [Photo]() {
    didSet { extensionExamples = nil }
  }
  @Published var formats = [String]()
  var formatCounts = [String: Int]()
  var conversionCount: Int { naming.convert.reduce(0) { $0 + (formatCounts[$1] ?? 0) } }

  func selectConversion(_ enabled: Bool) {
    naming.convert = enabled ? Set(formats) : []
    naming.originals = .keep
  }

  func selectFormat(_ format: String, enabled: Bool) {
    if enabled { naming.convert.insert(format) } else { naming.convert.remove(format) }
    naming.originals = .keep
  }
  @Published var showOriginals = true
  @Published var photosOnly = false
  @Published var tileSize = 162.0
  @Published var fit = true

  // The focused photo opens in Preview. A drag moves the whole selection.
  @Published var focusedPhotoID: UUID?
  @Published var selected = Set<UUID>()
  @Published var order = Order.name
  @Published var ascending = true
  private var dates = [Stamp: Double]()
  private var fallback = Set<Stamp>()

  // Arrangement history is independent of Undo Last Batch, which changes files on disk.
  typealias Arrangement = (photos: [Photo], order: Order, ascending: Bool)
  private static let historyLimit = 20
  @Published private(set) var history = [Arrangement]()
  @Published private(set) var redoHistory = [Arrangement]()

  // MARK: - Naming and dialogs

  @Published var naming = Naming()
  @Published var copies = false
  private var extensionExamples: [String: Photo]?
  @Published var lastBatch: Batch?
  @Published var review: Batch?
  @Published var preview: Photo?
  @Published var recovery: URL?
  @Published var error: String?
  @Published var movePrompt = false
  @Published var confirmOpen = false
  private var pendingOpen: (() -> Void)?

  // MARK: - Background work and folder monitoring

  @Published var message = ""
  @Published var working = ""
  @Published var progress = 0.0
  @Published var canCancel = false
  @Published var writing = false
  var busy: Bool { !working.isEmpty }
  @Published var cleanupFolder: URL?
  private var afterCleanup: (() -> Void)?
  var editingLocked: Bool { busy || cleanupFolder != nil }
  var canMove: Bool { !editingLocked && !selected.isEmpty && selected.count < photos.count }
  var canReview: Bool { !editingLocked && !changed && !photos.isEmpty }

  private func finishWork() {
    writing = false
    canCancel = false
    cancelWork = nil
    progress = 0
    working = ""
  }
  private var cancelWork: (() -> Void)?

  @Published var changed = false
  private var monitor: DispatchSourceFileSystemObject?
  private var poll: Timer?
  private var scanning = false
  private var snapshot = [String: Stamp]()
  // Ignore results from cancelled reads, which may finish after another folder opens.
  private var readToken: UUID?
  // Invalidate old folder checks and queued progress callbacks when work changes.
  private var generation = UUID()

  // MARK: - Opening and cancelling

  func cancel() {
    cancelWork?()
    canCancel = false
    if readToken != nil {
      readToken = nil
      finishWork()
      message = "Stopped reading the folder."
    }
  }

  func accept(_ urls: [URL]) {
    guard !busy, !urls.isEmpty else { return }
    let files = urls.map { $0.standardizedFileURL }
    if files.count == 1 && files[0].isFileURL && files[0].hasDirectoryPath {
      open(files[0])
      return
    }
    let folder = files[0].deletingLastPathComponent()
    guard
      files.allSatisfy({
        $0.isFileURL && !$0.hasDirectoryPath && $0.deletingLastPathComponent() == folder
          && Photo.formats.contains($0.pathExtension.lowercased())
      })
    else {
      error = "Choose one folder or photos from the same folder."
      return
    }
    let names = files.map(\.lastPathComponent)
    guard Set(names).count == names.count else {
      error = "Choose each photo only once."
      return
    }
    open(folder, preferred: names, scope: Set(names))
  }

  func choose() {
    guard !busy, review == nil, recovery == nil else { return }
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = true
    panel.allowsMultipleSelection = true
    if panel.runModal() == .OK { accept(panel.urls) }
  }

  /// Reload keeps the existing order. After a batch, preferred contains the
  /// new filenames in the order the user reviewed.
  func open(
    _ url: URL, reload: Bool = false, recovering: Bool = false, preferred: [String] = [],
    scope: Set<String>? = nil, keepUndo: Bool = false, confirmed: Bool = false
  ) {
    guard !busy, !confirmOpen, !movePrompt, review == nil, preview == nil, recovery == nil else {
      return
    }
    if !recovering && Batch.pending(url) {
      if scope != nil {
        error = "Open the containing folder to finish recovery before choosing individual photos."
        return
      }
      guard Batch.available(url) else {
        error = "This folder is busy. Wait for the active batch to finish."
        return
      }
      recovery = url
      return
    }
    let forgetUndo = !keepUndo && (!reload || folder != url)
    if forgetUndo && (lastBatch != nil || cleanupFolder != nil) && !confirmed {
      pendingOpen = { [weak self] in
        self?.open(
          url, reload: reload, recovering: recovering, preferred: preferred,
          scope: scope, confirmed: true)
      }
      confirmOpen = true
      return
    }
    let filter = reload ? subset : scope
    progress = 0
    working = "Reading folder…"
    message = ""
    generation = UUID()
    let token = generation
    let scan = Task.detached {
      if recovering { try Batch.recover(url) }
      return try (Photo.scan(url, names: filter), Batch.hasTrash(url))
    }
    if !recovering {
      readToken = token
      canCancel = true
      cancelWork = { scan.cancel() }
    } else {
      writing = true
    }
    Task {
      do {
        let (list, supportsTrash) = try await scan.value
        guard recovering || readToken == token else { return }
        if let filter, !reload, list.count != filter.count {
          throw Problem(
            "Some selected photos are hidden, missing or unavailable. Choose regular image files.")
        }
        if forgetUndo {
          lastBatch = nil
          cleanupFolder = nil
          afterCleanup = nil
        }
        subset = filter
        // Reuse IDs only when the file at that name still matches. A file
        // replaced by another app must get a fresh thumbnail.
        let previous = reload ? photos : []
        let old = Dictionary(uniqueKeysWithValues: previous.map { ($0.name, $0) })
        let byName = Dictionary(
          uniqueKeysWithValues: list.map { photo in
            if let existing = old[photo.name], existing.stamp == photo.stamp {
              return (photo.name, existing)
            }
            return (photo.name, photo)
          })
        let first = preferred.isEmpty ? previous.map(\.name) : preferred
        let seen = Set(first)
        photos = first.compactMap { byName[$0] } + list.filter { !seen.contains($0.name) }
        snapshot = byName.mapValues(\.stamp)
        formatCounts = list.reduce(into: [:]) { $0[$1.format, default: 0] += 1 }
        formats = formatCounts.keys.filter { $0 != "jpg" }.sorted()
        if reload {
          naming.convert.formIntersection(formats)
        } else {
          naming.convert.removeAll()
        }
        naming.originals = .keep
        history = []
        redoHistory = []
        movePrompt = false
        focusedPhotoID = nil
        selected = []
        order = first.isEmpty ? .name : .custom
        ascending = true
        dates.removeAll()
        fallback.removeAll()
        hasTrash = supportsTrash
        folder = url
        changed = false
        watch(url)
        if recovering { message = "Recovery finished. Check the folder before renaming." }
      } catch {
        guard recovering || readToken == token else { return }
        self.error = error.localizedDescription
      }
      readToken = nil
      finishWork()
    }
  }

  func proceedOpen() {
    let action = pendingOpen
    cancelOpen()
    action?()
  }

  func cancelOpen() {
    confirmOpen = false
    pendingOpen = nil
  }

  // MARK: - External folder changes

  private func watch(_ url: URL) {
    monitor?.cancel()
    poll?.invalidate()
    let fd = Darwin.open(url.path, O_EVTONLY)
    if fd >= 0 {
      let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: fd, eventMask: [.write, .delete, .rename, .attrib], queue: .main)
      source.setEventHandler { [weak self] in self?.check() }
      source.setCancelHandler { close(fd) }
      monitor = source
      source.resume()
    }
    // Directory events can miss edits in place.
    poll = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.check() }
    }
  }

  func check() {
    guard let url = folder, !busy, !scanning, !changed else { return }
    let filter = subset
    scanning = true
    let token = generation
    Task {
      let current = try? await Task.detached {
        try Photo.snapshot(url, names: filter)
      }.value
      if token == generation && !busy { changed = current != snapshot || Batch.pending(url) }
      scanning = false
    }
  }

  // MARK: - Sorting and manual order

  func sort(_ key: Order) {
    guard !busy else { return }
    let sortAscending = order == key ? !ascending : true
    let missing = fallback
    let input = photos
    let cache = dates
    working = "Sorting…"
    Task {
      let task = Task.detached {
        var values = cache
        var unavailable = missing
        if key == .taken {
          let formatter = DateFormatter()
          formatter.locale = Locale(identifier: "en_US_POSIX")
          formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
          for photo in input where values[photo.stamp] == nil {
            try Task.checkCancellation()
            if let date = autoreleasepool(invoking: { Images.taken(photo, formatter: formatter) }) {
              values[photo.stamp] = date
            } else {
              unavailable.insert(photo.stamp)
              values[photo.stamp] = Double(photo.stamp.seconds)
            }
          }
        }
        let sorted = input.sorted { a, b in
          let (left, right) = sortAscending ? (a, b) : (b, a)
          switch key {
          case .modified:
            return (left.stamp.seconds, left.stamp.nanos) < (right.stamp.seconds, right.stamp.nanos)
          case .size: return left.stamp.bytes < right.stamp.bytes
          case .taken: return (values[left.stamp] ?? 0) < (values[right.stamp] ?? 0)
          default: return left.name.localizedStandardCompare(right.name) == .orderedAscending
          }
        }
        try Task.checkCancellation()
        return (sorted, values, unavailable)
      }
      canCancel = true
      cancelWork = { task.cancel() }
      defer { finishWork() }
      guard let result = try? await task.value else { return }
      dates = result.1
      fallback = result.2
      let count = key == .taken ? input.filter { fallback.contains($0.stamp) }.count : 0
      remember()
      message =
        count > 0
        ? "Used modification dates for \(count) of \(input.count) photos without capture dates."
        : ""
      ascending = sortAscending
      order = key
      photos = result.0
    }
  }

  private func remember() {
    redoHistory = []
    history = Array(history.suffix(Self.historyLimit - 1)) + [(photos, order, ascending)]
    message = ""
  }

  func arrange(_ items: [Photo]) {
    guard !busy, items != photos else { return }
    remember()
    photos = items
    order = .custom
  }

  func undo() {
    if !busy, let previous = history.popLast() {
      redoHistory.append((photos, order, ascending))
      (photos, order, ascending) = previous
      message = ""
    }
  }

  func redo() {
    if !busy, let next = redoHistory.popLast() {
      history.append((photos, order, ascending))
      (photos, order, ascending) = next
      message = ""
    }
  }

  // Position is measured after removing selected photos. Keep their relative order.
  func moveSelected(to position: Int) {
    guard canMove else { return }
    let block = photos.filter { selected.contains($0.id) }
    var remaining = photos.filter { !selected.contains($0.id) }
    guard !block.isEmpty, (0...remaining.count).contains(position) else { return }
    remaining.insert(contentsOf: block, at: position)
    arrange(remaining)
  }

  // MARK: - Review and file operations

  func namingExample() -> Result<String, Error> {
    Result {
      guard let first = photos.first, let last = photos.last else { return "" }
      let start = try naming.name(0, first, count: photos.count)
      if photos.count == 1 { return start }
      // Padding is uniform across the batch, so only the output extension can
      // change the byte count. Check each distinct suffix once per edit.
      if extensionExamples == nil {
        var examples = [String: Photo]()
        for photo in photos { examples[photo.ext] = photo }
        extensionExamples = examples
      }
      if let examples = extensionExamples {
        for photo in examples.values {
          _ = try naming.name(0, photo, count: photos.count)
        }
      }
      let end = try naming.name(photos.count - 1, last, count: photos.count)
      return start + " → " + end
    }
  }

  func selectDestination() {
    if !copies {
      prepare()
      return
    }
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = "Use Folder"
    panel.message = "Choose a different folder for the renamed copies."
    if panel.runModal() == .OK, let dest = panel.url { prepare(destination: dest) }
  }

  func prepare(destination: URL? = nil) {
    guard canReview, let url = folder else { return }
    working = "Checking filenames…"
    let list = photos
    let settings = naming
    let limited = subset != nil
    Task {
      do {
        let job = Task.detached {
          let plan = try Batch(list, settings, destination: destination, subset: limited)
          if let destination, Batch.pending(destination) {
            throw Problem("Open the destination folder to finish recovery first.")
          }
          guard !plan.changes.isEmpty else {
            throw Problem("These files already have the requested names.")
          }
          try plan.validate(url)
          try Task.checkCancellation()
          return plan
        }
        canCancel = true
        cancelWork = { job.cancel() }
        review = try await job.value
      } catch is CancellationError { message = "Review cancelled." } catch {
        self.error = error.localizedDescription
      }
      finishWork()
    }
  }

  func apply(_ batch: Batch, confirmedDeletion: Bool = false) {
    guard let url = folder, canReview else { return }
    guard !batch.deleting || confirmedDeletion else { return }
    review = nil
    naming.originals = .keep
    writing = true
    working = "Preparing photos…"
    generation = UUID()
    let token = generation
    Task {
      do {
        let job = Task.detached {
          var plan = batch
          var previousStep: Batch.Step?
          let outcome = try plan.run(url, confirmedDeletion: confirmedDeletion) { step, completed, total in
            guard step != previousStep || completed % max(1, total / 100) == 0 || completed == total
            else { return }
            previousStep = step
            DispatchQueue.main.async {
              guard self.generation == token, self.writing else { return }
              self.progress = Double(completed) / Double(total)
              switch step {
              case .preparing: self.working = "Preparing photos…"
              case .publishing: self.working = batch.copying ? "Saving copies…" : "Renaming photos…"
              case .verifying: self.working = "Verifying files…"
              case .finishing:
                self.working = "Finishing…"
                self.canCancel = false
              }
            }
          }
          return (plan, outcome)
        }
        canCancel = true
        cancelWork = { job.cancel() }
        let (done, outcome) = try await job.value
        finishWork()
        // Undo needs exclusive renames, which the JPEG copy fallback lacks.
        lastBatch = done.deleting || done.rows.contains { $0.stagedJPEG != nil } ? nil : done
        complete(done, in: url, outcome: outcome, undo: false)
      } catch is CancellationError {
        finishWork()
        message = "Cancelled. No names changed."
        check()
      } catch {
        finishWork()
        changed = true
        self.error = error.localizedDescription
      }
    }
  }

  func undoBatch() {
    guard !editingLocked, let batch = lastBatch, let url = folder else { return }
    working = "Restoring files…"
    writing = true
    generation = UUID()
    Task {
      do {
        let outcome = try await Task.detached { try batch.undo(in: url) }.value
        finishWork()
        lastBatch = nil
        complete(batch, in: url, outcome: outcome, undo: true)
      } catch {
        finishWork()
        self.error = error.localizedDescription
      }
    }
  }

  private func complete(_ batch: Batch, in folder: URL, outcome: Batch.Outcome, undo: Bool) {
    let count = batch.changes.count
    var summary: String
    if undo {
      summary = "Last batch undone."
    } else if let destination = batch.destination {
      let copies = count == 1 ? "1 copy" : "\(count) copies"
      summary = "Saved \(copies) to \(destination.lastPathComponent)."
    } else {
      summary = count == 1 ? "Renamed 1 photo." : "Renamed \(count) photos."
    }
    if batch.deleting {
      summary = "Converted \(batch.conversionCount) to JPEG. Permanently deleted \(outcome.removed) of \(batch.conversionCount) originals."
    } else if batch.rows.contains(where: { $0.stagedJPEG != nil }) {
      summary += " Undo isn’t available on this drive."
    }
    var warnings = [String]()
    if let reason = outcome.deletionError { warnings.append(reason) }
    if let name = outcome.retained.first {
      let kind = undo ? "generated files" : "originals"
      warnings.append("Couldn’t move \(outcome.retained.count) \(kind) to Trash. Check \(name).")
    }
    if let reason = outcome.cleanupError {
      cleanupFolder = batch.destination ?? folder
      afterCleanup = { [weak self] in self?.refresh(batch, in: folder, undo: undo, summary: summary) }
      message = summary + " Cleanup pending."
      warnings.append("Leave the recovery record in place. Resolve the issue below, then choose Retry Cleanup.\n\n\(reason)")
    } else {
      refresh(batch, in: folder, undo: undo, summary: summary)
    }
    if !warnings.isEmpty { error = ([summary] + warnings).joined(separator: "\n\n") }
  }

  private func refresh(_ batch: Batch, in folder: URL, undo: Bool, summary: String) {
    if batch.copying {
      message = summary
      return
    }
    changed = true
    let names = batch.rows.map { undo ? $0.old : $0.new }
    let limited = batch.subset == true || (!undo && batch.rows.contains(where: \.convert))
    open(folder, preferred: names, scope: limited ? Set(names) : nil, keepUndo: true)
    message = summary + (limited && !undo ? " Showing the output set only." : "")
  }

  func retryCleanup() {
    guard !busy, let target = cleanupFolder else { return }
    working = "Finishing…"
    writing = true
    generation = UUID()
    Task {
      do {
        try await Task.detached { try Batch.retryCleanup(target) }.value
        finishWork()
        cleanupFolder = nil
        let refresh = afterCleanup
        afterCleanup = nil
        refresh?()
      } catch {
        finishWork()
        self.error = "Cleanup is still pending. \(error.localizedDescription)"
      }
    }
  }
}
