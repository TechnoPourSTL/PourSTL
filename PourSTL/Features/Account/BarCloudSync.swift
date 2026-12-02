import Foundation
import Observation
import SwiftData

enum BarSyncError: Error {
    case invalidResponse
    case conflict
    case serviceUnavailable
}

@MainActor
@Observable
final class BarCloudSync {
    enum Status: Equatable {
        case idle
        case syncing
        case synced
        case failed
        case importing
    }

    private(set) var status: Status = .idle

    private let transport: BarSyncTransport?
    private let defaults: UserDefaults
    private var activeAccountID: UUID?
    private var epoch = UUID()
    private var lastPoll: Date?
    private var retryAfter: Date?
    private static let importOwner = "pourstl.legacyImport.owner"
    private static let importCompleted = "pourstl.legacyImport.completed"

    init() {
        transport = PourAccountConfiguration(bundle: .main).map { BarSyncTransport(configuration: $0) }
        defaults = .standard
    }

    func activate(accountID: UUID?) {
        guard activeAccountID != accountID else { return }
        activeAccountID = accountID
        epoch = UUID()
        lastPoll = nil
        retryAfter = nil
        status = .idle
    }

    func reportConnectivityIssue(for accountID: UUID) {
        guard !Task.isCancelled, accountID == activeAccountID, !isBusy else { return }
        status = .failed
    }

    func hasLegacyData(in source: ModelContainer, for accountID: UUID) -> Bool {
        guard transport != nil, !defaults.bool(forKey: Self.importCompleted),
              isEligibleToImport(for: accountID) else { return false }
        return (try? BarSyncLocalStore(source).hasLegacyValues()) ?? false
    }

    func synchronize(
        account: AccountAuthorization,
        container: ModelContainer,
        force: Bool = false
    ) async {
        guard let transport, account.accountID == activeAccountID, !isBusy, !Task.isCancelled else { return }
        let run = epoch
        let store = BarSyncLocalStore(container)
        do {
            if !force {
                if let retryAfter, retryAfter > Date() { return }
                if let lastPoll, Date().timeIntervalSince(lastPoll) < 20 {
                    let hasChanges = try store.snapshot().hasLocalChanges
                    if !hasChanges { return }
                }
            }
            status = .syncing
            let records = try await transport.fetchRecords(account: account)
            try checkCurrent(account, run: run)
            try await reconcile(records, account: account, run: run, store: store, transport: transport)
            try checkCurrent(account, run: run)
            status = .synced
            lastPoll = Date()
            retryAfter = nil
        } catch {
            handle(error, run: run)
        }
    }

    @discardableResult
    func importLegacy(
        account: AccountAuthorization,
        from source: ModelContainer,
        to container: ModelContainer
    ) async -> Bool {
        guard let transport, account.accountID == activeAccountID, !isBusy, !Task.isCancelled,
              !defaults.bool(forKey: Self.importCompleted),
              isEligibleToImport(for: account.accountID) else { return false }
        let run = epoch
        status = .importing
        do {
            let values = try BarSyncLocalStore(source).legacyValues()
            guard !values.isEmpty else {
                status = .idle
                return false
            }
            // Reserve this device's previous local data for the account that
            // confirmed the import, even if a partially uploaded attempt fails.
            defaults.set(account.accountID.uuidString, forKey: Self.importOwner)

            var remote = try await transport.fetchRecords(account: account)
            try checkCurrent(account, run: run)
            for key in values.keys.sorted() where remote[key] == nil {
                let uploaded = try await transport.writeRecord(
                    key, payload: values[key], expectedRevision: 0, account: account
                )
                try checkCurrent(account, run: run)
                remote[key] = uploaded
            }

            try await reconcile(
                remote, account: account, run: run,
                store: BarSyncLocalStore(container), transport: transport
            )
            try checkCurrent(account, run: run)
            defaults.set(true, forKey: Self.importCompleted)
            lastPoll = Date()
            retryAfter = nil
            status = .synced
            return true
        } catch {
            handle(error, run: run)
            return false
        }
    }

    private var isBusy: Bool { status == .syncing || status == .importing }

    private func isEligibleToImport(for accountID: UUID) -> Bool {
        guard let savedOwner = defaults.string(forKey: Self.importOwner) else { return true }
        return UUID(uuidString: savedOwner) == accountID
    }

    private func checkCurrent(_ account: AccountAuthorization, run: UUID) throws {
        try Task.checkCancellation()
        guard run == epoch, account.accountID == activeAccountID else { throw CancellationError() }
    }

    private func handle(_ error: Error, run: UUID) {
        guard run == epoch else { return }
        if Task.isCancelled || error is CancellationError {
            status = .idle
        } else {
            status = .failed
            retryAfter = Date().addingTimeInterval(15)
        }
    }

    private func reconcile(
        _ remote: [BarSyncKey: BarSyncRecord],
        account: AccountAuthorization,
        run: UUID,
        store: BarSyncLocalStore,
        transport: BarSyncTransport
    ) async throws {
        let local = try store.snapshot()
        let pending = Set(local.values.keys).union(local.checkpoints.keys).union(remote.keys)
        var writes: [(key: BarSyncKey, payload: BarSyncPayload?, revision: Int64)] = []
        for key in pending.sorted() {
            // An older app may lack a classic introduced by a newer device.
            // Preserve its favorite on the server until this catalog can apply it.
            if key.collection == .favorites, !local.favoriteKeys.contains(key) { continue }
            let checkpoint = local.checkpoints[key]
            let server = remote[key]
            let payload = local.values[key]
            if try local.hasLocalChanges(for: key) {
                if let server, server.payload == payload {
                    // A previous request may have succeeded after the app lost
                    // its response. The matching server record needs no rewrite.
                    if server.revision != checkpoint?.revision {
                        try store.acknowledge(server, replacingLocalValue: false, checkpoint: checkpoint)
                    }
                } else {
                    writes.append((key, payload, server?.revision ?? 0))
                }
            } else if let server, server.revision != checkpoint?.revision {
                try store.acknowledge(server, replacingLocalValue: server.payload != payload, checkpoint: checkpoint)
            }
        }

        var hasConflict = false
        for write in writes {
            try checkCurrent(account, run: run)
            do {
                let uploaded = try await transport.writeRecord(
                    write.key, payload: write.payload, expectedRevision: write.revision, account: account
                )
                try checkCurrent(account, run: run)
                try store.acknowledge(uploaded, replacingLocalValue: false, checkpoint: local.checkpoints[write.key])
            } catch BarSyncError.conflict {
                // Keep the edit pending and let unrelated records finish syncing.
                hasConflict = true
            }
        }
        if hasConflict { throw BarSyncError.conflict }
    }
}

private struct BarSyncTransport {
    let configuration: PourAccountConfiguration
    private let pageSize = 200

    func fetchRecords(account: AccountAuthorization) async throws -> [BarSyncKey: BarSyncRecord] {
        var records: [BarSyncKey: BarSyncRecord] = [:]
        var cursor: BarSyncKey?
        while true {
            var query = [
                URLQueryItem(name: "select", value: "user_id,collection,record_id,payload,revision"),
                URLQueryItem(name: "user_id", value: "eq." + account.accountID.uuidString.lowercased()),
                URLQueryItem(name: "order", value: "collection.asc,record_id.asc"),
                URLQueryItem(name: "limit", value: String(pageSize)),
            ]
            if let cursor {
                let collection = cursor.collection.rawValue
                query.append(URLQueryItem(
                    name: "or", value: "(collection.gt.\(collection),and(collection.eq.\(collection),record_id.gt.\(cursor.id)))"
                ))
            }
            let url = configuration.baseURL.appendingPathComponent("rest/v1/pourstl_sync_records")
            guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                throw BarSyncError.invalidResponse
            }
            components.queryItems = query
            guard let pageURL = components.url else { throw BarSyncError.invalidResponse }
            let data = try await send(request(url: pageURL, account: account))
            let page = try JSONDecoder().decode([BarSyncRecord].self, from: data)
            for record in page {
                guard Self.isValid(record, for: account) else { throw BarSyncError.invalidResponse }
                records[record.key] = record
            }
            if page.count < pageSize { return records }
            guard let last = page.last?.key, last != cursor else { throw BarSyncError.invalidResponse }
            cursor = last
        }
    }

    func writeRecord(
        _ key: BarSyncKey, payload: BarSyncPayload?, expectedRevision: Int64, account: AccountAuthorization
    ) async throws -> BarSyncRecord {
        let url = configuration.baseURL.appendingPathComponent("rest/v1/rpc/pourstl_write_sync_record")
        var request = request(url: url, account: account)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Write(
            key: key, payload: payload, expectedRevision: expectedRevision
        ))
        let data = try await send(request)
        let record = try JSONDecoder().decode(BarSyncRecord.self, from: data)
        guard record.key == key, record.revision > expectedRevision, Self.isValid(record, for: account) else {
            throw BarSyncError.invalidResponse
        }
        return record
    }

    private static func isValid(_ record: BarSyncRecord, for account: AccountAuthorization) -> Bool {
        record.ownerID == account.accountID && record.revision > 0
            && record.key.id.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
    }

    private func request(url: URL, account: AccountAuthorization) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue(configuration.publishableKey, forHTTPHeaderField: "apikey")
        request.setValue("Bearer \(account.accessToken)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw BarSyncError.invalidResponse }
        if status == 409 { throw BarSyncError.conflict }
        guard (200...299).contains(status) else { throw BarSyncError.serviceUnavailable }
        return data
    }

    private struct Write: Encodable {
        let key: BarSyncKey
        let payload: BarSyncPayload?
        let expectedRevision: Int64

        private enum CodingKeys: String, CodingKey {
            case collection = "p_collection"
            case id = "p_record_id"
            case payload = "p_payload"
            case expectedRevision = "p_expected_revision"
        }

        func encode(to encoder: Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try fields.encode(key.collection, forKey: .collection)
            try fields.encode(key.id, forKey: .id)
            try fields.encode(payload, forKey: .payload)
            try fields.encode(expectedRevision, forKey: .expectedRevision)
        }
    }
}
