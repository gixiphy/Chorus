import ChorusCore
import Darwin
import Foundation
import SystemConfiguration

struct SystemNetworkReader: Sendable {
    /// Classified physical interface counters, or nil on enumeration failure.
    /// Empty allowlist falls back to `en*` names that are not virtual.
    func read() -> [NetworkInterfaceCounters]? {
        guard let rows = Self.readIFList2() else { return nil }
        let allowlist = Self.physicalInterfaceAllowlist() ?? []
        return Self.selectInterfaces(rows: rows, allowlist: Set(allowlist))
    }

    /// Pure classification seam for tests.
    static func selectInterfaces(
        rows: [NetworkInterfaceCounters],
        allowlist: Set<String>
    ) -> [NetworkInterfaceCounters] {
        let matched = rows.filter { allowlist.contains($0.name) }
        if !matched.isEmpty { return matched }
        return rows.filter { row in
            row.name.hasPrefix("en") && !isExcludedVirtualName(row.name)
        }
    }

    /// Primary IPv4 interface BSD name from SCDynamicStore, if available.
    static func primaryInterfaceName() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "ChorusNetwork" as CFString, nil, nil),
              let value = SCDynamicStoreCopyValue(
                store,
                "State:/Network/Global/IPv4" as CFString
              ) as? [String: Any],
              let name = value["PrimaryInterface"] as? String,
              !name.isEmpty
        else {
            return nil
        }
        return name
    }

    /// Active non-loopback address on `interfaceName` (IPv4 preferred, else IPv6).
    static func localAddress(on interfaceName: String?) -> String? {
        selectLocalAddress(entries: localAddresses(), primaryInterface: interfaceName)
    }

    /// Pure selection seam: prefer IPv4 on the named interface, then IPv6, then any.
    static func selectLocalAddress(
        entries: [(interface: String, address: String, isIPv4: Bool)],
        primaryInterface: String?
    ) -> String? {
        let active = entries.filter { entry in
            !isExcludedVirtualName(entry.interface) && entry.interface != "lo0"
        }
        if let primaryInterface {
            let onPrimary = active.filter { $0.interface == primaryInterface }
            if let v4 = onPrimary.first(where: \.isIPv4) { return v4.address }
            if let v6 = onPrimary.first(where: { !$0.isIPv4 }) { return v6.address }
        }
        if let v4 = active.first(where: \.isIPv4) { return v4.address }
        return active.first?.address
    }

    private static func localAddresses() -> [(interface: String, address: String, isIPv4: Bool)] {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else { return [] }
        defer { freeifaddrs(ifaddrPtr) }

        var result: [(interface: String, address: String, isIPv4: Bool)] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let iface = cursor {
            defer { cursor = iface.pointee.ifa_next }
            let flags = Int32(iface.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_RUNNING) != 0 else { continue }
            guard let addr = iface.pointee.ifa_addr else { continue }
            let name = String(cString: iface.pointee.ifa_name)
            guard !isExcludedVirtualName(name) else { continue }

            let family = Int32(addr.pointee.sa_family)
            if family == AF_INET {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let ok = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if ok == 0 {
                    let text = String(cString: hostname)
                    if !text.isEmpty { result.append((name, text, true)) }
                }
            } else if family == AF_INET6 {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let ok = getnameinfo(
                    addr,
                    socklen_t(MemoryLayout<sockaddr_in6>.size),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if ok == 0 {
                    // Keep scope id suffix when present (plan: IPv6 may keep scope).
                    let text = String(cString: hostname)
                    if !text.isEmpty { result.append((name, text, false)) }
                }
            }
        }
        return result
    }

    /// Whether the BSD interface is Ethernet (default-route wired).
    /// Personal hotspot is out of scope — never treated as Ethernet here.
    static func isEthernetInterface(_ bsdName: String) -> Bool {
        guard let copy = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return false }
        let ethernet = kSCNetworkInterfaceTypeEthernet as String
        for iface in copy {
            guard let bsd = SCNetworkInterfaceGetBSDName(iface) as String?, bsd == bsdName else {
                continue
            }
            return (SCNetworkInterfaceGetInterfaceType(iface) as String?) == ethernet
        }
        return false
    }

    // MARK: - Classification (testable)

    static func isExcludedVirtualName(_ name: String) -> Bool {
        let lower = name.lowercased()
        if lower == "lo0" || lower.hasPrefix("lo") { return true }
        for prefix in [
            "utun", "bridge", "awdl", "llw", "ap", "gif", "stf", "p2p", "ipsec", "vmnet",
            "anri", "anpi", "nan",
        ] {
            if lower.hasPrefix(prefix) { return true }
        }
        return false
    }

    static func physicalInterfaceAllowlist() -> Set<String>? {
        guard let copy = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return nil }
        var names = Set<String>()
        let ethernet = kSCNetworkInterfaceTypeEthernet as String
        let wifi = kSCNetworkInterfaceTypeIEEE80211 as String
        for iface in copy {
            guard let bsd = SCNetworkInterfaceGetBSDName(iface) as String? else { continue }
            guard !isExcludedVirtualName(bsd) else { continue }
            let type = SCNetworkInterfaceGetInterfaceType(iface) as String?
            if type == ethernet || type == wifi {
                names.insert(bsd)
            }
        }
        return names
    }

    // MARK: - Routing table

    static func readIFList2() -> [NetworkInterfaceCounters]? {
        var length: size_t = 0
        var mib: [Int32] = [CTL_NET, AF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        guard sysctl(&mib, u_int(mib.count), nil, &length, nil, 0) == 0 else { return nil }

        for _ in 0..<2 {
            var buffer = [UInt8](repeating: 0, count: max(Int(length) + 1024, 1024))
            var actual = buffer.count
            let status = buffer.withUnsafeMutableBytes { raw -> Int32 in
                sysctl(&mib, u_int(mib.count), raw.baseAddress, &actual, nil, 0)
            }
            if status == 0 {
                return parseIFList2(Data(buffer.prefix(actual)))
            }
            if errno == ENOMEM {
                length = size_t(actual * 2)
                continue
            }
            return nil
        }
        return nil
    }

    /// Pure parser seam for truncated / wrong-length fixtures.
    ///
    /// `NET_RT_IFLIST2` mixes `RTM_IFINFO2` with shorter `RTM_NEWADDR` /
    /// `RTM_NEWMADDR2` records. Only the common 4-byte prefix is required to
    /// advance; non-IFINFO2 types are skipped without failing the whole dump.
    static func parseIFList2(_ data: Data) -> [NetworkInterfaceCounters]? {
        if data.isEmpty { return [] }

        let prefixSize = 4 // msglen: u_short, version: u_char, type: u_char
        let ifm2Size = MemoryLayout<if_msghdr2>.size
        var result: [NetworkInterfaceCounters] = []
        var offset = 0

        while offset + prefixSize <= data.count {
            let messageLength = data.withUnsafeBytes { raw -> Int in
                Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
            }
            let messageType = data.withUnsafeBytes { raw -> Int in
                Int(raw.loadUnaligned(fromByteOffset: offset + 3, as: UInt8.self))
            }
            guard messageLength >= prefixSize, offset + messageLength <= data.count else {
                return nil
            }

            if messageType == RTM_IFINFO2 {
                guard messageLength >= ifm2Size else { return nil }
                if let row = parseIFInfo2(data, offset: offset) {
                    result.append(row)
                }
            }
            offset += messageLength
        }
        // Trailing incomplete prefix bytes mean a truncated dump.
        if offset != data.count { return nil }
        return result
    }

    private static func parseIFInfo2(_ data: Data, offset: Int) -> NetworkInterfaceCounters? {
        data.withUnsafeBytes { raw -> NetworkInterfaceCounters? in
            guard let base = raw.baseAddress else { return nil }
            let ifm = base.advanced(by: offset).assumingMemoryBound(to: if_msghdr2.self)
            let sdl = UnsafeRawPointer(ifm).advanced(by: MemoryLayout<if_msghdr2>.size)
                .assumingMemoryBound(to: sockaddr_dl.self)
            let nameLen = Int(sdl.pointee.sdl_nlen)
            guard nameLen > 0, nameLen < Int(IFNAMSIZ) else { return nil }

            var chars = [CChar](repeating: 0, count: Int(IFNAMSIZ))
            withUnsafeBytes(of: sdl.pointee.sdl_data) { bytes in
                for i in 0..<nameLen {
                    chars[i] = CChar(bitPattern: bytes[i])
                }
            }
            let name = String(cString: chars)
            return NetworkInterfaceCounters(
                index: UInt32(ifm.pointee.ifm_index),
                name: name,
                received: ifm.pointee.ifm_data.ifi_ibytes,
                sent: ifm.pointee.ifm_data.ifi_obytes
            )
        }
    }
}
