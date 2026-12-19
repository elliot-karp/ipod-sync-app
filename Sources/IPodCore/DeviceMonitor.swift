//
//  DeviceMonitor.swift
//  IPodCore
//
//  Adapted from iPod Pro Max (MIT License, Copyright (c) 2026 Stephen Robles).
//  Watches mounted /Volumes/* iPods and optional simulated folder iPods, and creates
//  simulated 4th Gen Monochrome (M9268 / iPod Q21) folder structures for testing and UI development.
//

import Foundation
import AppKit
import Combine
import DiskArbitration

/// Background DiskArbitration guardian that:
/// 1. Vetoes macOS `AMPDeviceDiscoveryAgent` from silently auto-ejecting/unmounting an iPod when "Enable disk use" is off.
/// 2. Auto-mounts unmounted iPod data partitions (`diskXs2` FAT32 / `diskXs3` HFS+) into `/Volumes` while the app is open.
final class IPodDiskArbitrationGuard: @unchecked Sendable {
    private var session: DASession?
    private let queue = DispatchQueue(label: "com.elliot.ipodsync.diskarb")
    private let lock = NSLock()
    private var _allowEjectCount: Int = 0
    var onVolumeMounted: (@Sendable () -> Void)?

    var isAllowingEject: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _allowEjectCount > 0
    }

    private func pushAllowEject() {
        lock.lock()
        _allowEjectCount += 1
        lock.unlock()
    }

    private func popAllowEject() {
        lock.lock()
        _allowEjectCount = max(0, _allowEjectCount - 1)
        lock.unlock()
    }

    func withEjectAllowed<T>(_ body: () async throws -> T) async rethrows -> T {
        pushAllowEject()
        defer { popAllowEject() }
        return try await body()
    }

    func start() {
        guard session == nil, let daSession = DASessionCreate(kCFAllocatorDefault) else { return }
        self.session = daSession
        DASessionSetDispatchQueue(daSession, queue)

        let context = Unmanaged.passUnretained(self).toOpaque()

        // 1. Veto unsolicited background auto-ejects of Apple iPod disks by AMPDeviceDiscoveryAgent
        DARegisterDiskEjectApprovalCallback(daSession, nil, { disk, ctx -> Unmanaged<DADissenter>? in
            guard let ctx else { return nil }
            let guardObj = Unmanaged<IPodDiskArbitrationGuard>.fromOpaque(ctx).takeUnretainedValue()
            guard !guardObj.isAllowingEject, IPodDiskArbitrationGuard.isAppleIPodDisk(disk) else { return nil }
            let dissenter = DADissenterCreate(kCFAllocatorDefault, DAReturn(kDAReturnBusy), "In use by iPod Sync" as CFString)
            return Unmanaged.passRetained(dissenter)
        }, context)

        DARegisterDiskUnmountApprovalCallback(daSession, nil, { disk, ctx -> Unmanaged<DADissenter>? in
            guard let ctx else { return nil }
            let guardObj = Unmanaged<IPodDiskArbitrationGuard>.fromOpaque(ctx).takeUnretainedValue()
            guard !guardObj.isAllowingEject, IPodDiskArbitrationGuard.isAppleIPodDisk(disk) else { return nil }
            let dissenter = DADissenterCreate(kCFAllocatorDefault, DAReturn(kDAReturnBusy), "In use by iPod Sync" as CFString)
            return Unmanaged.passRetained(dissenter)
        }, context)

        // 2. Auto-mount mountable iPod data partitions when AMPDeviceDiscoveryAgent sets autodiskmount = 0
        DARegisterDiskAppearedCallback(daSession, nil, { disk, ctx in
            guard let ctx else { return }
            let guardObj = Unmanaged<IPodDiskArbitrationGuard>.fromOpaque(ctx).takeUnretainedValue()
            guard IPodDiskArbitrationGuard.shouldAutoMountIPodPartition(disk) else { return }
            guard let bsdName = DADiskGetBSDName(disk).map({ String(cString: $0) }) else { return }

            // Retry mounting after brief delay in case AMPDeviceDiscoveryAgent briefly claims and releases the partition
            for delay in [0.4, 2.0, 5.0] {
                guardObj.queue.asyncAfter(deadline: .now() + delay) { [weak guardObj] in
                    guard let guardObj, !guardObj.isAllowingEject, let s = guardObj.session else { return }
                    guard let freshDisk = DADiskCreateFromBSDName(kCFAllocatorDefault, s, bsdName),
                          IPodDiskArbitrationGuard.shouldAutoMountIPodPartition(freshDisk) else { return }
                    let cbCtx = Unmanaged.passUnretained(guardObj).toOpaque()
                    DADiskMount(freshDisk, nil, DADiskMountOptions(kDADiskMountOptionDefault), { _, dissenter, innerCtx in
                        if dissenter == nil, let innerCtx {
                            let g = Unmanaged<IPodDiskArbitrationGuard>.fromOpaque(innerCtx).takeUnretainedValue()
                            g.onVolumeMounted?()
                        }
                    }, cbCtx)
                }
            }
        }, context)
    }

    func stop() {
        if let s = session {
            DASessionSetDispatchQueue(s, nil)
            session = nil
        }
    }

    private static func isAppleIPodDisk(_ disk: DADisk) -> Bool {
        guard let desc = DADiskCopyDescription(disk) as? [String: Any] else { return false }
        let model = (desc[kDADiskDescriptionDeviceModelKey as String] as? String ?? "").lowercased()
        let vendor = (desc[kDADiskDescriptionDeviceVendorKey as String] as? String ?? "").lowercased()
        if model.contains("ipod") { return true }
        if vendor.contains("apple") && model.contains("ipod") { return true }
        if let volURL = desc[kDADiskDescriptionVolumePathKey as String] as? URL {
            if FileManager.default.fileExists(atPath: volURL.appendingPathComponent("iPod_Control").path) {
                return true
            }
        }
        return false
    }

    private static func shouldAutoMountIPodPartition(_ disk: DADisk) -> Bool {
        guard isAppleIPodDisk(disk),
              let desc = DADiskCopyDescription(disk) as? [String: Any] else { return false }
        let isWhole = (desc[kDADiskDescriptionMediaWholeKey as String] as? Bool) ?? false
        let isMountable = (desc[kDADiskDescriptionVolumeMountableKey as String] as? Bool) ?? false
        let volPath = desc[kDADiskDescriptionVolumePathKey as String] as? URL
        let volKind = (desc[kDADiskDescriptionVolumeKindKey as String] as? String ?? "").lowercased()
        // Never mount the raw Apple_MDFW firmware partition; only mountable filesystem partitions (hfs / msdos / exfat)
        guard !isWhole && isMountable && volPath == nil else { return false }
        return volKind.isEmpty || volKind == "hfs" || volKind == "msdos" || volKind == "ntfs" || volKind == "exfat"
    }
}

@MainActor
public final class DeviceMonitor: ObservableObject {
    @Published public private(set) var devices: [IPodDevice] = []
    @Published public var activeDevice: IPodDevice?

    /// Optional single simulated folder URL for live UI development / CLI testing.
    @Published public var simulatedFolderURL: URL? {
        didSet {
            if oldValue != simulatedFolderURL {
                rescanSynchronously()
            }
        }
    }

    private var observers: [NSObjectProtocol] = []
    private var scanTask: Task<Void, Never>?
    private var scanGeneration = 0
    private let diskArbGuard = IPodDiskArbitrationGuard()

    public init(simulatedFolderURL: URL? = nil, startObservingWorkspace: Bool = true) {
        self.simulatedFolderURL = simulatedFolderURL?.standardizedFileURL
        if startObservingWorkspace {
            diskArbGuard.onVolumeMounted = { [weak self] in
                Task { @MainActor [weak self] in self?.rescan() }
            }
            diskArbGuard.start()
            let nc = NSWorkspace.shared.notificationCenter
            observers.append(nc.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.rescan() }
            })
            observers.append(nc.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.rescan() }
            })
            observers.append(nc.addObserver(forName: NSWorkspace.didRenameVolumeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.rescan() }
            })
        }
        rescanSynchronously()
    }

    deinit {
        diskArbGuard.stop()
        let nc = NSWorkspace.shared.notificationCenter
        for obs in observers {
            nc.removeObserver(obs)
        }
        scanTask?.cancel()
    }

    /// Synchronously scans mounted volumes + `simulatedFolderURL` and updates `devices` and `activeDevice`.
    public func rescanSynchronously() {
        scanTask?.cancel()
        scanGeneration += 1
        let found = Self.scanVolumes(simulatedFolderURL: simulatedFolderURL)
        updatePublishedDevices(found)
    }

    /// Asynchronously scans volumes on a background task so network/wedged volumes never block the main thread.
    public func rescan() {
        scanGeneration += 1
        let generation = scanGeneration
        let simURL = simulatedFolderURL
        scanTask?.cancel()
        scanTask = Task.detached(priority: .userInitiated) { [weak self] in
            let found = Self.scanVolumes(simulatedFolderURL: simURL)
            guard let self else { return }
            await self.applyScan(found, generation: generation)
        }
    }

    private func applyScan(_ found: [IPodDevice], generation: Int) {
        guard generation == scanGeneration else { return }
        updatePublishedDevices(found)
    }

    private func updatePublishedDevices(_ found: [IPodDevice]) {
        if found != devices {
            devices = found
        }
        if let current = activeDevice, let refreshed = found.first(where: { $0.id == current.id || $0.mountPoint == current.mountPoint }) {
            if refreshed != activeDevice {
                activeDevice = refreshed
            }
        } else {
            activeDevice = found.first
        }
    }

    public func selectDevice(_ device: IPodDevice?) {
        activeDevice = device
    }

    /// Scans all mounted real iPods under `/Volumes` (plus `simulatedFolderURL` if provided).
    nonisolated public static func scanVolumes(simulatedFolderURL: URL? = nil) -> [IPodDevice] {
        var found: [IPodDevice] = []
        var seenPaths = Set<String>()

        let keys: [URLResourceKey] = [
            .volumeNameKey,
            .volumeIsRemovableKey,
            .volumeIsEjectableKey,
            .volumeIsInternalKey,
            .volumeIsLocalKey,
            .volumeIsRootFileSystemKey
        ]
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        for v in volumes {
            let std = v.standardizedFileURL
            guard let values = try? std.resourceValues(forKeys: Set(keys)) else { continue }
            if values.volumeIsLocal == false { continue }
            if values.volumeIsRootFileSystem == true { continue }
            let ejectable = (values.volumeIsRemovable ?? false) || (values.volumeIsEjectable ?? false)
            if !ejectable && (values.volumeIsInternal ?? true) && !std.path.hasPrefix("/Volumes/") { continue }
            if let dev = IPodDevice.detect(volume: std, simulated: false) {
                found.append(dev)
                seenPaths.insert(std.path)
            }
        }

        if let sim = simulatedFolderURL?.standardizedFileURL, !seenPaths.contains(sim.path) {
            if let dev = IPodDevice.detect(volume: sim, simulated: true) {
                found.append(dev)
            }
        }
        return found
    }

    /// Creates a brand-new, freshly restored 0-song simulated iPod 4th Generation Monochrome (`M9268` / `iPod Q21`)
    /// folder hierarchy at `folderURL` — intentionally WITHOUT pre-creating `iTunesDB` so 0-song bootstrap can be tested!
    @discardableResult
    nonisolated public static func createSimulated4thGen(
        at folderURL: URL,
        volumeName: String = "Sister's iPod"
    ) throws -> IPodDevice {
        let fm = FileManager.default
        let root = folderURL.standardizedFileURL
        let control = root.appendingPathComponent("iPod_Control", isDirectory: true)
        let deviceDir = control.appendingPathComponent("Device", isDirectory: true)
        let iTunesDir = control.appendingPathComponent("iTunes", isDirectory: true)
        let musicDir = control.appendingPathComponent("Music", isDirectory: true)

        try fm.createDirectory(at: deviceDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: iTunesDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: musicDir, withIntermediateDirectories: true)

        for i in 0..<20 {
            let fDir = musicDir.appendingPathComponent(String(format: "F%02d", i), isDirectory: true)
            try fm.createDirectory(at: fDir, withIntermediateDirectories: true)
        }

        let sysInfoText = """
        BoardHwName: iPod Q21
        ModelNumStr: M9268
        pszSerialNumber: SIM4G000040G
        FirewireGuid: 0x000A27000277E270
        visibleBuildID: 0x03118000 (3.1.1)
        buildID: 0x03118000 (3.1.1)
        """
        try sysInfoText.write(to: deviceDir.appendingPathComponent("SysInfo"), atomically: true, encoding: .utf8)
        try volumeName.write(to: deviceDir.appendingPathComponent(".simulated_volume_name"), atomically: true, encoding: .utf8)

        guard let detected = IPodDevice.detect(volume: root, simulated: true) else {
            throw IPodDBError.io("Failed to detect newly created simulated 4th Gen iPod at \(root.path)")
        }
        return detected
    }

    /// Ejects a real iPod (or detaches a simulated folder).
    public func eject(_ device: IPodDevice) async throws {
        if device.isSimulated {
            if simulatedFolderURL?.standardizedFileURL == device.mountPoint.standardizedFileURL {
                simulatedFolderURL = nil
            } else {
                rescanSynchronously()
            }
            return
        }
        try await diskArbGuard.withEjectAllowed {
            try await IPodLibraryStore.eject(device: device)
        }
        rescanSynchronously()
    }
}
