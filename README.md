<p align="center">
  <img src="assets/readme-icon.png" width="128" height="128" alt="">
</p>

<h1 align="center">Pikasort</h1>

<p align="center">
  <strong>You choose the order. Pikasort takes care of the filenames.</strong>
</p>

Pikasort is a free, open-source batch photo renamer for macOS.

The best opening shot for your holiday slideshow might be the last photo you took. You might want to put it first, then mix in photos from friends who were on the trip.

Drag photos into place and Pikasort updates the proposed filenames as you go. You can share a numbered set of copies and keep your originals untouched. Anyone who sorts the copies by filename will see the photos in the order you chose.

Pikasort runs locally on your Mac, with no uploads, accounts or subscriptions.

**[Download Pikasort 2.0 for Mac](https://github.com/joeltanzu/Pikasort/releases/download/v2.0.0/Pikasort-2.0.0.zip)** · [Installation](#installation) · [User guide](docs/guide.md) · [All releases](https://github.com/joeltanzu/Pikasort/releases)

![Six holiday photos in custom order. IMG_4203.png comes before IMG_4201.png and becomes Trip_001.png.](assets/screenshot.png)

## What you can do

Open a folder or select photos from the same folder. The batch includes **all loaded photos**. Selecting thumbnails controls which photos move in the gallery.

- **Choose a starting order.** Sort by filename, date taken, date modified or file size.
- **Arrange photos visually.** Drag individual photos or groups, or use **Move to Position** to jump across a large folder. Press Space for a closer look.
- **Preview filenames.** Choose a prefix, starting number and minimum number of digits. Compare each proposed name with the original before you confirm.
- **Choose where to save.** Use **Save copies** to create a numbered set in another folder or **Rename in place** to change the existing files.
- **Convert photos to JPEG.** Choose which formats to convert as you rename, including HEIC, PNG and WebP. Pikasort keeps the original files by default.
- **Undo changes.** Undo or redo an arrangement before saving. After saving, you can use **Undo Last Batch** if the batch supports it and you’re still in the same session.

<details>
<summary>See the filenames before confirming</summary>

![Review showing each original filename, its new Trip number and the action to be performed](assets/review.png)

</details>

Keep a separate backup of important photos. JPEG conversion is lossy, turns transparent areas white and may remove metadata. The [user guide](docs/guide.md) explains undo limits, conversion, shortcuts and recovery.

## Installation

Pikasort requires **macOS 14 or later** on Apple silicon or Intel. Open the downloaded ZIP and move Pikasort to Applications.

macOS may block Pikasort on first launch because it has no Apple Developer ID signature and Apple hasn’t notarised it. If that happens and you trust the download, go to **System Settings → Privacy & Security → Open Anyway**. See [Apple’s guidance](https://support.apple.com/en-us/102445).

## Why I built Pikasort

I wanted to share my photos in the order I’d chosen without renaming each file by hand. So I wrote Pikka, a little Python app that did the job.

For version 2.0, I rebuilt it as a native Mac app with the help of AI and renamed it Pikasort.

I hope you find it as useful as I do.

Joel

[Report a bug or suggest a feature](https://github.com/joeltanzu/Pikasort/issues)

## For developers

Open `Pikasort.xcodeproj` in Xcode. Run `./Tests/run.sh` for the tests and `./package.sh` to build a universal app, ZIP and SHA-256 checksum in `dist/`. The Xcode project is generated from `project.yml` using XcodeGen.

## License

[MIT](LICENSE)
