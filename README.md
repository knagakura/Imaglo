<p align="center">
  <img src="Docs/Assets/Imaglo.png" width="112" height="112" alt="">
</p>

<h1 align="center">Imaglo</h1>

<p align="center">
  <strong>Arrange your images. Leave your files where they are.</strong>
</p>

<p align="center">
  macOS 14+ &nbsp;·&nbsp; Swift 6 &nbsp;·&nbsp; No third-party dependencies
</p>

<p align="center">
  <a href="#quick-start">Quick start</a> &nbsp;·&nbsp;
  <a href="#controls">Controls</a> &nbsp;·&nbsp;
  <a href="#architecture">Architecture</a> &nbsp;·&nbsp;
  <a href="#development">Development</a>
</p>

---

Imaglo is a native macOS gallery that works directly with folders. Drag your best shot to the front, group a few alternate takes, and pick up where you left off tomorrow. New images appear first, followed by the sequence you saved.

Imaglo remembers the order locally as a list of file paths. No renaming, moving, or importing into a separate library.

## Quick start

This early preview runs on **macOS 14 or later**. The interface is in Japanese. Have a folder with a few images ready for your first run.

### 1. Check your Mac

In Terminal, check that Swift 6 and the macOS SDK are available:

```sh
swift --version
xcrun --sdk macosx --show-sdk-path
```

If the tools are missing, run `xcode-select --install` and finish [Apple’s Command Line Tools setup](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools/). If Swift reports a version below 6.0, update Xcode or the Command Line Tools before continuing.

### 2. Get the source

On GitHub, choose **Code → HTTPS** and copy the repository URL. In Terminal, replace `REPO_URL` below with that URL:

```sh
git clone --branch mainline REPO_URL Imaglo
cd Imaglo
```

Already downloaded the ZIP? Extract it and open Terminal in the folder containing `Package.swift` instead.

### 3. Launch Imaglo

```sh
swift run Imaglo
```

The first run builds the app before opening a window. Drop a folder from Finder onto the start screen, click **フォルダを開く…**, or press <kbd>⌘O</kbd>. If the default view is empty and **By Folder** finds media within your depth limit, Imaglo opens that view directly. A view you explicitly chose takes precedence.

On your next visit, click a folder under **最近開いたフォルダ** to reopen it. The start screen lists the last ten folders you opened, newest first, without loading their images. While browsing, use the clock menu in the toolbar. Click **×** to forget one folder or **履歴を消去** to clear the list. Neither action changes your files, saved order, or marks.

To choose a startup folder, open **Imaglo → Settings** (<kbd>⌘,</kbd>) and click **フォルダを選択…**. Choose **指定を解除** to start without a folder.

<details>
<summary>Check that reordering works</summary>

1. Open a fresh folder with three distinct images. Call them A, B, and C in the order you see them. The initial order is newest first by creation date.
2. Drag C onto the left half of A. The gallery should now read **C, A, B**.
3. Press <kbd>⌘R</kbd>. The order should stay **C, A, B**, and all three filenames should be unchanged in Finder.

</details>

<details>
<summary>Build a standalone app for Finder</summary>

Quit the running copy. From the same directory, run:

```sh
sh Scripts/bundle.sh
open .build/Imaglo.app
```

To keep the app in Applications, run `open -R .build/Imaglo.app` to reveal it in Finder, then copy it to Applications.

</details>

## Gallery views

**Masonry** keeps each image’s aspect ratio. **Square grid** gives every image the same space. Choose a thumbnail size from **1–5** in either layout. In narrow windows the size control becomes a menu. Imaglo remembers your layout and size between launches.

Square thumbnails use on-device face detection to keep everyone in frame when possible. If the group doesn’t fit, the crop favors the largest face. If no face is detected, the crop stays centered. Imaglo never identifies people or changes the original.

**Open any folder** and its name becomes the first tab. In **GIF** and **Videos** (`動画`), choose **All** for files directly inside that folder or **By Folder** to include subfolders. Use <kbd>⌘O</kbd> or the recent folders menu to change folders.

Every folder offers **All** (`一覧`), **By Date** (`日付別`), and **By Folder** (`フォルダ別`). By Date gives each local calendar day a horizontal row, newest first. Imaglo uses the file's creation date, falling back to its modification date. Each folder remembers its view while the window is open. Downloads starts in By Date and remembers your choice between launches.

**Downloads** and **Generated Images** (`生成画像`) appear together only when you open one of those two folders. Only Generated Images (`~/.codex/generated_images`) adds **By Chat** (`チャット別`), with one horizontal row per conversation. Click a linked thread ID to open that conversation in Codex. Images at the root and folders without a UUID have plain headings. By Date brings images from the same day together across conversations.

Choose **By Folder** to browse images, GIFs, and videos together across subfolders, even if the folder you opened contains no files of its own. With **All levels** (`全階層`, the default), each folder with media gets a row labeled by its relative path. Files directly in the open folder get their own row. The row with the newest item comes first.

**Folder tags** filter the existing rows. Each folder name below the open folder is a tag. Choosing **Kyoto** keeps `Travel/Kyoto/Night` and `Work/Kyoto` in separate rows. Add **Travel** to keep only files whose paths contain both names. A tag matches a whole folder name, so **Kyoto** won’t match `Kyoto2`.

Click names in a heading or check them under **Tags** (`タグ`). Click again to remove one, or use × beside **Tags** to clear them all. Selected tags stay available even with no results. Tags work across all scanned levels, including folded rows, and combine with filename search. Each row keeps its own order and copies only its matching files. Changing tags doesn’t rescan the folder or write Finder tags.

Use the depth menu next to **By Folder** (or **表示 → 階層** in compact windows) to choose a limit from 1 to 10. **Include deeper folders** (`下位フォルダも含める`) is on by default. At one level, `A/B/photo.jpg` appears in the row for `A`. Uncheck the option to skip deeper folders entirely. The zero-level option groups everything into one row per source (`ルートごと`) when checked, or shows only files at the root (`直下のみ`) when unchecked.

All folders and media tabs share both depth settings and remember them across launches. A grouped row has its own manual order, separate from the order of files directly in that folder. Grouping never moves files.

All row views use the same thumbnail sizes as All. At the same window width and size setting, switching views changes where an image appears, not how large it looks. Items line up along the top of each row, which grows to fit the tallest thumbnail. Each row keeps its own order, independent of the combined gallery. The count at the right of each heading includes items offscreen but excludes hidden items and those filtered out by search.

When browsing **Downloads** or **Generated Images**, the GIF and Videos tabs combine both locations by default. Use the source menu in the toolbar to narrow the view to either location or choose another folder. Each tab remembers its choice for the life of the window. Opening an ordinary folder temporarily overrides both choices. Each source has its own manual order. Stars, upload marks, and visibility follow the file across tabs.

**By Folder** works with every source in the GIF and Videos tabs. When you switch from By Folder to a media tab or source, it keeps that view unless you already chose a view there. Each tab filters by format and keeps its own row order. GIFs also animate in the image gallery and the full preview.

Use the left and right arrows in the preview to follow the current order, including searches and shuffles. In row views, navigation stops at the ends of the current row. Close the preview to see the last item you viewed without losing your original selection.

Click a video to loop it silently in place. Click it again to pause, or click another video to watch both side by side. Double-click or press <kbd>Space</kbd> to continue in a larger player with sound. Other videos pause until you close the preview with <kbd>Esc</kbd>. Playback depends on the formats and codecs supported by macOS.

<details>
<summary>Which files appear?</summary>

- Ordinary folders and Downloads outside By Folder show only matching files directly inside them.
- Outside By Folder, Generated Images also reads one level of chat folders. In By Chat, images at the root get their own row and rows are sorted by their newest image.
- Hidden entries, empty chat folders, packages, and symbolic links to folders are skipped.
- Switching between All, By Date, and By Chat preserves separate scroll positions. Opening a different folder resets them.

</details>

## Organize without moving files

Right-click an image or a selection to add a star, mark it as uploaded, or hide it. **Favorites** (`お気に入り`), **Uploaded** (`アップロード済み`), and **Hidden** (`非表示`) work across folders. The upload mark is a personal checklist: it never sends a file anywhere. To bring a hidden image back, right-click it in Hidden and choose **再表示する**. Its star and place in the original order are preserved.

Use the **sort menu** to switch between manual order, newest first, and natural filename order. Looking at another sort leaves your manual arrangement intact. Dragging in that view makes the new sequence your manual order. Undo restores the previous order and sort.

In **By Folder**, the same menu has separate sections for folders and their contents. Sort rows by newest item (default), folder name, or visible item count (largest first). Folder name order compares paths one level at a time, with parents first: `A`, `A/Album 2`, `A/Album 10`, `B/Album 1`. Counts reflect search and hidden items. Equal counts use the same path order. Imaglo remembers the folder sort across launches.

**Shuffle** (`シャッフル`) draws a temporary sequence. Draw again, go back to your previous view, or right-click a discovery and choose **元の一覧で表示** to select it in the original gallery. Search and shuffle results support dragging files out, but not reordering them.

## Controls

At size **1**, only **Copy** appears in the upper-right corner of each thumbnail. Sizes **2–5** and the full preview also show **Favorite** and **Move to Trash**. Each button acts only on that item, even in a multiple selection. The star turns yellow for favorites. Moving a file to the macOS Trash requires confirmation and affects the original file. Use Hide instead to keep it on disk in its current location.

To copy a whole folder row, click the copy icon next to its count. In **All**, the same action is in the toolbar when browsing a single folder. It copies the listed files in display order, including items offscreen but excluding hidden items and search misses. Even a single result is copied as a file you can paste into Finder. Your selection stays intact.

Refreshing keeps the gallery in view. Pull down at the top until the arrow changes color, then release. Supported trackpads give a single tactile cue. Pull back before releasing to cancel. A small spinner appears at the top while Imaglo checks for changes. If the scan fails, you can retry without losing the current view.

| Action | Mouse or keyboard |
| :--- | :--- |
| Open a folder | <kbd>⌘O</kbd> |
| Refresh the current gallery | Pull down from the top and release, or press <kbd>⌘R</kbd> |
| Find images by filename | <kbd>⌘F</kbd> |
| Select multiple images | Hold <kbd>⌘</kbd> and click each image |
| Select a range in one grid or row | Click the first item, then <kbd>Shift</kbd>-click the last. Repeat to adjust the range. |
| Add a range to the selection | <kbd>⌘</kbd> + <kbd>Shift</kbd>-click |
| Toggle favorites for the selection | <kbd>F</kbd> |
| Copy one full-resolution image, a video file, or several files | <kbd>⌘C</kbd> |
| Reveal the selection in Finder | Right-click → **Finderに表示** |
| Play or pause a video in place | Click its thumbnail |
| Enlarge an image or video | Double-click it or select it and press <kbd>Space</kbd> |
| Previous or next item in the preview | <kbd>←</kbd> or <kbd>→</kbd> |
| Close the preview, then clear the selection | <kbd>Esc</kbd> once to close, again to deselect |
| Scroll in By Date or By Chat | Swipe across an unselected image to scroll the row, or vertically to browse days or chats |
| Drag an image in a row | Select it first or hold briefly before dragging |
| Insert before or after an image | Drag onto its left or right half |
| Undo or redo a reorder | <kbd>⌘Z</kbd> or <kbd>⇧⌘Z</kbd> |
| Send the original file to another app | Drag the thumbnail out of the gallery |

## Architecture

**The folder is the catalog.** Imaglo has no database to import into or keep in sync. On open or refresh, it scans the folder and merges the current file list with your saved order.

```mermaid
flowchart TD
    files["Media folders"] --> library["Library"]
    library -->|Files and rows| session["GallerySession · per window"]
    marks["Marks.plist"] <--> catalog["MarkStore and GalleryCatalog"]
    catalog <-->|Stars, upload marks, visibility| session
    session --> gallery["Gallery and OrderedGrid · SwiftUI"]
    plists["Order files"] <--> orders["OrderStore and OrderBook"]
    orders <-->|Restore and save| gallery
    gallery <-->|Display and reorder| grid["CollectionGrid · AppKit"]
    gallery -->|Open original| preview["ImagePreview · Image I/O and AVKit"]
    grid --> tile["Tile"]
    tile --> thumbnails["ThumbnailQueue · Quick Look, Image I/O, AVFoundation"]
    tile -->|Square view| focus["FaceFocus · Vision"]
    tile --> gifs["GIFPlayback · Image I/O"]
    gifs --> loops["Visible loops · Core Animation"]
    preview --> gifs
    thumbnails -->|GIF posters| gifs
```

[**GalleryCore**](Sources/GalleryCore) handles folder scans, layout calculations, crop geometry, and [manual ordering](Sources/GalleryCore/ManualOrder.swift). Each window has its own [**GallerySession**](Sources/Imaglo/GallerySession.swift) for navigation, search, shuffle, and scroll positions. A refresh keeps the old gallery visible until the current scan can replace the file list and grouped rows together.

[**CollectionGrid**](Sources/Imaglo/CollectionGrid.swift) connects SwiftUI to AppKit. [Input](Sources/Imaglo/GalleryCollectionView.swift) and [layout](Sources/Imaglo/GridLayout.swift) are separate from [tile rendering](Sources/Imaglo/Tile.swift). The shared [thumbnail queue](Sources/Imaglo/ThumbnailQueue.swift) runs up to four reads at once, never two for the same URL. Reusing a tile cancels its request, so a late result cannot overwrite the next image. The preview reads the original file independently.

[**ThumbnailPrefetch**](Sources/Imaglo/ThumbnailPrefetch.swift) looks roughly one viewport ahead in the direction of travel, up to 40 thumbnails in the main grid. Masonry can use their aspect ratios before the tiles appear. [**RowPrefetch**](Sources/Imaglo/RowPrefetch.swift) prepares the first few images of upcoming days or chats, while each horizontal row handles its own side scrolling. Only two of the four read slots can start speculative work. Visible tiles take priority and can join a read already in progress.

Looking ahead and scrolling back share one in-memory cache targeting 96 MiB and 192 entries. macOS can evict entries earlier under memory pressure. A successful refresh starts a new snapshot, so even files replaced at the same path get a fresh read when requested.

[**GIF playback**](Sources/Imaglo/GIFPlayback.swift) follows each file's own timing at 1×, including 10 ms frames. The [four decode slots](Sources/Imaglo/GIFDecodePool.swift) limit concurrent work, not the number of animations. Visible tiles decode frames in file order, then [Core Animation](Sources/Imaglo/GIFLoop.swift) repeats the sequence without a per-frame UI timer or another pass through Image I/O.

Imaglo tries original pixels first, then display-sized frames. Resident loops share a decoded-pixel budget of one sixth of physical memory, capped at 3 GiB total and 128 MiB per GIF. Larger animations stream at display resolution. The full preview also streams, reusing small loops when memory allows. A late stream catches up to the original timeline instead of playing a backlog. Offscreen tiles release their loops; only small posters are used for lookahead.

### What gets saved

| Data | Where it lives |
| :--- | :--- |
| Original images and videos | In their existing folders. Reordering never writes to them. |
| Manual order | One `.plist` per reordered folder view, day, chat row, or album. Each contains an ordered list of full file paths. |
| Favorites, upload marks, visibility | `Marks.plist` alongside the Orders directory. It stores local paths and macOS file bookmarks, not image data. |
| Startup folder, recent folder paths, Downloads view, folder depth and sort, thumbnail size, square mode | Local macOS preferences. |
| Scroll positions, loaded thumbnails, face crops | In memory. Imaglo maintains no on-disk thumbnail cache of its own. |
| Undo history, searches and shuffles | In memory, scoped to the current window. |

Order files live in `~/Library/Application Support/Imaglo/Orders/`. The preview build uses `~/Library/Application Support/Imaglo Preview/Orders/` instead.

**Why paths matter:** A renamed image appears ahead of the saved sequence on refresh because ordering uses paths. Marks can follow a move or rename when macOS resolves the file bookmark. Unavailable files are left out of the gallery without deleting their marks.

## Development

Open [Package.swift](Package.swift) in Xcode and run the **Imaglo** scheme, or use the command line:

| Command | Result |
| :--- | :--- |
| `swift test` | Run the gallery logic and offscreen AppKit tests |
| `sh Scripts/bundle.sh` | Build and sign `.build/Imaglo.app` locally |
| `sh Scripts/bundle.sh --preview` | Build `.build/Imaglo Preview.app` with separate preferences and saved orders |

Both builds read the same originals. Use a temporary folder for interaction tests.

### Project notes

The [product brief](Docs/Product.md) and [interaction design](Docs/Design.md) are in Japanese and include proposals. The [verification notes](Docs/Acceptance.md) distinguish automated checks from hands-on testing. The [backlog](Docs/Backlog.md) lists ideas still under consideration.

Open the [feature review](Docs/FeatureReview.html) locally in a browser to record priorities. Answers stay in that browser. Export JSON to resume elsewhere, and keep personal review files out of Git.
