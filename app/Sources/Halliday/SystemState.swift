import Foundation

// The Mac's own state beside each `[stat]` line (docs/COMFORT.md F3, C1.1).
//
// Why: 13 minutes into a session the GPU began to take two to three times longer for the same
// frames, and nothing in the log said what had changed: Halliday's own work was the same. The
// Mac's heat and power state and Halliday's memory were never read. They are now: in every
// `[stat]` line (`thermal=`, `low-power` when on, `mem=`), and a `[thermal]` line at the moment
// the state changes, so a step in `gpu=` or `lens=` can be set against it.
final class SystemState: @unchecked Sendable {
    static let shared = SystemState()

    private var observers: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: nil) { _ in
            log("[thermal] the Mac's thermal state is now \(SystemState.thermal)")
        })
        observers.append(center.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: nil) { _ in
            log("[thermal] low power mode \(ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : "off")")
        })
        log("[thermal] the Mac's thermal state is \(SystemState.thermal)\(ProcessInfo.processInfo.isLowPowerModeEnabled ? ", low power mode on" : "")")
    }

    static var thermal: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    /// Halliday's memory as Activity Monitor counts it, megabytes (0 when it can't be read).
    static var memoryMB: Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    /// What goes at the end of a `[stat]` line.
    func summary() -> String {
        var s = " thermal=\(Self.thermal)"
        if ProcessInfo.processInfo.isLowPowerModeEnabled { s += " low-power" }
        let memory = Self.memoryMB
        if memory > 0 { s += String(format: " mem=%.0fMB", memory) }
        return s
    }
}
