#!/usr/bin/env swift
import AppKit
import Foundation

// Generates the Daytime Pixel HQ app icon for macOS (.icns) and iOS/macOS asset catalogs (--png <dir>).
// Usage:
//   make-app-icon.swift <output.icns>
//   make-app-icon.swift --png <output-dir>
//   make-app-icon.swift <output.icns> --png <output-dir>

var icnsOutputPath: String?
var pngOutputDir: String?

var argIndex = 1
let args = CommandLine.arguments
while argIndex < args.count {
    let arg = args[argIndex]
    if arg == "--png" {
        guard argIndex + 1 < args.count else {
            fputs("Missing directory after --png\n", stderr)
            exit(64)
        }
        pngOutputDir = args[argIndex + 1]
        argIndex += 2
    } else if icnsOutputPath == nil {
        icnsOutputPath = arg
        argIndex += 1
    } else {
        fputs("Unexpected argument: \(arg)\n", stderr)
        exit(64)
    }
}

guard icnsOutputPath != nil || pngOutputDir != nil else {
    fputs("Usage: make-app-icon.swift [<output.icns>] [--png <dir>]\n", stderr)
    exit(64)
}

struct RGB {
    let r: UInt8
    let g: UInt8
    let b: UInt8

    init(_ hex: UInt32) {
        self.r = UInt8((hex >> 16) & 0xFF)
        self.g = UInt8((hex >> 8) & 0xFF)
        self.b = UInt8(hex & 0xFF)
    }
}

// Colours matching ai-mac/DESIGN.md & BuildingView
let palette: [Character: RGB] = [
    ".": RGB(0x8FD3FF), // worldSky
    "W": RGB(0xFFFFFF), // cloud / crisp white
    "I": RGB(0x2B2340), // ink outline
    "P": RGB(0xFFD6E8), // roomRoof (pink)
    "M": RGB(0xFFB4A8), // roomMeeting (coral)
    "V": RGB(0xCDBEFF), // roomServer (violet)
    "T": RGB(0xA8EEDF), // roomProject (teal studio)
    "L": RGB(0xBDE3FF), // roomLobby (blue)
    "H": RGB(0xFFE27A), // roomHR (yellow)
    "C": RGB(0xFFF4E0), // bg (cream wall)
    "G": RGB(0xD8F1FF), // glass doors
    "D": RGB(0xE7A96B), // wood
    "K": RGB(0xC9824A), // woodDark
    "E": RGB(0x3DBA5C), // plant green
    "R": RGB(0x8C8FA3), // street grey
    "c": RGB(0xFF6B57), // Claude coral
    "m": RGB(0x22C07A), // Codex mint
    "s": RGB(0x3BA4FF), // agy sky
    "g": RGB(0xFFB21E), // gold highlight
]

// 32x32 logical pixel grid (scaled up with zero smoothing; ~10% sky margin around the building).
let art32: [String] = [
    "................................",
    "..WWW.................Icc..WWW..",
    ".WWWWW................Ic..WWWWW.",
    "......................I.........",
    "..IIIIIIIIIIIIIIIIIIIIIIIIIIII..",
    "...IPPPPPPPPPPPPPPPPPPPPPPPPI...",
    "...IPPPPPPPPPPPPPPPPPPPPPPPPI...",
    "...IIIIIIIIIIIIIIIIIIIIIIIIII...",
    "...IMMMMMMMMMMMMIVVVVVVVVVVVI...",
    "...IMWWWWMMMMMMMIVVWWWVWWWVVI...",
    "...IMWWWWMMMMMMMIVVmWgVmWgVVI...",
    "...IMMMKKKKKKMMMIVVWWWVWWWVVI...",
    "...IMMMDDDDDDMMMIVVWWWVWWWVVI...",
    "...IIIIIIIIIIIIIIIIIIIIIIIIII...",
    "...ITTTTTTTTTTTTTTTTTTTTTTTTI...",
    "...ITTcccTTTTTmmmTTTTTsssTTTI...",
    "...ITTcccGTTTTmmmGTTTTsssGTTI...",
    "...ITTDDDDTTTTDDDDTTTTDDDDTTI...",
    "...ITTKKKKTTTTKKKKTTTTKKKKTTI...",
    "...ITTTTTTTTTTTTTTTTTTTTTTTTI...",
    "...IIIIIIIIIIIIIIIIIIIIIIIIII...",
    "...ILLLLLLLLLLLLIHHHHHHHHHHHI...",
    "...ILLLLLLLLLLLLIHHWWWHHHHHHI...",
    "...ILLEELLLLLLLLIHHHHHHHWWWHI...",
    "...ILLEELLDDDDLLIHHHHHHHWWWHI...",
    "...ILLKKLLKKKKLLIHHHHHHHWWWHI...",
    "...IIIIIIIIIIIIIIIIIIIIIIIIII...",
    "...ICCCEECCCIGGIIGGICCCEECCCI...",
    "...ICCCKKCCCIGGIIGGICCCKKCCCI...",
    "IIIIIIIIIIIIIIIIIIIIIIIIIIIIIIII",
    "RRRRRRRRRRRRRRRRRRRRRRRRRRRRRRRR",
    "RRRWWWRRRRWWWRRRRWWWRRRRWWWRRRRR",
]
precondition(art32.count == 32 && art32.allSatisfy { $0.count == 32 })

// Crisp 16x16 grid for the smallest 16px macOS icon slot.
let art16: [String] = [
    "...........Ic...",
    ".WW........I.WW.",
    ".IIIIIIIIIIIIII.",
    "..IPPPPPPPPPPI..",
    "..IIIIIIIIIIII..",
    "..IMMMMMIVVVVI..",
    "..IMKKKKIVWWVI..",
    "..IIIIIIIIIIII..",
    "..ITTTTTTTTTTI..",
    "..ITccTmmTssTI..",
    "..ITDDTDDTDDTI..",
    "..IIIIIIIIIIII..",
    "..ILLLLLIHHHHI..",
    "..ILLDDLIHHWHI..",
    "..ICCCIGGICCCI..",
    "RRRRWWWRRRRWWWRR",
]
precondition(art16.count == 16 && art16.allSatisfy { $0.count == 16 })

func makeOpaquePNGData(size: Int) throws -> Data {
    let grid = size == 16 ? art16 : art32
    let gridSize = grid.count
    precondition(size % gridSize == 0)
    let scale = size / gridSize

    // Flatten directly onto an opaque 24-bit RGB bitmap (zero alpha channel for iOS App Store compliance).
    guard let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 3,
        hasAlpha: false,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: size * 3,
        bitsPerPixel: 24
    ), let ptr = bitmap.bitmapData else {
        throw NSError(domain: "AILinkIcon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }

    for (row, line) in grid.enumerated() {
        for (col, symbol) in line.enumerated() {
            guard let rgb = palette[symbol] else {
                throw NSError(domain: "AILinkIcon", code: 2, userInfo: [NSLocalizedDescriptionKey: "Unknown palette symbol: \(symbol)"])
            }
            for dy in 0..<scale {
                let y = row * scale + dy
                let rowOffset = y * bitmap.bytesPerRow
                for dx in 0..<scale {
                    let x = col * scale + dx
                    let idx = rowOffset + x * 3
                    ptr[idx] = rgb.r
                    ptr[idx + 1] = rgb.g
                    ptr[idx + 2] = rgb.b
                }
            }
        }
    }

    guard let data = bitmap.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "AILinkIcon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not encode PNG for size \(size)"])
    }
    return data
}

let fm = FileManager.default

do {
    if let dirPath = pngOutputDir {
        let dirURL = URL(fileURLWithPath: dirPath, isDirectory: true).standardizedFileURL
        try fm.createDirectory(at: dirURL, withIntermediateDirectories: true)
        for size in [1024, 512, 256, 128, 64, 32, 16] {
            let data = try makeOpaquePNGData(size: size)
            let fileURL = dirURL.appendingPathComponent("AppIcon-\(size).png")
            try data.write(to: fileURL, options: .atomic)
        }
    }

    if let icnsPath = icnsOutputPath {
        let outputURL = URL(fileURLWithPath: icnsPath).standardizedFileURL
        let iconsetURL = fm.temporaryDirectory
            .appendingPathComponent("AILinkIcon-\(UUID().uuidString).iconset", isDirectory: true)
        try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: iconsetURL) }

        let entries: [(Int, String)] = [
            (16, "icon_16x16.png"), (32, "icon_16x16@2x.png"),
            (32, "icon_32x32.png"), (64, "icon_32x32@2x.png"),
            (128, "icon_128x128.png"), (256, "icon_128x128@2x.png"),
            (256, "icon_256x256.png"), (512, "icon_256x256@2x.png"),
            (512, "icon_512x512.png"), (1024, "icon_512x512@2x.png")
        ]
        for (size, filename) in entries {
            let data = try makeOpaquePNGData(size: size)
            try data.write(to: iconsetURL.appendingPathComponent(filename), options: .atomic)
        }

        try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        process.arguments = ["-c", "icns", iconsetURL.path, "-o", outputURL.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "AILinkIcon", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "iconutil failed with status \(process.terminationStatus)"])
        }
    }
} catch {
    fputs("make-app-icon.swift: \(error.localizedDescription)\n", stderr)
    exit(1)
}
