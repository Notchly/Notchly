//
//  BatteryManager.swift
//  Notchly
//
//  Created by n0xbyte on 16.03.2026.
//

import Combine
import Foundation
import IOKit.ps
import notify

struct BatterySnapshot: Equatable {
    let level: Int
    let isCharging: Bool

    init?(description: [String: Any]) {
        guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
              description[kIOPSIsPresentKey] as? Bool != false,
              let current = description[kIOPSCurrentCapacityKey] as? Int,
              let maximum = description[kIOPSMaxCapacityKey] as? Int,
              maximum > 0 else { return nil }

        let bounded = min(max(current, 0), maximum)
        level = Int((Double(bounded) * 100 / Double(maximum)).rounded())
        isCharging = description[kIOPSIsChargingKey] as? Bool == true ||
            description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
    }

    static func read() -> BatterySnapshot? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }

        for source in sources {
            if let description = IOPSGetPowerSourceDescription(info, source)?
                .takeUnretainedValue() as? [String: Any],
               let battery = BatterySnapshot(description: description) {
                return battery
            }
        }
        return nil
    }
}

@MainActor
final class BatteryManager: ObservableObject {
    @Published private(set) var battery: BatterySnapshot?
    var batteryLevel: Int { battery?.level ?? 0 }
    var isCharging: Bool { battery?.isCharging ?? false }
    var isBatteryAvailable: Bool { battery != nil }

    private var notificationToken: Int32?
    private var fallbackTimer: Timer?

    init() {
        var token: Int32 = 0
        // IOKit posts this for both charge updates and changes in the active power source.
        let result = notify_register_dispatch(kIOPSNotifyTimeRemaining, &token, .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        if result == NOTIFY_STATUS_OK {
            notificationToken = token
        } else {
            let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            timer.tolerance = 3
            fallbackTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        refresh()
    }

    deinit {
        if let notificationToken { notify_cancel(notificationToken) }
        fallbackTimer?.invalidate()
    }

    private func refresh() {
        let next = BatterySnapshot.read()
        if battery != next { battery = next }
    }
}
