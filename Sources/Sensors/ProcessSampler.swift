import Foundation
import Darwin

/// 单次进程采样快照
struct ProcessSample: Identifiable, Hashable {
    let id: pid_t
    let name: String
    let displayName: String
    let path: String?

    var cpuNanos: UInt64 = 0          // 累计 CPU 时间（已换算成纳秒）
    var diskWriteBytes: UInt64 = 0
    var wakeups: UInt64 = 0
    var memoryBytes: UInt64 = 0

    // 与上次采样的差分量，采样后填充
    var cpuPercent: Double = 0        // 当前占用（100 = 1 核满载）
    var wakeupRate: Double = 0        // 每秒唤醒次数
    var diskWriteRate: Double = 0     // 每秒写入字节

    static func == (l: ProcessSample, r: ProcessSample) -> Bool { l.id == r.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

/// 通过 Darwin 私有符号读取全进程信息。
/// 所有符号用 dlsym 动态解析，符号缺失时降级而不是崩溃。
final class ProcessSampler {

    // MARK: - 私有符号

    private typealias ListAllPidsFn = @convention(c) (UnsafeMutablePointer<pid_t>?, Int32) -> Int32
    private typealias ProcNameFn = @convention(c) (Int32, UnsafeMutablePointer<CChar>?, UInt32) -> Int32
    private typealias ProcPidPathFn = @convention(c) (Int32, UnsafeMutablePointer<CChar>?, UInt32) -> Int32
    private typealias ProcPidRusageFn = @convention(c) (Int32, Int32, UnsafeMutableRawPointer?) -> Int32

    private let listAllPids: ListAllPidsFn?
    private let procName: ProcNameFn?
    private let procPidPath: ProcPidPathFn?
    private let procPidRusage: ProcPidRusageFn?

    /// 能力探测结果，UI 上要如实展示
    private(set) var canEnumerate = false
    private(set) var canReadOthers = false
    private(set) var probeMessage = "未探测"

    // MARK: - rusage_info_v4 布局（公开 SDK 未导出，按内核定义自行声明）

    private struct RusageV4 {
        // 对应内核的 ri_uuid[16]，用两个 UInt64 表示可保证 8 字节对齐
        var uuid0: UInt64 = 0
        var uuid1: UInt64 = 0
        var ri_user_time: UInt64 = 0
        var ri_system_time: UInt64 = 0
        var ri_pkg_idle_wkups: UInt64 = 0
        var ri_interrupt_wkups: UInt64 = 0
        var ri_pageins: UInt64 = 0
        var ri_wired_size: UInt64 = 0
        var ri_resident_size: UInt64 = 0
        var ri_phys_footprint: UInt64 = 0
        var ri_proc_start_abstime: UInt64 = 0
        var ri_proc_exit_abstime: UInt64 = 0
        var ri_child_user_time: UInt64 = 0
        var ri_child_system_time: UInt64 = 0
        var ri_child_pkg_idle_wkups: UInt64 = 0
        var ri_child_interrupt_wkups: UInt64 = 0
        var ri_child_pageins: UInt64 = 0
        var ri_child_elapsed_abstime: UInt64 = 0
        var ri_diskio_bytesread: UInt64 = 0
        var ri_diskio_byteswritten: UInt64 = 0
    }

    private let RUSAGE_FLAVOR_V4: Int32 = 4

    // MARK: - mach 时间基准

    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64

    init() {
        let handle = dlopen(nil, RTLD_NOW)

        func bind<T>(_ name: String, _ type: T.Type) -> T? {
            guard let sym = dlsym(handle, name) else { return nil }
            return unsafeBitCast(sym, to: T.self)
        }

        listAllPids = bind("proc_listallpids", ListAllPidsFn.self)
        procName = bind("proc_name", ProcNameFn.self)
        procPidPath = bind("proc_pidpath", ProcPidPathFn.self)
        procPidRusage = bind("proc_pid_rusage", ProcPidRusageFn.self)

        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        timebaseNumer = UInt64(tb.numer)
        timebaseDenom = UInt64(tb.denom)
    }

    private func toNanos(_ ticks: UInt64) -> UInt64 {
        ticks &* timebaseNumer / timebaseDenom
    }

    // MARK: - 能力探测

    /// 第一版启动时跑一次，结果直接展示给用户
    func probe() {
        guard let listAllPids else {
            probeMessage = "proc_listallpids 不可用"
            return
        }

        // 固定分配足够大的缓冲区，避免依赖「传 nil 探测数量」的实现差异
        let capacity = 8192
        var pids = [pid_t](repeating: 0, count: capacity)
        let got = listAllPids(&pids, Int32(capacity * MemoryLayout<pid_t>.size))
        canEnumerate = got > 0
        let n = min(Int(max(got, 0)), capacity)

        var othersReadable = 0
        var othersTotal = 0
        let selfPid = getpid()

        for i in 0..<min(n, pids.count) {
            let pid = pids[i]
            guard pid > 0, pid != selfPid else { continue }
            othersTotal += 1
            var info = RusageV4()
            let ret: Int32 = withUnsafeMutablePointer(to: &info) { raw in
                guard let fn = procPidRusage else { return -1 }
                return fn(pid, self.RUSAGE_FLAVOR_V4, UnsafeMutableRawPointer(raw))
            }
            if ret == 0 {
                othersReadable += 1
            }
        }

        canReadOthers = othersReadable > 0
        probeMessage = "枚举 \(n) 个进程；可读他人 \(othersReadable)/\(othersTotal)"
    }

    // MARK: - 采样

    /// 返回当前时刻的全进程快照（未做差分）
    func snapshot() -> [ProcessSample] {
        guard let listAllPids else { return [] }

        let capacity = 8192
        var pids = [pid_t](repeating: 0, count: capacity)
        let got = listAllPids(&pids, Int32(capacity * MemoryLayout<pid_t>.size))
        guard got > 0 else { return [] }
        let n = min(Int(got), capacity)

        var result: [ProcessSample] = []
        result.reserveCapacity(n)

        for i in 0..<min(n, pids.count) {
            let pid = pids[i]
            guard pid > 0 else { continue }

            var nameBuf = [CChar](repeating: 0, count: 256)
            let nameLen = procName?(pid, &nameBuf, UInt32(nameBuf.count)) ?? 0
            guard nameLen > 0 else { continue }
            let name = String(cString: nameBuf)

            var pathBuf = [CChar](repeating: 0, count: 1024)
            var path: String? = nil
            if let procPidPath, procPidPath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 {
                path = String(cString: pathBuf)
            }

            var info = RusageV4()
            let ret: Int32 = withUnsafeMutablePointer(to: &info) { raw in
                guard let fn = procPidRusage else { return -1 }
                return fn(pid, self.RUSAGE_FLAVOR_V4, UnsafeMutableRawPointer(raw))
            }
            guard ret == 0 else {
                // 读不到就跳过，不显示假数据
                continue
            }

            var sample = ProcessSample(id: pid, name: name,
                                       displayName: Self.friendlyName(name: name, path: path),
                                       path: path)
            sample.cpuNanos = toNanos(info.ri_user_time &+ info.ri_system_time)
            sample.diskWriteBytes = info.ri_diskio_byteswritten
            sample.wakeups = info.ri_interrupt_wkups &+ info.ri_pkg_idle_wkups
            sample.memoryBytes = info.ri_phys_footprint

            result.append(sample)
        }

        return result
    }

    // MARK: - 名称美化

    /// 从可执行路径里抽出对用户有意义的 App 名
    static func friendlyName(name: String, path: String?) -> String {
        guard let path else { return name }

        // /private/var/containers/Bundle/Application/<UUID>/WeChat.app/WeChat
        if let appRange = path.range(of: ".app/") {
            let prefix = path[..<appRange.lowerBound]
            if let slash = prefix.lastIndex(of: "/") {
                let bundleName = String(prefix[prefix.index(after: slash)...])
                return bundleName
            }
        }
        return name
    }
}
