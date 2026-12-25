# Pikasort user guide

## Arrange your photos

1. Drop a folder onto the photo area or press **⌘O**. To work on just a few files, open those photos together from the same folder. Pikasort skips subfolders and hidden files.
2. Choose a sort field above the photos. Select it again to reverse the direction. Date Taken reports how many photos needed the modification date instead. **Reverse** flips the current arrangement.
3. Drag a photo to the insertion line. Use **⌘-click** to pick several or **Shift-click** for a range. Press Escape to cancel a drag. To move a group across a large folder, select the photos and choose **Move to Position…** above the grid or in the right-click menu. The position starts at 1 regardless of the filename numbering.
4. Set a prefix, start number and minimum number of digits. Check the first and last filenames below the fields. Pikasort adds leading zeros to keep all numbers the same length. For example, a sequence that crosses 1,000 includes `Trip_0999.jpg` and `Trip_1000.jpg`.
5. Choose **Rename in place** or **Save copies**. Review the changes and confirm. The batch covers **all loaded photos**. Selecting thumbnails controls what moves in the grid.

## View and arrange

Each thumbnail shows the proposed filename above the original. Hover to see both names in full. Each launch starts in **Fit**, which shows the entire photo. Select **Fill** beside the size slider to crop thumbnails to squares. This leaves the original files unchanged. Open **View** to hide original names or hide all labels with **Photos Only**. Pikasort follows the Mac’s light or dark appearance.

| Shortcut | Action |
| --- | --- |
| Arrow keys / Shift + arrows | Navigate / extend selection |
| ⌘A / ⌘ + arrows | Select all / move selected photos in the grid |
| ⌘Z / ⇧⌘Z | Undo / redo an arrangement |
| ⌘+ / ⌘− | Enlarge / shrink thumbnails |
| Space | Open or close preview |
| Left / right in preview | Browse photos |
| ⌘Return | Review names or choose a folder for copies |

Double-click the preview to zoom in or fit the photo. Use its slider for closer inspection and scroll to pan.

## Save and undo

**Rename in place** changes files in the current folder. The review skips unchanged names. **Save copies** writes the numbered set to a different folder and leaves the source files alone. Pikasort stops if it detects a destination name that is already taken.

Press **⌘Z** to undo a sort or rearrangement before saving. **Undo Last Batch** checks the most recent completed batch in the current session, restores previous names and moves generated files to Trash. Opening another set, completing another batch or quitting ends that undo opportunity. If you’ve edited an output or removed an original, undo may stop. Keep a separate backup of important photos.

## Convert to JPEG

Pikasort reads JPEG, PNG, HEIC, WebP, TIFF, BMP and GIF. Choose **File format** and **Convert to JPEG (.jpg)**. All eligible formats start selected. Untick any formats you want to keep. Existing JPEG files are left in their original format. Reloading keeps compatible format choices and resets the original file setting to **Keep originals**. JPEG is lossy, transparent areas become white and some metadata can be lost. Converted photos may retain metadata, including location information. Unreadable and multi-frame inputs stop conversion.

**Keep originals** is the default. **Save copies** always leaves the source files alone. For in-place conversion, **Permanently delete originals** requires a separate confirmation after review and disables batch undo. Only converted originals are eligible. Pikasort verifies all outputs before deleting anything, then checks the contents of each pair again before deletion. If a check or deletion fails, removal stops. Files already deleted cannot be restored by Pikasort. Recovery never resumes deletion.

**Move originals to Trash** is available only for in-place conversion and runs after verification. If macOS prevents restoration during undo, put the originals back from Trash and retry. After conversion the gallery shows the output set. Open the folder again to see retained originals too.

## If a folder changes

Reload to check changes made by another app. Photos that remain in the folder keep their previous order. When opening a protected folder stalls, cancel the read and choose the folder using **⌘O**.

If Pikasort reports that cleanup is pending, the file changes have already finished. Leave the recovery record in place, check the folder named in the warning and choose **Retry Cleanup**. You do not need to repeat the batch.

During a batch, Pikasort uses a hidden `.pikka-recovery` directory in the output folder. If you cancel before the batch is committed, Pikasort finishes the current operation before stopping. If the app quits unexpectedly, reopen the output folder and choose **Recover**. Leave that directory intact until recovery finishes. If there is a conflict or a missing original, keep the staged files and resolve the issue before retrying.
