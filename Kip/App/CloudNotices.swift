import CloudKit
import KipKit
import os

/// Carries notices to your closed iPhone and iPad through your own iCloud (kip#134).
///
/// Kip on the Mac writes a small record into the private part of iCloud that belongs to you, and
/// each iPhone or iPad has asked iCloud to show a notification for a new one. So Apple delivers
/// it like any app's, with Kip closed, and nobody runs a server. The record says only what kind
/// of news it is (see `Notice`); its name says which conversation a tap opens.
///
/// It needs the iCloud capability, which only a build signed for it has
/// (Config/Notices.xcconfig). In any other build this is off, and nothing here runs.
enum CloudNotices {
    static let recordType = "Notice"
    private static let log = Logger(subsystem: "com.toddw.Kip", category: "notices")

    /// nil in a build without the capability: making a container then stops the app.
    static let container: CKContainer? = {
        guard ProcessInfo.processInfo.environment["KIP_DEMO"] != "1",
              let id = Bundle.main.object(forInfoDictionaryKey: "KipCloudContainer") as? String,
              id.hasPrefix("iCloud.") else { return nil }
        return CKContainer(identifier: id)
    }()

    static var isOn: Bool { container != nil }

    /// Whether this device is signed in to iCloud. nil when iCloud can't say right now.
    static func hasAccount() async -> Bool? {
        switch try? await container?.accountStatus() {
        case .available?: return true
        case .noAccount?, .restricted?: return false
        default: return nil
        }
    }

    /// The notice a notification from iCloud is about. nil for any other notification.
    static func notice(in userInfo: [AnyHashable: Any]) -> Notice? {
        change(in: userInfo)?.notice
    }

    /// The notice, and whether it was taken back.
    static func change(in userInfo: [AnyHashable: Any]) -> (notice: Notice, gone: Bool)? {
        guard userInfo["ck"] != nil,
              let query = CKNotification(fromRemoteNotificationDictionary: userInfo) as? CKQueryNotification,
              let name = query.recordID?.recordName, let notice = Notice(name: name) else { return nil }
        return (notice, query.queryNotificationReason == .recordDeleted)
    }

    // MARK: On the iPhone and iPad

    /// Asks iCloud to show each new notice on this device, and to say quietly when one is taken
    /// back. Asking again changes nothing.
    static func subscribe() async throws {
        guard let database = container?.privateCloudDatabase else { return }
        do {
            try await save(subscriptions(), in: database)
        } catch let error as CKError where [.unknownItem, .invalidArguments, .serverRejectedRequest].contains(error.code) {
            // While Kip is in development, iCloud first learns what a notice is from one, and the
            // Mac may not have sent any yet.
            let sample = CKRecord(recordType: recordType, recordID: CKRecord.ID(recordName: "setup"))
            let words = "Kip"
            sample["title"] = words
            sample["body"] = words
            _ = try? await database.save(sample)
            _ = try? await database.deleteRecord(withID: sample.recordID)
            try await save(subscriptions(), in: database)
        }
        log.info("This device hears notices")
    }

    private static func save(_ subscriptions: [CKSubscription], in database: CKDatabase) async throws {
        let (saved, _) = try await database.modifySubscriptions(saving: subscriptions, deleting: [])
        for (_, result) in saved { _ = try result.get() }
    }

    private static func subscriptions() -> [CKSubscription] {
        let shown = CKQuerySubscription(recordType: recordType, predicate: NSPredicate(value: true),
                                        subscriptionID: "notice-shown", options: .firesOnRecordCreation)
        let words = CKSubscription.NotificationInfo()
        // The words are the record's own. The key is a plain "%1$@", in Localizable.xcstrings.
        words.titleLocalizationKey = "%1$@"
        words.titleLocalizationArgs = ["title"]
        words.alertLocalizationKey = "%1$@"
        words.alertLocalizationArgs = ["body"]
        words.soundName = "default"
        shown.notificationInfo = words

        let gone = CKQuerySubscription(recordType: recordType, predicate: NSPredicate(value: true),
                                       subscriptionID: "notice-gone", options: .firesOnRecordDeletion)
        let quiet = CKSubscription.NotificationInfo()
        quiet.shouldSendContentAvailable = true
        gone.notificationInfo = quiet
        return [shown, gone]
    }
}

/// On the Mac: writes notices into your iCloud, and takes them out again.
@MainActor
final class CloudNoticeCarrier: NoticeCarrier {
    private let database: CKDatabase

    init(container: CKContainer) {
        database = container.privateCloudDatabase
    }

    func send(_ notice: Notice) async throws {
        let record = CKRecord(recordType: CloudNotices.recordType, recordID: CKRecord.ID(recordName: notice.name))
        record["title"] = notice.title
        record["body"] = notice.body
        do {
            _ = try await database.save(record)
        } catch let error as CKError where error.code == .serverRecordChanged {
            // Another Mac of yours told it already.
        }
    }

    func takeBack(_ notice: Notice) async throws {
        do {
            _ = try await database.deleteRecord(withID: CKRecord.ID(recordName: notice.name))
        } catch let error as CKError where error.code == .unknownItem {
            // Already gone.
        }
    }
}
