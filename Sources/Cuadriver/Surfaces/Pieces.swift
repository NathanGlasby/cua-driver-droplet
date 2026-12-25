//
//  Pieces.swift
//  Cuadriver
//
//  Small things several surfaces draw.
//

import AppKit
import DroppyKit
import SwiftUI

enum Look {
    /// Means one thing everywhere: an agent is working in front of you.
    static let front = Color.orange
    static let frontHex = "#FF9F0A"
}

/// Two windows, with the one the agent is in filled: the one behind, or the
/// one in front.
enum PlaceSymbol {
    static let behind = "square.2.layers.3d.bottom.filled"
    static let front = "square.2.layers.3d.top.filled"
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]

    static func image(for app: AppRef) -> NSImage? {
        let key = app.bundleID ?? "pid/\(app.pid)"
        if let known = cache[key] { return known }
        var image = NSRunningApplication(processIdentifier: app.pid)
            .flatMap { $0.bundleIdentifier == app.bundleID ? $0.icon : nil }
        if image == nil, let id = app.bundleID,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        }
        if cache.count > 40 { cache = [:] }
        cache[key] = image
        return image
    }
}

/// An app's own icon, or a window when it has none. Without a size it fills
/// the slot it is given, as a card's art has to.
struct AppIcon: View {
    let app: AppRef
    var size: CGFloat?

    var body: some View {
        if let image = AppIcons.image(for: app) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "macwindow")
                .resizable()
                .scaledToFit()
                .fontWeight(.medium)
                .scaleEffect(0.6)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}

enum ShortcutName {
    static func describe(_ shortcut: DropletKeyboardShortcut) -> String {
        let flags = NSEvent.ModifierFlags(rawValue: shortcut.modifiers)
        var text = ""
        if flags.contains(.control) { text += "\u{2303}" }
        if flags.contains(.option) { text += "\u{2325}" }
        if flags.contains(.shift) { text += "\u{21E7}" }
        if flags.contains(.command) { text += "\u{2318}" }
        return text + (keys[shortcut.keyCode] ?? "key \(shortcut.keyCode)")
    }

    /// Virtual key codes on an ANSI layout.
    private static let keys: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "\u{21A9}", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "N", 46: "M", 47: ".", 48: "\u{21E5}", 49: "Space", 50: "`",
        51: "\u{232B}", 53: "Esc", 117: "\u{2326}",
        115: "\u{2196}", 119: "\u{2198}", 116: "\u{21DE}", 121: "\u{21DF}",
        123: "\u{2190}", 124: "\u{2192}", 125: "\u{2193}", 126: "\u{2191}",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
        98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
    ]
}
