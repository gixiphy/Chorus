import Darwin
import Foundation
import IOKit

struct SystemMonitorMachineInfo: Sendable {
    let model: String?
    let chip: String?
    let macOSVersion: String?
}

enum SystemMonitorMachineInfoReader {
    static let local = read(
        sysctl: sysctlString,
        productName: registryProductName,
        version: ProcessInfo.processInfo.operatingSystemVersion
    )

    static func read(
        sysctl: (String) -> String?, productName: () -> String?, version: OperatingSystemVersion
    ) -> SystemMonitorMachineInfo {
        let identifier = sysctl("hw.model")
        let displayModel = productName().flatMap { name in
            // Firmware without a marketing name may expose another hardware identifier.
            name.contains(" ") ? name : nil
        }
        let versionText = version.majorVersion > 0
            ? "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
            : nil
        return SystemMonitorMachineInfo(
            model: displayModel ?? identifier,
            chip: sysctl("machdep.cpu.brand_string"),
            macOSVersion: versionText
        )
    }

    private static func sysctlString(_ key: String) -> String? {
        var size = 0
        guard sysctlbyname(key, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var bytes = Data(count: size)
        let status = bytes.withUnsafeMutableBytes { buffer in
            sysctlbyname(key, buffer.baseAddress, &size, nil, 0)
        }
        guard status == 0 else { return nil }
        return decodeCString(bytes)
    }

    private static func registryProductName() -> String? {
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard product != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(product) }
        let value = IORegistryEntryCreateCFProperty(product, "product-name" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue()
        if let bytes = value as? Data { return decodeCString(bytes) }
        return value as? String
    }

    private static func decodeCString(_ bytes: Data) -> String? {
        let string = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return string.isEmpty ? nil : string
    }
}
