//
//  CuadriverHarness.swift
//
//  Run with: droppykit run -- --state front
//  Against the driver on this Mac: droppykit run -- --state live
//
//  Not named main.swift on purpose: Swift treats that name as top-level code,
//  which cannot coexist with @main.
//

import Cuadriver
import DroppyKit
import DroppyKitHarness
import Foundation

@main
struct CuadriverHarness: DropletHarnessApp {
    static func makeDroplet() -> any Droplet {
        let arguments = CommandLine.arguments
        let name = arguments.firstIndex(of: "--state")
            .flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        if name == "live" { return CuadriverDroplet() }
        let scene = name.flatMap(Scene.init(rawValue:)) ?? .behind
        let stage = Stage(scene: scene)
        return CuadriverDroplet(client: stage.client, screen: stage, launcher: stage)
    }
}
