# Architecture

Notchly is a SwiftUI-first macOS app with a small AppKit shell. The main architectural goal is to keep platform lifecycle concerns out of feature views.

## Runtime Flow

```mermaid
flowchart TD
    App["DynamicIslandApp"] --> Delegate["AppDelegate"]
    Delegate --> Env["AppEnvironment"]
    Delegate --> Menu["AppMenuController"]
    Delegate --> Lock["LockScreenStateController"]
    Delegate --> Overlay["SkyLightOverlayController"]
    Env --> Managers["Settings, system status, music and agent managers"]
    Overlay --> Root["LockScreenOverlayRootView"]
    Root --> Player["LockScreenMusicPlayerView"]
    Overlay --> Island["ContentView"]
    Island --> BatteryViews["Battery views"]
    Island --> MusicViews["Music views"]
```

## App Layer

`AppDelegate` owns startup, shutdown and the subscription that starts and stops network monitoring when the Network Status setting changes.

`AppEnvironment` creates long-lived dependencies:

- `SettingsManager`
- `MusicManager`
- `FocusTimerManager`, `AgendaManager` and `FileShelf`, which survive island window recreation
- `BatteryManager`
- `DynamicManager`
- `SettingsWindow`
- Sparkle updater controller
- lock-screen overlay model

`AppMenuController` owns the menu bar item and commands.

`LockScreenStateController` owns distributed lock/unlock notifications and the short polling loop needed to stabilize screen state.

`SkyLightOverlayController` hosts the island and the lock-screen player in separate panels. `LockScreenPlayerLayout` keeps the player window clear of the clock and sign-in area. While locked with expanded artwork, `LockScreenWallpaperManager` renders a blurred image off the main thread and checks the track identity before applying it through `NSWorkspace`. `TemporaryWallpaper` records the original URL and display options by display UUID before the first write. It alternates between two generated images and restores only its own selections. Recovery runs on collapse, unlock, app exit, launch and display reconnection. Aerials and unsupported providers use a click-through overlay with transparent regions for native controls.

`LockScreenIdentityManager` requests a temporary change to the profile display through the identity helper. The helper records the original preference before hiding the profile and restores it when the last connection releases its lease. It retries unfinished restoration before accepting a new lease.

## State Managers

Managers are the observable boundary between system APIs and SwiftUI:

- `SettingsManager` persists user defaults and reads launch-at-login status from macOS. Opening Settings does not register or unregister the app.
- `MusicManager` listens to Now Playing events and decodes artwork off the main thread. While playback stays paused, fallback checks back off to one every 30 seconds. Only the expanded player and visible lock-screen player subscribe to the progress clock. The clock stops when the last subscriber leaves. `PlaybackQueue` serializes commands for the selected player and verification runs separately. `TrackSwipe` filters inertial events and gates only unphased wheel input by time.
- `TrackArtworkState` keeps the last cover visible for up to 1.8 seconds across skips in the same player. The image retains its original track identity. If the next cover is missing, the manager requests one fresh snapshot after 450 ms.
- `SpotifyArtwork` matches desktop playback notifications to Now Playing metadata. With direct control enabled it reads the running app’s cover URL. Otherwise it can use the matching track ID with [Spotify oEmbed](https://developer.spotify.com/documentation/embeds/reference/oembed). Cover requests use an ephemeral session. A matching cover supersedes the system thumbnail, and Spotify video frames with a non-square aspect ratio are discarded before decoding. The in-memory cache uses verified Spotify IDs, with a 12-item and 24 MiB cost limit.
- `SpotifyLibrary` uses the public client ID, browser authorization with PKCE and a Keychain refresh token. Only a matching track ID enables a library mutation.
- `FocusTimerManager` stores a deadline in defaults, reconciles after clock changes and schedules one completion task. The countdown timeline is confined to the visible timer.
- `AgendaManager` requests EventKit access on explicit user action. A separate actor queries today and tomorrow, excluding cancelled and declined events. Closing the tab cancels refreshes and discards results. The app includes the calendar entitlement and the full access usage description.
- `FileShelf` accepts up to 40 local file references. Each batch shares an addition timestamp, preserving Finder order when sorted newest first. Clearing the shelf invalidates outstanding drop callbacks. Quick Look generates thumbnails asynchronously and falls back to native file icons. The preview panel closes on lock or termination.
- `ClipboardHistory` is opt-in. It checks the pasteboard change count while unlocked and retains up to 10 unique entries in memory. It skips marked transient and concealed items and bounds text, image and file batches. Disabling it clears the entries.
- `ClipboardShortcut` registers ⌃⌥V while history is enabled and the Mac is unlocked, independently of notch visibility. With Accessibility permission, `ClipboardCaret` reads the focused input’s bounds or its editable ancestor’s bounds without reading text. For document-sized editors or missing field bounds it can request insertion geometry. `ClipboardPopupController` anchors its nonactivating panel to the input, falling back to the active window or main display when no editor geometry is available. The shelf and popup share selection behavior. After focus returns, `ClipboardPaste` posts a tagged paste shortcut only to the original foreground process. Detected secure fields use copy-only mode. Clipboard changes, lock and disabling history cancel pending delivery.
- `IslandKeyControls` installs a session event tap only while unlocked, trusted and enabled. Keyboard events are requested only for the optional hold gesture. `PasteHold` delays plain ⌘V until release or 350 ms. Quick presses replay the original key down at the tap before the next input. Long presses open history and discard repeats. Clipboard selection bypasses the hold gesture.
- `MediaKeyHandler` consumes supported auxiliary key presses only after Core Audio or DisplayServices accepts a direct update. The native path remains available if a write fails or the island cannot present feedback. In island-only mode, `ManualSystemControlMonitor` still requests level refreshes on native presses but withholds preview generations, even when the filter has no permission to start. Changing modes expires outstanding generations before delayed device reads can display a duplicate. General Settings reports the live filter status separately from the saved preference. The tools header can show the level without replacing the open tool.
- `GrokBotNotificationMonitor` observes new Notification Center banners through Accessibility when enabled and unlocked. Matching app headers emit a generic notification. The dashboard records the time without treating a banner as a completed task.
- `BatteryManager` listens for IOKit power source notifications. A timer serves as a fallback if registration fails.
- `NetworkStatusManager` uses CoreWLAN and the public Network framework. When a connected path is available, a TCP connection to `www.apple.com:443` checks reachability. Disabling Network Status cancels these checks.
- `AgentEventManager` watches the local event log. A dedicated actor reads and decodes batches of up to 64 KiB, deferring incomplete lines and skipping oversized records. `AgentDashboard` keeps up to 64 active and 24 recent sessions in memory and calculates usage since launch from observed lifecycle events.
- When a new Codex session starts within two seconds of a completion, the manager holds its original start until activity confirms it. Repeated starts and elapsed time cannot display the running indicator. A cancellation or clear discards the pending start. A completion or failure records the duration directly in history. Up to 64 pending starts are retained in case a session never sends a terminal event.
- `CodexIndicatorController` observes active sessions, lock state and the saved position. Dragging uses local mouse events. The docked icon stays mounted until mouse-up, when the controller saves a display UUID and a position relative to the available space. A disconnected display falls back to the main screen without overwriting the saved position. Locking, hiding for fullscreen or ending the last session closes the floating panel.
- `DynamicManager` decides which island module should be visible.

Views should consume manager state and send user intents back through manager methods or local view actions.

## Views

Island UI is split by feature:

- `Views/Island/Battery`
- `Views/Island/Music`
- `Views/Island/Logic`
- `Views/Shared`

`ContentView` is the island state machine. Feature views should stay mostly presentational. In the expanded state, `IslandTabContent` transitions between pages while the notch and `IslandToolBar` stay mounted. The shared highlight follows the selected tab during the 240 ms resize. Reduce Motion makes tab changes immediate. Shelf keyboard focus follows selection so an outgoing page cannot intercept paste shortcuts.

Tool panels fit in 360 × 176 points below the camera area. `IslandModeContent` gives Timer and Pomodoro the same 240 ms transition as Files and Clipboard. Each segmented picker stays mounted. Only mode changes trigger the transition, so the countdown can tick and advance through breaks without replaying it.

The Files tab fits up to three complete rows, or two with a status message. Adding or removing files within that tab uses the clipboard picker’s 200 ms row animation. The hosting window stays fixed. Agent updates mark the dashboard tab while a tool is in use, and pending alerts can resume once the tool closes.

While a player is available, agent alerts and music share one island container. `AgentPresentation` remembers whether the playback controls were open before the first alert. Dismissal restores the controls or compact player and changes the click target in the same animation, without changing playback.

The island keeps a dark appearance against its black camera cutout. The floating agent indicator, clipboard popup and app windows follow the system appearance. The popup and its AppKit panel share `ClipboardPopupLayout` so that resizing preserves whole rows. The popup shows up to five rows at a time and scrolls through the rest of the history.

`SettingsWindow` hosts a searchable `NavigationSplitView` with grouped forms under `Views/Settings`. The selection drives the window title, navigation shortcuts and section reset action.

## Distribution Notes

The app uses the private `MediaRemote` framework through `mediaremote-adapter`. Brightness support dynamically resolves `DisplayServicesGetBrightness` and `DisplayServicesSetBrightness` and falls back to native key handling if unavailable. Private APIs can affect signing, notarization, and App Store eligibility.
