import CryptoKit
import Foundation
import SwiftData

@MainActor
struct BarSyncLocalStore {
    struct Snapshot {
        let values: [BarSyncKey: BarSyncPayload]
        let checkpoints: [BarSyncKey: BarSyncCheckpoint]
        let favoriteKeys: Set<BarSyncKey>

        func hasLocalChanges(for key: BarSyncKey) throws -> Bool {
            let current = try values[key]?.checkpointData()
            return current != checkpoints[key]?.payload
        }

        var hasLocalChanges: Bool {
            get throws {
                let keys = Set(values.keys).union(checkpoints.keys)
                return try keys.contains { key in
                    if key.collection == .favorites, !favoriteKeys.contains(key) { return false }
                    return try hasLocalChanges(for: key)
                }
            }
        }
    }

    let context: ModelContext

    init(_ container: ModelContainer) {
        context = container.mainContext
    }

    func snapshot() throws -> Snapshot {
        try SeedData.seedIfNeeded(in: context)
        let (values, favoriteKeys) = try readValues(inLegacyStore: false)
        let saved = try context.fetch(FetchDescriptor<BarSyncCheckpoint>())
        var checkpoints: [BarSyncKey: BarSyncCheckpoint] = [:]
        for record in saved {
            guard let collection = BarSyncCollection(rawValue: record.collection) else { continue }
            let key = BarSyncKey(collection: collection, id: record.recordID)
            checkpoints[key] = record
        }
        if context.hasChanges { try context.save() }
        return Snapshot(values: values, checkpoints: checkpoints, favoriteKeys: favoriteKeys)
    }

    func hasLegacyValues() throws -> Bool {
        let recipes = FetchDescriptor<Recipe>(predicate: #Predicate { $0.isCustom || $0.isFavorite })
        return try context.fetchCount(recipes) > 0
            || context.fetchCount(FetchDescriptor<InventoryItem>()) > 0
            || context.fetchCount(FetchDescriptor<ShoppingListItem>()) > 0
    }

    func legacyValues() throws -> [BarSyncKey: BarSyncPayload] {
        try readValues(inLegacyStore: true).values
    }

    /// Saves the incoming record and its server revision together. Upload
    /// acknowledgements only advance the checkpoint, preserving edits made
    /// while the request was in flight for the next synchronization pass.
    func acknowledge(
        _ record: BarSyncRecord,
        replacingLocalValue: Bool,
        checkpoint: BarSyncCheckpoint?
    ) throws {
        let data = try record.payload?.checkpointData()
        if context.hasChanges { try context.save() }
        do {
            if replacingLocalValue { try apply(record) }
            if let checkpoint {
                checkpoint.revision = record.revision
                checkpoint.payload = data
            } else {
                context.insert(BarSyncCheckpoint(key: record.key, revision: record.revision, payload: data))
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private func readValues(inLegacyStore: Bool) throws -> (
        values: [BarSyncKey: BarSyncPayload], favoriteKeys: Set<BarSyncKey>
    ) {
        var values: [BarSyncKey: BarSyncPayload] = [:]
        var favoriteKeys: Set<BarSyncKey> = []
        for recipe in try context.fetch(FetchDescriptor<Recipe>()) {
            if recipe.isCustom {
                let id = try syncID(recipe, existing: recipe.remoteID, legacy: inLegacyStore)
                if !inLegacyStore, recipe.remoteID != id { recipe.remoteID = id }
                values[BarSyncKey(collection: .recipes, id: id)] = .recipe(BarSyncRecipe(recipe))
            } else {
                let key = Self.favoriteKey(recipe.name)
                favoriteKeys.insert(key)
                if recipe.isFavorite {
                    values[key] = .favorite(BarSyncFavorite(name: recipe.name))
                }
            }
        }
        for item in try context.fetch(FetchDescriptor<InventoryItem>()) {
            let id = try syncID(item, existing: item.syncID, legacy: inLegacyStore)
            if !inLegacyStore, item.syncID != id { item.syncID = id }
            values[BarSyncKey(collection: .inventory, id: id)] = .inventory(BarSyncInventory(item))
        }
        for item in try context.fetch(FetchDescriptor<ShoppingListItem>()) {
            let id = try syncID(item, existing: item.syncID, legacy: inLegacyStore)
            if !inLegacyStore, item.syncID != id { item.syncID = id }
            values[BarSyncKey(collection: .shopping, id: id)] = .shopping(BarSyncShopping(item))
        }
        return (values, favoriteKeys)
    }

    private func syncID(
        _ model: any PersistentModel,
        existing: String?,
        legacy: Bool
    ) throws -> String {
        if let existing, !existing.isEmpty { return existing }
        if !legacy { return UUID().uuidString.lowercased() }

        // Based on the persisted row identity rather than item contents:
        // identical bottles stay separate and retries upload the same keys.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(model.persistentModelID)
        return "legacy-" + Self.digest(data)
    }

    private static func favoriteKey(_ name: String) -> BarSyncKey {
        let normalized = name.precomposedStringWithCanonicalMapping.lowercased()
        return BarSyncKey(collection: .favorites, id: digest(Data(normalized.utf8)))
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func apply(_ record: BarSyncRecord) throws {
        let id: String? = record.key.id
        switch (record.key.collection, record.payload) {
        case (.recipes, .recipe(let value)):
            let items = try context.fetch(FetchDescriptor<Recipe>(
                predicate: #Predicate { $0.remoteID == id && $0.isCustom }
            ))
            let recipe = items.first ?? Recipe(isCustom: true)
            if items.isEmpty {
                recipe.remoteID = id
                context.insert(recipe)
            }
            value.apply(to: recipe, context: context)
        case (.recipes, nil):
            let items = try context.fetch(FetchDescriptor<Recipe>(
                predicate: #Predicate { $0.remoteID == id && $0.isCustom }
            ))
            items.forEach { context.delete($0) }
        case (.favorites, let value):
            let classics = try context.fetch(FetchDescriptor<Recipe>(predicate: #Predicate { !$0.isCustom }))
            for recipe in classics where Self.favoriteKey(recipe.name) == record.key {
                recipe.isFavorite = value != nil
            }
        case (.inventory, .inventory(let value)):
            let items = try context.fetch(FetchDescriptor<InventoryItem>(predicate: #Predicate { $0.syncID == id }))
            let item = items.first ?? InventoryItem()
            if items.isEmpty {
                item.syncID = id
                context.insert(item)
            }
            value.apply(to: item)
        case (.inventory, nil):
            let items = try context.fetch(FetchDescriptor<InventoryItem>(predicate: #Predicate { $0.syncID == id }))
            items.forEach { context.delete($0) }
        case (.shopping, .shopping(let value)):
            let items = try context.fetch(FetchDescriptor<ShoppingListItem>(predicate: #Predicate { $0.syncID == id }))
            let item = items.first ?? ShoppingListItem()
            if items.isEmpty {
                item.syncID = id
                context.insert(item)
            }
            value.apply(to: item)
        case (.shopping, nil):
            let items = try context.fetch(FetchDescriptor<ShoppingListItem>(predicate: #Predicate { $0.syncID == id }))
            items.forEach { context.delete($0) }
        default:
            throw BarSyncError.invalidResponse
        }
    }
}
