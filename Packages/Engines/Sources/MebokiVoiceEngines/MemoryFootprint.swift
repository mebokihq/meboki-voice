import Darwin

/// This process's memory as Activity Monitor counts it (physical footprint), for the benchmark and logs.
public enum MemoryFootprint {
    public struct Reading: Sendable { public let currentMB: Double; public let peakMB: Double }

    public static func read() -> Reading? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let mb = { (v: UInt64) in Double(v) / 1_048_576 }
        return Reading(currentMB: mb(info.phys_footprint), peakMB: mb(UInt64(info.ledger_phys_footprint_peak)))
    }
}
