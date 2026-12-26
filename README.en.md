# Shaijian · 晒笺

[简体中文](README.md) · **English**　｜　[Why I made Shaijian (Chinese)](motivation.md)

You walk past a bakery just as the smell of cinnamon drifts out. Press **Control–Option–N**, write a line, and hit **Return**. That thought now hangs from a clothesline on your Mac.

![Five pastel notes hanging from a line. Three weekend plans share a clip, with a boat trip on top.](docs/media/line.png)

Shaijian is a macOS menu bar app built on [MemoLine](https://github.com/xbsheng/MemoLine). **Take a note off the line and it stays in your notebook.** Months later, a search for “cinnamon” can bring back that afternoon.

## Run it on your Mac

You need **Apple silicon, macOS 26 or later** and Xcode or Command Line Tools with the macOS 26 SDK or later. The app interface is in Simplified Chinese. From the root of this repository, run the following commands.

```sh
./build.sh
open "build/晒笺.app"
```

The build uses Apple frameworks and SQLite with no third-party downloads. It produces a locally ad hoc signed app that Apple has not notarized. To keep it in Applications, quit from the menu bar and move `build/晒笺.app` there.

## Hang your first note

1. The editor and line appear on first launch. Write a thought and optionally add a tag such as `#weekend` after a space. Press **Return** to save, **Shift–Return** for a new line, or **Esc** to cancel.
2. **Control–Option–M** hides or reveals the line. Use **Control–Option–N** to write even while it stays hidden. A checkmark briefly replaces the clip in the menu bar when the note is saved.
3. Pull a note down until you see **松手收好**, then release. Click the books on the left, choose **已收好** (archived) and click **挂回** to hang it again.

Look for the clip in the menu bar. There is no Dock icon. You can reassign the shortcuts under **快捷键**.

## Arrange the line

| Action | Gesture |
| --- | --- |
| Edit or change color | Click the note and choose a color in the top right of the editor. You can also right-click the note to change its color. |
| Move | Drag the paper or its silver clip sideways. Notes can overlap, and the app remembers where you leave them. |
| Read a partly hidden note | Hover over its visible edge or clip to bring it to the front. Move away to restore the original order. |
| Stack | Drag one note until the two clips line up. Hold still for about half a second. Release when **松手叠放** appears, or move away to cancel. |
| Take one out | Click the stack, then drag a note sideways or click its bottom-right arrow. Click **收拢** to fold the stack again. |
| Split a stack | Right-click a closed stack and choose **拆开整叠**. |
| Mark done | Click the circle at the bottom left. Click again to undo. |
| Copy | Click the lower-right corner or right-click and choose **复制**. Use the context menu inside an expanded stack. |

As the line fills up, notes move closer together and may overlap. **Only notes you stack by hand share a clip.** When the line extends beyond the screen, hover over a note and swipe sideways on your trackpad or use the scroll wheel. You can also click the arrows at either end of the line. To space notes evenly while keeping your stacks together, right-click a note and choose **居中排列**.

### Pick your paper and type

Choose **外观设置** from the menu bar to preview fonts installed on your Mac. Adjust type and paper size independently. Notes start at 144 × 100 points with 13-point text in LXGW WenKai if available, or the system font.

<img src="docs/media/appearance.png" width="438" alt="Live preview with LXGW WenKai at 13 points on a compact note">

## Look back

Open the notebook and press **Command–F** to search for a phrase or a tag. Filter by hanging, archived or completed notes. Archiving and completing are separate actions. A passing thought never needs a checkmark.

Choose **回顾** at the bottom left to see daily entries for the past week, a 28-day time-of-day heatmap, recurring words and frequent tags. Shared words and tags can link your latest thought to older ones.

Search, statistics and related notes work locally. An optional summary uses the on-device Apple Intelligence model when available with Chinese support. It runs on request and reads up to 120 characters from each of the eight most recent notes.

## Keep a copy

Choose **导出全部便签** to export all notes, including archived ones.

- **Markdown** creates a timestamped folder with one file per note, including dates, tags and status. You can export into an Obsidian vault. Changes there do not sync back.
- **JSON** includes notes, tags and an event log for analysis. Events record details such as timestamps and character counts. They do not store previous drafts.

Notes live in `~/Library/Application Support/Clothesline/notes.sqlite3`. Quit the app before copying the entire `Clothesline` data folder for a backup. Both the database and exports contain your notes in plain text.

<details>
<summary>Data layout and tests</summary>

The SQLite tables `notes`, `note_tags` and `note_events` hold the current text and status, ordered tags and event metadata respectively. Writes share one transaction. Dates use Unix seconds in SQLite and ISO 8601 in JSON. Appearance, shortcuts, positions and stacks are stored separately in the `local.shaijian.Clothesline` preferences domain.

```sh
./test.sh
./test.sh "$PWD/build/tests" --ui
```

The first command checks storage, insights, placement and stacking. The second also opens test windows with sample notes in a temporary database.

</details>

## Credits and license

Shaijian builds on [MemoLine by xbsheng](https://github.com/xbsheng/MemoLine/tree/bef1316d9c8a331d37cd4cf0de7041db15d68a9b), adapting parts of its shortcuts, panels, line layout and animation. The clothesline interaction and some underlying code originated in [Tendedero by Alejandro Buján](https://github.com/alejandrobujan/tendedero). Shaijian has its own name and icon.

Original contributions are licensed under the [MIT + NO CLAUDE License 1.0](LICENSE). Upstream code retains the respective MIT terms of [MemoLine](LICENSE-MemoLine) and [Tendedero](LICENSE-Tendedero), including the latter’s separate name and icon restrictions. See [NOTICE](NOTICE).
