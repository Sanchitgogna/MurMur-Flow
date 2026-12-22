import Foundation
import IOKit
import MurMurCore

/// Reads this Mac's own description of itself. Nothing is looked up online.
public enum HardwareProbe {
    public static func read() -> HardwareProfile {
        // Set to 1 on Apple silicon even when the app is running under Rosetta.
        let isAppleSilicon = integer("hw.optional.arm64") == 1
        return HardwareProfile(
            modelName: modelName(),
            chip: string("machdep.cpu.brand_string") ?? (isAppleSilicon ? "Apple silicon" : "Intel"),
            isAppleSilicon: isAppleSilicon,
            memoryBytes: ProcessInfo.processInfo.physicalMemory,
            performanceCores: integer("hw.perflevel0.physicalcpu") ?? integer("hw.physicalcpu") ?? 2,
            gpuCores: gpuCores(),
            freeDiskBytes: freeDiskBytes(),
            systemVersion: systemVersion())
    }

    private static func modelName() -> String {
        // Apple silicon Macs carry their full marketing name in the device tree.
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        if product != 0 {
            defer { IOObjectRelease(product) }
            let value = IORegistryEntryCreateCFProperty(product, "product-name" as CFString, kCFAllocatorDefault, 0)
            if let data = value?.takeRetainedValue() as? Data,
                let name = String(data: data.prefix { $0 != 0 }, encoding: .utf8), !name.isEmpty
            {
                return name
            }
        }
        // Intel Macs report "MacBookPro16,1".
        let identifier = string("hw.model") ?? ""
        let families = [
            "MacBookAir": "MacBook Air", "MacBookPro": "MacBook Pro", "MacBook": "MacBook", "iMacPro": "iMac Pro",
            "iMac": "iMac", "Macmini": "Mac mini", "MacPro": "Mac Pro",
        ]
        let match = families.keys.filter(identifier.hasPrefix).max { $0.count < $1.count }
        return match.flatMap { families[$0] } ?? "Mac"
    }

    private static func gpuCores() -> Int {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
        guard service != 0 else { return 0 }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)
        return (value?.takeRetainedValue() as? NSNumber)?.intValue ?? 0
    }

    private static func freeDiskBytes() -> Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ])
        // The "important usage" figure counts space macOS would clear, but some volumes report 0 for it.
        if let important = values?.volumeAvailableCapacityForImportantUsage, important > 0 { return important }
        return Int64(values?.volumeAvailableCapacity ?? 0)
    }

    private static func systemVersion() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion)"
    }

    private static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
    }

    private static func integer(_ name: String) -> Int? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        // Some of these are 32-bit; the unused half of `value` stays zero.
        return Int(value)
    }
}
