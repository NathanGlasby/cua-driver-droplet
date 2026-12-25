//
//  Settings.swift
//  Cuadriver
//
//  What the user chose, saved through Droppy's preferences for this droplet.
//  Decoded field by field, so a setting added later never resets the others,
//  and the choices made in 1.x carry over.
//

import Foundation

struct CuadriverSettings: Codable, Equatable, Sendable {
    /// The pointer beside the notch while agents work.
    var showsInNotch = true
    /// A card when an app comes to the front while an agent works.
    var announcesFront = true
    /// A small card when an agent opens an app behind your windows, or gives
    /// the front back.
    var announcesBackground = true
    /// How long after its last action an agent still counts as working.
    var grace = Grace.thirtySeconds
    /// Lets `…/cuadriver/stop` stop agents without asking first.
    var stopsFromLinks = false

    init() {}

    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        let old = try decoder.container(keyedBy: OldKeys.self)
        let standard = CuadriverSettings()
        showsInNotch = (try? saved.decode(Bool.self, forKey: .showsInNotch)) ?? standard.showsInNotch
        announcesFront = (try? saved.decode(Bool.self, forKey: .announcesFront))
            ?? (try? old.decode(Bool.self, forKey: .announcesAgents)) ?? standard.announcesFront
        announcesBackground = (try? saved.decode(Bool.self, forKey: .announcesBackground))
            ?? (try? old.decode(Bool.self, forKey: .announcesAgents)) ?? standard.announcesBackground
        grace = (try? saved.decode(Grace.self, forKey: .grace))
            ?? (try? old.decode(Grace.self, forKey: .drivingWindow)) ?? standard.grace
        stopsFromLinks = (try? saved.decode(Bool.self, forKey: .stopsFromLinks)) ?? standard.stopsFromLinks
    }

    private enum CodingKeys: String, CodingKey {
        case showsInNotch, announcesFront, announcesBackground, grace, stopsFromLinks
    }

    private enum OldKeys: String, CodingKey { case announcesAgents, drivingWindow }
}

/// Agents pause to think between actions. Long enough that the notch does not
/// flicker, short enough that it clears soon after the work is done.
enum Grace: Int, CaseIterable, Codable, Sendable {
    case fifteenSeconds = 15
    case thirtySeconds = 30
    case oneMinute = 60
    case twoMinutes = 120

    var seconds: TimeInterval { TimeInterval(rawValue) }

    var title: String {
        switch self {
        case .fifteenSeconds: return "15 seconds"
        case .thirtySeconds: return "30 seconds"
        case .oneMinute: return "1 minute"
        case .twoMinutes: return "2 minutes"
        }
    }
}
