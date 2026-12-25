# Pikasort 2.0

Merry Christmas! 🎄

Some of you may remember Pikka, a little Python app I wrote to make organising my photos easier. I’ve since rebuilt it in SwiftUI with the help of AI and given it a new name, Pikasort.

I thought Christmas would be a nice time to share it.

## What’s changed since Pikka 1.1

- Move a group of photos straight to a specific position in the gallery.
- Save numbered copies in another folder while leaving the originals untouched.
- Undo and redo changes to the order before saving. After saving, you can undo the last eligible batch during the same session.
- Move originals to the Trash after JPEG conversion instead of deleting them permanently.

## Download

Requires macOS 14 or later on Apple silicon or Intel. Download `Pikasort-2.0.0.zip`, open it and move Pikasort to Applications.

The app is ad hoc signed. It is not signed with an Apple Developer ID or notarised. macOS may display a warning or block it on first launch. If macOS blocks the app and you trust the download, go to **System Settings → Privacy & Security → Open Anyway**. [Apple's guidance](https://support.apple.com/en-us/102445) explains the warning.

Keep a separate backup of important photos. JPEG conversion is lossy and can remove metadata. Permanent deletion of converted originals requires separate confirmation and cannot be undone. See the [user guide](https://github.com/joeltanzu/Pikasort/blob/v2.0.0/docs/guide.md) for undo limits and recovery.

The previous Python release remains available at [v1.1](https://github.com/joeltanzu/Pikasort/releases/tag/v1.1).
