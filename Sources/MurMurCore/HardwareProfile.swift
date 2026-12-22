import Foundation

/// What the recommendation needs to know about a Mac. Filled in by `HardwareProbe` on a real one.
public struct HardwareProfile: Equatable, Sendable {
    /// "MacBook Air (13-inch, M2, 2022)"
    public var modelName: String
    /// "Apple M2" or "Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz"
    public var chip: String
    public var isAppleSilicon: Bool
    public var memoryBytes: UInt64
    public var performanceCores: Int
    public var gpuCores: Int
    public var freeDiskBytes: Int64
    public var systemVersion: String

    public init(
        modelName: String, chip: String, isAppleSilicon: Bool, memoryBytes: UInt64,
        performanceCores: Int, gpuCores: Int, freeDiskBytes: Int64, systemVersion: String
    ) {
        self.modelName = modelName
        self.chip = chip
        self.isAppleSilicon = isAppleSilicon
        self.memoryBytes = memoryBytes
        self.performanceCores = performanceCores
        self.gpuCores = gpuCores
        self.freeDiskBytes = freeDiskBytes
        self.systemVersion = systemVersion
    }

    public var memoryGB: Int { Int((Double(memoryBytes) / 1_073_741_824).rounded()) }

    /// "MacBook Air" without the size, chip and year Apple puts in brackets.
    public var family: String {
        let name = modelName.prefix { $0 != "(" }.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Mac" : name
    }

    /// "M2" or "Core i7".
    public var shortChip: String {
        if isAppleSilicon {
            return chip.replacingOccurrences(of: "Apple ", with: "")
        }
        let plain = chip.replacingOccurrences(of: "(R)", with: "").replacingOccurrences(of: "(TM)", with: "")
        for family in ["Core i3", "Core i5", "Core i7", "Core i9", "Xeon"] where plain.contains(family) {
            return family
        }
        return "Intel"
    }

    /// Pro, Max and Ultra chips have the graphics cores to run the largest model at speaking speed.
    public var isHighEnd: Bool { isAppleSilicon && gpuCores >= 14 && memoryGB >= 16 }

    /// "MacBook Air, M2, 16 GB"
    public var summary: String { "\(family), \(shortChip), \(memoryGB) GB" }
}
