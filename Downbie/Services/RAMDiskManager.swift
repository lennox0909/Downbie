import Foundation
import Observation

@MainActor
@Observable
final class RAMDiskManager {
    static let shared = RAMDiskManager()

    let volumeName = "DownbieRAM"
    var isMounted = false
    var isBusy = false
    var totalBytes: Int64 = 0
    var freeBytes: Int64 = 0
    var statusMessage: String?

    var mountPointURL: URL {
        URL(fileURLWithPath: "/Volumes/\(volumeName)", isDirectory: true)
    }

    var systemPhysicalMemoryGB: Int {
        Int(ProcessInfo.processInfo.physicalMemory / (1024 * 1024 * 1024))
    }

    private init() {
        refreshStatus()
    }

    func refreshStatus() {
        let path = mountPointURL.path
        guard FileManager.default.fileExists(atPath: path) else {
            isMounted = false
            totalBytes = 0
            freeBytes = 0
            return
        }

        do {
            let values = try mountPointURL.resourceValues(forKeys: [
                .volumeTotalCapacityKey,
                .volumeAvailableCapacityKey
            ])
            totalBytes = Int64(values.volumeTotalCapacity ?? 0)
            freeBytes = Int64(values.volumeAvailableCapacity ?? 0)
            isMounted = totalBytes > 0
        } catch {
            isMounted = false
            totalBytes = 0
            freeBytes = 0
        }
    }

    /// Returns a writable temp directory inside the RAM Disk when mounted with at least 256 MB free.
    func activeTempDirectoryIfAvailable() -> URL? {
        refreshStatus()
        guard isMounted, freeBytes >= 256 * 1024 * 1024 else { return nil }
        let tempDir = mountPointURL.appendingPathComponent("temp", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            return tempDir
        } catch {
            return nil
        }
    }

    @discardableResult
    func mount(sizeGB: Int) async -> Bool {
        refreshStatus()
        if isMounted {
            statusMessage = "RAM Disk 已掛載（可用 \(formattedBytes(freeBytes))）"
            return true
        }

        let clampedGB = max(1, min(sizeGB, max(1, systemPhysicalMemoryGB / 2)))
        // 1 GB = 2,097,152 sectors (512 bytes each)
        let sectors = clampedGB * 2_097_152

        isBusy = true
        statusMessage = "正在建立 \(clampedGB) GB 記憶體磁碟…"

        let result = await Task.detached(priority: .userInitiated) { [volumeName] () -> (Bool, String) in
            // 1. Allocate RAM block device via hdiutil
            let attach = Self.runCommand("/usr/bin/hdiutil", arguments: ["attach", "-nomount", "ram://\(sectors)"])
            guard attach.exitCode == 0 else {
                return (false, "hdiutil 建立失敗：\(attach.stderr)")
            }
            let devicePath = attach.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            guard devicePath.hasPrefix("/dev/disk") else {
                return (false, "無法取得記憶體磁碟裝置路徑")
            }

            // 2. Format as HFS+ (fast mount, low metadata overhead for temp media chunks)
            let erase = Self.runCommand("/usr/sbin/diskutil", arguments: ["erasevolume", "HFS+", volumeName, devicePath])
            guard erase.exitCode == 0 else {
                _ = Self.runCommand("/usr/bin/hdiutil", arguments: ["detach", devicePath, "-force"])
                return (false, "格式化失敗：\(erase.stderr)")
            }

            return (true, "已掛載 \(clampedGB) GB RAM Disk（/Volumes/\(volumeName)）")
        }.value

        isBusy = false
        refreshStatus()
        statusMessage = result.1
        return result.0 && isMounted
    }

    func unmount() async {
        refreshStatus()
        guard isMounted else {
            statusMessage = "RAM Disk 目前未掛載"
            return
        }

        isBusy = true
        statusMessage = "正在卸載 RAM Disk 並釋放記憶體…"

        let path = mountPointURL.path
        let result = await Task.detached(priority: .userInitiated) { () -> (Bool, String) in
            let eject = Self.runCommand("/usr/sbin/diskutil", arguments: ["eject", path])
            if eject.exitCode == 0 {
                return (true, "已卸載 RAM Disk 並釋放記憶體")
            }
            let force = Self.runCommand("/usr/sbin/diskutil", arguments: ["unmountDisk", "force", path])
            if force.exitCode == 0 {
                return (true, "已強制卸載 RAM Disk")
            }
            return (false, "卸載失敗：\(eject.stderr)")
        }.value

        isBusy = false
        refreshStatus()
        statusMessage = result.1
    }

    /// Synchronous unmount used during applicationWillTerminate so RAM is freed immediately.
    func unmountSync() {
        let path = mountPointURL.path
        guard FileManager.default.fileExists(atPath: path) else { return }
        _ = Self.runCommand("/usr/sbin/diskutil", arguments: ["eject", path])
        isMounted = false
    }

    func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private nonisolated static func runCommand(_ executable: String, arguments: [String]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        do {
            try process.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (
                process.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        } catch {
            return (-1, "", error.localizedDescription)
        }
    }
}
