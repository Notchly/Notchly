import Foundation
import IOKit.ps

func testBatterySnapshots() {
    var battery: [String: Any] = [
        kIOPSTypeKey: kIOPSInternalBatteryType,
        kIOPSCurrentCapacityKey: 29,
        kIOPSMaxCapacityKey: 100,
        kIOPSIsChargingKey: false,
        kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue
    ]
    let initial = BatterySnapshot(description: battery)
    precondition(initial?.level == 29 && initial?.isCharging == false)
    battery[kIOPSPowerSourceStateKey] = kIOPSACPowerValue
    battery[kIOPSCurrentCapacityKey] = 105
    let pluggedIn = BatterySnapshot(description: battery)
    precondition(pluggedIn?.level == 100 && pluggedIn?.isCharging == true)
    battery[kIOPSCurrentCapacityKey] = -1
    precondition(BatterySnapshot(description: battery)?.level == 0)
    battery[kIOPSMaxCapacityKey] = 0
    precondition(BatterySnapshot(description: battery) == nil)
    battery[kIOPSMaxCapacityKey] = 100
    battery[kIOPSIsPresentKey] = false
    precondition(BatterySnapshot(description: battery) == nil)
    battery[kIOPSIsPresentKey] = true
    battery[kIOPSTypeKey] = kIOPSUPSType
    precondition(BatterySnapshot(description: battery) == nil)
    print("Battery capacity, AC power and missing battery checks passed.")
}

func testNetworkTransitions() {
    let wifi = NetworkConnectionState.connected(networkName: "Wi-Fi", isPersonalHotspot: false, hasInternet: true)
    let offline = NetworkConnectionState.connected(networkName: nil, isPersonalHotspot: false, hasInternet: false)
    let hotspot = NetworkConnectionState.connected(networkName: nil, isPersonalHotspot: true, hasInternet: true)
    let offlineHotspot = NetworkConnectionState.connected(networkName: nil, isPersonalHotspot: true, hasInternet: false)
    for state in [wifi, offline, hotspot, .disconnected, .wifiOff] {
        precondition(state.event(after: .unknown) == nil)
        precondition(state.event(after: state) == nil)
    }
    precondition(wifi.event(after: .disconnected)?.kind == .wifiConnected)
    precondition(hotspot.event(after: wifi)?.kind == .personalHotspot)
    precondition(wifi.event(after: hotspot)?.kind == .wifiConnected)
    precondition(offline.event(after: wifi)?.kind == .noInternet)
    precondition(offlineHotspot.event(after: offline) == nil)
    precondition(wifi.event(after: offline)?.kind == .internetRestored)
    precondition(NetworkConnectionState.disconnected.event(after: wifi)?.kind == .disconnected)
    precondition(NetworkConnectionState.wifiOff.event(after: wifi)?.kind == .wifiOff)
    precondition(NetworkConnectionState.wifiOff.healthCheckInterval == nil)
    precondition(NetworkConnectionState.disconnected.healthCheckInterval == nil)
    precondition(offline.healthCheckInterval == .seconds(20) && wifi.healthCheckInterval == .seconds(60))
    print("Network transitions and health check intervals passed.")
}

@MainActor
func testSettingsBounds() {
    // Override defaults in memory for this process only.
    let defaults = UserDefaults.standard
    let original = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
    defer { defaults.setVolatileDomain(original, forName: UserDefaults.argumentDomain) }
    defaults.setVolatileDomain([
        "islandWidth": Double.nan,
        "displayPosition": -1.5,
        "pinnedDisplayID": "example-screen",
        "musicPreviewDuration": Double.infinity,
        "focusAnimationDuration": -0.5,
        "brightnessLineWidth": 1000.0,
        "soundLineWidth": 0.0,
        "codexCompletedAlertDuration": 3.5,
        "lowBatteryThreshold": 102
    ], forName: UserDefaults.argumentDomain)
    let settings = SettingsManager()
    precondition(settings.islandWidth == 318 && settings.musicPreviewDuration == 2)
    precondition(settings.focusAnimationDuration == 0.8 && settings.brightnessLineWidth == 40)
    precondition(settings.soundLineWidth == 20 && settings.codexCompletedAlertDuration == 3.5)
    precondition(settings.lowBatteryThreshold == 50)
    precondition(settings.displayPosition == -1 && settings.pinnedDisplayID == "example-screen")
    print("Non-finite and out-of-range settings checks passed.")
}
