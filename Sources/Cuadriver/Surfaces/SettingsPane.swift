//
//  SettingsPane.swift
//  Cuadriver
//

import DroppyKit
import SwiftUI

extension CuadriverDroplet: SettingsPaneProviding {
    public func makeSettingsPane(context: SettingsPaneContext) -> AnyView {
        AnyView(AgentSettings(droplet: self, engine: engine).modifier(Watching(engine: engine)))
    }

    public var settingsSearchEntries: [SettingsSearchEntry] {
        [
            SettingsSearchEntry(title: "Show beside the notch", keywords: ["agent", "live activity", "pointer"]),
            SettingsSearchEntry(title: "Card when an app comes to the front", keywords: ["foreground", "focus", "alert", "hud"]),
            SettingsSearchEntry(title: "Note when an app opens in the background", keywords: ["launch", "background", "hud"]),
            SettingsSearchEntry(title: "Stop every agent", keywords: ["shortcut", "block", "kill", "panic"]),
            SettingsSearchEntry(title: "Driver", keywords: ["cua", "version", "accessibility", "screen recording"])
        ]
    }
}

private struct AgentSettings: View {
    @ObservedObject var droplet: CuadriverDroplet
    @ObservedObject var engine: Engine

    private var state: Snapshot { engine.snapshot }

    var body: some View {
        DropletSettingsPane {
            driver
            notch
            stopping
            if showsAccess { access }
        }
        .onAppear { droplet.refreshShortcut() }
    }

    // MARK: Driver

    private var driver: some View {
        DropletSettingsCard {
            DropletControlRow(title: "Driver", infoTip: modeNote) {
                HStack(spacing: DroppySpacing.sm) {
                    DropletValuePill(text: driverText)
                    if let button = driverButton {
                        Button(button.title, action: button.action)
                            .dropletSettingsButton(compact: true)
                            .disabled(state.errand != nil)
                    }
                }
            }
        }
    }

    private var driverText: String {
        switch state.errand {
        case .stopping: return "Stopping agents"
        case .unblocking: return "Restarting"
        case .starting: return "Starting"
        case nil: break
        }
        let version = state.identity?.version.map { " \($0)" } ?? ""
        switch state.driver {
        case .checking: return "Checking"
        case .off: return state.isInstalled ? "Not running" : "Not installed"
        case .silent: return "Not answering"
        case .waitingForAccess: return "Waiting for access"
        case .running: return "Running\(version)"
        case .blocked: return "Agents blocked"
        }
    }

    private var driverButton: (title: String, action: () -> Void)? {
        switch state.driver {
        case .blocked where state.canRestart:
            return ("Let agents back in", { droplet.letAgentsBackIn(tellingOnNotch: false) })
        case .off where state.isInstalled:
            return ("Start", { droplet.startDriver() })
        case .off:
            return ("Get Cua Driver", { droplet.openDriverHelp() })
        default:
            return nil
        }
    }

    private var modeNote: String? {
        switch state.mode {
        case .unrestricted: return "Started without limits: agents may do anything, saved browser logins included."
        case .bounded: return "Started with a list of what agents may do."
        case .standard: return "Agents can click and type in apps without asking you each time."
        case nil: return nil
        }
    }

    // MARK: Notch

    private var notch: some View {
        DropletSettingsSection {
            settingsSectionHeader("On the notch")
        } content: {
            DropletSettingsCard {
                DropletToggleRow(
                    title: "Show beside the notch",
                    subtitle: "The app an agent is in, and whether it is behind your windows or in front of you.",
                    isOn: droplet.binding(\.showsInNotch)
                )
                DropletToggleRow(
                    title: "Card when an app comes to the front",
                    subtitle: "Shown when nobody touched the Mac and an agent was working. Has a Stop button.",
                    isOn: droplet.binding(\.announcesFront)
                )
                DropletToggleRow(
                    title: "Note when an app opens in the background",
                    subtitle: "A small one that leaves by itself, also when an app goes back behind your windows.",
                    isOn: droplet.binding(\.announcesBackground)
                )
                DropletGroupedPickerRow(
                    title: "Keep showing for",
                    subtitle: "Agents pause to think. This is how long one still counts as working after its last action."
                ) {
                    DropletLiquidMenuPicker(
                        "Keep showing for",
                        selection: droplet.binding(\.grace),
                        options: Grace.allCases.map { SettingsPickerOption(id: $0, title: $0.title, icon: "") }
                    )
                }
            }
        }
    }

    // MARK: Stopping

    private var stopping: some View {
        DropletSettingsSection {
            settingsSectionHeader("Stopping")
        } content: {
            DropletSettingsCard {
                DropletControlRow(
                    title: "Stop every agent",
                    infoTip: "Works in any app. Agents stay blocked until you let them back in, which restarts the driver."
                ) {
                    HStack(spacing: DroppySpacing.sm) {
                        DropletValuePill(text: droplet.shortcutLabel ?? "No shortcut")
                        Button("Change") { _ = droplet.host?.workspace.openShortcuts() }
                            .dropletSettingsButton(compact: true)
                    }
                }
                DropletToggleRow(
                    title: "Links can stop agents",
                    subtitle: linkNote,
                    isOn: droplet.binding(\.stopsFromLinks)
                )
            }
        }
    }

    private var linkNote: String {
        let link = droplet.host?.environment.dropletCallbackURL?.appendingPathComponent("stop").absoluteString
        let address = link.map { "For scripts: \($0). " } ?? ""
        return address + "Any web page can open a link, so while this is off, a link only asks you."
    }

    // MARK: Access

    /// Only worth a section when something is missing.
    private var showsAccess: Bool { state.driver == .waitingForAccess || state.access.isMissingSomething }

    private var access: some View {
        DropletSettingsSection {
            settingsSectionHeader("Driver access")
        } content: {
            DropletSettingsCard {
                accessRow("Accessibility", state.access.accessibility, pane: "Privacy_Accessibility")
                accessRow("Screen Recording", state.access.screenRecording, pane: "Privacy_ScreenCapture")
            }
        }
    }

    private func accessRow(_ title: String, _ isAllowed: Bool?, pane: String) -> some View {
        DropletControlRow(title: title, infoTip: "Cua Driver has its own access, separate from Droppy's.") {
            HStack(spacing: DroppySpacing.sm) {
                DropletValuePill(text: isAllowed.map { $0 ? "Allowed" : "Not allowed" } ?? "Not known")
                if isAllowed != true {
                    Button("Open") { droplet.openAccessSettings(pane) }
                        .dropletSettingsButton(compact: true)
                }
            }
        }
    }
}
