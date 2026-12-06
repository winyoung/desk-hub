import Cocoa
import SwiftUI
import Foundation

// MARK: - API Models

struct StatusHost: Decodable {
    let computerName: String?
    let chip: String?
    let lanIp: String?
    let port: Int?
}

struct StatusSummary: Decodable {
    let cpuTempC: Double?
    let gpuTempC: Double?
    let cpuPct: Double?
    let memPct: Double?
    let sysW: Double?
    let fan0Rpm: Int?
    let netInBps: Double?
    let netOutBps: Double?
}

struct DeskHubStatus: Decodable {
    let ok: Bool
    let ready: Bool?
    let pid: Int?
    let macmonRunning: Bool?
    let sleeping: Bool?
    let clientActive: Bool?
    let frameActive: Bool?
    let lastClientIp: String?
    let lastClientAgeSec: Int?
    let host: StatusHost?
    let summary: StatusSummary?
}

struct MetricsCpu: Decodable {
    let activePct: Double
    let tempC: Double
    let powerW: Double
    let eFreqMhz: Int
    let pFreqMhz: Int
}

struct MetricsGpu: Decodable {
    let activePct: Double
    let tempC: Double
    let freqMhz: Int
    let powerW: Double
    let memInUseBytes: Double
}

struct MetricsMemory: Decodable {
    let totalBytes: Double
    let usedBytes: Double
    let usedPct: Double
    let pressurePct: Int
    let swapTotalBytes: Double
    let swapUsedBytes: Double
    let swapPct: Double
}

struct MetricsPower: Decodable {
    let sysW: Double
    let chipW: Double
    let cpuW: Double
    let gpuW: Double
    let displayW: Double
    let ramW: Double
    let dcInW: Double
}

struct MetricsFan: Decodable, Identifiable {
    var id: String { name }
    let name: String
    let rpm: Int
    let maxRpm: Int
    let pct: Int
}

struct MetricsNet: Decodable {
    let inBps: Double
    let outBps: Double
}

struct MetricsBattery: Decodable {
    let percent: Int
    let plugged: Bool
    let charging: Bool
}

struct MetricsData: Decodable {
    let uptimeSec: Int
    let cpu: MetricsCpu
    let gpu: MetricsGpu
    let memory: MetricsMemory
    let power: MetricsPower
    let fans: [MetricsFan]
    let network: MetricsNet
    let battery: MetricsBattery
}

struct DiskInfo: Decodable {
    let totalBytes: Double
    let usedBytes: Double
    let freeBytes: Double
    let usedPct: Double
}

struct AppUsageItem: Decodable, Identifiable {
    let id: String
    let pid: Int32?
    let name: String
    let bundlePath: String?
    let memBytes: Double
    let cpuPct: Double
    let procs: Int
}

struct AppsPayload: Decodable {
    let totalApps: Int?
    let totalProcs: Int?
    let topBytes: Double?
    let list: [AppUsageItem]
}

struct FullMetricsResponse: Decodable {
    let ready: Bool
    let host: StatusHost?
    let disk: DiskInfo?
    let apps: AppsPayload?
    let metrics: MetricsData?
}

// MARK: - Helpers

func formatCompactSpeed(_ bps: Double) -> String {
    let v = max(0, bps)
    if v >= 1024 * 1024 * 1024 {
        return String(format: "%.1f G/s", v / (1024 * 1024 * 1024))
    }
    if v >= 1024 * 1024 {
        let mb = v / (1024 * 1024)
        return mb >= 100 ? String(format: "%.0f M/s", mb) : String(format: "%.1f M/s", mb)
    }
    let kb = v / 1024
    if kb >= 100 {
        return String(format: "%.0f K/s", kb)
    }
    return String(format: "%.1f K/s", kb)
}

func formatBytesGB(_ bytes: Double, digits: Int = 1) -> String {
    let gb = max(0, bytes) / (1024 * 1024 * 1024)
    return String(format: "%.\(digits)f GB", gb)
}

func formatAppMem(_ bytes: Double) -> String {
    let gb = max(0, bytes) / (1024 * 1024 * 1024)
    if gb >= 1.0 {
        return String(format: "%.2f GB", gb)
    }
    return String(format: "%.0f MB", max(0, bytes) / (1024 * 1024))
}

func tempSwiftColor(_ c: Double) -> Color {
    if c >= 78 { return Color(red: 0.98, green: 0.44, blue: 0.52) }
    if c >= 60 { return Color(red: 0.96, green: 0.62, blue: 0.04) }
    return Color(red: 0.22, green: 0.74, blue: 0.97)
}

func appBarSwiftColor(_ bytes: Double) -> Color {
    let mb = bytes / (1024 * 1024)
    if mb >= 1500 { return Color(red: 0.98, green: 0.44, blue: 0.52) }
    if mb >= 800 { return Color(red: 0.96, green: 0.62, blue: 0.04) }
    if mb >= 300 { return Color(red: 0.22, green: 0.74, blue: 0.97) }
    return Color(red: 0.51, green: 0.55, blue: 0.97)
}

// MARK: - ViewModel

class DeskHubStore: ObservableObject {
    @Published var serverReachable = false
    @Published var status: DeskHubStatus?
    @Published var full: FullMetricsResponse?
    @Published var showSettings = false
    @Published var copiedToast = false
    @Published var actionFeedback: String?
    @Published var closingPids: Set<Int32> = []

    let projectDir: String = {
        if let envDir = ProcessInfo.processInfo.environment["DESK_HUB_DIR"], !envDir.isEmpty {
            return envDir
        }
        // DeskHubMenu.app lives in <projectDir>/menubar/DeskHubMenu.app
        let bundleURL = Bundle.main.bundleURL
        let candidate = bundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: candidate.appendingPathComponent("server.js").path) {
            return candidate.path
        }
        return FileManager.default.currentDirectoryPath
    }()
    let plistPath = NSHomeDirectory() + "/Library/LaunchAgents/com.deskhub.monitor.plist"
    let serviceLabel = "com.deskhub.monitor"

    private let statusURL = URL(string: "http://127.0.0.1:3456/api/status")!
    private let metricsURL = URL(string: "http://127.0.0.1:3456/api/metrics")!
    private var iconCache: [String: NSImage] = [:]

    var onStatusUpdated: ((Bool, DeskHubStatus?) -> Void)?
    var isPopoverVisible = false
    private var lastReachable = false
    private var lastRawStatus: DeskHubStatus?
    private var statusPollInFlight = false
    private var metricsPollInFlight = false

    func syncPublishedStatusNow() {
        self.serverReachable = lastReachable
        self.status = lastRawStatus
    }

    func iconForApp(_ item: AppUsageItem) -> NSImage {
        let key = item.bundlePath ?? item.id
        if let cached = iconCache[key] {
            return cached
        }
        let img: NSImage
        if let path = item.bundlePath {
            img = NSWorkspace.shared.icon(forFile: path)
        } else {
            img = NSImage(systemSymbolName: "app.fill", accessibilityDescription: nil) ?? NSImage()
        }
        img.size = NSSize(width: 20, height: 20)
        iconCache[key] = img
        return img
    }

    func pollStatus() {
        if statusPollInFlight { return }
        statusPollInFlight = true
        var req = URLRequest(url: statusURL)
        req.timeoutInterval = 1.6
        req.cachePolicy = .reloadIgnoringLocalCacheData

        URLSession.shared.dataTask(with: req) { [weak self] data, response, _ in
            guard let self = self else { return }
            if let data = data,
               let http = response as? HTTPURLResponse,
               http.statusCode == 200,
               let decoded = try? JSONDecoder().decode(DeskHubStatus.self, from: data),
               decoded.ok {
                DispatchQueue.main.async {
                    self.statusPollInFlight = false
                    self.lastReachable = true
                    self.lastRawStatus = decoded
                    // Only trigger SwiftUI re-renders when popover is actually open!
                    if self.isPopoverVisible {
                        self.serverReachable = true
                        self.status = decoded
                    }
                    self.onStatusUpdated?(true, decoded)
                }
            } else {
                DispatchQueue.main.async {
                    self.statusPollInFlight = false
                    self.lastReachable = false
                    self.lastRawStatus = nil
                    if self.isPopoverVisible {
                        self.serverReachable = false
                        self.status = nil
                        self.full = nil
                    }
                    self.onStatusUpdated?(false, nil)
                }
            }
        }.resume()
    }

    func pollFullMetrics() {
        if metricsPollInFlight { return }
        metricsPollInFlight = true
        var req = URLRequest(url: metricsURL)
        req.timeoutInterval = 2.0
        req.cachePolicy = .reloadIgnoringLocalCacheData

        URLSession.shared.dataTask(with: req) { [weak self] data, response, _ in
            guard let self = self else { return }
            if let data = data,
               let http = response as? HTTPURLResponse,
               http.statusCode == 200,
               let decoded = try? JSONDecoder().decode(FullMetricsResponse.self, from: data) {
                DispatchQueue.main.async {
                    self.metricsPollInFlight = false
                    self.serverReachable = true
                    self.full = decoded
                    let currentPids = Set((decoded.apps?.list ?? []).compactMap { $0.pid })
                    self.closingPids = self.closingPids.intersection(currentPids)
                }
            } else {
                DispatchQueue.main.async {
                    self.metricsPollInFlight = false
                }
            }
        }.resume()
    }

    func canCloseApp(_ item: AppUsageItem) -> Bool {
        if item.id == "com.apple.finder" || item.id == "com.deskhub.menubar" {
            return false
        }
        return (item.pid ?? 0) > 0
    }

    func closeApp(_ item: AppUsageItem, force: Bool) {
        guard let pid = item.pid, pid > 0, canCloseApp(item) else { return }
        closingPids.insert(pid)

        if let running = NSRunningApplication(processIdentifier: pid) {
            let ok = force ? running.forceTerminate() : running.terminate()
            showToast(ok ? (force ? "已强制退出 \(item.name)" : "正在关闭 \(item.name)") : "无法关闭 \(item.name)")
        } else {
            showToast("\(item.name) 已不在运行")
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            self.pollFullMetrics()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
            self.closingPids.remove(pid)
        }
    }

    func showToast(_ msg: String) {
        actionFeedback = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if self.actionFeedback == msg {
                self.actionFeedback = nil
            }
        }
    }

    private func frameIpEnvPrefix() -> String {
        if let ip = status?.lastClientIp, !ip.isEmpty, ip != "127.0.0.1" {
            return "FRAME_IP='\(ip)' "
        }
        return ""
    }

    private func runShellAsync(_ command: String, feedback: String? = nil, after: (() -> Void)? = nil) {
        if let fb = feedback { showToast(fb) }
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/zsh")
            proc.arguments = ["-lc", "export PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin; " + command]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            try? proc.run()
            proc.waitUntilExit()
            if let after = after {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    after()
                }
            }
        }
    }

    func copyEndpoint() {
        let ip = status?.host?.lanIp ?? full?.host?.lanIp ?? "127.0.0.1"
        let port = status?.host?.port ?? full?.host?.port ?? 3456
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("http://\(ip):\(port)", forType: .string)
        copiedToast = true
        showToast("已复制地址")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            self.copiedToast = false
        }
    }

    func openDashboardInBrowser() {
        if let url = URL(string: "http://127.0.0.1:3456") {
            NSWorkspace.shared.open(url)
        }
    }

    func openProjectDir() {
        NSWorkspace.shared.open(URL(fileURLWithPath: projectDir))
    }

    func runFrameAction(_ subcmd: String, feedback: String) {
        let env = frameIpEnvPrefix()
        runShellAsync("\(env)'\(projectDir)/scripts/frame-ctl.sh' connect >/dev/null 2>&1; \(env)'\(projectDir)/scripts/frame-ctl.sh' \(subcmd)", feedback: feedback)
    }

    func startService() {
        let uid = getuid()
        runShellAsync("launchctl bootstrap gui/\(uid) '\(plistPath)' 2>/dev/null || launchctl kickstart -k gui/\(uid)/\(serviceLabel)", feedback: "正在启动服务...") {
            self.pollStatus()
            self.pollFullMetrics()
        }
    }

    func stopService() {
        let uid = getuid()
        runShellAsync("launchctl bootout gui/\(uid)/\(serviceLabel) 2>/dev/null || launchctl bootout gui/\(uid) '\(plistPath)'", feedback: "正在停止服务...") {
            self.pollStatus()
        }
    }

    func restartService() {
        let uid = getuid()
        runShellAsync("launchctl kickstart -k gui/\(uid)/\(serviceLabel) 2>/dev/null || launchctl bootstrap gui/\(uid) '\(plistPath)'", feedback: "正在重启服务...") {
            self.pollStatus()
            self.pollFullMetrics()
        }
    }

    func quitApp() {
        NSApp.terminate(nil)
    }
}

// MARK: - SwiftUI Views

struct PopoverRootView: View {
    @ObservedObject var store: DeskHubStore

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.35)

            if store.showSettings {
                SettingsPanelView(store: store)
            } else {
                DashboardPanelView(store: store)
            }

            if let toast = store.actionFeedback {
                Divider().opacity(0.25)
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.accentColor)
                    Text(toast)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }
        }
        .frame(width: 388, height: 572)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 8, height: 8)

            VStack(alignment: .leading, spacing: 1) {
                Text(store.showSettings ? "Desk Hub 设置" : "Desk Hub")
                    .font(.system(size: 13.5, weight: .semibold))
                Text(statusSubtitle)
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            if !store.showSettings {
                Button(action: { store.openDashboardInBrowser() }) {
                    Image(systemName: "safari")
                        .font(.system(size: 13))
                        .frame(width: 26, height: 24)
                }
                .buttonStyle(.borderless)
                .help("在浏览器预览大屏看板")
            }

            Button(action: {
                withAnimation(.easeInOut(duration: 0.15)) {
                    store.showSettings.toggle()
                }
            }) {
                HStack(spacing: 3) {
                    Image(systemName: store.showSettings ? "chevron.left" : "gearshape")
                        .font(.system(size: 12.5, weight: .medium))
                    if store.showSettings {
                        Text("返回")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .padding(.horizontal, store.showSettings ? 6 : 4)
                .frame(height: 24)
            }
            .buttonStyle(.borderless)
            .help(store.showSettings ? "返回实时监控" : "相框控制与服务设置")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var statusDotColor: Color {
        if !store.serverReachable { return .red }
        if store.status?.frameActive == true { return .green }
        return .orange
    }

    private var statusSubtitle: String {
        if !store.serverReachable { return "监控服务已停止" }
        if store.status?.frameActive == true {
            let ip = store.status?.lastClientIp ?? "相框"
            return "相框已连接 · \(ip)"
        }
        return "仅 Mac 本机监控中"
    }
}

struct DashboardPanelView: View {
    @ObservedObject var store: DeskHubStore

    var body: some View {
        if !store.serverReachable {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "bolt.slash.circle")
                    .font(.system(size: 36))
                    .foregroundColor(.secondary)
                Text("Desk Hub 服务未运行")
                    .font(.system(size: 14, weight: .semibold))
                Button("立即启动监控服务") {
                    store.startService()
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let m = store.full?.metrics {
            VStack(spacing: 10) {
                // 2x2 Hardware Grid
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        cpuCard(m.cpu)
                        gpuCard(m.gpu)
                    }
                    HStack(spacing: 8) {
                        memCard(m.memory)
                        thermalPowerCard(power: m.power, fans: m.fans)
                    }
                }

                // Compact Network + Disk Strip
                netDiskStrip(net: m.network, disk: store.full?.disk, battery: m.battery, dcInW: m.power.dcInW)

                // App Memory Leaderboard
                appListSection(apps: store.full?.apps)
            }
            .padding(12)
        } else {
            VStack(spacing: 8) {
                Spacer()
                ProgressView()
                    .controlSize(.small)
                Text("正在同步硬件数据...")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func cpuCard(_ cpu: MetricsCpu) -> some View {
        let tColor = tempSwiftColor(cpu.tempC)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("CPU")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text(String(format: "%.1f°C", cpu.tempC))
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .foregroundColor(tColor)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: "%.0f%%", cpu.activePct))
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                Spacer()
                Text(String(format: "%.1fW", cpu.powerW))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
            }

            miniProgressBar(pct: cpu.activePct, color: tColor)

            Text(String(format: "E %.2f / P %.2f GHz", Double(cpu.eFreqMhz) / 1000.0, Double(cpu.pFreqMhz) / 1000.0))
                .font(.system(size: 10).monospacedDigit())
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func gpuCard(_ gpu: MetricsGpu) -> some View {
        let tColor = tempSwiftColor(gpu.tempC)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("GPU")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text(String(format: "%.1f°C", gpu.tempC))
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .foregroundColor(tColor)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: "%.0f%%", gpu.activePct))
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                Spacer()
                Text(String(format: "%.1fW", gpu.powerW))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
            }

            miniProgressBar(pct: gpu.activePct, color: tColor)

            Text("\(gpu.freqMhz) MHz · 显存 \(formatBytesGB(gpu.memInUseBytes, digits: 1))")
                .font(.system(size: 10).monospacedDigit())
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func memCard(_ mem: MetricsMemory) -> some View {
        let mColor: Color = mem.pressurePct >= 75 ? Color(red: 0.98, green: 0.44, blue: 0.52)
            : (mem.pressurePct >= 55 ? Color(red: 0.96, green: 0.62, blue: 0.04) : Color(red: 0.65, green: 0.55, blue: 0.98))
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("内存")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text("压力 \(mem.pressurePct)%")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundColor(mColor)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: "%.0f%%", mem.usedPct))
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                Spacer()
                Text(String(format: "%.1f/%.0fG", mem.usedBytes / 1073741824.0, mem.totalBytes / 1073741824.0))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
            }

            miniProgressBar(pct: mem.usedPct, color: mColor)

            Text(String(format: "Swap %.1f / %.0f GB", mem.swapUsedBytes / 1073741824.0, mem.swapTotalBytes / 1073741824.0))
                .font(.system(size: 10).monospacedDigit())
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func thermalPowerCard(power: MetricsPower, fans: [MetricsFan]) -> some View {
        let fanText: String = {
            if fans.isEmpty { return "无风扇" }
            let rpms = fans.map { "\($0.rpm)" }.joined(separator: " / ")
            let maxRpm = fans.map { $0.rpm }.max() ?? 0
            return maxRpm == 0 ? "风扇静音 (0 RPM)" : "风扇 \(rpms) RPM"
        }()

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("散热 · 功耗")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text(String(format: "芯片 %.1fW", power.chipW))
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundColor(.secondary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(String(format: "%.1fW", power.sysW))
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .foregroundColor(Color(red: 0.96, green: 0.62, blue: 0.04))
                Spacer()
                Text("整机")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }

            HStack(spacing: 6) {
                Text(String(format: "屏 %.1fW", power.displayW))
                Text("·")
                Text(String(format: "存 %.1fW", power.ramW))
            }
            .font(.system(size: 10).monospacedDigit())
            .foregroundColor(.secondary)

            Text(fanText)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundColor((fans.map { $0.rpm }.max() ?? 0) > 0 ? Color(red: 0.22, green: 0.74, blue: 0.97) : .secondary)
                .lineLimit(1)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    private func netDiskStrip(net: MetricsNet, disk: DiskInfo?, battery: MetricsBattery, dcInW: Double) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                Text("↑ \(formatCompactSpeed(net.outBps))")
                    .foregroundColor(Color(red: 0.51, green: 0.55, blue: 0.97))
                Text("↓ \(formatCompactSpeed(net.inBps))")
                    .foregroundColor(Color(red: 0.20, green: 0.83, blue: 0.60))
            }
            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())

            Spacer()

            if let d = disk, d.totalBytes > 0 {
                Text("磁盘余 \(formatBytesGB(d.freeBytes, digits: 0)) (\(String(format: "%.0f%%", d.usedPct)))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(cardBackground)
    }

    private func appListSection(apps: AppsPayload?) -> some View {
        let list = apps?.list ?? []
        let maxBytes = max(1.0, list.first?.memBytes ?? 1.0)

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("运行中应用 (\(list.count))")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text("点 × 退出 · ⌥+× 强退")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary.opacity(0.8))
            }
            .padding(.horizontal, 2)

            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 2) {
                    ForEach(list) { item in
                        AppUsageRowView(
                            item: item,
                            icon: store.iconForApp(item),
                            ratio: min(1.0, max(0.04, item.memBytes / maxBytes)),
                            canClose: store.canCloseApp(item),
                            isClosing: item.pid.map { store.closingPids.contains($0) } ?? false,
                            onClose: { force in
                                store.closeApp(item, force: force)
                            }
                        )
                    }
                }
                .padding(.vertical, 4)
                .padding(.trailing, 10)
            }
            .frame(maxHeight: .infinity)
            .background(cardBackground)
        }
    }

    private func miniProgressBar(pct: Double, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.primary.opacity(0.09))
                RoundedRectangle(cornerRadius: 3)
                    .fill(color)
                    .frame(width: max(3, geo.size.width * CGFloat(min(100, max(0, pct)) / 100.0)))
            }
        }
        .frame(height: 5)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(0.055))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.7)
            )
    }
}

struct AppUsageRowView: View {
    let item: AppUsageItem
    let icon: NSImage
    let ratio: Double
    let canClose: Bool
    let isClosing: Bool
    let onClose: (Bool) -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 18, height: 18)
                .cornerRadius(4)

            Text(item.name)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: 102, alignment: .leading)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(Color.primary.opacity(0.08))
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(appBarSwiftColor(item.memBytes))
                        .frame(width: max(3, geo.size.width * CGFloat(ratio)))
                }
                .frame(height: 5)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .frame(height: 18)

            Text(formatAppMem(item.memBytes))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .frame(width: 58, alignment: .trailing)

            Text(String(format: "%.0f%%", item.cpuPct))
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundColor(item.cpuPct >= 20 ? Color(red: 0.96, green: 0.62, blue: 0.04) : .secondary)
                .frame(width: 30, alignment: .trailing)

            if canClose {
                Button(action: {
                    let force = NSEvent.modifierFlags.contains(.option)
                    onClose(force)
                }) {
                    if isClosing {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(hovering ? Color(red: 0.98, green: 0.36, blue: 0.42) : .secondary.opacity(0.45))
                            .frame(width: 16, height: 16)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(isClosing)
                .help("退出 \(item.name)（按住 Option 强制退出）")
            } else {
                Spacer().frame(width: 16)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(hovering ? Color.primary.opacity(0.07) : Color.clear)
        )
        .onHover { over in
            hovering = over
        }
    }
}

struct SettingsPanelView: View {
    @ObservedObject var store: DeskHubStore

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                // Section 1: Photo Frame Control
                sectionHeader("相框控制")
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        actionBtn("刷新画面", icon: "arrow.clockwise") {
                            store.runFrameAction("reload", feedback: "正在刷新相框画面...")
                        }
                        actionBtn("亮屏", icon: "sun.max") {
                            store.runFrameAction("screen-on", feedback: "已发送亮屏指令")
                        }
                        actionBtn("息屏", icon: "moon") {
                            store.runFrameAction("screen-off", feedback: "已发送息屏指令")
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text("屏幕亮度")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        HStack(spacing: 6) {
                            brightBtn("夜间", val: 50)
                            brightBtn("柔和", val: 110)
                            brightBtn("标准", val: 170)
                            brightBtn("高亮", val: 235)
                        }
                    }

                    HStack(spacing: 8) {
                        actionBtn("监控看板模式", icon: "display") {
                            store.runFrameAction("kiosk", feedback: "正在切换至监控看板...")
                        }
                        actionBtn("原厂 Uhale 相框", icon: "photo.on.rectangle") {
                            store.runFrameAction("uhale", feedback: "正在切回原厂相框...")
                        }
                    }
                }
                .padding(10)
                .background(sectionCard)

                // Section 2: Local Service Management
                sectionHeader("本机监控服务")
                VStack(spacing: 8) {
                    HStack {
                        let ip = store.status?.host?.lanIp ?? "127.0.0.1"
                        let port = store.status?.host?.port ?? 3456
                        Text("http://\(ip):\(port)")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button(store.copiedToast ? "已复制 ✓" : "复制") {
                            store.copyEndpoint()
                        }
                        .controlSize(.small)
                    }

                    HStack(spacing: 8) {
                        actionBtn("启动", icon: "play.fill", disabled: store.serverReachable) {
                            store.startService()
                        }
                        actionBtn("停止", icon: "stop.fill", disabled: !store.serverReachable) {
                            store.stopService()
                        }
                        actionBtn("重启", icon: "arrow.triangle.2.circlepath", disabled: !store.serverReachable) {
                            store.restartService()
                        }
                    }

                    HStack(spacing: 8) {
                        actionBtn("浏览器打开看板", icon: "safari") {
                            store.openDashboardInBrowser()
                        }
                        actionBtn("打开项目目录", icon: "folder") {
                            store.openProjectDir()
                        }
                    }
                }
                .padding(10)
                .background(sectionCard)

                // Section 3: Quit
                Button(action: { store.quitApp() }) {
                    HStack {
                        Image(systemName: "power")
                        Text("退出状态栏图标")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color(red: 0.98, green: 0.40, blue: 0.45))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .background(sectionCard)
            }
            .padding(12)
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(.secondary)
            .padding(.leading, 2)
    }

    private func actionBtn(_ title: String, icon: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, 6)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color.primary.opacity(disabled ? 0.03 : 0.07))
            )
            .opacity(disabled ? 0.45 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func brightBtn(_ label: String, val: Int) -> some View {
        Button(action: {
            store.runFrameAction("brightness \(val)", feedback: "已调节相框亮度至 \(val)")
        }) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.primary.opacity(0.07))
                )
        }
        .buttonStyle(.plain)
    }

    private var sectionCard: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(0.055))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 0.7)
            )
    }
}

// MARK: - AppDelegate & StatusBar + Popover Host

class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var store = DeskHubStore()
    private var statusTimer: Timer?
    private var detailTimer: Timer?
    private var outsideClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let btn = statusItem.button {
            btn.action = #selector(togglePopover(_:))
            btn.target = self
        }

        popover = NSPopover()
        popover.contentSize = NSSize(width: 388, height: 572)
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: PopoverRootView(store: store))

        store.onStatusUpdated = { [weak self] reachable, st in
            self?.updateStatusBarVisual(reachable: reachable, st: st)
        }

        renderMenuBarWidget(leftTop: "--°C", leftBottom: "HUB", rightTop: "↑ 0.0 K/s", rightBottom: "↓ 0.0 K/s", dimmed: true)
        store.pollStatus()

        statusTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.store.pollStatus()
        }
        RunLoop.main.add(statusTimer!, forMode: .common)
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        if popover.isShown {
            closePopover()
        } else {
            openPopover()
        }
    }

    private func openPopover() {
        guard let button = statusItem.button else { return }
        store.isPopoverVisible = true
        store.syncPublishedStatusNow()
        store.showSettings = false
        store.pollFullMetrics()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)

        startDetailPolling()
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.closePopover()
        }
    }

    private func closePopover() {
        store.isPopoverVisible = false
        popover.performClose(nil)
        stopDetailPolling()
        if let mon = outsideClickMonitor {
            NSEvent.removeMonitor(mon)
            outsideClickMonitor = nil
        }
    }

    func popoverDidClose(_ notification: Notification) {
        store.isPopoverVisible = false
        stopDetailPolling()
        if let mon = outsideClickMonitor {
            NSEvent.removeMonitor(mon)
            outsideClickMonitor = nil
        }
    }

    private func startDetailPolling() {
        stopDetailPolling()
        detailTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.store.pollFullMetrics()
        }
        RunLoop.main.add(detailTimer!, forMode: .common)
    }

    private func stopDetailPolling() {
        detailTimer?.invalidate()
        detailTimer = nil
    }

    private func updateStatusBarVisual(reachable: Bool, st: DeskHubStatus?) {
        guard reachable, let st = st else {
            renderMenuBarWidget(leftTop: "OFF", leftBottom: "HUB", rightTop: "↑ --", rightBottom: "↓ --", dimmed: true)
            return
        }

        let frameOnline = (st.frameActive ?? false)
        let clientOnline = (st.clientActive ?? false)
        let sleeping = (st.sleeping ?? false)
        let macmonOn = (st.macmonRunning ?? false)

        if let s = st.summary, let cpuT = s.cpuTempC {
            let tempStr = String(format: "%.0f°C", cpuT)
            let upStr = formatCompactSpeed(s.netOutBps ?? 0)
            let downStr = formatCompactSpeed(s.netInBps ?? 0)

            if frameOnline {
                renderMenuBarWidget(leftTop: tempStr, leftBottom: "HUB", rightTop: "↑ \(upStr)", rightBottom: "↓ \(downStr)", dimmed: false)
            } else if clientOnline {
                renderMenuBarWidget(leftTop: tempStr, leftBottom: "WEB", rightTop: "↑ \(upStr)", rightBottom: "↓ \(downStr)", dimmed: false)
            } else if sleeping || !macmonOn {
                renderMenuBarWidget(leftTop: tempStr, leftBottom: "IDLE", rightTop: "↑ 0.0 K/s", rightBottom: "↓ 0.0 K/s", dimmed: true)
            } else {
                renderMenuBarWidget(leftTop: tempStr, leftBottom: "MAC", rightTop: "↑ \(upStr)", rightBottom: "↓ \(downStr)", dimmed: false)
            }
        } else {
            renderMenuBarWidget(leftTop: "--°C", leftBottom: sleeping ? "IDLE" : "HUB", rightTop: "↑ 0.0 K/s", rightBottom: "↓ 0.0 K/s", dimmed: sleeping)
        }
    }

    private var lastBarKey = ""

    private func renderMenuBarWidget(
        leftTop: String,
        leftBottom: String,
        rightTop: String,
        rightBottom: String,
        dimmed: Bool
    ) {
        let barKey = "\(leftTop)|\(leftBottom)|\(rightTop)|\(rightBottom)|\(dimmed)"
        if barKey == lastBarKey { return }
        lastBarKey = barKey
        guard let button = statusItem.button else { return }

        let height: CGFloat = 22.0
        let alpha: CGFloat = dimmed ? 0.55 : 1.0
        let primaryColor = NSColor.black.withAlphaComponent(alpha)
        let secondaryColor = NSColor.black.withAlphaComponent(dimmed ? 0.45 : 0.82)
        let dividerColor = NSColor.black.withAlphaComponent(dimmed ? 0.35 : 0.72)

        let leftTopFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        let leftBotFont = NSFont.systemFont(ofSize: 7.2, weight: .bold)
        let rightFont = NSFont.monospacedDigitSystemFont(ofSize: 8.8, weight: .semibold)

        let centerPara = NSMutableParagraphStyle()
        centerPara.alignment = .center

        let leftPara = NSMutableParagraphStyle()
        leftPara.alignment = .left

        let rightPara = NSMutableParagraphStyle()
        rightPara.alignment = .right

        let leftTopAttrs: [NSAttributedString.Key: Any] = [
            .font: leftTopFont,
            .foregroundColor: primaryColor,
            .paragraphStyle: centerPara
        ]
        let leftBotAttrs: [NSAttributedString.Key: Any] = [
            .font: leftBotFont,
            .foregroundColor: secondaryColor,
            .paragraphStyle: centerPara
        ]
        let arrowAttrs: [NSAttributedString.Key: Any] = [
            .font: rightFont,
            .foregroundColor: secondaryColor,
            .paragraphStyle: leftPara
        ]
        let speedAttrs: [NSAttributedString.Key: Any] = [
            .font: rightFont,
            .foregroundColor: primaryColor,
            .paragraphStyle: rightPara
        ]

        let leftWidth: CGFloat = ceil(("99°C" as NSString).size(withAttributes: leftTopAttrs).width) + 1.0
        let dividerGap: CGFloat = 3.5
        let arrowWidth: CGFloat = ceil(("↑" as NSString).size(withAttributes: arrowAttrs).width) + 2.0
        let speedWidth: CGFloat = ceil(("99.9 M/s" as NSString).size(withAttributes: speedAttrs).width) + 1.0
        let totalWidth: CGFloat = leftWidth + dividerGap * 2 + 1.0 + arrowWidth + speedWidth

        func splitArrow(_ text: String) -> (String, String) {
            if text.hasPrefix("↑ ") { return ("↑", String(text.dropFirst(2))) }
            if text.hasPrefix("↓ ") { return ("↓", String(text.dropFirst(2))) }
            return ("", text)
        }
        let (upArrow, upVal) = splitArrow(rightTop)
        let (dnArrow, dnVal) = splitArrow(rightBottom)

        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: true) { _ in
            (leftTop as NSString).draw(in: NSRect(x: 0, y: 1.0, width: leftWidth, height: 13.0), withAttributes: leftTopAttrs)
            (leftBottom as NSString).draw(in: NSRect(x: 0, y: 12.8, width: leftWidth, height: 9.0), withAttributes: leftBotAttrs)

            let divX = leftWidth + dividerGap
            dividerColor.setFill()
            NSRect(x: divX, y: 3.5, width: 1.0, height: height - 7.0).fill()

            let rightX = divX + 1.0 + dividerGap
            let valX = rightX + arrowWidth
            (upArrow as NSString).draw(in: NSRect(x: rightX, y: 1.5, width: arrowWidth, height: 10.0), withAttributes: arrowAttrs)
            (upVal as NSString).draw(in: NSRect(x: valX, y: 1.5, width: speedWidth, height: 10.0), withAttributes: speedAttrs)

            (dnArrow as NSString).draw(in: NSRect(x: rightX, y: 11.2, width: arrowWidth, height: 10.0), withAttributes: arrowAttrs)
            (dnVal as NSString).draw(in: NSRect(x: valX, y: 11.2, width: speedWidth, height: 10.0), withAttributes: speedAttrs)
            return true
        }

        image.isTemplate = true
        button.title = ""
        button.image = image
        button.imagePosition = .imageOnly
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
