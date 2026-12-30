<p align="center">
  <img src="Notchly/Resources/Assets.xcassets/AppIcon.appiconset/logo_256x256.png" width="96" height="96" alt="Notchly app icon">
</p>

<h1 align="center">Notchly</h1>

<p align="center">
  Turn your MacBook notch into a useful, interactive space.
</p>

<p align="center">
  <a href="https://notchly.xyz"><strong>Website</strong></a>
  ·
  <a href="https://github.com/Notchly/Notchly/releases/latest"><strong>Download</strong></a>
  ·
  <a href="https://cdn.notchly.xyz/notchly-preview.mp4"><strong>Preview</strong></a>
  ·
  <a href="https://x.com/i/status/2061860955928100956"><strong>Codex Alerts</strong></a>
  ·
  <a href="docs/ARCHITECTURE.md"><strong>Architecture</strong></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.6%2B-black?style=flat-square&logo=apple" alt="macOS 14.6+">
  <img src="https://img.shields.io/badge/SwiftUI-Native-orange?style=flat-square&logo=swift" alt="Native SwiftUI app">
  <img src="https://img.shields.io/badge/Privacy-Friendly-green?style=flat-square" alt="Privacy friendly">
  <a href="https://github.com/Notchly/Notchly/releases/latest">
    <img alt="Latest release" src="https://img.shields.io/github/v/release/Notchly/Notchly?style=flat-square&label=release">
  </a>
  <a href="https://github.com/Notchly/Notchly/blob/main/LICENSE">
    <img alt="License" src="https://img.shields.io/github/license/Notchly/Notchly?style=flat-square">
  </a>
  <a href="https://github.com/Notchly/Notchly/stargazers">
    <img alt="GitHub stars" src="https://img.shields.io/github/stars/Notchly/Notchly?style=flat-square">
  </a>
  <a href="https://github.com/Notchly/Notchly/releases">
    <img alt="Downloads" src="https://img.shields.io/github/downloads/Notchly/Notchly/total?style=flat-square">
  </a>
</p>

<p align="center">
  If Notchly makes your Mac feel better, please
  <a href="https://github.com/Notchly/Notchly/stargazers"><strong>star the project</strong></a>.
</p>

---

## Notchly

**Notchly** is a lightweight native macOS app that turns the MacBook notch into a compact control surface.

Click the island to control playback, start a focus timer, check your next meeting, collect files or follow a coding task. A toolbar along the bottom of the expanded island switches between these tools.

## Preview

<p align="center">

<img width="1920" height="1080" alt="s-preview" src="https://github.com/user-attachments/assets/4a3fb21b-0261-441e-bdf0-afe69f9cb342" />

</p>

## Island tools

- **Playback** supports Spotify, Apple Music and other Now Playing sources. Swipe left or right to skip a track. On the lock screen, click the cover to expand the artwork behind the system clock. For image wallpapers, Notchly saves the original selection and display options before setting the temporary background. Click the enlarged cover again or unlock to restore your wallpaper. For aerials and other unsupported wallpapers, the artwork fades around the clock and sign-in controls.
- **Timer** counts down from 1 to 180 minutes. Pomodoro has 25-minute focus sessions, 5-minute breaks and a 15-minute break after every fourth session. Start each phase when ready. A running or paused timer survives a restart. Click its indicator under the closed island to reopen it.
- **Calendar** shows current and upcoming events for today and tomorrow. Choose **Allow calendar access** in the calendar tab to connect. macOS requires full calendar access to read events. Notchly only reads while the tab is open and keeps event details in memory. Join opens recognized Google Meet, Zoom, Teams and Webex links.
- **File shelf** accepts files and folders dropped onto the island, even when closed. In the shelf, press **⌃V** to add files copied in Finder. Click a thumbnail or name for Quick Look, drag a file to another app, or use the magnifying glass to reveal it in Finder. Click **Newest** to switch between date added and name. The shelf holds up to 40 references until you clear it or quit. Your original files stay in place.
- **Clipboard history** is off by default. Enable it in **Shelf → Clipboard** or **Settings → General**. Press **⌃⌥V** to open history above the focused input or below it when space is tight. In large editors it can use the current line. If the app hides both locations, the popup opens near the bottom center of the active window. **Esc** or **⌃⌥V** dismisses it.
- With **Accessibility** access, **hold ⌘V for 0.35 seconds** to open history. A quick tap pastes on release. Click an entry, or use the arrow keys and press **Return**, to paste into the original app. If the popup shows **Copy**, select an item and press **⌘V** in your app. To keep the shortcut immediate, turn off **Hold ⌘V for History** in General. Inside the file shelf, **⌘V** opens the Clipboard tab. The tray button beside copied files adds them to the shelf.
- **Island-Only Volume and Brightness** in **Settings → General** uses Accessibility access to handle volume, mute and built-in display brightness keys. Enable the corresponding Sound or Brightness status too. **⌥⇧** adjusts in finer steps. When macOS handles a key, Notchly refreshes the level silently. This includes missing permission, unsupported devices and times when the island cannot show a preview. Changes from Control Center and accessories can still show macOS indicators.
- **Agent dashboard** shows running and recent tasks from Codex, Claude Code and Cursor. Usage includes task counts and combined elapsed time since launch. Click a row to open the corresponding Codex thread when available, switch to Cursor or activate an available terminal for Claude Code. The terminal may be hosting another session.
- **Display selection** lives in **Settings → General**. Pin the island to a preferred display and choose a fallback for when it’s unplugged. On displays without a physical notch, adjust horizontal position and choose whether the closed island shows the song and artist.

Clipboard history keeps up to 10 distinct recent copies of plain text, links, local file references and PNG or TIFF images in memory. It pauses while locked and clears when disabled or on quit. **Clear** removes history without changing the system clipboard. Copies marked confidential or transient are skipped. Unmarked sensitive text can still be saved. Very large items and copies replaced between checks may be missed. If macOS restricts automatic access, use **⌘V** in the shelf to request the current copy. With history off, **⌘V** pastes files directly.

Use **Settings → General → Allow Access** to grant Accessibility in macOS. Without it, **⌃⌥V** still opens history when enabled, and selecting a copy leaves it on the clipboard. Clipboard read permission is separate.

If you see the macOS slider, check the status beneath **Island-Only Volume and Brightness**. Look for **Keyboard filter active**. If you use both Xcode and an installed copy, click **Show Running App in Finder** and grant that copy access under **System Settings → Privacy & Security → Accessibility**. If registration fails after granting access, click **Retry**.

## AI Translator

On an Apple Silicon Mac running Notchly natively with Metal, open **Settings → Extensions → AI Translator** and choose **Install**. The optional 1.35 GB [Tencent Hy-MT3 model](https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF) runs locally. All 17 languages work offline with the same download.

Use **Settings → Extensions → AI Translator → Translate into** to choose a language for every translation. **Automatic** switches between English and Russian by default. Expand **Language pair** to change the two languages and the fallback for other text. Changes in a popup or panel apply only to that session.

- For a popup above the highlight, turn on **Settings → Extensions → AI Translator → Auto-translate selection**. It starts off. Allow Accessibility access, then drag across text or double-click a word and pause for 400 ms. Use **Excluded Apps** to skip particular apps.
- To translate on demand, turn on **Translate with double ⌘C** in the same settings. Select text and press **⌘C twice within half a second**. Leave automatic translation off if you only want the shortcut. This uses the new copy and leaves it on the clipboard. If the app hides the selection position, the bubble uses the original drag, a focused field or the pointer.
- In either popup, click the diagonal arrows beside **Close** to expand or collapse the translation. In a supported editable field, select a word, a passage or everything with **⌘A**. Click **Paste** beside **Copy** to replace only the selected text and leave the clipboard unchanged.
- For one-off translation, select text in an app such as TextEdit and choose **Services → Translate in Notchly**. For a shortcut, open **System Settings → Keyboard → Keyboard Shortcuts → Services**.
- If an app doesn't expose its selection, copy the text and choose **Translate Clipboard…** from the Notchly menu. This command works independently of clipboard history. When the notch is hidden in full screen, the command and Services use a separate panel.
- For manual entry, choose **Translate Text…** from the Notchly menu, type or paste, and press **⌘Return**. Use **Translate in Separate Panel…** when the notch is hidden in full screen.
- **Copy** writes the result to this Mac’s clipboard. **Swap Languages** puts the translation into the input for editing. **Esc** cancels and clears the session.
- **Disable** keeps the model on disk. **Uninstall** removes its files and resets translator settings.

The translator keeps no history. Automatic selection lookup uses Accessibility. Manual entry and Services work without this permission. Selection lookup leaves the clipboard unchanged. Other local apps can read copied text. See [limits, privacy and troubleshooting](docs/TRANSLATOR.md).

## Spotify Likes

Likes are optional. Playback and cover art work independently of Spotify sign-in.

1. With [Spotify Premium for the app owner](https://developer.spotify.com/personal/documentation/web-api/concepts/access-tiers), create a personal Web API app in the [Spotify Dashboard](https://developer.spotify.com/dashboard). Register `xyz.notchly.spotify://callback` exactly as the redirect URI.
2. Open **Settings → Now Playing → Spotify Likes**, paste the public client ID and choose **Connect Spotify**. Keep the client secret private. Spotify will ask for read and modify access to your library.
3. Click the heart beside the track to add or remove it from Liked Songs. If Spotify was already playing, resume playback or skip to send a track ID. Direct Spotify control can also read it mid-track.
4. Choose **Disconnect** in the same settings to remove the refresh token from Keychain.

## Agent setup

Install or reinstall the relevant hooks under **Settings → AI Agents**. Existing Cursor and Claude Code users need to reinstall for live session tracking. The dashboard starts with new hook events each time Notchly launches. Running updates are silent. Hook logs contain status and identifiers and exclude prompts, responses and tool arguments.

| Integration | Dashboard | Alerts | Click destination |
|---|---|---|---|
| Codex | Active and recent tasks, plus a detachable timer | Results and optional manual approvals | Codex thread when available |
| Claude Code | Active and recent tasks | Results, approvals and idle prompts | A running terminal |
| Cursor | Active and recent tasks | Results | Cursor app |
| Grok Bot | Recent banner times | Generic activity | Grok Bot app |

## Codex AI Alerts

While a task is running, hover over the Codex icon in the closed notch to see elapsed time. With multiple sessions, the icon shows a count and the timer follows the longest-running task. Click to open the agent dashboard.

Drag the icon out of the notch for a floating timer. You can move it between displays. Notchly remembers the drop position for future tasks and hides the timer when the last task ends. Drag it back onto the notch or choose **Settings → AI Agents → Return Codex to Notch** to dock it.

A new conversation that starts within two seconds of another reply stays hidden until it shows activity, such as a tool call. Its timer includes the initial thinking time. A reply that finishes without a tool call still appears in the dashboard history. Follow-up messages in the same conversation show up immediately.

Permission checks are silent by default. If you review requests yourself in Codex, enable **Settings → AI Agents → Manual Codex Approvals**. Leave it off for automatic review. The [Codex permission hook](https://learn.chatgpt.com/docs/hooks#permissionrequest) runs before the review decision. The switch only affects Notchly alerts and leaves Codex permissions unchanged.

1. In **Settings → AI Agents → Codex Alerts**, choose **Install Hook** or **Reinstall**. Notchly verifies the installed files and shows the time of the last successful install or an error with a **Retry** button.
2. Restart Codex and review the new hooks under **Settings → Hooks** or use `/hooks` in the CLI.
3. Submit a new prompt. Notchly tracks turns as hook events arrive. It does not replay earlier conversations.

The local hook records status, session and turn identifiers in `~/Library/Application Support/Notchly/agent-events.jsonl`. It does not save prompts, responses or tool arguments. Use a current Codex version with support for interruption and session-end hooks.

## Grok Bot notifications

Enable **Settings → AI Agents → Grok Bot Notifications**, then allow Notchly in **System Settings → Privacy & Security → Accessibility**. Turn on [Grok Bot desktop notifications](https://docs.grok.com/grok-bot/settings-and-notifications#control-notifications) for your bots and allow banners in macOS.

Notchly checks the app header on new banners while the Mac is unlocked. It shows a generic activity notice and keeps its time in the dashboard. Click either to open Grok Bot. Message text stays private. A bot that suppresses its desktop banner, including the bot you are currently viewing, will not trigger a notch alert.

Preview: https://x.com/i/status/2061860955928100956

## Requirements

- macOS 14.6 or newer.

## Installation

1. Download the latest DMG from [Releases](https://github.com/Notchly/Notchly/releases/latest).
2. Open the DMG.
3. Move Notchly to Applications.
4. Launch Notchly.

With **Show Music** enabled, Notchly uses Spotify’s track ID to request cover art from Spotify. It keeps song titles and artist names on your Mac. **Spotify Playback Control** also lets Notchly read the track ID and cover URL directly from Spotify, including when you start Notchly mid-track. macOS may ask for Automation permission for direct Spotify or Apple Music access.

## Settings

- General behavior, launch at login, lock sound, and focus animations.
- Battery visibility and low-battery threshold.
- Music preview timing, Spotify Likes and AppleScript controls.
- Preferred display, fallback screen and positioning on displays without a notch.
- Agent hooks, manual Codex approval alerts, sounds and alert duration.
- Extensions for optional on-device translation.

## Build From Source

```sh
git clone git@github.com:Notchly/Notchly.git
cd Notchly
open Notchly.xcodeproj
```

Or build from the command line:

```sh
xcodebuild -project Notchly.xcodeproj -scheme Notchly -configuration Debug build
```

## Dependencies

- [Sparkle](https://sparkle-project.org/) for app updates.
- [llama.cpp](https://github.com/ggml-org/llama.cpp/releases/tag/b13839) for local inference. SwiftPM verifies the pinned binary when building. The app bundle excludes model weights.
- [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow) for overlay windows.
- [mediaremote-adapter](https://github.com/ejbills/mediaremote-adapter) for Now Playing / MediaRemote access.

## Contributing

Pull requests are welcome.

Please keep platform integrations isolated, avoid committing local signing changes, and make sure the app builds before opening a PR.

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

Notchly is released under the MIT License. See [LICENSE](LICENSE).
