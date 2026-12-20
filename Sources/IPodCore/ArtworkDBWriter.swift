//
//  ArtworkDBWriter.swift
//  IPodCore
//
//  Generates iPod Click-Wheel `iPod_Control/Artwork/ArtworkDB` and RGB565 little-endian `.ithmb`
//  thumbnail packs for color-screen iPods (iPod Photo / 4th Gen Color, 5th/5.5th Gen Video,
//  iPod Classic, and Click-Wheel iPod Nano 1st–4th Gen), matching libgpod's `itdb_artwork` /
//  `ipodlinux` binary specification.
//

import Foundation
import CoreGraphics
import ImageIO

public struct IPodArtworkFormatSpec: Sendable, Equatable {
    public let correlationID: UInt32
    public let width: Int
    public let height: Int

    public var ithmbFilename: String { "F\(correlationID)_1.ithmb" }
    public var imageByteSize: Int { width * height * 2 } // 16-bit RGB565 LE

    public init(correlationID: UInt32, width: Int, height: Int) {
        self.correlationID = correlationID
        self.width = width
        self.height = height
    }

    /// Standard Now-Playing + Thumbnail correlation IDs per color Click-Wheel iPod generation (from `libgpod` `itdb_device.c`).
    public static func formats(for generation: IPodGeneration) -> [IPodArtworkFormatSpec] {
        switch generation {
        case .photo:
            // iPod Photo / 4th Gen Color (220x176 LCD): 1016 (140x140 Now Playing), 1017 (56x56 List)
            return [
                IPodArtworkFormatSpec(correlationID: 1016, width: 140, height: 140),
                IPodArtworkFormatSpec(correlationID: 1017, width: 56, height: 56)
            ]
        case .video1, .video2:
            // iPod 5th / 5.5th Gen Video (320x240 LCD): 1029 (200x200 Now Playing), 1028 (100x100 List)
            return [
                IPodArtworkFormatSpec(correlationID: 1029, width: 200, height: 200),
                IPodArtworkFormatSpec(correlationID: 1028, width: 100, height: 100)
            ]
        case .nano1, .nano2:
            // iPod Nano 1G / 2G (176x132 LCD): 1027 (100x100), 1031 (42x42)
            return [
                IPodArtworkFormatSpec(correlationID: 1027, width: 100, height: 100),
                IPodArtworkFormatSpec(correlationID: 1031, width: 42, height: 42)
            ]
        case .nano3:
            // iPod Nano 3G (320x240): 1055 (128x128), 1061 (56x56)
            return [
                IPodArtworkFormatSpec(correlationID: 1055, width: 128, height: 128),
                IPodArtworkFormatSpec(correlationID: 1061, width: 56, height: 56)
            ]
        case .nano4:
            // iPod Nano 4G (240x320): 1071 (240x240), 1074 (50x50)
            return [
                IPodArtworkFormatSpec(correlationID: 1071, width: 240, height: 240),
                IPodArtworkFormatSpec(correlationID: 1074, width: 50, height: 50)
            ]
        case .classic1, .classic2, .classic3:
            // iPod Classic 6G / 7G (320x240 Split-Screen / Cover Flow): 1060 (320x320), 1055 (128x128), 1061 (56x56)
            return [
                IPodArtworkFormatSpec(correlationID: 1060, width: 320, height: 320),
                IPodArtworkFormatSpec(correlationID: 1055, width: 128, height: 128),
                IPodArtworkFormatSpec(correlationID: 1061, width: 56, height: 56)
            ]
        default:
            // Safe universal color fallback covering both 4th Gen Color & 5th Gen Video
            return [
                IPodArtworkFormatSpec(correlationID: 1016, width: 140, height: 140),
                IPodArtworkFormatSpec(correlationID: 1017, width: 56, height: 56),
                IPodArtworkFormatSpec(correlationID: 1029, width: 200, height: 200),
                IPodArtworkFormatSpec(correlationID: 1028, width: 100, height: 100)
            ]
        }
    }

    /// Estimated bytes added per song on disk for this iPod generation (`ArtworkDB` + `.ithmb` slots).
    public static func estimatedBytesPerSong(for generation: IPodGeneration) -> Int64 {
        let formats = Self.formats(for: generation.supportsArtwork ? generation : .photo)
        let rawPixels = formats.reduce(0) { $0 + Int64($1.imageByteSize) }
        return rawPixels + 512 // mhii/mhod header overhead
    }
}

public enum ArtworkDBWriter {
    /// Builds `iPod_Control/Artwork/ArtworkDB` + `F<corrID>_1.ithmb` files for every track in `tracks`
    /// that has a local cached cover image in `imageFileByDBID`, returning updated tracks with
    /// `hasArtwork = 0x01`, `artworkCount = 1`, `artworkSize`, and `mhiiLink` populated!
    /// Deduplicates identical cover files (e.g. multiple tracks from the same album share a single `.ithmb` slot).
    public static func writeArtworkDatabase(
        for tracks: [IPodTrack],
        imageFileByDBID: [UInt64: URL],
        device: IPodDevice
    ) throws -> [IPodTrack] {
        let fm = FileManager.default
        let formats = IPodArtworkFormatSpec.formats(for: device.generation)
        try fm.createDirectory(at: device.artworkDir, withIntermediateDirectories: true)

        // Group tracks that have readable local image files; deduplicate pixel encoding by image file path
        struct EncodedCover {
            let sourceByteSize: UInt32
            let rgb565ByFormat: [UInt32: Data] // correlationID -> RGB565 LE bytes
        }

        var encodedCacheByPath: [String: EncodedCover] = [:]
        var ithmbBuffers: [UInt32: Data] = [:]
        for fmt in formats {
            ithmbBuffers[fmt.correlationID] = Data()
        }

        // Deduplicate `.ithmb` pixel offsets across tracks sharing the exact same cached album cover!
        var placementsByCoverPath: [String: [(spec: IPodArtworkFormatSpec, offset: UInt32)]] = [:]
        var mhiiEntries: [MHIIEntry] = []
        var updatedTracks = tracks
        var nextImageID: UInt32 = 100

        for i in updatedTracks.indices {
            let dbid = updatedTracks[i].dbid
            guard !updatedTracks[i].isPodcast,
                  let imgURL = imageFileByDBID[dbid],
                  fm.fileExists(atPath: imgURL.path) else {
                updatedTracks[i].hasArtwork = 0x02
                updatedTracks[i].artworkCount = 0
                updatedTracks[i].artworkSize = 0
                updatedTracks[i].mhiiLink = 0
                continue
            }

            let cacheKey = imgURL.standardizedFileURL.path
            let encoded: EncodedCover
            if let hit = encodedCacheByPath[cacheKey] {
                encoded = hit
            } else {
                guard let decoded = Self.encodeCoverImage(at: imgURL, formats: formats) else {
                    updatedTracks[i].hasArtwork = 0x02
                    updatedTracks[i].artworkCount = 0
                    updatedTracks[i].artworkSize = 0
                    updatedTracks[i].mhiiLink = 0
                    continue
                }
                let wrapped = EncodedCover(
                    sourceByteSize: decoded.sourceByteSize,
                    rgb565ByFormat: decoded.rgb565ByFormat
                )
                encodedCacheByPath[cacheKey] = wrapped
                encoded = wrapped
            }

            let placements: [(spec: IPodArtworkFormatSpec, offset: UInt32)]
            if let shared = placementsByCoverPath[cacheKey] {
                placements = shared
            } else {
                var fresh: [(spec: IPodArtworkFormatSpec, offset: UInt32)] = []
                for fmt in formats {
                    guard let pixels = encoded.rgb565ByFormat[fmt.correlationID] else { continue }
                    let currentOffset = UInt32(ithmbBuffers[fmt.correlationID]?.count ?? 0)
                    ithmbBuffers[fmt.correlationID, default: Data()].append(pixels)
                    fresh.append((spec: fmt, offset: currentOffset))
                }
                placementsByCoverPath[cacheKey] = fresh
                placements = fresh
            }

            let imgID = nextImageID
            nextImageID += 1

            mhiiEntries.append(
                MHIIEntry(
                    imageID: imgID,
                    songDBID: dbid,
                    sourceByteSize: encoded.sourceByteSize,
                    placements: placements
                )
            )

            updatedTracks[i].hasArtwork = 0x01
            updatedTracks[i].artworkCount = 1
            updatedTracks[i].artworkSize = encoded.sourceByteSize
            updatedTracks[i].mhiiLink = imgID
        }

        // Write `.ithmb` files atomically
        for fmt in formats {
            let ithmbData = ithmbBuffers[fmt.correlationID] ?? Data()
            let targetURL = device.artworkDir.appendingPathComponent(fmt.ithmbFilename)
            let tmpURL = device.artworkDir.appendingPathComponent(".\(fmt.ithmbFilename).\(UUID().uuidString).tmp")
            try ithmbData.write(to: tmpURL, options: .atomic)
            if fm.fileExists(atPath: targetURL.path) {
                _ = try fm.replaceItemAt(targetURL, withItemAt: tmpURL)
            } else {
                try fm.moveItem(at: tmpURL, to: targetURL)
            }
        }

        // Serialize `ArtworkDB` binary (`mhfd` -> `mhsd(1: mhli/mhii)`, `mhsd(2: mhlf)`, `mhsd(3: mhla/mhif)`)
        let artworkDBData = Self.serializeArtworkDB(entries: mhiiEntries, formats: formats, nextID: nextImageID)
        let dbURL = device.artworkDir.appendingPathComponent("ArtworkDB")
        let tmpDB = device.artworkDir.appendingPathComponent(".ArtworkDB.\(UUID().uuidString).tmp")
        try artworkDBData.write(to: tmpDB, options: .atomic)
        if fm.fileExists(atPath: dbURL.path) {
            _ = try fm.replaceItemAt(dbURL, withItemAt: tmpDB)
        } else {
            try fm.moveItem(at: tmpDB, to: dbURL)
        }

        return updatedTracks
    }

    /// Removes `iPod_Control/Artwork` files and clears artwork pointers on all tracks when user disables artwork sync.
    public static func removeArtworkDatabase(for tracks: [IPodTrack], device: IPodDevice) -> [IPodTrack] {
        let fm = FileManager.default
        if fm.fileExists(atPath: device.artworkDir.path) {
            try? fm.removeItem(at: device.artworkDir)
        }
        var cleaned = tracks
        for i in cleaned.indices {
            cleaned[i].hasArtwork = 0x02
            cleaned[i].artworkCount = 0
            cleaned[i].artworkSize = 0
            cleaned[i].mhiiLink = 0
        }
        return cleaned
    }

    // MARK: - Image Scaling & RGB565 LE Conversion

    private static func encodeCoverImage(
        at url: URL,
        formats: [IPodArtworkFormatSpec]
    ) -> (sourceByteSize: UInt32, rgb565ByFormat: [UInt32: Data])? {
        guard let rawData = try? Data(contentsOf: url), !rawData.isEmpty,
              let src = CGImageSourceCreateWithData(rawData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            return nil
        }

        var byFormat: [UInt32: Data] = [:]
        for fmt in formats {
            guard let rgb565 = renderRGB565LE(cgImage: cgImage, width: fmt.width, height: fmt.height) else {
                return nil
            }
            byFormat[fmt.correlationID] = rgb565
        }
        return (UInt32(clamping: rawData.count), byFormat)
    }

    static func renderRGB565LE(cgImage: CGImage, width: Int, height: Int) -> Data? {
        let bytesPerRow = width * 4
        var rgba = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let ok = rgba.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  ) else { return false }
            ctx.interpolationQuality = .high
            // Aspect-fill square crop so rectangular covers fill cleanly without distortion
            let srcW = CGFloat(cgImage.width)
            let srcH = CGFloat(cgImage.height)
            let dstW = CGFloat(width)
            let dstH = CGFloat(height)
            let scale = max(dstW / max(1, srcW), dstH / max(1, srcH))
            let drawW = srcW * scale
            let drawH = srcH * scale
            let drawRect = CGRect(
                x: (dstW - drawW) / 2.0,
                y: (dstH - drawH) / 2.0,
                width: drawW,
                height: drawH
            )
            ctx.draw(cgImage, in: drawRect)
            return true
        }
        guard ok else { return nil }

        var out = Data(count: width * height * 2)
        out.withUnsafeMutableBytes { outRaw in
            guard let out16 = outRaw.bindMemory(to: UInt16.self).baseAddress else { return }
            let pixelCount = width * height
            for idx in 0..<pixelCount {
                let base = idx * 4
                let r = UInt16(rgba[base]) >> 3
                let g = UInt16(rgba[base + 1]) >> 2
                let b = UInt16(rgba[base + 2]) >> 3
                let packed: UInt16 = (r << 11) | (g << 5) | b
                out16[idx] = packed.littleEndian
            }
        }
        return out
    }

    private struct MHIIEntry {
        let imageID: UInt32
        let songDBID: UInt64
        let sourceByteSize: UInt32
        let placements: [(spec: IPodArtworkFormatSpec, offset: UInt32)]
    }

    // MARK: - Binary ArtworkDB Serializer (`mhfd` / `mhsd` / `mhli` / `mhii` / `mhni` / `mhif`)

    private static func serializeArtworkDB(
        entries: [MHIIEntry],
        formats: [IPodArtworkFormatSpec],
        nextID: UInt32
    ) -> Data {
        var w = ByteWriter(capacity: max(4096, entries.count * 320))

        // Top-level `mhfd` (132-byte header, version 2, 3 mhsd children)
        let mhfdStart = w.count
        w.header("mhfd")
        w.u32(132) // header length
        w.u32(0)   // total file length (patched below)
        w.u32(0)   // unknown1
        w.u32(2)   // version = 2 (standard Click-Wheel ArtworkDB)
        w.u32(3)   // children count = 3 (mhli, mhlf, mhla)
        w.u32(0)   // unknown3
        w.u32(nextID) // next_id
        w.u64(0)
        w.u64(0)
        w.u8(2)    // flag1 = 2 (libgpod default)
        w.u8(0)
        w.u8(0)
        w.u8(0)
        w.padTo(length: 132, from: mhfdStart)

        // 1. `mhsd` index 1 -> `mhli` (Image Item List)
        let mhsd1 = writeArtworkMHSDHeader(&w, index: 1)
        let mhliStart = w.count
        w.header("mhli")
        w.u32(92)
        w.u32(UInt32(entries.count))
        w.padTo(length: 92, from: mhliStart)

        for entry in entries {
            writeMHII(&w, entry: entry)
        }
        w.fixTotalLength(headerStart: mhsd1)

        // 2. `mhsd` index 2 -> `mhla` (Album List — empty 92-byte list header)
        let mhsd2 = writeArtworkMHSDHeader(&w, index: 2)
        let mhlaStart = w.count
        w.header("mhla")
        w.u32(92)
        w.u32(0)
        w.padTo(length: 92, from: mhlaStart)
        w.fixTotalLength(headerStart: mhsd2)

        // 3. `mhsd` index 3 -> `mhlf` (File / Format List -> `mhif` per correlationID)
        let mhsd3 = writeArtworkMHSDHeader(&w, index: 3)
        let mhlfStart = w.count
        w.header("mhlf")
        w.u32(92)
        w.u32(UInt32(formats.count))
        w.padTo(length: 92, from: mhlfStart)

        for fmt in formats {
            let mhifStart = w.count
            w.header("mhif")
            w.u32(124)
            w.u32(124)
            w.u32(0)
            w.u32(fmt.correlationID)
            w.u32(UInt32(fmt.imageByteSize))
            w.padTo(length: 124, from: mhifStart)
        }
        w.fixTotalLength(headerStart: mhsd3)

        w.fixTotalLength(headerStart: mhfdStart)
        return w.data
    }

    private static func writeArtworkMHSDHeader(_ w: inout ByteWriter, index: UInt16) -> Int {
        let start = w.count
        w.header("mhsd")
        w.u32(96)
        w.u32(0) // total length patched later
        w.u16(index)
        w.u16(0)
        w.padTo(length: 96, from: start)
        return start
    }

    private static func writeMHII(_ w: inout ByteWriter, entry: MHIIEntry) {
        let mhiiStart = w.count
        w.header("mhii")
        w.u32(152) // header length
        w.u32(0)   // total length patched later
        w.u32(UInt32(entry.placements.count)) // number of child mhod(type=2) thumbnails
        w.u32(entry.imageID)
        w.u64(entry.songDBID)
        w.u32(0)
        w.u32(0) // rating
        w.u32(0)
        w.u32(0) // orig_date
        w.u32(0) // digitized_date
        w.u32(entry.sourceByteSize)
        w.padTo(length: 152, from: mhiiStart)

        for placement in entry.placements {
            // Child `mhod` (type = 2: thumbnail container) -> `mhni` -> `mhod` (type = 3: UTF-16LE `:F<corrID>_1.ithmb`)
            let outerMhod = w.count
            w.header("mhod")
            w.u32(24)
            w.u32(0) // patched below
            w.u16(2) // type = 2 (thumbnail container)
            w.u16(0)
            w.padTo(length: 24, from: outerMhod)

            let mhniStart = w.count
            w.header("mhni")
            w.u32(76)
            w.u32(0) // patched below
            w.u32(1) // 1 child filename mhod
            w.u32(placement.spec.correlationID)
            w.u32(placement.offset)
            w.u32(UInt32(placement.spec.imageByteSize))
            w.u16(0) // vertical_padding
            w.u16(0) // horizontal_padding
            w.u16(UInt16(placement.spec.height))
            w.u16(UInt16(placement.spec.width))
            w.u32(0)
            w.u32(UInt32(placement.spec.imageByteSize))
            w.padTo(length: 76, from: mhniStart)

            writeArtworkFilenameMHOD(&w, filename: ":\(placement.spec.ithmbFilename)")

            w.fixTotalLength(headerStart: mhniStart)
            w.fixTotalLength(headerStart: outerMhod)
        }

        w.fixTotalLength(headerStart: mhiiStart)
    }

    private static func writeArtworkFilenameMHOD(_ w: inout ByteWriter, filename: String) {
        // ArtworkDB filename mhod uses header_len = 24, type = 3, followed by 12-byte string subheader + UTF-16LE bytes (padded to 4-byte boundary)
        let utf16Units = Array(filename.utf16)
        let rawByteLen = utf16Units.count * 2
        let padBytes = (4 - (rawByteLen % 4)) % 4

        let start = w.count
        w.header("mhod")
        w.u32(24)
        w.u32(UInt32(24 + 12 + rawByteLen + padBytes))
        w.u16(3) // type = 3 (ithmb filename string)
        w.u8(0)
        w.u8(UInt8(padBytes))
        w.u32(0)
        w.u32(0)
        // 12-byte string header
        w.u32(UInt32(rawByteLen))
        w.u32(2) // encoding = 2 (UTF-16LE in ArtworkDB)
        w.u32(0)
        for unit in utf16Units {
            w.u16(unit)
        }
        w.zeros(padBytes)
        w.fixTotalLength(headerStart: start)
    }
}
