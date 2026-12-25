# Pikasort 2.0.0

Merry Christmas! 🎄

Some of you may remember Pikka, a little Python app I wrote to make organising my photos easier. I thought Christmas would be a nice time to share what I’ve been working on since then.

Pikka is now **Pikasort**.

## What’s changed since Pikka 1.1

### A complete rebuild for macOS

I rewrote the app from the ground up in Swift with the help of AI. The new Mac app uses SwiftUI and AppKit in place of Python and PyQt6. The same download runs on both Apple silicon and Intel Macs and is under 2 MB.

### Arranging and viewing photos

- Drag multiple photos together or move a group straight to a specific position.
- Undo and redo changes to the arrangement before saving.
- Switch between **Fit** to see the whole photo and **Fill** to fill each square thumbnail.
- Press Space to preview a photo and zoom in for a closer look.

### Saving and undoing changes

- Save numbered copies in another folder without changing your originals.
- When converting to JPEG in place, you can now move the originals to the Trash. Keeping them is still the default.
- Use **Undo Last Batch** to reverse the most recent supported batch during the same session.

### File checks and recovery

Pikasort checks for filename conflicts and changes to files during processing. If a batch is interrupted, reopen the output folder to start recovery. Permanently deleting originals after conversion now requires a separate confirmation and cannot be undone.

## Download

Download `Pikasort-2.0.0.zip`, open it and move Pikasort to Applications. You’ll need **macOS 14 or later**.

macOS may block Pikasort on first launch because it has no Apple Developer ID signature and Apple hasn’t notarised it. If that happens and you trust the download, go to **System Settings → Privacy & Security → Open Anyway**. See [Apple’s guidance](https://support.apple.com/en-us/102445).

Keep a separate backup of important photos. JPEG conversion is lossy and can remove metadata. See the [user guide](https://github.com/joeltanzu/Pikasort/blob/v2.0.0/docs/guide.md) for undo limits and recovery.

The previous Python release remains available at [v1.1](https://github.com/joeltanzu/Pikasort/releases/tag/v1.1).
