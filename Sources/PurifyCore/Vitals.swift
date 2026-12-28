import AppKit
import Darwin
import IOKit
import IOKit.ps

/// What the Mac is doing right now. Reading only, and never leaves the app.
public struct Vitals: Sendable {
    public enum Pressure: Int, Sendable { case normal = 1, high = 2, critical = 4 }
    public var pressure: Pressure = .normal
    public var memoryTotal: Int64 = 0, memoryUsed: Int64 = 0, compressed: Int64 = 0, swap: Int64 = 0
    public var cpu: Double = 0
    public var uptime: TimeInterval = 0
    public var hot = false
    public var down: Double = 0, up: Double = 0
    public var battery: Battery?
    public struct Battery: Sendable { public var percent: Int, charging: Bool, plugged: Bool, cycles: Int?, health: Int? }
}

/// One app with everything it runs, or a single program.
public struct Busy: Identifiable, Sendable {
    public var id: String { path }
    public let name: String, path: String, bundle: String?
    public var pids: [Int32], memory: Int64, cpu: Double
    public init(name: String, path: String, bundle: String?, pids: [Int32], memory: Int64, cpu: Double) { self.name = name; self.path = path; self.bundle = bundle; self.pids = pids; self.memory = memory; self.cpu = cpu }
}

public enum Processes {
    public static func paths() -> [(pid: Int32, path: String)] {
        var pids = [Int32](repeating: 0, count: 8192)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * 4)))
        var buf = [CChar](repeating: 0, count: 4096)
        return pids.prefix(max(0, n)).compactMap { p in p > 0 && proc_pidpath(p, &buf, 4096) > 0 ? (p, String(cString: buf)) : nil }
    }
    /// The app or tool a program belongs to, in words people know.
    public static func owner(_ path: String) -> (name: String, path: String, bundle: String?) {
        if let r = path.range(of: ".app/") {
            let app = String(path[..<r.lowerBound]) + ".app"
            return (((app as NSString).lastPathComponent as NSString).deletingPathExtension, app, app)
        }
        if path.contains("/claude/versions/") { return ("Claude Code", path, nil) }
        if path.contains("/WebKit.framework/") { return ("Web pages in Safari and other apps", "/System/Library/Frameworks/WebKit.framework", nil) }
        return ((path as NSString).lastPathComponent, path, nil)
    }
    /// Command line tools that are running, by the names used in `RunningApps`.
    static func tools(_ all: [String]) -> Set<String> {
        Set(all.map { owner($0).name.lowercased() }.compactMap { ["claude code": "Claude Code", "codex": "Codex", "ollama": "Ollama", "opencode": "opencode", "lm studio": "LM Studio", "antigravity": "Antigravity"][$0] })
    }
}

public final class Meter {
    private var ticks: (busy: Double, all: Double)?, net: (Date, UInt64, UInt64)?, last: [Int32: UInt64] = [:], at: UInt64 = 0
    public init() {}

    public static func ownMemory() -> Int64 {
        var r = rusage_info_v4()
        return withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } } == 0 ? Int64(r.ri_phys_footprint) : 0
    }
    private func int(_ name: String) -> Int64 { var v: Int64 = 0, n = 8; return sysctlbyname(name, &v, &n, nil, 0) == 0 ? (n == 4 ? v & 0xFFFF_FFFF : v) : 0 }

    public func read() -> Vitals {
        var v = Vitals()
        v.pressure = .init(rawValue: Int(int("kern.memorystatus_vm_pressure_level"))) ?? .normal
        v.memoryTotal = int("hw.memsize")
        var vm = vm_statistics64(), c = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / 4)
        let ok = withUnsafeMutablePointer(to: &vm) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(c)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &c) } }
        if ok == KERN_SUCCESS {
            let page = Int64(getpagesize()), apps = Int64(vm.internal_page_count) - Int64(vm.purgeable_count)
            v.compressed = Int64(vm.compressor_page_count) * page
            v.memoryUsed = (max(0, apps) + Int64(vm.wire_count)) * page + v.compressed
        }
        var sw = xsw_usage(), n = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &sw, &n, nil, 0) == 0 { v.swap = Int64(sw.xsu_used) }
        var load = host_cpu_load_info(), lc = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / 4)
        if withUnsafeMutablePointer(to: &load, { $0.withMemoryRebound(to: integer_t.self, capacity: Int(lc)) { host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &lc) } }) == KERN_SUCCESS {
            let t = load.cpu_ticks, busy = Double(t.0) + Double(t.1) + Double(t.3), all = busy + Double(t.2)
            if let p = ticks, all > p.all { v.cpu = max(0, min(1, (busy - p.busy) / (all - p.all))) }
            ticks = (busy, all)
        }
        var boot = timeval(), bn = MemoryLayout<timeval>.size
        if sysctlbyname("kern.boottime", &boot, &bn, nil, 0) == 0 { v.uptime = Date().timeIntervalSince1970 - TimeInterval(boot.tv_sec) }
        v.hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        let (i, o) = Self.traffic(), now = Date()
        if let p = net, now.timeIntervalSince(p.0) > 0.2 { let s = now.timeIntervalSince(p.0); v.down = i >= p.1 ? Double(i - p.1) / s : 0; v.up = o >= p.2 ? Double(o - p.2) / s : 0 }
        net = (now, i, o)
        v.battery = Self.battery()
        return v
    }

    /// Bytes counted by the network ports since the Mac started. No addresses or contents are read.
    private static func traffic() -> (UInt64, UInt64) {
        var first: UnsafeMutablePointer<ifaddrs>?, i: UInt64 = 0, o: UInt64 = 0
        guard getifaddrs(&first) == 0 else { return (0, 0) }
        defer { freeifaddrs(first) }
        var p = first
        while let a = p?.pointee {
            if a.ifa_addr?.pointee.sa_family == UInt8(AF_LINK), String(cString: a.ifa_name).hasPrefix("en"), let d = a.ifa_data?.assumingMemoryBound(to: if_data.self).pointee { i += UInt64(d.ifi_ibytes); o += UInt64(d.ifi_obytes) }
            p = a.ifa_next
        }
        return (i, o)
    }

    private static func battery() -> Vitals.Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(info, s)?.takeUnretainedValue() as? [String: Any], d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType, let now = d[kIOPSCurrentCapacityKey] as? Int else { continue }
            var b = Vitals.Battery(percent: now, charging: d[kIOPSIsChargingKey] as? Bool ?? false, plugged: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue, cycles: nil, health: nil)
            let e = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if e != 0 {
                func get(_ k: String) -> Any? { IORegistryEntryCreateCFProperty(e, k as CFString, nil, 0)?.takeRetainedValue() }
                let inner = get("BatteryData") as? [String: Any]   // newer Macs keep the capacities in here
                func num(_ k: String) -> Int? { get(k) as? Int ?? inner?[k] as? Int }
                b.cycles = num("CycleCount")
                if let design = num("DesignCapacity"), design > 0, let full = num("NominalChargeCapacity") ?? num("AppleRawMaxCapacity") { b.health = min(100, Int((Double(full) / Double(design) * 100).rounded())) }
                IOObjectRelease(e)
            }
            return b
        }
        return nil
    }

    /// Your own programs, added up per app. macOS does not let an app measure programs run by the system.
    public func busiest() -> [Busy] {
        var tb = mach_timebase_info(); mach_timebase_info(&tb)
        let now = mach_absolute_time(), gap = at == 0 ? 0 : Double(now - at)
        var out: [String: Busy] = [:], seen: [Int32: UInt64] = [:]
        for (pid, path) in Processes.paths() {
            var r = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &r) { $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) } }
            guard ok == 0 else { continue }
            let time = r.ri_user_time + r.ri_system_time, o = Processes.owner(path)
            seen[pid] = time
            let cpu = gap > 0 ? last[pid].map { time >= $0 ? Double(time - $0) / gap : 0 } ?? 0 : 0
            var b = out[o.path] ?? Busy(name: o.name, path: o.path, bundle: o.bundle, pids: [], memory: 0, cpu: 0)
            b.pids.append(pid); b.memory += Int64(r.ri_phys_footprint); b.cpu += cpu
            out[o.path] = b
        }
        last = seen; at = now
        return out.values.sorted { $0.memory > $1.memory }
    }
}
