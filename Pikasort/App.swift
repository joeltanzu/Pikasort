import SwiftUI

private struct PrimaryAction: ButtonStyle {
  var destructive = false
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 13, weight: .semibold))
      .foregroundStyle(enabled ? (destructive ? Color.white : Color(white: 0.10)) : Color.secondary)
      .padding(.horizontal, 17).frame(height: 34)
      .background(
        enabled ? (destructive ? Color(red: 0.73, green: 0.12, blue: 0.12) : gold) : Color.secondary.opacity(0.13), in: RoundedRectangle(cornerRadius: 8)
      )
      .brightness(configuration.isPressed ? -0.10 : 0)
      .contentShape(Rectangle())
  }
}

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
  let library = Library()
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    library.writing ? .terminateCancel : .terminateNow
  }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  func application(_ application: NSApplication, open urls: [URL]) {
    library.accept(urls)
  }
}

@main struct PikasortApp: App {
  @NSApplicationDelegateAdaptor(Delegate.self) var delegate
  var body: some Scene {
    Window("Pikasort", id: "main") {
      Workspace(library: delegate.library)
        .onAppear {
          let args = CommandLine.arguments
          if args.count > 1, !args[1].hasPrefix("-") {
            delegate.library.accept(args.dropFirst().map { URL(fileURLWithPath: $0) })
          }
        }
    }
    .defaultSize(width: 1080, height: 740)
    .windowResizability(.contentMinSize)
    .commands { PhotoCommands(library: delegate.library) }
  }
}

private let gold = Color(red: 1, green: 0.70, blue: 0.25)
private let detail = Color.primary.opacity(0.76)
private let caution = Color(
  nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      ? NSColor(srgbRed: 1, green: 0.51, blue: 0.47, alpha: 1)
      : NSColor(srgbRed: 0.7, green: 0.1, blue: 0.07, alpha: 1)
  })
private let ink = Color(
  nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      ? NSColor(srgbRed: 0.09, green: 0.094, blue: 0.098, alpha: 1)
      : NSColor(white: 0.97, alpha: 1)
  })

// MARK: - Menu commands and keyboard shortcuts

private struct PhotoCommands: Commands {
  @ObservedObject var library: Library
  var dialogOrWorkActive: Bool {
    library.busy || library.review != nil || library.preview != nil || library.movePrompt || library.confirmOpen
      || library.recovery != nil || library.error != nil
  }
  var locked: Bool { dialogOrWorkActive || library.cleanupFolder != nil }
  // Keep keyboard undo local to an active text editor. The grid maintains
  // arrangement history separately from the last committed file operation.
  private func changeHistory(redo: Bool) {
    if let editor = NSApp.keyWindow?.firstResponder as? NSTextView {
      if redo { editor.undoManager?.redo() } else { editor.undoManager?.undo() }
    } else if !locked {
      if redo { library.redo() } else { library.undo() }
    }
  }
  var body: some Commands {
    CommandGroup(replacing: .newItem) {
      Button("Open…") { library.choose() }.keyboardShortcut("o").disabled(dialogOrWorkActive)
      Button(library.copies ? "Choose Folder for Copies…" : "Review Changes…") {
        library.selectDestination()
      }.keyboardShortcut(.return).disabled(
        locked || !library.canReview || (try? library.namingExample().get()) == nil)
    }
    CommandGroup(after: .toolbar) {
      Button("Larger Thumbnails") { library.tileSize = min(252, library.tileSize + 16) }
        .keyboardShortcut("+").disabled(locked || library.tileSize >= 252)
      Button("Smaller Thumbnails") { library.tileSize = max(128, library.tileSize - 16) }
        .keyboardShortcut("-").disabled(locked || library.tileSize <= 128)
      ViewOptions(library: library).disabled(locked)
    }
    CommandGroup(replacing: .undoRedo) {
      Button("Undo") { changeHistory(redo: false) }.keyboardShortcut("z")
      Button("Redo") { changeHistory(redo: true) }.keyboardShortcut(
        "z", modifiers: [.command, .shift])
    }
    CommandMenu("Arrange") {
      Button("Move to Beginning") { library.moveSelected(to: 0) }.disabled(
        locked || !library.canMove)
      Button("Move to End") { library.moveSelected(to: library.photos.count - library.selected.count) }
        .disabled(locked || !library.canMove)
      Button("Move to Position…") { library.movePrompt = true }.disabled(locked || !library.canMove)
      Divider()
      Button("Reverse Order") { library.arrange(Array(library.photos.reversed())) }.disabled(
        locked || library.photos.count < 2)
    }
  }
}

private struct ViewOptions: View {
  @ObservedObject var library: Library
  var body: some View {
    Toggle("Fit Entire Photo", isOn: $library.fit)
    Toggle("Photos Only", isOn: $library.photosOnly)
    Toggle("Show Original Names", isOn: $library.showOriginals).disabled(library.photosOnly)
  }
}

private struct OrderBar: View {
  @ObservedObject var library: Library
  var body: some View {
    HStack(spacing: 10) {
      Text("Sort by").foregroundStyle(detail)
      Menu {
        ForEach(Order.allCases.filter { $0 != .custom }, id: \.self) { key in
          Button {
            library.sort(key)
          } label: {
            if key == library.order {
              Label(key.rawValue, systemImage: library.ascending ? "arrow.up" : "arrow.down")
            } else {
              Text(key.rawValue)
            }
          }
        }
      } label: {
        if library.order == .custom {
          Text("Custom")
        } else {
          Label(library.order.rawValue, systemImage: library.ascending ? "arrow.up" : "arrow.down")
        }
      }.fixedSize().help("Sort photos. Choose the same field again to change direction.")
      Button {
        library.arrange(Array(library.photos.reversed()))
      } label: {
        Label("Reverse", systemImage: "arrow.up.arrow.down")
      }.buttonStyle(.borderless).disabled(library.photos.count < 2).help(
        "Reverse the current arrangement")
      Spacer()
      if library.selected.isEmpty {
        ViewThatFits {
          Text("Drag to reorder").foregroundStyle(detail).fixedSize()
          Color.clear.frame(width: 0, height: 0)
        }
      } else {
        Button { library.movePrompt = true } label: {
          ViewThatFits {
            Text("Move to Position…").fixedSize()
            Text("Move…").fixedSize()
          }
        }
          .disabled(!library.canMove)
          .help("Move selected photos together. Position 1 is the start of the grid.")
      }
      Text(
        library.selected.isEmpty
          ? (library.photos.count == 1 ? "1 photo" : "\(library.photos.count) photos")
          : "\(library.selected.count) selected of \(library.photos.count)"
      )
      .foregroundStyle(detail).monospacedDigit()
      Divider().frame(height: 16)
      Menu("View") { ViewOptions(library: library) }
        .fixedSize().help("Show original names, hide labels or fit entire photos")
      Picker("Thumbnail display", selection: $library.fit) {
        Text("Fit").tag(true)
        Text("Fill").tag(false)
      }
      .labelsHidden()
      .pickerStyle(.segmented)
      .fixedSize()
      .help("Fit shows the entire photo. Fill crops the thumbnail to a square.")
      Slider(
        value: Binding(
          get: { library.tileSize },
          set: { value in
            let width = value.rounded()
            if width != library.tileSize { library.tileSize = width }
          }), in: 128...252
      ).frame(width: 110).controlSize(.small)
        .accessibilityLabel("Thumbnail size").help("Thumbnail size (⌘− or ⌘+)")
    }.padding(.horizontal, 18).frame(height: 42)
  }
}

// MARK: - Main window

struct Workspace: View {
  @ObservedObject var library: Library
  @State private var askUndo = false
  @State private var targeted = false
  @Environment(\.controlActiveState) var active
  var body: some View {
    VStack(spacing: 0) {
      Group {
        if !library.photos.isEmpty {
          OrderBar(library: library)
          Divider()
        }
        if library.changed, library.cleanupFolder == nil, let folder = library.folder {
          HStack {
            Text("The folder has changed. Reload to continue.")
            Spacer()
            Button("Reload") { library.open(folder, reload: true) }
          }.padding(10).background(gold.opacity(0.14))
        }
        ZStack {
          Gallery(library: library)
          if library.photos.isEmpty && !library.busy {
            VStack(spacing: 12) {
              Image(systemName: "photo.on.rectangle.angled").font(.system(size: 40))
                .foregroundStyle(detail)
              Text(
                library.folder == nil
                  ? "Drop photos or a folder here" : "No supported photos in this folder"
              )
              .font(.title2.weight(.medium))
              Text(library.folder == nil ? "Drag photos into order, then rename them together." : "Choose another folder or drop photos here.").foregroundStyle(detail)
              Button("Open…") { library.choose() }.controlSize(.large).padding(.top, 6)
            }
          }
        }.background(ink)
          .overlay {
            if targeted { Rectangle().strokeBorder(gold, lineWidth: 3).allowsHitTesting(false) }
          }
          .dropDestination(for: URL.self) { urls, _ in
            guard !urls.isEmpty, !library.busy else { return false }
            library.accept(urls)
            return true
          } isTargeted: {
            targeted = $0
          }
        Divider()
      }.disabled(library.editingLocked)
      if library.busy {
        HStack {
          ProgressView().controlSize(.small)
          Text(library.working)
          if library.canCancel { Button("Cancel") { library.cancel() }.keyboardShortcut(.cancelAction) }
          if library.progress > 0 { ProgressView(value: library.progress).frame(width: 200) }
        }.padding(10)
      } else if library.cleanupFolder != nil {
        HStack {
          Text(library.message).lineLimit(2)
          Spacer()
          Button("Retry Cleanup") { library.retryCleanup() }
        }.padding(10)
      } else if !library.message.isEmpty || library.lastBatch != nil {
        HStack {
          Text(library.message).lineLimit(1).truncationMode(.middle).help(library.message)
          Spacer()
          if let destination = library.lastBatch?.destination {
            Button("Show Copies") { NSWorkspace.shared.open(destination) }
          }
          if library.lastBatch != nil { Button("Undo Last Batch…") { askUndo = true } }
        }.padding(.horizontal, 18).padding(.vertical, 6)
      }
      if !library.photos.isEmpty { RenameBar(library: library).disabled(library.editingLocked) }
    }
    .frame(minWidth: 780, minHeight: 440)
    .background(Color(nsColor: .windowBackgroundColor))
    .navigationTitle(library.folder?.lastPathComponent ?? "Pikasort")
    .navigationSubtitle(library.subset == nil ? "" : "Opened files only")
    .toolbar {
      ToolbarItem(placement: .navigation) {
        Button {
          library.choose()
        } label: {
          Label("Open…", systemImage: "folder")
        }
        .disabled(library.busy).help("Open photos or a folder (⌘O)")
      }
      ToolbarItemGroup {
        Button {
          library.undo()
        } label: {
          Label("Undo Arrangement", systemImage: "arrow.uturn.backward")
        }
        .disabled(library.editingLocked || library.history.isEmpty).help("Undo arrangement (⌘Z)")
        Button {
          library.redo()
        } label: {
          Label("Redo Arrangement", systemImage: "arrow.uturn.forward")
        }
        .disabled(library.editingLocked || library.redoHistory.isEmpty).help("Redo arrangement (⇧⌘Z)")
      }
    }
    .sheet(isPresented: $library.movePrompt) { MoveSheet(library: library) }
    .alert("Open another set of photos?", isPresented: $library.confirmOpen) {
      Button("Cancel", role: .cancel) { library.cancelOpen() }
      Button("Open") { library.proceedOpen() }
    } message: {
      if let target = library.cleanupFolder {
        Text("Cleanup is pending in \(target.path). Reopen that folder later to finish recovery. Opening a new set clears any remaining batch undo.")
      } else {
        Text("Opening a new set ends your chance to undo the last batch.")
      }
    }
    .onChange(of: active) { _, value in if value == .key { library.check() } }
    .onChange(of: library.writing) { _, busy in
      NSApp.mainWindow?
        .standardWindowButton(.closeButton)?.isEnabled = !busy
    }
    .sheet(isPresented: Binding(get: { library.review != nil }, set: { if !$0 { library.review = nil } })) {
      if let plan = library.review { Review(library: library, plan: plan) }
    }
    .sheet(item: $library.preview) { photo in
      Preview(library: library, index: library.photos.firstIndex(of: photo) ?? 0)
    }
    .alert("Undo the last batch?", isPresented: $askUndo) {
      Button("Cancel", role: .cancel) {}
      Button("Undo Batch") { library.undoBatch() }
    } message: {
      if let plan = library.lastBatch, let destination = plan.destination {
        Text(
          "Move the copies in \(destination.lastPathComponent) to Trash. The source files will stay in place."
        )
      } else if library.lastBatch?.rows.contains(where: \.convert) == true {
        Text(
          "Restore previous filenames and move generated JPEGs to Trash. If the originals are unavailable, undo will stop."
        )
      } else {
        Text("Restore the previous filenames. If any file has changed, undo will stop.")
      }
    }
    .alert(
      "Pikasort",
      isPresented: Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })
    ) {
      Button("OK") { library.error = nil }
    } message: {
      Text(library.error ?? "")
    }
    .alert(
      "Finish recovery?",
      isPresented: Binding(get: { library.recovery != nil }, set: { if !$0 { library.recovery = nil } }),
      presenting: library.recovery
    ) { url in
      Button("Cancel", role: .cancel) { library.recovery = nil }
      Button("Recover") {
        library.recovery = nil
        library.open(url, recovering: true)
      }
    } message: { url in
      Text(
        "Pikasort found an unfinished batch in \(url.path). Restore any staged names or finish cleanup for a completed batch. Only recover folders you trust."
      )
    }
  }
}

// MARK: - Position and naming controls

private struct MoveSheet: View {
  @ObservedObject var library: Library
  @State private var value = ""
  var body: some View {
    let limit = library.photos.count - library.selected.count + 1
    let position = Int(value) ?? 0
    VStack(alignment: .leading, spacing: 14) {
      Text("Move to Position").font(.headline)
      Text(
        library.selected.count == 1
          ? "Enter a position from 1 to \(limit)."
          : "Enter the position of the first selected photo, from 1 to \(limit).")
      TextField("Position", text: $value).frame(width: 125)
      HStack {
        Spacer()
        Button("Cancel") { library.movePrompt = false }.keyboardShortcut(.cancelAction)
        Button("Move") {
          library.moveSelected(to: position - 1)
          library.movePrompt = false
        }.keyboardShortcut(.defaultAction).disabled(position < 1 || position > limit)
      }
    }.padding(22).frame(width: 340)
  }
}

// SwiftUI's radio picker can ignore disabled individual items on macOS.
private struct OriginalChoices: NSViewRepresentable {
  let library: Library

  @MainActor final class Coordinator: NSObject {
    let library: Library
    let choices: [(String, Naming.Originals)] = [
      ("Keep originals", .keep), ("Move originals to Trash", .trash),
      ("Permanently delete originals", .delete)
    ]
    init(_ library: Library) { self.library = library }
    @objc func choose(_ button: NSButton) {
      let choice = choices[button.tag].1
      guard choice != .trash || library.hasTrash else { return }
      library.naming.originals = choice
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(library) }
  func makeNSView(context: Context) -> NSStackView {
    let stack = NSStackView()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    for (index, choice) in context.coordinator.choices.enumerated() {
      let button = NSButton(radioButtonWithTitle: choice.0, target: context.coordinator,
                            action: #selector(Coordinator.choose(_:)))
      button.tag = index
      stack.addArrangedSubview(button)
    }
    return stack
  }

  func updateNSView(_ stack: NSStackView, context: Context) {
    for case let button as NSButton in stack.arrangedSubviews {
      let choice = context.coordinator.choices[button.tag].1
      button.state = library.naming.originals == choice ? .on : .off
      button.isEnabled = choice != .trash || library.hasTrash
    }
  }
}

struct FormatPanel: View {
  @ObservedObject var library: Library
  let close: () -> Void
  var body: some View {
    let counts = library.formatCounts
    let formats = library.formats
    let converting = !library.naming.convert.isEmpty
    VStack(alignment: .leading, spacing: 10) {
      Text("Photo format").font(.headline)
      Picker("Photo format", selection: Binding(
        get: { converting },
        set: { library.selectConversion($0) }
      )) {
        Text("Keep original formats").tag(false)
        Text("Convert to JPEG (.jpg)").tag(true)
      }.pickerStyle(.radioGroup).labelsHidden()
      if converting {
        if formats.count > 1 {
          Text("Files to convert").fontWeight(.medium)
          ForEach(formats, id: \.self) { format in
            Toggle(isOn: Binding(
              get: { library.naming.convert.contains(format) },
              set: { library.selectFormat(format, enabled: $0) }
            )) {
              HStack {
                Text(format.uppercased())
                Spacer()
                Text(photoCount(counts[format] ?? 0)).foregroundStyle(detail)
              }
            }
          }
        } else if let format = formats.first {
          Text("Convert \(photoCount(counts[format] ?? 0)) from \(format.uppercased()) to JPEG.")
        }
        if let jpg = counts["jpg"] {
          Text("\(photoCount(jpg)) \(jpg == 1 ? "is" : "are") already JPEG.").foregroundStyle(detail)
        }
        Text("Transparent areas become white. JPEG may lose detail and metadata.")
          .foregroundStyle(detail).fixedSize(horizontal: false, vertical: true)
        if !library.copies {
          Divider()
          Text("After conversion").font(.headline)
          OriginalChoices(library: library).fixedSize()
          if !library.hasTrash { Text("Trash is unavailable on this drive.").foregroundStyle(detail) }
          if library.naming.originals == .delete {
            Text("Pikasort can’t recover permanently deleted originals.")
              .foregroundStyle(caution).fixedSize(horizontal: false, vertical: true)
          }
        }
      }
      HStack {
        Spacer()
        Button("Done", action: close).keyboardShortcut(.defaultAction)
      }
    }.padding(16).frame(width: 310)
  }
}

private func photoCount(_ count: Int) -> String { count == 1 ? "1 photo" : "\(count) photos" }

private struct FormatOptions: View {
  @ObservedObject var library: Library
  @State private var expanded = false
  var body: some View {
    Button { expanded = true } label: {
      HStack {
        Text(library.naming.convert.isEmpty ? "Original" :
          library.naming.convert.count == library.formats.count ? "JPEG (.jpg)" : "Some to JPEG")
        Spacer(minLength: 2)
        Image(systemName: "chevron.down").font(.caption)
      }
    }.disabled(library.formats.isEmpty).help("Choose the output format")
      .popover(isPresented: $expanded) {
        FormatPanel(library: library) { expanded = false }
      }
  }
}

struct RenameBar: View {
  @ObservedObject var library: Library
  func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(detail).fixedSize()
      content().labelsHidden().controlSize(.regular)
    }
  }
  var body: some View {
    let example = library.namingExample()
    VStack(alignment: .leading, spacing: 9) {
      HStack(alignment: .bottom, spacing: 7) {
        field("Prefix") { TextField("Prefix", text: $library.naming.prefix) }.frame(
          minWidth: 90, maxWidth: 275)
        field("Start") { TextField("Start", text: $library.naming.start).monospacedDigit() }.frame(
          width: 70)
        field("Digits") {
          Picker("Digits", selection: $library.naming.digits) {
            ForEach(1...10, id: \.self) { n in
              Text(n > 7 ? "\(n) digits" : String(repeating: "0", count: n - 1) + "1").tag(
                String(n))
            }
          }.monospacedDigit().help("Minimum digits. Numbers widen together as needed.")
        }.frame(width: 112)
        field("File format") { FormatOptions(library: library) }.frame(width: 128)
        field("Output") {
          Picker("Output", selection: $library.copies) {
            Text("Rename in place").tag(false)
            Text("Save copies").tag(true)
          }.onChange(of: library.copies) { _, _ in library.naming.originals = .keep }
        }.frame(width: 147)
        Spacer(minLength: 0)
        Button(library.copies ? "Choose Folder…" : "Review Changes…") { library.selectDestination() }
          .buttonStyle(PrimaryAction()).fixedSize()
          .disabled(!library.canReview || (try? example.get()) == nil)
      }
      HStack {
        switch example {
        case .success(let text):
          Text("First to last: " + text).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(
            .middle
          ).help(text)
        case .failure(let error):
          Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
        }
        Spacer()
        if library.naming.originals == .delete && !library.copies {
          let n = library.conversionCount
          Label(n == 1 ? "Delete 1 original" : "Delete \(n) originals", systemImage: "exclamationmark.triangle")
            .foregroundStyle(caution).fixedSize()
        } else if library.naming.originals == .trash && !library.copies {
          Label("Move originals to Trash", systemImage: "trash").foregroundStyle(caution).fixedSize()
        }
        Text(library.photos.count == 1 ? "1 photo" : "All \(library.photos.count) loaded photos")
          .fixedSize()
      }.font(.callout).foregroundStyle(detail)
    }.padding(.horizontal, 18).padding(.vertical, 13)
  }
}

// MARK: - Review and preview

private struct ReviewThumbnail: View {
  let photo: Photo
  @State private var bitmap: NSImage?
  @State private var job: Operation?
  var body: some View {
    Group {
      if let bitmap {
        Image(nsImage: bitmap).resizable().scaledToFit()
      } else {
        Image(systemName: "photo").foregroundStyle(detail)
      }
    }.frame(width: 42, height: 36).accessibilityHidden(true)
      .onAppear { job = Thumbnails.shared.request(photo) { bitmap = $0 } }
      .onDisappear { job?.cancel() }
  }
}

struct Review: View {
  @ObservedObject var library: Library
  let plan: Batch
  @State private var confirming = false
  var body: some View {
    let rows = plan.changes
    let count = rows.count
    let conversionCount = rows.filter(\.convert).count
    let originals = conversionCount == 1 ? "1 original" : "\(conversionCount) originals"
    let skipped = plan.rows.count - count
    VStack(alignment: .leading, spacing: 12) {
      Text(
        plan.copying
          ? (count == 1 ? "Save 1 renamed copy?" : "Save \(count) renamed copies?")
          : (conversionCount == count ? "Rename and convert \(photoCount(count))?" :
            "Rename \(photoCount(count))?")
      ).font(.title2.bold())
      if let destination = plan.destination {
        Label(destination.path, systemImage: "folder").font(.headline).lineLimit(2).truncationMode(
          .middle
        )
        .help(destination.path)
      }
      if !library.selected.isEmpty && library.selected.count < plan.rows.count {
        Text(
          "This batch includes all \(plan.rows.count) loaded photos. Selection controls what moves in the grid."
        )
      }
      if library.lastBatch != nil { Text("Saving ends the option to undo your previous batch.") }
      if skipped > 0 {
        Text(skipped == 1 ? "Skipping 1 unchanged file." : "Skipping \(skipped) unchanged files.")
      }
      if conversionCount > 0 {
        Text(
          conversionCount == 1
            ? "Convert 1 photo to JPEG. Transparent areas become white."
            : "Convert \(conversionCount) photos to JPEG. Transparent areas become white.")
        if plan.deleting {
          Text("Permanently delete \(originals) after verification. This can’t be undone.")
            .foregroundStyle(caution).bold()
        } else if plan.trash {
          Label(
            "After verification, the originals of converted photos will move to Trash.",
            systemImage: "trash"
          ).foregroundStyle(caution)
        } else {
          Text("Originals of converted photos will stay in the source folder.").foregroundStyle(
            .secondary)
        }
      }
      Table(rows) {
        TableColumn("Current name") { row in
          HStack {
            if library.photos.indices.contains(row.id) {
              ReviewThumbnail(photo: library.photos[row.id]).id(row.original)
            }
            Text(row.old).lineLimit(1).truncationMode(.middle).help(row.old)
          }
        }
        TableColumn("New name") { row in
          Text(row.new).lineLimit(1).truncationMode(.middle).help(row.new)
        }
        TableColumn("Action") { row in
          Text(row.convert ? (plan.deleting ? "Convert & delete original" : "Convert to JPEG") : plan.copying ? "Copy" : "Rename")
        }.width(plan.deleting ? 175 : 125)
      }.environment(\.defaultMinListRowHeight, 40)
      if library.changed { Text("The folder changed. Cancel and reload to continue.").bold() }
      HStack {
        Spacer()
        Button("Cancel") { library.review = nil }.keyboardShortcut(.cancelAction)
        if plan.deleting {
          Button("Convert & Delete Originals…", role: .destructive) { confirming = true }
            .buttonStyle(PrimaryAction(destructive: true)).disabled(!library.canReview)
            .sheet(isPresented: $confirming) {
              DeleteConfirmation(originals: originals, enabled: library.canReview) {
                confirming = false
              } confirm: {
                confirming = false
                library.apply(plan, confirmedDeletion: true)
              }
            }
        } else {
          Button(plan.copying ? (count == 1 ? "Save Copy" : "Save Copies") :
            plan.trash ? "Convert & Move to Trash" : conversionCount > 0 ? "Rename & Convert" : "Rename") {
            library.apply(plan)
          }.buttonStyle(PrimaryAction()).keyboardShortcut(.defaultAction).disabled(!library.canReview)
        }
      }
    }.padding(22).background(Color(nsColor: .windowBackgroundColor)).frame(
      minWidth: 650, idealWidth: 800, maxWidth: .infinity, minHeight: 410, idealHeight: 540,
      maxHeight: .infinity)
  }
}

struct DeleteConfirmation: View {
  let originals: String
  let enabled: Bool
  let cancel: () -> Void
  let confirm: () -> Void
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Permanently delete \(originals)?").font(.title2.bold())
      Text("After verifying every output, Pikasort will delete the converted originals without moving them to Trash. You can’t undo this batch.")
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        Spacer()
        Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
        Button("Delete \(originals)", role: .destructive, action: confirm)
          .buttonStyle(PrimaryAction(destructive: true)).disabled(!enabled)
      }
    }.padding(22).frame(width: 420)
  }
}

struct Preview: View {
  @ObservedObject var library: Library
  @State var index: Int
  @Environment(\.dismiss) var dismiss
  @State private var zoom = 1.0
  @State private var image: CGImage?
  @State private var loaded = false
  var body: some View {
    if library.photos.indices.contains(index) {
      let photo = library.photos[index]
      VStack(spacing: 14) {
        GeometryReader { proxy in
          ZStack {
            if let image {
              ScrollView([.horizontal, .vertical]) {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
                  .frame(width: proxy.size.width * zoom, height: proxy.size.height * zoom)
                  .onTapGesture(count: 2) { zoom = zoom == 1 ? 2 : 1 }
              }.defaultScrollAnchor(.center).id(photo.id)
            } else if loaded {
              Text("Preview unavailable")
            } else {
              ProgressView()
            }
          }.frame(width: proxy.size.width, height: proxy.size.height).background(ink)
        }
        HStack(spacing: 12) {
          Button {
            index -= 1
          } label: {
            Label("Previous Photo", systemImage: "chevron.left").labelStyle(.iconOnly)
          }
          .keyboardShortcut(.leftArrow, modifiers: []).disabled(index == 0)
          Text("\(index+1) of \(library.photos.count)").monospacedDigit()
          Button {
            index += 1
          } label: {
            Label("Next Photo", systemImage: "chevron.right").labelStyle(.iconOnly)
          }
          .keyboardShortcut(.rightArrow, modifiers: []).disabled(index + 1 >= library.photos.count)
          VStack(alignment: .leading) {
            Text((try? library.naming.name(index, photo, count: library.photos.count)) ?? "—").bold()
            Text("Original: \(photo.name)").foregroundStyle(detail)
          }.lineLimit(1).truncationMode(.middle).help(photo.name)
          Spacer()
          Button("Fit") { zoom = 1 }.disabled(zoom == 1)
          Slider(value: $zoom, in: 1...4).frame(width: 110).accessibilityLabel("Preview zoom")
          Button("Close") { dismiss() }.keyboardShortcut(.space, modifiers: [])
        }
      }.padding().frame(
        minWidth: 620, idealWidth: 900, maxWidth: .infinity, minHeight: 390, idealHeight: 600,
        maxHeight: .infinity
      )
      .onExitCommand { dismiss() }
      .task(id: photo.id) {
        zoom = 1
        loaded = false
        image = nil
        let result = await Task.detached { Images.thumbnail(photo.url, pixels: 3200) }.value
        guard !Task.isCancelled else { return }
        image = result
        loaded = true
      }
    }
  }
}
