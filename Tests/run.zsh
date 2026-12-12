#!/bin/zsh
set -eu
cd "${0:A:h:h}"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -module-cache-path "$work/cache" -default-isolation MainActor \
  Notchly/Managers/{PlaybackCommand,AgentEventManager,AgentHookInstallState,CodexHookIntegrationManager,SettingsManager}.swift \
  Notchly/Managers/WallpaperSnapshot.swift Notchly/Models/{CodexSessions,LockScreenOverlayState}.swift \
  Notchly/Views/Island/LockScreenArtworkBackdrop.swift Tests/ArtworkBackdropTests.swift \
  Tests/WallpaperSnapshotTests.swift Tests/Regression.swift -o "$work/regression"
"$work/regression"
