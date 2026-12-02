import Foundation
import SwiftData

// Keep new identifiers optional so existing SwiftData stores migrate without
// assigning private data to an account before the user chooses to import it.

@Model
final class Recipe {
    var name: String = ""
    var glassType: String = ""
    var method: String = ""
    var instructions: String = ""
    var garnish: String? = nil
    var tags: [String] = []
    var isCustom: Bool = false
    var isFavorite: Bool = false
    var notes: String? = nil
    var menuPrice: Double? = nil       // Pro: menu price per serving for pour-cost math
    var remoteID: String? = nil
    var createdAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \IngredientLine.recipe)
    var ingredients: [IngredientLine] = []

    var venue: Venue? = nil

    init(
        name: String = "",
        glassType: String = "",
        method: String = "",
        instructions: String = "",
        garnish: String? = nil,
        tags: [String] = [],
        isCustom: Bool = false
    ) {
        self.name = name
        self.glassType = glassType
        self.method = method
        self.instructions = instructions
        self.garnish = garnish
        self.tags = tags
        self.isCustom = isCustom
    }

    var sortedIngredients: [IngredientLine] {
        ingredients.sorted { $0.position < $1.position }
    }

    /// A detached personal recipe with independent ingredients. Inserting it is
    /// an explicit Save action; creating or cancelling a draft never changes the classic.
    func makeVariation(named variationName: String? = nil) -> Recipe {
        let variation = Recipe(
            name: variationName ?? "\(name) variation",
            glassType: glassType,
            method: method,
            instructions: instructions,
            garnish: garnish,
            tags: tags,
            isCustom: true
        )
        variation.notes = notes
        variation.menuPrice = menuPrice
        variation.ingredients = sortedIngredients.map { line in
            IngredientLine(name: line.name, amount: line.amount, unit: line.unit,
                           note: line.note, isOptional: line.isOptional, position: line.position)
        }
        return variation
    }
}

@Model
final class IngredientLine {
    var name: String = ""
    var amount: Double = 0
    var unit: String = "oz"
    var note: String? = nil
    var isOptional: Bool = false
    var position: Int = 0
    var recipe: Recipe? = nil

    init(name: String = "", amount: Double = 0, unit: String = "oz", note: String? = nil, isOptional: Bool = false, position: Int = 0) {
        self.name = name
        self.amount = amount
        self.unit = unit
        self.note = note
        self.isOptional = isOptional
        self.position = position
    }

    var canonicalName: String {
        IngredientNormalizer.canonicalName(for: name)
    }

    var measure: Measure {
        Measure(amount: amount, unit: BarUnit.parse(unit))
    }
}

@Model
final class InventoryItem {
    var syncID: String? = nil
    var name: String = ""
    var category: String = InventoryCategory.other.rawValue
    var isInStock: Bool = true
    var isLowStock: Bool = false
    var barcode: String? = nil
    var quantity: Double? = nil
    var bottleCost: Double? = nil        // Pro
    var lowStockThreshold: Double? = nil // Pro
    var reorderPackageUnit: String? = nil
    var canonicalOverride: String? = nil // user-mapped canonical ingredient
    var createdAt: Date = Date()

    init(name: String = "", category: InventoryCategory = .other, isInStock: Bool = true) {
        self.name = name
        self.category = category.rawValue
        self.isInStock = isInStock
    }

    var canonicalName: String {
        canonicalOverride ?? IngredientNormalizer.canonicalName(for: name)
    }

    var inventoryCategory: InventoryCategory {
        InventoryCategory(rawValue: category) ?? .other
    }

    var isAvailable: Bool {
        isInStock && quantity != 0
    }

    var stockedPackageQuantity: Double? {
        isAvailable ? quantity : 0
    }

    /// A manual restock supplies availability even when the new quantity is unknown.
    func setAvailability(_ available: Bool) {
        isInStock = available
        if available, quantity == 0 { quantity = nil }
    }

    func setParLevel(onHand: Int, minimum: Int?, packageUnit: String?, updateStockStatus: Bool = true) {
        if updateStockStatus {
            quantity = Double(onHand)
            isInStock = onHand > 0
        }
        if let minimum {
            lowStockThreshold = minimum > 0 ? Double(minimum) : nil
        }
        reorderPackageUnit = packageUnit
    }

    /// Stable identity for barcode matching. Two rows can share a display name;
    /// scans have to update the row that was actually matched.
    var barcodeRowID: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let data = try? encoder.encode(persistentModelID),
           let text = String(data: data, encoding: .utf8),
           !text.isEmpty {
            return text
        }
        return String(describing: persistentModelID)
    }
}

@Model
final class ShoppingListItem {
    var syncID: String? = nil
    var name: String = ""
    var canonicalName: String = ""
    var isPurchased: Bool = false
    var sourceRecipeName: String? = nil
    var additionalSourceRecipeNames: [String]? = nil
    var createdAt: Date = Date()

    init(name: String = "", canonicalName: String? = nil, sourceRecipeName: String? = nil) {
        self.name = name
        self.canonicalName = canonicalName ?? IngredientNormalizer.canonicalName(for: name)
        self.sourceRecipeName = sourceRecipeName
    }

    var sourceRecipeNames: [String] {
        (sourceRecipeName.map { [$0] } ?? []) + (additionalSourceRecipeNames ?? [])
    }

    func addSourceRecipe(_ name: String) {
        guard !sourceRecipeNames.contains(name) else { return }
        additionalSourceRecipeNames = (additionalSourceRecipeNames ?? []) + [name]
    }
}

@Model
final class Venue {
    var name: String = ""
    var isCheckedIn: Bool = false
    var houseSpecNotes: String? = nil
    var createdAt: Date = Date()

    @Relationship(deleteRule: .nullify, inverse: \Recipe.venue)
    var recipes: [Recipe]? = []

    init(name: String = "") {
        self.name = name
    }
}
