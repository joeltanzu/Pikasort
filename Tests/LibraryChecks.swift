import Foundation

@main struct LibraryChecks {
  @MainActor static func main() async throws {
    // An uneven gutter used to yield two marker positions for the same drop.
    let cells = [(2, CGRect(x: 250, y: 16, width: 100, height: 138)),
                 (1, CGRect(x: 120, y: 16, width: 100, height: 138)),
                 (3, CGRect(x: 10, y: 166, width: 100, height: 138))]
    func target(_ x: CGFloat, _ y: CGFloat = 60, selected: IndexSet = [0])
      -> (slot: Int, frame: CGRect)?
    {
      Grid.dropTarget(CGPoint(x: x, y: y), cells: cells, selected: selected)
    }
    for x: CGFloat in [200, 225, 245, 270] {
      precondition(target(x)?.slot == 2 && target(x)?.frame.minX == 233)
    }
    precondition(target(360)?.slot == 3 && target(0, 166)?.slot == 3)
    precondition(target(200, selected: [1, 2]) == nil)
    precondition(target(200, selected: [0, 2])?.slot == 2)
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let lib = Library()
    precondition(lib.fit)
    func waitUntil(_ condition: () -> Bool) async throws {
      for _ in 0..<500 {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(10))
      }
      throw Problem("Timed out")
    }
    for name in ["a.jpg", "b.jpg", "c.png"] {
      try Data(name.utf8).write(to: root.appendingPathComponent(name))
    }
    lib.accept([root.appendingPathComponent("b.jpg"), root.appendingPathComponent("c.png")])
    try await waitUntil { !lib.busy }
    precondition(lib.photos.map(\.name) == ["b.jpg", "c.png"])
    lib.prepare()
    try await waitUntil { !lib.busy }
    precondition(lib.review?.rows.count == 2)
    lib.review = nil
    lib.open(root)
    try await waitUntil { !lib.busy }
    let first = lib.photos
    precondition(first.count == 3 && lib.formats == ["png"])
    let example = try lib.namingExample().get()
    precondition(example == "photo_001.jpg → photo_003.png")
    for start in ["", "-1", "abc", "3.2", String(Int.max)] {
      lib.naming.start = start
      guard case .failure(let error) = lib.namingExample() else { throw Problem("Invalid start accepted") }
      precondition(error.localizedDescription.contains(start == String(Int.max) ? "smaller" : "whole"))
    }
    lib.naming.start = "1"
    lib.selected = Set(first.map(\.id))
    precondition(!lib.canMove)
    lib.selected = [first[0].id, first[2].id]
    precondition(lib.canMove)
    lib.moveSelected(to: 1)
    precondition(lib.photos == [first[1], first[0], first[2]] && lib.selected.count == 2)
    lib.undo()
    precondition(lib.photos == first)
    lib.redo()
    precondition(lib.photos == [first[1], first[0], first[2]])
    lib.undo()
    lib.sort(.name)
    try await waitUntil { !lib.busy }
    precondition(lib.photos == first.reversed() && lib.redoHistory.isEmpty)
    lib.arrange(first)
    lib.undo()
    precondition(lib.photos == first.reversed() && lib.order == .name && !lib.ascending)
    let group = [first[1], first[0], first[2]]
    lib.arrange(group)
    lib.sort(.taken)
    try await waitUntil { !lib.busy }
    precondition(lib.message.contains("3 of 3"))
    lib.undo()
    precondition(lib.order == .custom && lib.photos == group)
    lib.undo()
    try Data("changed".utf8).write(to: first[1].url)
    lib.check()
    try await waitUntil { lib.changed }
    lib.prepare()
    precondition(!lib.busy && lib.review == nil)
    try fm.removeItem(at: first[0].url)
    try Data("added".utf8).write(to: root.appendingPathComponent("d.heic"))
    lib.naming.convert = ["png"]
    lib.naming.originals = .delete
    lib.open(root, reload: true)
    try await waitUntil { !lib.busy }
    precondition(lib.photos.map(\.name) == ["c.png", "b.jpg", "d.heic"])
    precondition(lib.photos[0] == first[2] && lib.photos[1].id != first[1].id)
    precondition(lib.naming.convert == ["png"] && lib.naming.originals == .keep)
    lib.selectConversion(true)
    precondition(lib.naming.convert == ["png", "heic"] && lib.conversionCount == 2)
    lib.naming.originals = .delete
    lib.selectFormat("png", enabled: false)
    precondition(lib.conversionCount == 1 && lib.naming.originals == .keep)
    lib.selectConversion(false)
    let previous = lib.photos
    lib.arrange([previous[0], previous[2], previous[1]])
    lib.naming.prefix = String(repeating: "x", count: 248)
    // The middle HEIC exceeds the byte budget even though the endpoints fit.
    precondition((try? lib.namingExample().get()) == nil)
    lib.naming.convert = ["heic"]
    precondition((try? lib.namingExample().get()) != nil)
    lib.naming = Naming()
    lib.undo()
    lib.prepare()
    try await waitUntil { !lib.busy }
    guard let plan = lib.review else { throw Problem("Review missing") }
    lib.apply(plan)
    lib.open(fm.temporaryDirectory)
    try await waitUntil { !lib.busy }
    precondition(lib.folder == root && lib.photos.map(\.name) == plan.rows.map(\.new))
    let other = root.appendingPathComponent("other", isDirectory: true)
    try fm.createDirectory(at: other, withIntermediateDirectories: false)
    lib.open(other)
    precondition(lib.confirmOpen && !lib.busy)
    lib.cancelOpen()
    precondition(lib.folder == root && lib.lastBatch != nil && !lib.confirmOpen)
    lib.undoBatch()
    try await waitUntil { !lib.busy }
    precondition(lib.lastBatch == nil && lib.photos.map(\.name) == plan.rows.map(\.old))
    lib.lastBatch = plan
    lib.open(other)
    lib.proceedOpen()
    try await waitUntil { !lib.busy }
    precondition(lib.folder == other && lib.lastBatch == nil && !lib.confirmOpen)
    print("PASS group moves, undo/redo, filename previews, folder changes, review and undo warning")
  }
}
