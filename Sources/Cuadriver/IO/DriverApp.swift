//
//  DriverApp.swift
//  Cuadriver
//
//  Cua Driver as an app on this Mac: whether it is here, and starting it the
//  way it starts itself, in the background and without taking the front.
//

import AppKit

@MainActor
public protocol DriverLaunching: AnyObject {
    var isInstalled: Bool { get }
    func launch() async -> Bool
}

@MainActor
public final class DriverApp: DriverLaunching {
    private static let bundleID = "com.trycua.driver"

    public init() {}

    private var url: URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleID) }

    public var isInstalled: Bool { url != nil }

    public func launch() async -> Bool {
        guard let url else { return false }
        let options = NSWorkspace.OpenConfiguration()
        options.arguments = ["serve"]
        options.activates = false
        options.addsToRecentItems = false
        options.createsNewApplicationInstance = true
        return (try? await NSWorkspace.shared.openApplication(at: url, configuration: options)) != nil
    }
}
