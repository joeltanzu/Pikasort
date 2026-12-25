import SwiftUI

private let amber = NSColor(srgbRed: 1, green: 0.70, blue: 0.25, alpha: 1)

/// Share decoded thumbnails across the gallery and review table. File stamps
/// let a rename reuse its image while an edit at the same path gets a new one.
final class Thumbnails {
  static let shared = Thumbnails()
  private let images = NSCache<NSString, NSImage>()
  private let workers = OperationQueue()
  init() {
    workers.maxConcurrentOperationCount = 3
    workers.qualityOfService = .userInitiated
    images.totalCostLimit = 96 * 1024 * 1024
  }
  func request(_ photo: Photo, prefetch: Bool = false, receive: @escaping (NSImage?) -> Void)
    -> Operation?
  {
    let stamp = photo.stamp
    let key =
      "\(stamp.volume)-\(stamp.inode)-\(stamp.seconds)-\(stamp.nanos)-\(stamp.bytes)" as NSString
    if let cached = images.object(forKey: key) {
      receive(cached)
      return nil
    }
    let task = BlockOperation()
    task.addExecutionBlock { [weak task, weak self] in
      guard task?.isCancelled == false else { return }
      let bitmap = Images.thumbnail(photo.url, pixels: 560)
      guard task?.isCancelled == false else { return }
      guard (try? Stamp(photo.url)) == stamp else {
        DispatchQueue.main.async { receive(nil) }
        return
      }
      DispatchQueue.main.async { [weak self] in
        let image = bitmap.map { NSImage(cgImage: $0, size: .zero) }
        if let bitmap, let image {
          self?.images.setObject(image, forKey: key, cost: bitmap.bytesPerRow * bitmap.height)
        }
        receive(image)
      }
    }
    task.queuePriority = prefetch ? .low : .high
    workers.addOperation(task)
    return task
  }
}

// MARK: - Reusable thumbnail cells

final class Tile: NSCollectionViewItem {
  let picture = NSView()
  let caption = NSTextField(labelWithString: "")
  let proposed = NSTextField(labelWithString: "")
  let number = NSTextField(labelWithString: "")
  let badge = NSTextField(labelWithString: "")
  let status = NSTextField(labelWithString: "")
  var job: Operation?
  var identity: UUID?
  override var isSelected: Bool { didSet { highlight() } }
  var moving = false { didSet { highlight() } }
  func highlight() {
    picture.alphaValue = moving && isSelected ? 0.55 : 1
    picture.layer?.borderColor = amber.cgColor
    picture.layer?.borderWidth = isSelected && !moving ? 2 : 0
  }
  override func loadView() {
    view = NSView(frame: NSRect(x: 0, y: 0, width: 162, height: 186))
    picture.wantsLayer = true
    picture.layer?.masksToBounds = true
    picture.layer?.cornerRadius = 4
    caption.textColor = .secondaryLabelColor
    caption.font = .systemFont(ofSize: 11)
    proposed.font = .systemFont(ofSize: 12)
    status.font = .systemFont(ofSize: 11)
    status.textColor = .secondaryLabelColor
    for field in [caption, proposed, status] {
      field.alignment = .center
      field.lineBreakMode = .byTruncatingMiddle
    }
    number.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    badge.font = .systemFont(ofSize: 10, weight: .medium)
    for field in [number, badge] {
      field.backgroundColor = NSColor(white: 0, alpha: 0.72)
      field.textColor = .white
      field.drawsBackground = true
    }
    for v in [picture, caption, badge, status, proposed, number] { view.addSubview(v) }
  }
  static func labelHeight(_ library: Library) -> CGFloat {
    library.photosOnly ? 0 : (library.showOriginals ? 38 : 22)
  }
  func label(_ photo: Photo, _ index: Int, _ library: Library) {
    let width = library.tileSize
    let base = Self.labelHeight(library)
    picture.frame = NSRect(x: 0, y: base, width: width, height: width)
    picture.layer?.contentsGravity = library.fit ? .resizeAspect : .resizeAspectFill
    caption.isHidden = library.photosOnly || !library.showOriginals
    caption.frame = NSRect(x: 0, y: 0, width: width, height: 16)
    proposed.isHidden = library.photosOnly
    proposed.frame = NSRect(x: 0, y: base - 22, width: width, height: 18)
    status.frame = NSRect(x: 0, y: base + width / 2 - 10, width: width, height: 20)
    let name = try? library.naming.name(index, photo, count: library.photos.count)
    proposed.stringValue = name ?? "—"
    number.isHidden = library.photosOnly
    number.stringValue =
      " " + ((try? library.naming.number(index, count: library.photos.count)) ?? "–") + " "
    number.sizeToFit()
    number.frame.size.width = min(number.frame.width, width - 12)
    let top = picture.frame.maxY - 6
    number.setFrameOrigin(NSPoint(x: 6, y: top - number.frame.height))
    badge.setFrameOrigin(NSPoint(x: width - badge.frame.width - 6, y: top - badge.frame.height))
    badge.isHidden =
      library.photosOnly || !library.naming.convert.contains(photo.format)
      || badge.frame.minX < number.frame.maxX + 4
    view.toolTip = photo.name + (name.map { " → " + $0 } ?? "")
    view.setAccessibilityLabel("Photo \(index + 1), " + (view.toolTip ?? photo.name))
    view.setAccessibilityHelp("Press Space to preview. Use Command and the arrow keys to move.")
  }
  func show(_ photo: Photo) {
    _ = view
    job?.cancel()
    identity = photo.id
    view.toolTip = photo.name
    caption.stringValue = "Original: " + photo.name
    badge.stringValue = " \(photo.ext.uppercased()) → JPG "
    badge.sizeToFit()
    picture.layer?.contents = nil
    status.stringValue = "…"
    highlight()
    job = Thumbnails.shared.request(photo) { [weak self] image in
      // Scrolling can reuse a tile before the previous request completes.
      guard let self, self.identity == photo.id else { return }
      self.picture.layer?.contents = image
      self.status.stringValue = image == nil ? "Preview unavailable" : ""
    }
  }
  override func prepareForReuse() {
    super.prepareForReuse()
    job?.cancel()
    moving = false
    identity = nil
  }
}

// MARK: - Selection and drag insertion

final class Grid: NSCollectionView {
  weak var library: Library?
  override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    guard let flow = collectionViewLayout as? NSCollectionViewFlowLayout else { return }
    let width = flow.itemSize.width
    let count = max(1, floor((newSize.width - 14) / (width + 10)))
    let margin = max(12, floor((newSize.width - count * width - (count - 1) * 10) / 2))
    if flow.sectionInset.left != margin {
      flow.sectionInset = NSEdgeInsets(top: 16, left: margin, bottom: 16, right: margin)
    }
  }
  var trackingPhoto = false
  var anchor: Int?
  func refreshLabels() {
    guard let library, let owner = dataSource as? Gallery.Coordinator else { return }
    for case let tile as Tile in visibleItems() {
      if let index = indexPath(for: tile)?.item, owner.items.indices.contains(index) {
        tile.label(owner.items[index], index, library)
      }
    }
  }

  override func mouseDown(with event: NSEvent) {
    guard let library, !library.editingLocked, let owner = dataSource as? Gallery.Coordinator, let window
    else { return }
    let origin = convert(event.locationInWindow, from: nil)
    guard let start = indexPathForItem(at: origin), owner.items.indices.contains(start.item) else {
      selectionIndexPaths = []
      library.selected = []
      library.focusedPhotoID = nil
      anchor = nil
      return
    }
    window.makeFirstResponder(self)
    let original = owner.items
    let index = start.item
    let id = original[index].id
    var paths = selectionIndexPaths
    let toggle = event.modifierFlags.contains(.command)
    let range = event.modifierFlags.contains(.shift)
    if range, let a = anchor ?? original.firstIndex(where: { $0.id == library.focusedPhotoID }),
      original.indices.contains(a)
    {
      anchor = a
      paths = Set((min(a, index)...max(a, index)).map { IndexPath(item: $0, section: 0) })
    } else if toggle {
      if paths.contains(start) { paths.remove(start) } else { paths.insert(start) }
      anchor = index
    } else if !paths.contains(start) {
      paths = [start]
      anchor = index
    }
    selectionIndexPaths = paths
    library.selected = Set(paths.map { original[$0.item].id })
    library.focusedPhotoID = paths.contains(start) ? id : paths.min().map { original[$0.item].id }
    if toggle || range { return }
    if event.clickCount == 2 {
      library.preview = original[index]
      return
    }
    // Apply the move on mouse-up so Escape can cancel it and Undo restores the previous order.
    trackingPhoto = true
    let marker = NSView()
    marker.wantsLayer = true
    marker.layer?.backgroundColor = amber.cgColor
    marker.layer?.cornerRadius = 1.5
    marker.layer?.zPosition = 10
    let indices = IndexSet(paths.map { $0.item })
    defer {
      for case let tile as Tile in visibleItems() { tile.moving = false }
      marker.removeFromSuperview()
      trackingPhoto = false
    }
    var dragged = false
    while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .keyDown]) {
      if next.type == .keyDown {
        if next.keyCode == 53 { return }
        continue
      }
      if next.type == .leftMouseDragged { autoscroll(with: next) }
      let point = convert(next.locationInWindow, from: nil)
      if hypot(origin.x - point.x, origin.y - point.y) > 4 { dragged = true }
      let slot = dragged ? insertion(at: point, marker: marker, selected: indices) : nil
      marker.isHidden = slot == nil
      if next.type == .leftMouseUp {
        if !dragged {
          select([start], focus: index)
          anchor = index
        } else if let slot, library.photos == original {
          // Convert the slot in the visible order to an index after lifting the group.
          let before = paths.filter { $0.item < slot }.count
          library.moveSelected(to: slot - before)
        }
        return
      }
    }
  }

  private func insertion(at point: NSPoint, marker: NSView, selected: IndexSet) -> Int? {
    guard visibleRect.contains(point) else { return nil }
    var cells = [(Int, NSRect)]()
    for case let tile as Tile in visibleItems() {
      if !tile.moving { tile.moving = true }
      if let index = indexPath(for: tile)?.item { cells.append((index, tile.view.frame)) }
    }
    guard let target = Self.dropTarget(point, cells: cells, selected: selected) else { return nil }
    marker.frame = target.frame
    if marker.superview == nil { addSubview(marker) }
    return target.slot
  }

  // Flow layout can distribute spare width between cells. Both sides of a gap
  // must resolve to the same midpoint, independent of visibleItems() order.
  static func dropTarget(_ point: NSPoint, cells: [(Int, NSRect)], selected: IndexSet)
    -> (slot: Int, frame: NSRect)?
  {
    guard let (_, rect) = cells.first(where: {
      point.y >= $0.1.minY - 6 && point.y < $0.1.maxY + 6
    }) else { return nil }
    let row = cells.filter { $0.1.midY == rect.midY }.sorted { $0.0 < $1.0 }
    let right = row.firstIndex { point.x < $0.1.midX } ?? row.count
    let slot = row[0].0 + right
    // Every slot inside or immediately beside a contiguous selection is a no-op.
    if selected.rangeView.count == 1, let range = selected.rangeView.first,
      (range.lowerBound...range.upperBound).contains(slot) { return nil }
    let x: CGFloat
    if right == 0 { x = row[0].1.minX - 5 }
    else if right == row.count { x = row[right - 1].1.maxX + 5 }
    else { x = (row[right - 1].1.maxX + row[right].1.minX) / 2 }
    return (slot, NSRect(x: floor(x - 1.5), y: rect.minY, width: 3, height: rect.height))
  }

  private func select(_ paths: Set<IndexPath>, focus: Int) {
    guard let library, library.photos.indices.contains(focus) else { return }
    selectionIndexPaths = paths
    library.selected = Set(paths.map { library.photos[$0.item].id })
    library.focusedPhotoID = library.photos[focus].id
  }

  override func selectAll(_ sender: Any?) {
    guard let library, !library.editingLocked, !library.photos.isEmpty else { return }
    select(Set(library.photos.indices.map { IndexPath(item: $0, section: 0) }), focus: 0)
    anchor = 0
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    guard let library, !library.editingLocked,
      let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)),
      library.photos.indices.contains(path.item)
    else { return nil }
    window?.makeFirstResponder(self)
    if !selectionIndexPaths.contains(path) {
      select([path], focus: path.item)
      anchor = path.item
    }
    let menu = NSMenu()
    menu.autoenablesItems = false
    for (tag, title) in ["Move to Beginning", "Move to End", "Move to Position…"].enumerated() {
      let item = menu.addItem(withTitle: title, action: #selector(moveGroup(_:)), keyEquivalent: "")
      item.tag = tag
      item.target = self
      item.isEnabled = library.canMove
    }
    return menu
  }

  @objc private func moveGroup(_ sender: NSMenuItem) {
    guard let library, !library.editingLocked else { return }
    switch sender.tag {
    case 0: library.moveSelected(to: 0)
    case 1: library.moveSelected(to: library.photos.count - library.selected.count)
    default: library.movePrompt = true
    }
  }

  // MARK: - Keyboard navigation

  override func keyDown(with event: NSEvent) {
    guard let library, !library.editingLocked, !library.photos.isEmpty else { return }
    let focus = library.photos.firstIndex { $0.id == library.focusedPhotoID }
    if event.keyCode == 49, let focus {
      library.preview = library.photos[focus]
      return
    }
    let columns = max(1, Int(floor((bounds.width - 14) / (library.tileSize + 10))))
    let delta: Int
    switch event.keyCode {
    case 123: delta = -1
    case 124: delta = 1
    case 125: delta = columns
    case 126: delta = -columns
    default:
      super.keyDown(with: event)
      return
    }
    if event.modifierFlags.contains(.command) {
      guard let first = selectionIndexPaths.map({ $0.item }).min() else { return }
      library.moveSelected(
        to: min(max(0, first + delta), library.photos.count - library.selected.count))
      return
    }
    let target = min(max(0, focus.map { $0 + delta } ?? 0), library.photos.count - 1)
    if !event.modifierFlags.contains(.shift) { anchor = target }
    let start = anchor ?? focus ?? target
    anchor = start
    let range = min(start, target)...max(start, target)
    select(Set(range.map { IndexPath(item: $0, section: 0) }), focus: target)
    scrollToItems(
      at: [IndexPath(item: target, section: 0)],
      scrollPosition: .nearestHorizontalEdge.union(.nearestVerticalEdge))
  }

}

// MARK: - SwiftUI and AppKit coordination

struct Gallery: NSViewRepresentable {
  @ObservedObject var library: Library
  func makeCoordinator() -> Coordinator { Coordinator(library) }
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    let grid = Grid()
    grid.library = library
    grid.setAccessibilityLabel("Photo order")
    let layout = NSCollectionViewFlowLayout()
    layout.itemSize = NSSize(width: 162, height: 186)
    layout.minimumInteritemSpacing = 10
    layout.minimumLineSpacing = 12
    layout.sectionInset = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
    grid.collectionViewLayout = layout
    grid.backgroundColors = [.clear]
    grid.isSelectable = true
    grid.allowsMultipleSelection = true
    grid.register(Tile.self, forItemWithIdentifier: .init("tile"))
    grid.dataSource = context.coordinator
    grid.delegate = context.coordinator
    grid.prefetchDataSource = context.coordinator

    scroll.documentView = grid
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    let coordinator = context.coordinator
    guard let grid = scroll.documentView as? Grid, !grid.trackingPhoto else { return }
    let changed = coordinator.items != library.photos
    let height = library.tileSize + Tile.labelHeight(library)
    let resize = coordinator.width != library.tileSize || coordinator.height != height
    if resize, let layout = grid.collectionViewLayout as? NSCollectionViewFlowLayout {
      coordinator.width = library.tileSize
      coordinator.height = height
      layout.itemSize = NSSize(width: coordinator.width, height: height)
      layout.sectionInset = NSEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
      layout.invalidateLayout()
    }
    if changed || resize {
      // Reloading sends selection callbacks for old index paths. Ignore them
      // until the same photo IDs have been selected at their new positions.
      coordinator.syncing = true
      let ids = library.selected
      coordinator.items = library.photos
      grid.anchor = coordinator.items.firstIndex { $0.id == library.focusedPhotoID }
      grid.reloadData()
      grid.selectionIndexPaths = coordinator.paths(ids)
      if changed, let anchor = grid.anchor {
        grid.scrollToItems(
          at: [IndexPath(item: anchor, section: 0)], scrollPosition: .nearestVerticalEdge)
      } else if changed {
        grid.scroll(.zero)
      }
      coordinator.syncing = false
    }
    grid.refreshLabels()
  }

  @MainActor
  final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout,
    NSCollectionViewPrefetching
  {
    let library: Library
    var items = [Photo]() {
      didSet {
        if !warmup.isEmpty {
          warmup.values.forEach { $0.cancel() }
          warmup.removeAll()
        }
      }
    }
    var height = 0.0
    var width = 0.0
    var syncing = false
    func paths(_ ids: Set<UUID>) -> Set<IndexPath> {
      Set(
        items.indices.compactMap {
          ids.contains(items[$0].id) ? IndexPath(item: $0, section: 0) : nil
        })
    }
    var warmup = [IndexPath: Operation]()
    func collectionView(_ collectionView: NSCollectionView, prefetchItemsAt paths: [IndexPath]) {
      warmup = warmup.filter { !$0.value.isFinished }
      for path in paths.prefix(12) where items.indices.contains(path.item) && warmup[path] == nil {
        warmup[path] = Thumbnails.shared.request(items[path.item], prefetch: true) { _ in }
      }
    }
    func collectionView(
      _ collectionView: NSCollectionView, cancelPrefetchingForItemsAt paths: [IndexPath]
    ) {
      for path in paths { warmup.removeValue(forKey: path)?.cancel() }
    }
    init(_ library: Library) { self.library = library }
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int)
      -> Int
    {
      items.count
    }
    func collectionView(
      _ collectionView: NSCollectionView, itemForRepresentedObjectAt path: IndexPath
    )
      -> NSCollectionViewItem
    {
      let tile = collectionView.makeItem(withIdentifier: .init("tile"), for: path) as! Tile
      tile.show(items[path.item])
      tile.label(items[path.item], path.item, library)
      return tile
    }
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt paths: Set<IndexPath>)
    {
      guard !syncing, (collectionView as? Grid)?.trackingPhoto != true else { return }
      library.selected = Set(
        collectionView.selectionIndexPaths.compactMap {
          items.indices.contains($0.item) ? items[$0.item].id : nil
        })
      if let path = paths.first, items.indices.contains(path.item) {
        library.focusedPhotoID = items[path.item].id
      }
    }
    func collectionView(
      _ collectionView: NSCollectionView, didDeselectItemsAt paths: Set<IndexPath>
    ) {
      guard !syncing, (collectionView as? Grid)?.trackingPhoto != true else { return }
      let remaining = collectionView.selectionIndexPaths.compactMap {
        items.indices.contains($0.item) ? items[$0.item].id : nil
      }
      library.selected = Set(remaining)
      if let focus = library.focusedPhotoID, !library.selected.contains(focus) {
        library.focusedPhotoID = remaining.first
      }
    }
  }
}
