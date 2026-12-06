import Darwin
import Foundation

public struct ProcessResourceUsage: Sendable {
    public let cpuPercent: Double
    public let memoryMB: Double

    public static let zero = ProcessResourceUsage(cpuPercent: 0, memoryMB: 0)
}

/// Samples current process CPU% and physical memory footprint via Darwin Mach task APIs.
public final class ProcessMetricsSampler: @unchecked Sendable {
    private var previousCPUTimeSeconds: Double?
    private var previousSampleTime: ContinuousClock.Instant?

    public init() {}

    public func sample() -> ProcessResourceUsage {
        let memMB = readPhysicalMemoryMB()
        let totalCPU = readTotalThreadCPUTimeSeconds()
        let now = ContinuousClock.now

        var cpuPct = 0.0
        if let prevCPU = previousCPUTimeSeconds, let prevTime = previousSampleTime {
            let dur = now - prevTime
            let elapsed = Double(dur.components.seconds) + Double(dur.components.attoseconds) * 1e-18
            if elapsed > 0.05 {
                let deltaCPU = max(0, totalCPU - prevCPU)
                cpuPct = (deltaCPU / elapsed) * 100.0
            }
        }
        previousCPUTimeSeconds = totalCPU
        previousSampleTime = now

        return ProcessResourceUsage(cpuPercent: cpuPct, memoryMB: memMB)
    }

    private func readPhysicalMemoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }

    private func readTotalThreadCPUTimeSeconds() -> Double {
        var threadList: thread_act_array_t?
        var threadCount: mach_msg_type_number_t = 0
        let kr = task_threads(mach_task_self_, &threadList, &threadCount)
        guard kr == KERN_SUCCESS, let threads = threadList else { return 0 }

        defer {
            let size = vm_size_t(Int(threadCount) * MemoryLayout<thread_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: threads), size)
        }

        var totalSeconds = 0.0
        for i in 0..<Int(threadCount) {
            var basicInfo = thread_basic_info_data_t()
            var infoCount = mach_msg_type_number_t(THREAD_INFO_MAX)
            let tkr = withUnsafeMutablePointer(to: &basicInfo) { ptr in
                ptr.withMemoryRebound(to: integer_t.self, capacity: Int(infoCount)) { intPtr in
                    thread_info(threads[i], thread_flavor_t(THREAD_BASIC_INFO), intPtr, &infoCount)
                }
            }
            if tkr == KERN_SUCCESS, (basicInfo.flags & TH_FLAGS_IDLE) == 0 {
                let user = Double(basicInfo.user_time.seconds) + Double(basicInfo.user_time.microseconds) * 1e-6
                let sys = Double(basicInfo.system_time.seconds) + Double(basicInfo.system_time.microseconds) * 1e-6
                totalSeconds += user + sys
            }
        }
        return totalSeconds
    }
}
