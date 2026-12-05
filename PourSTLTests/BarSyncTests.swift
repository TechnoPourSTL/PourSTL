import Foundation
import SwiftData
import XCTest
@testable import PourSTL

@MainActor
final class BarSyncTests: XCTestCase {
    func testImportKeysStayStableForSeparateRowsAndDoNotChangeLegacyStore() throws {
        let legacy = try makeStore()
        let first = InventoryItem(name: "London Dry Gin")
        let second = InventoryItem(name: "London Dry Gin")
        legacy.mainContext.insert(first)
        legacy.mainContext.insert(second)
        try legacy.mainContext.save()

        let store = BarSyncLocalStore(legacy)
        let initial = try store.legacyValues()
        let retry = try store.legacyValues()

        XCTAssertTrue(try store.hasLegacyValues())
        XCTAssertEqual(initial, retry)
        XCTAssertEqual(initial.count, 2)
        XCTAssertTrue(initial.keys.allSatisfy { $0.id.hasPrefix("legacy-") })
        XCTAssertNil(first.syncID)
        XCTAssertNil(second.syncID)
        XCTAssertFalse(legacy.mainContext.hasChanges)
    }

    func testRemoteTombstoneRemovesLocalRecordAndPersistsRevision() throws {
        let container = try makeStore()
        let store = BarSyncLocalStore(container)
        let key = BarSyncKey(collection: .shopping, id: "shopping-record")
        let item = ShoppingListItem(name: "Lime")
        item.syncID = key.id
        container.mainContext.insert(item)
        try container.mainContext.save()
        let remote = try decodeShoppingRecord(id: key.id, revision: 2, payload: nil)

        try store.acknowledge(remote, replacingLocalValue: true, checkpoint: nil)
        let snapshot = try store.snapshot()

        XCTAssertNil(snapshot.values[key])
        XCTAssertEqual(snapshot.checkpoints[key]?.revision, 2)
        XCTAssertFalse(try snapshot.hasLocalChanges(for: key))
    }

    func testAcknowledgingOlderUploadPreservesLocalEdit() throws {
        let container = try makeStore()
        let store = BarSyncLocalStore(container)
        let key = BarSyncKey(collection: .shopping, id: "shopping-record")
        let item = ShoppingListItem(name: "Lime")
        item.syncID = key.id
        container.mainContext.insert(item)
        try container.mainContext.save()
        let sent = BarSyncShopping(item)
        let response = try decodeShoppingRecord(id: key.id, revision: 1, payload: sent)
        item.isPurchased = true

        try store.acknowledge(response, replacingLocalValue: false, checkpoint: nil)
        let snapshot = try store.snapshot()
        guard let value = snapshot.values[key], case .shopping(let current) = value else {
            return XCTFail("Expected the local shopping item")
        }

        XCTAssertTrue(current.isPurchased)
        XCTAssertEqual(snapshot.checkpoints[key]?.revision, 1)
        XCTAssertTrue(try snapshot.hasLocalChanges(for: key))
    }

    private func makeStore() throws -> ModelContainer {
        let schema = Schema([
            Recipe.self, IngredientLine.self, InventoryItem.self,
            ShoppingListItem.self, Venue.self, BarSyncCheckpoint.self,
        ])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func decodeShoppingRecord(id: String, revision: Int64, payload: BarSyncShopping?) throws -> BarSyncRecord {
        let payloadObject: Any
        if let payload {
            payloadObject = try JSONSerialization.jsonObject(with: JSONEncoder().encode(payload))
        } else {
            payloadObject = NSNull()
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "collection": "shopping",
            "record_id": id,
            "revision": revision,
            "user_id": UUID().uuidString,
            "payload": payloadObject,
        ])
        return try JSONDecoder().decode(BarSyncRecord.self, from: data)
    }
}
