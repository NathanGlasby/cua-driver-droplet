//
//  FolderWatcher.swift
//  Cuadriver
//
//  Says when something appears in or leaves the driver's folder, so a driver
//  that starts is noticed at once and one that is off costs nothing.
//

import Foundation

@MainActor
final class FolderWatcher {
    private var source: DispatchSourceFileSystemObject?
    private let path: String

    init(path: String) { self.path = path }

    var isWatching: Bool { source != nil }

    /// False when the folder does not exist, which it does not before the
    /// driver's first run.
    @discardableResult
    func start(_ handler: @escaping @MainActor () -> Void) -> Bool {
        guard source == nil else { return true }
        let descriptor = open(path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return false }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .delete, .rename], queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                // A replaced folder needs a new watch; the next poll starts it.
                if let data = self?.source?.data, !data.isDisjoint(with: [.delete, .rename]) { self?.stop() }
                handler()
            }
        }
        source.setCancelHandler { close(descriptor) }
        self.source = source
        source.activate()
        return true
    }

    func stop() {
        source?.cancel()
        source = nil
    }
}
