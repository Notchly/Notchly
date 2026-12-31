<p align="center">
  <img src="Notchly/Resources/Assets.xcassets/AppIcon.appiconset/logo_256x256.png" width="84" height="84" alt="">
</p>

<h1 align="center">Notchly</h1>

<p align="center">
  Control music, drop files, join meetings, and follow coding tasks from your Mac’s notch.<br>
  Free and open source. Works on displays without a notch, too.
</p>

<p align="center">
  <a href="https://github.com/Notchly/Notchly/releases/download/v2.0.0/Notchly-2.0.0.dmg"><strong>Download Notchly 2.0.0</strong></a>
  · <a href="https://cdn.notchly.xyz/notchly-pulse.mp4">Watch the film (22s)</a>
  · <a href="https://notchly.xyz/#demos">Explore the demos</a>
  · <a href="https://notchly.xyz">Website</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.6%2B-black?style=flat-square&logo=apple" alt="macOS 14.6 or later">
  <a href="https://github.com/Notchly/Notchly/releases/latest"><img src="https://img.shields.io/github/v/release/Notchly/Notchly?style=flat-square&label=release" alt="Latest release"></a>
  <a href="https://github.com/Notchly/Notchly/releases"><img src="https://img.shields.io/github/downloads/Notchly/Notchly/total?style=flat-square" alt="GitHub downloads"></a>
  <a href="https://github.com/Notchly/Notchly"><img src="https://img.shields.io/github/stars/Notchly/Notchly?style=flat-square" alt="GitHub stars"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/Notchly/Notchly?style=flat-square" alt="MIT license"></a>
</p>

## Installation

Notchly runs on Intel and Apple silicon Macs with **macOS 14.6 or later**. The optional [AI Translator](#ai-translator) requires Apple silicon and a separate model download.

1. Download the signed and notarized DMG from [GitHub Releases](https://github.com/Notchly/Notchly/releases/latest).
2. Open the DMG, drag **Notchly** to **Applications**, then launch it from there.
3. Click the island at the top of the screen to open the toolbar. Use the Notchly menu bar icon to open **Settings**.

**Upgrading from 1.2.3?** Choose **Check for Updates…** in the Notchly menu. You can reopen **What’s New…** there anytime. If you already use Claude Code or Cursor, reinstall their hooks in **Settings → AI Agents** for live tracking.

[Shortcuts](#keyboard-shortcuts) · [AI Translator](#ai-translator) · [Agent setup](#agent-setup) · [Spotify Likes](#spotify-likes) · [Settings and permissions](#settings) · [Build from source](#build-from-source)

## Preview

Click a preview to watch that feature in action.

<p align="center">
  <a href="https://notchly.xyz/#demo-player"><img src="https://notchly.xyz/demos/player.webp" width="48%" alt="Now Playing with track artwork, playback controls and the island toolbar"></a>
  <a href="https://notchly.xyz/#demo-files"><img src="https://notchly.xyz/demos/files.webp" width="48%" alt="Dragging an image from the file shelf into a folder"></a>
  <br>
  <a href="https://notchly.xyz/#demo-translate"><img src="https://notchly.xyz/demos/translate.webp" width="48%" alt="Translating selected English text into French and pasting it back"></a>
  <a href="https://notchly.xyz/#demo-dashboard"><img src="https://notchly.xyz/demos/dashboard.webp" width="48%" alt="The agent dashboard showing Codex, Claude Code and Cursor sessions"></a>
</p>

## Island tools

| Tool | Try it |
| --- | --- |
| [Now Playing](https://notchly.xyz/#demo-player) | Swipe left or right over the island to change tracks in Spotify, Apple Music, and other Now Playing apps. Drag the playhead to seek. |
| [Lock Screen](https://notchly.xyz/#demo-lock-screen) | Click the album cover to expand it behind the clock. Click again or unlock your Mac to restore the wallpaper. |
| [Timer](https://notchly.xyz/#demo-timer) | Set a countdown from 1 to 180 minutes. Click its indicator under the closed island to reopen it. Running and paused timers survive a restart. |
| [Pomodoro](https://notchly.xyz/#demo-pomodoro) | Work for 25 minutes, then take a 5-minute break. Every fourth break lasts 15 minutes. Start each phase when you’re ready. |
| [Calendar](https://notchly.xyz/#demo-calendar) | Choose **Allow Calendar Access** to see events for today and tomorrow. Click **Join** for Google Meet, Zoom, Teams, or Webex links. |
| [File shelf](https://notchly.xyz/#demo-quick-look) | Drop files or folders onto the closed island. Click a name or thumbnail for Quick Look, sort by name or date added, then drag an item into another app. |
| [Clipboard history](#clipboard-history) | Recall the last 10 copies near the active text field. History is off by default. |
| [AI agents](#agent-setup) | Check running and recent tasks, see elapsed time, and jump back to work. |
| [External displays](https://notchly.xyz/#demo-displays) | Choose a preferred display and a fallback in **Settings → General**. On screens without a notch, adjust the island’s position and show the song and artist while it’s closed. |

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| `⌃V` in the shelf | Add files copied in Finder. |
| `⌘V` in the shelf | Open the Clipboard tab when history is on, or add copied files when it’s off. |
| `⌃⌥V` | Open or dismiss clipboard history when enabled. |
| Hold `⌘V` | Open history with **Hold ⌘V for History** and Accessibility enabled. |
| `↑` `↓` then `Return` | Choose an item in clipboard history and paste it into the original app, or copy it when direct paste is unavailable. |
| `⌘C` twice | Translate a selection when **Translate with double ⌘C** is enabled. |
| `⌘Return` | Translate text in the manual editor. |
| `⌥⇧` + volume or brightness | Adjust in smaller steps on supported keys. |

### Clipboard history

Enable history in **Settings → General → Clipboard History** or **Shelf → Clipboard**. The popup appears near the focused field or current line. If the app hides both locations, it opens near the bottom of the active window.

With Accessibility enabled, click an entry or press **Return** to paste. If the popup shows **Copy**, select the entry and press `⌘V` in your app. Hold `⌘V` for 0.35 seconds to open history. A quick tap pastes on release. Turn off **Hold ⌘V for History** to keep ordinary paste immediate.

<details>
<summary>What the shelf and clipboard remember</summary>

- The shelf holds up to 40 references to files and folders. Clear the shelf or quit Notchly to remove them. Your files stay in place.
- History keeps up to 10 distinct text snippets, links, local file references, and PNG or TIFF images in memory. It pauses while locked and clears when disabled or on quit. **Clear** leaves the system clipboard unchanged.
- Notchly skips copies marked confidential or transient. Unmarked sensitive text can still appear. Very large items and copies replaced between checks may be missed.
- Clipboard access is separate from Accessibility. If macOS restricts automatic access, press `⌘V` in the shelf to request the current copy. Use the tray button beside copied files to add them to the shelf.

</details>

## AI Translator

Open **Settings → Extensions → AI Translator** and choose **Install**. The optional 1.35 GB [Tencent Hy-MT3 model](https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF) runs locally on Apple silicon with Metal. One download covers all 17 languages. Translation works offline and Notchly keeps no translation history.

**Try it in TextEdit.** Select a sentence and choose **TextEdit → Services → Translate in Notchly**. By default, English translates to Russian and Russian to English. Choose a fixed target in **Translate into**, or change the automatic pair and fallback under **Language pair**.

For a popup above the selected text, enable either of these options in the extension. Both start off, require Accessibility, and respect **Excluded Apps**.

- **Auto-translate selection** — Highlight text and pause briefly.
- **Translate with double ⌘C** — Press `⌘C` twice within half a second. This uses a fresh plain-text copy, which stays on your clipboard.

Click the diagonal arrows to expand the result. In a supported editable field, **Paste** replaces only the selected text. Use **Copy** on read-only pages.

<details>
<summary>Translate without Accessibility or manage the model</summary>

- Choose **Translate Text…** from the Notchly menu to type or paste text. **Translate in Separate Panel…** also works when the island is hidden in full screen.
- Choose **Translate Clipboard…** if an app doesn’t expose its selection. Clipboard history can stay off. macOS may ask for clipboard access.
- **Swap Languages** puts the result in the editor. Language changes made in the popup or editor last for that session. Press **Esc** to cancel and clear it.
- **Disable** keeps the model on disk. **Uninstall** removes the files and resets translator settings.

</details>

[Supported languages](docs/TRANSLATOR.md#translation-languages) · [Selection and privacy](docs/TRANSLATOR.md#limits-and-privacy) · [Translator guide](docs/TRANSLATOR.md)

## Agent setup

Open **Settings → AI Agents** and install a hook for each coding agent you use. Grok Bot uses desktop banners instead of a hook. The dashboard starts with new events after launch. It shows task counts and combined elapsed time for the current Notchly session.

| Integration | Activity | Click to open |
| --- | --- | --- |
| [Codex](#codex-ai-alerts) | Running and recent tasks, a detachable timer, results, and optional manual approvals | The matching thread when available |
| Claude Code | Running and recent tasks, results, approvals, and idle prompts | A running terminal, which may host a different session |
| Cursor | Running and recent tasks, results, and interruptions | Cursor |
| [Grok Bot](#grok-bot-notifications) | Recent banner times and a generic activity alert | Grok Bot |

### Codex AI Alerts

1. Under **Codex Alerts**, choose **Install Hook** or **Reinstall**. Notchly verifies the files and shows the install time or an error with **Retry**.
2. Restart Codex and review the hooks in **Settings → Hooks** or use `/hooks` in the CLI.
3. Start a task. Hover over the Codex icon to see elapsed time, or click it to open the dashboard. With multiple sessions, the icon shows a count and the timer follows the longest-running task.

[Drag the icon out](https://notchly.xyz/#demo-floating) to float the timer on any display. Drag it back or choose **Return Codex to Notch** to dock it. Notchly remembers the position and hides the timer when the last task ends.

Leave **Manual Codex Approvals** off for automatic review. Enable it if you review requests yourself. The switch controls Notchly alerts only. Codex still decides how to handle permissions.

<details>
<summary>How Notchly tracks coding sessions</summary>

A new Codex conversation that starts within two seconds of another reply stays hidden until it shows activity, such as a tool call. Elapsed time includes the initial thinking time. A quick reply still appears in dashboard history. Follow-ups in the same conversation appear immediately.

The local hook records status and identifiers in `~/Library/Application Support/Notchly/agent-events.jsonl`. It excludes prompts, responses, and tool arguments. Use a current Codex version with interruption and session-end hooks.

</details>

### Grok Bot notifications

Turn on **Settings → AI Agents → Grok Bot Notifications**, allow Accessibility, and enable desktop banners for your bots. Notchly checks incoming banner headers while your Mac is unlocked. It shows an activity alert and records the time without displaying the message. If Grok Bot suppresses a banner, the island won’t show it.

## Music and Lock Screen

With **Show Music** on, Notchly uses Spotify’s track ID to look up cover art, including during music videos. Song titles and artist names stay on your Mac. **Spotify Playback Control** can read the track ID and cover URL directly when you start Notchly mid-track. macOS may request Automation access for direct Spotify or Apple Music controls.

For image wallpapers, expanding the cover temporarily changes the wallpaper. Notchly saves the original wallpaper path and display options and restores them on collapse or unlock. For aerials and other unsupported wallpapers, the artwork fades around the clock and sign-in controls.

**Settings → General → Hide Lock Screen Profile** is separate from expanded artwork. This optional helper hides your photo and name while the cover is expanded. Run Notchly from Applications and approve the helper in Login Items if prompted.

### Spotify Likes

Playback and artwork work without signing in. To add the heart button for Liked Songs, set up a personal Spotify Web API app.

1. With Spotify Premium, create an app in the [Spotify Dashboard](https://developer.spotify.com/dashboard) and register `xyz.notchly.spotify://callback` exactly as the redirect URI.
2. In **Settings → Now Playing → Spotify Likes**, enter the **public client ID** and choose **Connect Spotify**. Keep the client secret private. Spotify will request permission to read and modify your library.
3. Click the heart to save or remove the current track. If the heart is missing, resume playback or skip a track so Spotify sends the track ID.
4. Choose **Disconnect** to remove the refresh token from Keychain.

## Settings

Open **Settings** from the menu bar and search for a feature by name. General includes launch at login, network status, full-screen behavior, and **Unlock Sound**. Use **Battery** for the low-battery threshold and **Focus** for status animations.

<details>
<summary>Volume and brightness keys, permissions, and troubleshooting</summary>

In **Settings → General**, turn on **Island-Only Volume and Brightness** and enable the corresponding **Sound** or **Brightness** status. Grant Accessibility with **Allow Access**. Look for **Keyboard filter active**.

If you run an Xcode build alongside an installed copy, click **Show Running App in Finder** and grant that copy access under **System Settings → Privacy & Security → Accessibility**. Click **Retry** if registration fails.

Notchly handles supported volume, mute, and built-in display brightness keys. macOS handles unsupported devices and keys when the island is hidden. Control Center and accessory changes can still show system indicators.

</details>

<details>
<summary>When does Notchly need permission?</summary>

- **Calendar** requires full calendar access to read events. Notchly reads events only while the tab is open and keeps details in memory.
- **Accessibility** enables direct paste from history, hold-to-open history, selection translation, double Copy, keyboard controls, and Grok Bot banner detection. Manual translation and Services work without it.
- **Automation** enables direct control of Spotify and Apple Music. Spotify Likes uses a separate connection.
- **Login Items** approval may be needed for the optional Lock Screen profile helper.

</details>

## Build from source

Open the project in Xcode, let Swift Package Manager resolve the dependencies, and run the **Notchly** scheme.

```sh
git clone https://github.com/Notchly/Notchly.git
cd Notchly
open Notchly.xcodeproj
```

To build from Terminal and run the regression suite, use the following commands from the repository root.

```sh
xcodebuild -project Notchly.xcodeproj -scheme Notchly -configuration Debug build
zsh Tests/run.zsh
```

[Architecture](docs/ARCHITECTURE.md) · [Translator integration tests](scripts/Translator/README.md) · [Contributing](CONTRIBUTING.md)

### Dependencies

- [Sparkle](https://sparkle-project.org/) handles app updates.
- [llama.cpp](https://github.com/ggml-org/llama.cpp/releases/tag/b13839) runs translations locally. SwiftPM verifies the pinned binary. The model downloads separately.
- [SkyLightWindow](https://github.com/Lakr233/SkyLightWindow) manages overlay windows.
- [mediaremote-adapter](https://github.com/ejbills/mediaremote-adapter) provides Now Playing access.

## Contributing

[Report an issue](https://github.com/Notchly/Notchly/issues) or email [hello@notchly.xyz](mailto:hello@notchly.xyz). For pull requests, follow the [contribution guide](CONTRIBUTING.md) and test the affected features on a Mac.

## License

Notchly is available under the [MIT License](LICENSE).
