import Foundation
import IceCream
import CloudKit

/// The only owner of `SyncEngine`.
@MainActor
final class SyncCoordinator {
    static let shared = SyncCoordinator()

    private var engine: SyncEngine?

    private init() {}

    func startIfEnabled() {
        guard UserDefaultsService.get(key: .cloudSync) else { return }
        engine = SyncEngine(objects: [
            SyncObject(type: AccountObject.self)
        ])
    }

    func start(pull: Bool) {
        let engine = SyncEngine(objects: [
            SyncObject(type: AccountObject.self)
        ])
        self.engine = engine
        if pull { engine.pull() }
        engine.pushAll()
    }

    func stop() {
        engine = nil
    }

    func pull() {
        engine?.pull()
    }

    func pushAll() {
        engine?.pushAll()
    }

    func deleteRemoteData() async throws {
        stop()
        try await CloudKitService.deleteAllAccounts()
        try await CloudKitService.deleteAllVaultMetadata()
    }

    func handleRemoteNotification(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard let dict = userInfo as? [String: NSObject],
              let notification = CKNotification(fromRemoteNotificationDictionary: dict),
              let subscriptionID = notification.subscriptionID,
              IceCreamSubscription.allIDs.contains(subscriptionID) else { return false }
        NotificationCenter.default.post(name: Notifications.cloudKitDataDidChangeRemotely.name, object: nil, userInfo: userInfo)
        return true
    }
}
