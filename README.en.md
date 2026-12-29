# Shaijian · 晒笺

[简体中文](README.md) · **English**　｜　[Why I made Shaijian (Chinese)](motivation.md)

You walk past a bakery just as the smell of cinnamon drifts out. Press **Control–Option–N**, write a line, and hit **Return**. That thought now hangs from a clothesline on your Mac.

![Five pastel notes hanging from a line. Three weekend plans share a clip, with a boat trip on top.](docs/media/line.png)

Shaijian is a macOS menu bar app built on [MemoLine](https://github.com/xbsheng/MemoLine). **Take a note off the line and it stays in your notebook.** Months later, a search for “cinnamon” can bring back that afternoon.

## Run it on your Mac

Requires **Apple silicon and macOS 26 or later**. The app interface is in Simplified Chinese.

[Download Shaijian for Mac](https://github.com/ZhouYang0694/shaijian/releases/latest). Unzip `Shaijian-…-arm64.zip`, move `晒笺.app` to Applications, and open it. Quit the old version before upgrading. Your existing notes stay in place.

The download is ad hoc signed and has not been notarized by Apple. If macOS blocks it, you can build locally using Xcode or Command Line Tools with the macOS 26 SDK or later. Clone this repository and run the following commands from its root.

```sh
./build.sh
open "build/晒笺.app"
```

The build uses Apple frameworks and SQLite with no third-party downloads.

## Hang your first note

1. The editor and line appear on first launch. Write a thought and optionally add a tag such as `#weekend` after a space. Press **Return** to save, **Shift–Return** for a new line, or **Esc** to cancel.
2. **Control–Option–M** hides or reveals the line. Use **Control–Option–N** to write even while it stays hidden. A checkmark briefly replaces the clip in the menu bar when the note is saved.
3. Pull a note down until you see **松手收好**, then release. Click the books on the left, choose **已收好** (archived) and click **挂回** to hang it again.

Look for the clip in the menu bar. There is no Dock icon. You can reassign the shortcuts under **快捷键**.

## Send a note from WeChat

Out for a walk? Send “Try baking cinnamon rolls #weekend” to **ClawBot** in WeChat on your phone. **Each text becomes one note.** Shaijian keeps your line breaks and tags. If the line is hidden, it stays hidden.

WeChat is off by default. Your WeChat account needs access to ClawBot. Pairing with Shaijian may replace a connection to another service.

1. Click the clip in the Mac menu bar, choose **微信连接…** (WeChat connection) and click **连接微信** (Connect).
2. Scan the QR code with your own WeChat account and confirm on your phone. If WeChat shows a PIN, enter it only in the connection window on your Mac. If you tried the standalone demo, pair again in Shaijian.
3. Once connected, send a text directly to ClawBot. Reveal the line with **Control–Option–M** or open **便签本与回顾** to find your note.

<img src="docs/media/wechat.png" width="350" alt="The WeChat connection window in Shaijian. Choose Connect to display your personal QR code.">

**Missing a note?** Check the status under **微信连接…**. You can close that window. Keep Shaijian running and your Mac online. After sleep or a network interruption, Shaijian tries to catch up and skips repeat deliveries. There is no guaranteed retention period for missed messages. If the connection expires, choose **重新扫码** to pair again. If WeChat reports an existing connection, check your ClawBot settings on your phone.

**Want to disconnect?** Click **断开连接** (Disconnect) in the same window to clear the credentials from your Mac’s Keychain and reset sync progress. Your notes and deduplication records stay on your Mac. You can also unlink the connection in ClawBot settings on your phone.

Shaijian connects directly to WeChat using Swift. No OpenClaw installation, AI service or personal server is required. It saves only text you send to ClawBot and sends no automatic replies. The integration follows [Tencent’s protocol notes](https://github.com/Tencent/openclaw-weixin/blob/main/docs/protocol_zh_CN.md). WeChat app or server changes may affect compatibility.

## Arrange the line

| Action | Gesture |
| --- | --- |
| Edit or change color | Click the note and choose a color in the top right of the editor. You can also right-click the note to change its color. |
| Move | Drag the paper or its silver clip sideways. Notes can overlap, and the app remembers where you leave them. |
| Read a partly hidden note | Hover over its visible edge or clip to bring it to the front. Move away to restore the original order. |
| Stack | Drag one note until the two clips line up. Hold still for about 0.35 seconds. Release when **松手叠放** appears, or move away to cancel. |
| Take one out | Click the stack, then drag a note sideways or click its bottom-right arrow. Click **收拢** to fold the stack again. |
| Split a stack | Right-click a closed stack and choose **拆开整叠**. |
| Mark done | Click the circle at the bottom left. Click again to undo. |
| Copy | Click the lower-right corner or right-click and choose **复制**. Use the context menu inside an expanded stack. |

As the line fills up, notes move closer together and may overlap. **Only notes you stack by hand share a clip.** When the line extends beyond the screen, hover over a note and swipe sideways on your trackpad or use the scroll wheel. You can also click the arrows at either end of the line. To space notes evenly while keeping your stacks together, right-click a note and choose **居中排列**.

### Pick your paper and type

Choose **外观设置** from the menu bar to preview fonts installed on your Mac. Adjust type and paper size independently. Notes start at 144 × 100 points with 13-point text in LXGW WenKai if available, or the system font.

Use **外观设置 → 显示范围** to choose where the line appears. Your choice is saved on this Mac.

- **仅主桌面** (Desktop only) keeps the line on one regular desktop. The line slides away with that desktop when you enter a full-screen app and retains its previous state when you return. If you use multiple desktops, first reveal it on the one you prefer.
- **所有桌面** (All desktops) follows the current Space, including full-screen apps. This is the default until you make a choice.

In either mode, **Control–Option–N** still works in full screen. Saving or receiving a note keeps you on your current desktop.

<img src="docs/media/appearance.png" width="438" alt="Live preview of typography, note size and display scope">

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

The SQLite tables `notes`, `note_tags` and `note_events` hold the current text and status, ordered tags and event metadata respectively. The first WeChat note creates the `wechat_receipts` table. Message identifier digests prevent duplicate imports and stay out of exports. Writes share one transaction. Dates use Unix seconds in SQLite and ISO 8601 in JSON. Appearance, shortcuts, positions and stacks are stored separately in the `local.shaijian.Clothesline` preferences domain.

```sh
./test.sh
./test.sh "$PWD/build/tests" --ui
```

The first command checks storage, insights, placement, stacking and WeChat message parsing. The second opens temporary test windows, simulates pairing, reconnection and disconnection, and uses a temporary database. No WeChat account is needed.

</details>

## Credits and license

Shaijian builds on [MemoLine by xbsheng](https://github.com/xbsheng/MemoLine/tree/bef1316d9c8a331d37cd4cf0de7041db15d68a9b), adapting parts of its shortcuts, panels, line layout and animation. The clothesline interaction and some underlying code originated in [Tendedero by Alejandro Buján](https://github.com/alejandrobujan/tendedero). Shaijian has its own name and icon.

Original contributions are licensed under the [MIT + NO CLAUDE License 1.0](LICENSE). Upstream code retains the respective MIT terms of [MemoLine](LICENSE-MemoLine) and [Tendedero](LICENSE-Tendedero), including the latter’s separate name and icon restrictions. See [NOTICE](NOTICE).
