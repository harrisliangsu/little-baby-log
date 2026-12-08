import CloudKit
import CoreData
import Foundation
import Observation
import UIKit
import BabyLogKit

/// The "iCloud sync" line in Settings. Driven by events, never by polling: `NSPersistentCloudKitContainer` posts
/// `eventChangedNotification` as each setup / import / export starts and ends, and the iCloud account status is
/// read at launch, when the app comes forward, and when the account changes.
@MainActor
@Observable
final class CloudSyncStatus {
    static let shared = CloudSyncStatus()

    enum State: Equatable {
        /// This build has iCloud turned off (no container).
        case off
        /// Waiting for the account check or the first sync event.
        case checking
        case notSignedIn
        /// Signed in, but iCloud is restricted or can't be reached for a reason that isn't a normal error.
        case unavailable
        case syncing
        case upToDate(lastSync: Date?)
        case error(CloudSyncProblem)
    }

    private(set) var state: State = .checking

    @ObservationIgnored private var persistence: PersistenceController?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var accountStatus: CKAccountStatus?
    @ObservationIgnored private var accountError: CloudSyncProblem?
    @ObservationIgnored private var inFlight = Set<UUID>()
    @ObservationIgnored private var errors: [StoreEventKey: CloudSyncProblem] = [:]
    @ObservationIgnored private var lastSync: Date?
    @ObservationIgnored private var accountCheckID = UUID()
    @ObservationIgnored private var observationID = UUID()

    /// Call once at launch. Safe to call again.
    func start(persistence: PersistenceController) {
        guard !started else { return }
        started = true
        self.persistence = persistence
        let session = observationID
        guard let cloud = persistence.cloudKitContainer else {
            state = .off
            return
        }

        observers.append(NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: cloud, queue: .main
        ) { [weak self] notification in
            let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                as? NSPersistentCloudKitContainer.Event
            guard let event else { return }
            // Pull out plain values before hopping to the main actor.
            let info = EventInfo(
                id: event.identifier,
                storeIdentifier: event.storeIdentifier,
                type: event.type.rawValue,
                ended: event.endDate,
                succeeded: event.succeeded,
                error: event.error
            )
            MainActor.assumeIsolated {
                guard let self, self.observationID == session else { return }
                self.handle(info)
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.observationID == session else { return }
                self.resetSyncEvidence()
                self.refreshAccount()
            }
        })
        refreshAccount()
    }

    /// Forgets the previous container so a replacement store can be watched.
    func stop() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        started = false
        persistence = nil
        observationID = UUID()
        resetSyncEvidence()
    }

    private func resetSyncEvidence() {
        accountCheckID = UUID()
        inFlight.removeAll()
        errors.removeAll()
        lastSync = nil
        accountStatus = nil
        accountError = nil
        state = .checking
    }

    /// Reads the iCloud account status (a cheap, cached call) and recomputes the state.
    func refreshAccount() {
        guard let identifier = persistence?.cloudKitContainerIdentifier else { return }
        let request = UUID()
        accountCheckID = request
        Task {
            do {
                let status = try await CKContainer(identifier: identifier).accountStatus()
                guard accountCheckID == request else { return }
                accountStatus = status
                accountError = nil
            } catch {
                guard accountCheckID == request else { return }
                accountStatus = nil
                accountError = CloudSyncProblem.classify(error)
            }
            recompute()
        }
    }

    // MARK: Events

    private struct StoreEventKey: Hashable {
        var storeIdentifier: String
        var type: Int
    }

    private struct EventInfo {
        var id: UUID
        var storeIdentifier: String
        var type: Int
        var ended: Date?
        var succeeded: Bool
        var error: Error?
    }

    private func handle(_ event: EventInfo) {
        let exchangedData = event.type == NSPersistentCloudKitContainer.EventType.import.rawValue
            || event.type == NSPersistentCloudKitContainer.EventType.export.rawValue
        let key = StoreEventKey(storeIdentifier: event.storeIdentifier, type: event.type)
        if let ended = event.ended {
            inFlight.remove(event.id)
            if event.succeeded {
                errors[key] = nil
                if exchangedData, ended > (lastSync ?? .distantPast) { lastSync = ended }
            } else if let error = event.error {
                errors[key] = CloudSyncProblem.classify(error)
            }
        } else {
            inFlight.insert(event.id)
        }
        recompute()
    }

    private func recompute() {
        guard persistence?.isCloudSyncEnabled == true else {
            state = .off
            return
        }
        if let accountError {
            switch accountError.kind {
            case .notSignedIn: state = .notSignedIn
            case .restricted: state = .unavailable
            default: state = .error(accountError)
            }
            return
        }
        switch accountStatus {
        case .noAccount?:
            state = .notSignedIn
        case .restricted?, .temporarilyUnavailable?, .couldNotDetermine?:
            state = .unavailable
        default:
            if !inFlight.isEmpty {
                state = .syncing
            } else if let problem = errors.values.min(by: { $0.technicalDetails < $1.technicalDetails }) {
                state = .error(problem)
            } else if let lastSync {
                state = .upToDate(lastSync: lastSync)
            } else {
                state = .checking
            }
        }
    }
}
