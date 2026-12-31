#!/bin/zsh
set -eu
cd "${0:A:h:h}"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -module-cache-path "$work/cache" -default-isolation MainActor \
  Notchly/Models/WhatsNewRelease.swift Notchly/Views/WhatsNew/WhatsNewView.swift \
  Notchly/Windows/{MenuBarWindowController,WhatsNewWindow}.swift \
  Notchly/Managers/{PlaybackCommand,SpotifyArtwork,AgentEventManager,AgentHookInstallState,SettingsManager}.swift \
  Notchly/Managers/{Codex,Claude,Cursor}HookIntegrationManager.swift \
  Notchly/Managers/{BatteryManager,NetworkStatusManager,ManualSystemControlMonitor,WallpaperSnapshot,TemporaryWallpaper}.swift \
  Notchly/Managers/GrokBotNotificationMonitor.swift Notchly/Helpers/isScreenLocked.swift \
  Notchly/Models/{AgentPresentation,CodexSessions,CodexIndicatorPosition,IslandStatus,LockScreenOverlayState,TrackArtworkState}.swift \
  Notchly/Helpers/NSImage+AverageColor.swift Notchly/Views/Island/LockScreenArtworkBackdrop.swift \
  Notchly/Views/Island/{IslandContainerView,IslandBackgroundView,IslandMaskView,IslandToolBar,TimerPanel}.swift \
  Notchly/Managers/{FocusTimerManager,AgendaManager,AgentSessionHook,FileShelf,ClipboardHistory}.swift \
  Notchly/Models/{FocusTimer,AgendaItem,AgentDashboard,SpotifyLibraryAPI,IslandLayout,TrackSwipe}.swift \
  Notchly/Helpers/DisplayPlacement.swift \
  Notchly/App/CodexIndicatorController.swift Notchly/Views/Island/Agent/CodexRunningView.swift \
  Notchly/Views/Shared/{IslandControlButtonStyle,ShelfMotion}.swift \
  Notchly/Views/Island/{FileShelfPanel,FileShelfIslandPanel,ShelfFilePreview,ClipboardEntryLabel}.swift \
  Notchly/Views/Island/{ClipboardHistoryList,ClipboardPopupView}.swift \
  Notchly/App/{ClipboardPopupController,IslandKeyControls}.swift Notchly/Helpers/{ClipboardCaret,ClipboardPaste,ClipboardPrivacy}.swift \
  Notchly/Translator/{TranslationTypes,TranslationManager,ModelStore,ModelDownload,TranslationServiceProvider,TranslationLifecycle}.swift \
  Notchly/Views/Island/Translator/{TranslationEditor,TranslatorPanel}.swift Notchly/App/TranslationPanelController.swift \
  Notchly/Translator/TranslationSelection.swift Notchly/App/{AutomaticTranslationController,SelectionTranslationPopup}.swift \
  Tests/*.swift -o "$work/regression"
"$work/regression"
