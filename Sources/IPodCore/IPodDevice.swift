//
//  IPodDevice.swift
//  IPodCore
//
//  Adapted from iPod Pro Max (MIT License, Copyright (c) 2026 Stephen Robles).
//  A mounted iPod (or a simulated folder standing in for one). Reads SysInfo / SysInfoExtended to
//  identify the model and exposes paths & capacity helpers inside iPod_Control.
//

import Foundation

public struct IPodDevice: Identifiable, Hashable, Sendable {
    /// Default simulated flash-mod capacity (128 GB) when running against a local folder.
    public static let simulatedTotalCapacityBytes: Int64 = 128_000_000_000

    /// Stable identifier: serial number, FireWire GUID, or the mount path.
    public let id: String
    public let mountPoint: URL
    public let volumeName: String
    public let modelInfo: IPodModelInfo?
    public let generation: IPodGeneration
    public let sysInfo: [String: String]
    public let firewireGUID: String?
    public let serialNumber: String?
    /// DBVersion from SysInfoExtended (drives the checksum requirement on newer models).
    public let extendedDBVersion: Int?
    public let isSimulated: Bool
    /// Name stored in the iPod's database (what the iPod shows about itself), if readable.
    public let databaseName: String?

    public init(
        id: String,
        mountPoint: URL,
        volumeName: String,
        modelInfo: IPodModelInfo?,
        generation: IPodGeneration,
        sysInfo: [String: String] = [:],
        firewireGUID: String? = nil,
        serialNumber: String? = nil,
        extendedDBVersion: Int? = nil,
        isSimulated: Bool = false,
        databaseName: String? = nil
    ) {
        self.id = id
        self.mountPoint = mountPoint
        self.volumeName = volumeName
        self.modelInfo = modelInfo
        self.generation = generation
        self.sysInfo = sysInfo
        self.firewireGUID = firewireGUID
        self.serialNumber = serialNumber
        self.extendedDBVersion = extendedDBVersion
        self.isSimulated = isSimulated
        self.databaseName = databaseName
    }

    public var displayName: String {
        if let n = databaseName, !n.isEmpty { return n }
        return volumeName
    }

    public static func == (lhs: IPodDevice, rhs: IPodDevice) -> Bool {
        lhs.id == rhs.id && lhs.mountPoint == rhs.mountPoint && lhs.volumeName == rhs.volumeName
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(mountPoint)
    }

    // MARK: - Paths

    public var controlDir: URL { mountPoint.appendingPathComponent("iPod_Control", isDirectory: true) }
    public var iTunesDir: URL { controlDir.appendingPathComponent("iTunes", isDirectory: true) }
    public var musicDir: URL { controlDir.appendingPathComponent("Music", isDirectory: true) }
    public var artworkDir: URL { controlDir.appendingPathComponent("Artwork", isDirectory: true) }
    public var deviceDir: URL { controlDir.appendingPathComponent("Device", isDirectory: true) }
    public var sysInfoURL: URL { deviceDir.appendingPathComponent("SysInfo") }
    public var iTunesDBURL: URL { iTunesDir.appendingPathComponent("iTunesDB") }
    public var playCountsURL: URL { iTunesDir.appendingPathComponent("Play Counts") }
    public var syncMetaURL: URL { iTunesDir.appendingPathComponent("ipodsync-meta.json") }
    public var simulatedVolumeNameURL: URL { deviceDir.appendingPathComponent(".simulated_volume_name") }

    // MARK: - Capabilities

    public var checksumType: IPodChecksumType {
        if let v = extendedDBVersion {
            switch v {
            case 0, 1, 2: return .none
            case 3: return .hash58
            case 4: return .hash72
            case 5: return .hashAB
            default: return .unknown
            }
        }
        return generation.checksum
    }

    public var supportLevel: IPodSupportLevel {
        switch checksumType {
        case .none: return generation == .unknown ? .experimental : .full
        case .hash58: return firewireGUID == nil ? .unsupported : .experimental
        default: return .unsupported
        }
    }

    public var supportsArtwork: Bool { generation.supportsArtwork }
    public var supportsPodcasts: Bool { generation.supportsPodcasts }
    public var boardHwName: String? { sysInfo["BoardHwName"] }
    public var modelNumberString: String? { sysInfo["ModelNumStr"] ?? modelInfo?.modelNumber }

    public var displayModelName: String {
        if let m = modelInfo { return m.marketingName }
        if generation != .unknown { return generation.displayName }
        return "iPod"
    }

    public var capacityLabel: String? { modelInfo?.capacityDescription }

    public var firewireIDBytes: [UInt8]? {
        guard let g = firewireGUID else { return nil }
        return Hash58.firewireBytes(from: g)
    }

    // MARK: - Capacity Helpers

    public struct VolumeStats: Sendable, Equatable {
        public var total: Int64
        public var free: Int64
        public var used: Int64 { max(0, total - free) }

        public init(total: Int64, free: Int64) {
            self.total = total
            self.free = free
        }
    }

    public func volumeStats() -> VolumeStats {
        if isSimulated {
            let usedOnFolder = Self.directoryAllocatedBytes(at: controlDir)
            let values = try? mountPoint.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
            let diskFree = values?.volumeAvailableCapacityForImportantUsage
                ?? values?.volumeAvailableCapacity.map(Int64.init)
                ?? Self.simulatedTotalCapacityBytes
            let total = Self.simulatedTotalCapacityBytes
            let simulatedFree = max(0, min(total - usedOnFolder, diskFree))
            return VolumeStats(total: total, free: simulatedFree)
        }

        let values = try? mountPoint.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        let total = Int64(values?.volumeTotalCapacity ?? 0)
        let free = Int64(values?.volumeAvailableCapacity ?? 0)
        if total > 0 {
            return VolumeStats(total: total, free: max(0, min(total, free)))
        }
        let used = Self.directoryAllocatedBytes(at: controlDir)
        let fallbackTotal = Self.simulatedTotalCapacityBytes
        return VolumeStats(total: fallbackTotal, free: max(0, fallbackTotal - used))
    }

    public var totalBytes: Int64 { volumeStats().total }
    public var freeBytes: Int64 { volumeStats().free }
    public var usedBytes: Int64 { volumeStats().used }

    private static func directoryAllocatedBytes(at root: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var sum: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                sum += Int64(size)
            }
        }
        return sum
    }

    /// Existing F00...Fnn folders on the device.
    public func musicFolderCount() -> Int {
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: musicDir.path) else { return 0 }
        return items.filter { ($0.hasPrefix("F") || $0.hasPrefix("f")) && $0.count == 3 && Int($0.dropFirst()) != nil }.count
    }

    /// Reads the on-device database, or an empty one named after the volume when none exists.
    public func readDatabase() throws -> ITunesDatabase {
        let fm = FileManager.default
        guard fm.fileExists(atPath: iTunesDBURL.path) else {
            return ITunesDatabase.empty(named: displayName)
        }
        let data = try Data(contentsOf: iTunesDBURL)
        if data.isEmpty {
            return ITunesDatabase.empty(named: displayName)
        }
        return try ITunesDBReader(data: data).parse()
    }

    // MARK: - Detection

    public static func detect(volume: URL, simulated: Bool? = nil) -> IPodDevice? {
        let fm = FileManager.default
        let standardized = volume.standardizedFileURL
        let control = standardized.appendingPathComponent("iPod_Control", isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: control.path, isDirectory: &isDir), isDir.boolValue else { return nil }

        let isRealMountedVolume = standardized.path.hasPrefix("/Volumes/")
        let isSim = simulated ?? !isRealMountedVolume

        let sysInfo = parseSysInfo(at: control.appendingPathComponent("Device/SysInfo"))
        let extended = parseSysInfoExtended(at: control.appendingPathComponent("Device/SysInfoExtended"))

        var modelNumber = extended?["ModelNumStr"] as? String ?? sysInfo["ModelNumStr"]
        if modelNumber == nil, let pt = extended?["ProductType"] as? String { modelNumber = pt }
        var info = modelNumber.flatMap { IPodModelTable.info(forModelNumber: $0) }
        let boardGeneration = sysInfo["BoardHwName"].flatMap { IPodModelTable.generation(forBoardHwName: $0) }

        let firewire = (extended?["FireWireGUID"] as? String) ?? sysInfo["FirewireGuid"] ?? sysInfo["FireWireGUID"]
        var serial = (extended?["SerialNumber"] as? String) ?? sysInfo["pszSerialNumber"] ?? sysInfo["SerialNumber"]
        if let s = serial, s.isEmpty { serial = nil }

        var usbGeneration: IPodGeneration? = nil
        if !isSim, info == nil, let usb = USBIdentification.identify(volume: standardized), usb.isApple {
            usbGeneration = usb.generation
            if serial == nil, let s = usb.serialNumber, !s.isEmpty { serial = s }
            if let gen = usbGeneration {
                let total = (try? standardized.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity) ?? 0
                let gb = Self.marketingCapacity(bytes: Int64(total))
                info = IPodModelInfo(modelNumber: String(format: "USB %04X", usb.productID), capacityGB: gb, generation: gen, color: nil)
            }
        }
        let dbVersion = (extended?["DBVersion"] as? NSNumber)?.intValue

        var databaseName: String? = nil
        let dbURL = control.appendingPathComponent("iTunes/iTunesDB")
        if let handle = try? FileHandle(forReadingFrom: dbURL) {
            defer { try? handle.close() }
            if let data = try? handle.read(upToCount: 32 * 1024 * 1024), !data.isEmpty,
               let db = try? ITunesDBReader(data: data).parse() {
                databaseName = db.masterPlaylist?.name
            }
        }

        let simNameURL = control.appendingPathComponent("Device/.simulated_volume_name")
        let simSavedName = (try? String(contentsOf: simNameURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)

        let volumeName: String
        if isSim {
            if let simSavedName, !simSavedName.isEmpty {
                volumeName = simSavedName
            } else if let databaseName, !databaseName.isEmpty {
                volumeName = databaseName
            } else {
                volumeName = standardized.lastPathComponent
            }
        } else {
            volumeName = (try? standardized.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? standardized.lastPathComponent
        }

        var identifier = serial ?? firewire ?? ""
        if identifier.isEmpty {
            identifier = (try? standardized.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString) ?? standardized.path
        }
        if isSim {
            identifier = "sim:" + standardized.path
        }

        let resolvedGeneration = info?.generation ?? boardGeneration ?? usbGeneration ?? .unknown

        return IPodDevice(
            id: identifier,
            mountPoint: standardized,
            volumeName: volumeName,
            modelInfo: info,
            generation: resolvedGeneration,
            sysInfo: sysInfo,
            firewireGUID: firewire,
            serialNumber: serial,
            extendedDBVersion: dbVersion,
            isSimulated: isSim,
            databaseName: databaseName
        )
    }

    /// Rounds a raw volume size to the capacity printed on the box (30 GB, 60 GB, 128 GB ...).
    public static func marketingCapacity(bytes: Int64) -> Double {
        guard bytes > 0 else { return 0 }
        let gb = Double(bytes) / 1_000_000_000
        let steps: [Double] = [0.5, 1, 2, 4, 5, 6, 8, 10, 15, 16, 20, 30, 32, 40, 60, 64, 80, 120, 128, 160, 256, 512]
        return steps.first { $0 >= gb * 0.98 } ?? gb.rounded()
    }

    public static func parseSysInfo(at url: URL) -> [String: String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [:] }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 64 * 1024), !data.isEmpty else { return [:] }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return [:] }
        var dict: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { dict[key] = value }
        }
        return dict
    }

    public static func parseSysInfoExtended(at url: URL) -> [String: Any]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4 * 1024 * 1024), !data.isEmpty else { return nil }
        return (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any]
    }
}
