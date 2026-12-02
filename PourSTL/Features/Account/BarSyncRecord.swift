import Foundation
import SwiftData

enum BarSyncCollection: String, Codable, CaseIterable {
    case recipes, favorites, inventory, shopping
}

struct BarSyncKey: Hashable, Comparable {
    let collection: BarSyncCollection
    let id: String

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.collection.rawValue, lhs.id) < (rhs.collection.rawValue, rhs.id)
    }
}

/// Tracks the last known server value in the same store as the user-visible
/// records. Applying a download and updating its checkpoint are one save.
@Model
final class BarSyncCheckpoint {
    var collection: String
    var recordID: String
    var revision: Int64
    var payload: Data?

    init(key: BarSyncKey, revision: Int64, payload: Data?) {
        collection = key.collection.rawValue
        recordID = key.id
        self.revision = revision
        self.payload = payload
    }
}

struct BarSyncRecord: Decodable {
    let key: BarSyncKey
    let ownerID: UUID
    let revision: Int64
    let payload: BarSyncPayload?

    private enum CodingKeys: String, CodingKey {
        case ownerID = "user_id"
        case collection
        case recordID = "record_id"
        case revision, payload
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let collection = try fields.decode(BarSyncCollection.self, forKey: .collection)
        key = BarSyncKey(collection: collection, id: try fields.decode(String.self, forKey: .recordID))
        ownerID = try fields.decode(UUID.self, forKey: .ownerID)
        revision = try fields.decode(Int64.self, forKey: .revision)
        payload = try fields.decodeNil(forKey: .payload) ? nil : BarSyncPayload(
            from: fields.superDecoder(forKey: .payload), collection: collection
        )
    }
}

enum BarSyncPayload: Encodable, Equatable {
    case recipe(BarSyncRecipe)
    case favorite(BarSyncFavorite)
    case inventory(BarSyncInventory)
    case shopping(BarSyncShopping)

    init(from decoder: Decoder, collection: BarSyncCollection) throws {
        let value = try decoder.singleValueContainer()
        switch collection {
        case .recipes: self = .recipe(try value.decode(BarSyncRecipe.self))
        case .favorites: self = .favorite(try value.decode(BarSyncFavorite.self))
        case .inventory: self = .inventory(try value.decode(BarSyncInventory.self))
        case .shopping: self = .shopping(try value.decode(BarSyncShopping.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .recipe(let recipe): try value.encode(recipe)
        case .favorite(let favorite): try value.encode(favorite)
        case .inventory(let inventory): try value.encode(inventory)
        case .shopping(let shopping): try value.encode(shopping)
        }
    }

    func checkpointData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}

struct BarSyncRecipe: Codable, Equatable {
    let name: String
    let glassType: String
    let method: String
    let instructions: String
    let garnish: String?
    let tags: [String]
    let isFavorite: Bool
    let notes: String?
    let menuPrice: Double?
    let createdAt: Date
    let ingredients: [Ingredient]

    struct Ingredient: Codable, Equatable {
        let name: String
        let amount: Double
        let unit: String
        let note: String?
        let isOptional: Bool
        let position: Int

        init(_ line: IngredientLine) {
            name = line.name
            amount = line.amount
            unit = line.unit
            note = line.note
            isOptional = line.isOptional
            position = line.position
        }

        func makeIngredient() -> IngredientLine {
            IngredientLine(name: name, amount: amount, unit: unit, note: note, isOptional: isOptional, position: position)
        }
    }

    init(_ recipe: Recipe) {
        name = recipe.name
        glassType = recipe.glassType
        method = recipe.method
        instructions = recipe.instructions
        garnish = recipe.garnish
        tags = recipe.tags
        isFavorite = recipe.isFavorite
        notes = recipe.notes
        menuPrice = recipe.menuPrice
        createdAt = recipe.createdAt
        ingredients = recipe.sortedIngredients.map(Ingredient.init)
    }

    func apply(to recipe: Recipe, context: ModelContext) {
        recipe.name = name
        recipe.glassType = glassType
        recipe.method = method
        recipe.instructions = instructions
        recipe.garnish = garnish
        recipe.tags = tags
        recipe.isCustom = true
        recipe.isFavorite = isFavorite
        recipe.notes = notes
        recipe.menuPrice = menuPrice
        recipe.createdAt = createdAt
        if recipe.sortedIngredients.map(Ingredient.init) != ingredients {
            let oldIngredients = recipe.ingredients
            recipe.ingredients = ingredients.map { $0.makeIngredient() }
            oldIngredients.forEach { context.delete($0) }
        }
    }
}

struct BarSyncFavorite: Codable, Equatable {
    let name: String
}

struct BarSyncInventory: Codable, Equatable {
    let name: String
    let category: String
    let isInStock: Bool
    let isLowStock: Bool
    let barcode: String?
    let quantity: Double?
    let bottleCost: Double?
    let lowStockThreshold: Double?
    let reorderPackageUnit: String?
    let canonicalOverride: String?
    let createdAt: Date

    init(_ item: InventoryItem) {
        name = item.name
        category = item.category
        isInStock = item.isInStock
        isLowStock = item.isLowStock
        barcode = item.barcode
        quantity = item.quantity
        bottleCost = item.bottleCost
        lowStockThreshold = item.lowStockThreshold
        reorderPackageUnit = item.reorderPackageUnit
        canonicalOverride = item.canonicalOverride
        createdAt = item.createdAt
    }

    func apply(to item: InventoryItem) {
        item.name = name
        item.category = category
        item.isInStock = isInStock
        item.isLowStock = isLowStock
        item.barcode = barcode
        item.quantity = quantity
        item.bottleCost = bottleCost
        item.lowStockThreshold = lowStockThreshold
        item.reorderPackageUnit = reorderPackageUnit
        item.canonicalOverride = canonicalOverride
        item.createdAt = createdAt
    }
}

struct BarSyncShopping: Codable, Equatable {
    let name: String
    let canonicalName: String
    let isPurchased: Bool
    let sourceRecipeName: String?
    let additionalSourceRecipeNames: [String]?
    let createdAt: Date

    init(_ item: ShoppingListItem) {
        name = item.name
        canonicalName = item.canonicalName
        isPurchased = item.isPurchased
        sourceRecipeName = item.sourceRecipeName
        additionalSourceRecipeNames = item.additionalSourceRecipeNames
        createdAt = item.createdAt
    }

    func apply(to item: ShoppingListItem) {
        item.name = name
        item.canonicalName = canonicalName
        item.isPurchased = isPurchased
        item.sourceRecipeName = sourceRecipeName
        item.additionalSourceRecipeNames = additionalSourceRecipeNames
        item.createdAt = createdAt
    }
}
