# Pikasort

**You choose the order. Pikasort takes care of the filenames.**

Pikasort is a free, open-source batch photo renamer for macOS. Drag your photos into the sequence you want and Pikasort gives them numbered filenames. Sort the folder by name (A–Z) and your photos appear in that same sequence.

The best opening shot for your holiday slideshow might be the last photo you took. Move it to the front, mix in photos from another camera and save a numbered set of copies. Your originals stay where they are.

Pikasort runs locally on your Mac, with no uploads, accounts or subscriptions.

**[Download Pikasort 2.0 for Mac](https://github.com/joeltanzu/Pikasort/releases/download/v2.0.0/Pikasort-2.0.0.zip)** · [Installation](#installation) · [User guide](docs/guide.md) · [All releases](https://github.com/joeltanzu/Pikasort/releases)

![Six holiday photos in custom order. IMG_4203.png comes before IMG_4201.png and becomes Trip_001.png.](assets/screenshot.png)

## How it works

1. **Open a folder** or select photos from the same folder. You can start by sorting by name or date taken.
2. **Arrange your photos.** Drag one photo or a group, or use **Move to Position** to jump across a large folder. Press Space to preview a photo.
3. **Choose a prefix and starting number.** Check the proposed filenames alongside the originals as you rearrange the photos.
4. **Review and save.** Choose **Save copies** for a separate numbered set or **Rename in place** to change the files in the current folder.

The batch includes **all loaded photos**. Selecting thumbnails controls which photos move in the gallery.

<details>
<summary>See the filenames before confirming</summary>

![Review showing each original filename, its new Trip number and the action to be performed](assets/review.png)

</details>

You can also convert HEIC, PNG and other supported formats to JPEG while numbering your photos. Pikasort keeps converted originals by default. JPEG conversion is lossy, turns transparent areas white and may remove metadata.

Keep a separate backup of important photos. You can undo the last eligible batch during the current session. The [user guide](docs/guide.md) explains undo limits, conversion, shortcuts and recovery.

## Installation

Pikasort requires **macOS 14 or later** on Apple silicon or Intel. Open the downloaded ZIP and move Pikasort to Applications.

Pikasort is ad hoc signed. It has no Apple Developer ID signature and Apple hasn’t notarised it, so macOS may block it on first launch. If that happens and you trust the download, go to **System Settings → Privacy & Security → Open Anyway**. See [Apple’s guidance](https://support.apple.com/en-us/102445).

## Why I built Pikasort

I originally wrote Pikka in Python because I wanted an easier way to arrange my photos without renaming them one at a time. What began as a little passion project has since become Pikasort.

With the help of AI, I rebuilt the app in SwiftUI for version 2.0. I hope you find it as useful as I do.

Joel

[Report a bug or suggest a feature](https://github.com/joeltanzu/Pikasort/issues)

## For developers

Open `Pikasort.xcodeproj` in Xcode. Run `./Tests/run.sh` for the tests and `./package.sh` to build a universal app, ZIP and SHA-256 checksum in `dist/`. The Xcode project is generated from `project.yml` using XcodeGen.

## License

[MIT](LICENSE)
