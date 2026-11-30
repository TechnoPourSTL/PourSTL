import Observation
import StoreKit
import StoreKitTest
import XCTest
@testable import PourSTL

final class ProEntitlementLogicTests: XCTestCase {

    func testProductIDsStayInOneList() {
        XCTAssertEqual(ProProductID.ordered, [
            "bar.pourstl.app.pro.monthly",
            "bar.pourstl.app.pro.yearly",
        ])
        XCTAssertEqual(ProProductID.all, Set(ProProductID.ordered))
        XCTAssertEqual(ProProductID.privacyPolicyURL.absoluteString, "https://pourstl.com/privacy")
        XCTAssertEqual(
            ProProductID.termsOfUseURL.absoluteString,
            "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
        )
    }

    func testStoreKitFileMatchesProductIDs() throws {
        let url = try XCTUnwrap(
            pourStoreKitURL(for: ProEntitlementLogicTests.self),
            "PourSTL.storekit must be copied into the app or test bundle"
        )
        let data = try Data(contentsOf: url)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let groups = try XCTUnwrap(json["subscriptionGroups"] as? [[String: Any]])
        var periods: [String: String] = [:]
        for group in groups {
            let subscriptions = try XCTUnwrap(group["subscriptions"] as? [[String: Any]])
            for subscription in subscriptions {
                let id = try XCTUnwrap(subscription["productID"] as? String)
                periods[id] = subscription["recurringSubscriptionPeriod"] as? String
            }
        }
        XCTAssertEqual(Set(periods.keys), ProProductID.all)
        XCTAssertEqual(periods[ProProductID.monthly], "P1M")
        XCTAssertEqual(periods[ProProductID.yearly], "P1Y")
    }

    func testRevokedTransactionIsNotEntitled() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let snapshot = ProTransactionSnapshot(
            productID: ProProductID.monthly,
            revocationDate: now,
            expirationDate: now.addingTimeInterval(3_600)
        )
        XCTAssertFalse(ProEntitlementDecision.isActive(snapshot, knownProductIDs: ProProductID.all, now: now))
    }

    func testExpirationBoundaryIsNotEntitled() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let expired = ProTransactionSnapshot(
            productID: ProProductID.yearly,
            revocationDate: nil,
            expirationDate: now
        )
        let current = ProTransactionSnapshot(
            productID: ProProductID.monthly,
            revocationDate: nil,
            expirationDate: now.addingTimeInterval(1)
        )
        XCTAssertFalse(ProEntitlementDecision.isActive(expired, knownProductIDs: ProProductID.all, now: now))
        XCTAssertTrue(ProEntitlementDecision.isActive(current, knownProductIDs: ProProductID.all, now: now))
    }

    func testUnknownProductIsNotEntitled() {
        let snapshot = ProTransactionSnapshot(
            productID: "bar.pourstl.app.pro.lifetime",
            revocationDate: nil,
            expirationDate: nil
        )
        XCTAssertFalse(ProEntitlementDecision.isActive(snapshot, knownProductIDs: ProProductID.all, now: Date()))
    }

    func testUpgradedTransactionIsNotEntitled() {
        let snapshot = ProTransactionSnapshot(
            productID: ProProductID.monthly,
            revocationDate: nil,
            expirationDate: Date().addingTimeInterval(3_600),
            isUpgraded: true
        )
        XCTAssertFalse(ProEntitlementDecision.isActive(snapshot, knownProductIDs: ProProductID.all, now: Date()))
    }

    func testActiveGracePeriodKeepsAccessAfterExpiration() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let snapshot = ProTransactionSnapshot(
            productID: ProProductID.monthly,
            revocationDate: nil,
            expirationDate: now.addingTimeInterval(-3_600),
            gracePeriodExpirationDate: now.addingTimeInterval(3_600)
        )
        XCTAssertTrue(ProEntitlementDecision.isActive(snapshot, knownProductIDs: ProProductID.all, now: now))
        XCTAssertEqual(ProEntitlementDecision.accessEndDate(snapshot), now.addingTimeInterval(3_600))
    }

    func testGracePeriodEndAndEarlierGraceDateDoNotKeepAccess() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var snapshot = ProTransactionSnapshot(
            productID: ProProductID.monthly,
            revocationDate: nil,
            expirationDate: now.addingTimeInterval(-3_600),
            gracePeriodExpirationDate: now
        )
        XCTAssertFalse(ProEntitlementDecision.isActive(snapshot, knownProductIDs: ProProductID.all, now: now))
        snapshot.expirationDate = now
        snapshot.gracePeriodExpirationDate = now.addingTimeInterval(-60)
        XCTAssertEqual(ProEntitlementDecision.accessEndDate(snapshot), now)
        XCTAssertFalse(ProEntitlementDecision.isActive(snapshot, knownProductIDs: ProProductID.all, now: now))
    }

    func testGracePeriodCannotOverrideRefundUpgradeOrUnknownProduct() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let inGrace = ProTransactionSnapshot(
            productID: ProProductID.monthly,
            revocationDate: nil,
            expirationDate: now.addingTimeInterval(-3_600),
            gracePeriodExpirationDate: now.addingTimeInterval(3_600)
        )
        var refunded = inGrace
        refunded.revocationDate = now
        var upgraded = inGrace
        upgraded.isUpgraded = true
        var unknown = inGrace
        unknown.productID = "bar.pourstl.app.pro.lifetime"
        for snapshot in [refunded, upgraded, unknown] {
            XCTAssertFalse(ProEntitlementDecision.isActive(snapshot, knownProductIDs: ProProductID.all, now: now))
        }
    }

    func testGracePeriodRequiresVerifiedMatchingStatus() {
        let grace = Date(timeIntervalSince1970: 1_700_003_600)
        let valid = ProRenewalStatusSnapshot(
            isInGracePeriod: true,
            transaction: .init(originalID: 7, productID: ProProductID.monthly),
            renewal: .init(originalTransactionID: 7, gracePeriodExpirationDate: grace)
        )
        func resolve(_ status: ProRenewalStatusSnapshot) -> Date? {
            ProGracePeriod.expirationDate(originalTransactionID: 7, productID: ProProductID.monthly, statuses: [status])
        }
        XCTAssertEqual(resolve(valid), grace)

        var rejected: [String: ProRenewalStatusSnapshot] = [:]
        var status = valid
        status.isInGracePeriod = false
        rejected["billing retry or subscribed state"] = status
        status = valid
        status.transaction = nil
        rejected["unverified transaction"] = status
        status = valid
        status.renewal = nil
        rejected["unverified renewal info"] = status
        status = valid
        status.transaction?.originalID = 8
        rejected["status for another subscription"] = status
        status = valid
        status.renewal?.originalTransactionID = 8
        rejected["renewal info for another subscription"] = status
        status = valid
        status.transaction?.productID = ProProductID.yearly
        rejected["status for another product"] = status
        status = valid
        status.renewal?.gracePeriodExpirationDate = nil
        rejected["no grace period date"] = status
        for (reason, status) in rejected {
            XCTAssertNil(resolve(status), reason)
        }
        XCTAssertNil(ProGracePeriod.expirationDate(originalTransactionID: 7, productID: ProProductID.monthly, statuses: []))
    }

    func testMissingExpirationStaysActiveUntilRevoked() {
        let snapshot = ProTransactionSnapshot(
            productID: ProProductID.yearly,
            revocationDate: nil,
            expirationDate: nil
        )
        XCTAssertTrue(ProEntitlementDecision.isActive(snapshot, knownProductIDs: ProProductID.all, now: Date()))
    }

    func testActiveSetKeepsOnlyCurrentKnownProducts() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let ids = ProEntitlementDecision.activeProductIDs(in: [
            ProTransactionSnapshot(productID: ProProductID.monthly, revocationDate: nil, expirationDate: now.addingTimeInterval(100)),
            ProTransactionSnapshot(productID: ProProductID.yearly, revocationDate: now, expirationDate: nil),
            ProTransactionSnapshot(productID: "other", revocationDate: nil, expirationDate: nil),
        ], knownProductIDs: ProProductID.all, now: now)
        XCTAssertEqual(ids, [ProProductID.monthly])
    }

    func testNoTransactionsMeansNotPro() {
        let ids = ProEntitlementDecision.activeProductIDs(in: [], knownProductIDs: ProProductID.all, now: Date())
        XCTAssertTrue(ids.isEmpty)
    }

    func testFreeOfflineFeaturesAreNeverLocked() {
        XCTAssertTrue(ProGate.freeOffline.isDisjoint(with: ProGate.paid))
        XCTAssertEqual(
            Set(PourCapability.allCases),
            ProGate.freeOffline.union(ProGate.paid)
        )
        XCTAssertTrue(ProGate.freeOffline.contains(.barcodeScanner))
        XCTAssertTrue(ProGate.freeOffline.contains(.venueCheckIn))
        XCTAssertTrue(ProGate.freeOffline.contains(.aiAssistant))
        for capability in ProGate.freeOffline {
            XCTAssertFalse(ProGate.isLocked(capability, isPro: false), capability.rawValue)
        }
        XCTAssertEqual(ProGate.paid, [
            .recipeCosting, .largeBatches, .batchExport, .inventoryOperations, .shoppingInsights,
            .eventPlanner, .menuPricing, .parReorder,
        ])
        for capability in ProGate.paid {
            XCTAssertTrue(ProGate.isLocked(capability, isPro: false), capability.rawValue)
            XCTAssertFalse(ProGate.isLocked(capability, isPro: true), capability.rawValue)
        }
    }

    func testRecipeCostingReusesBottlePriceAcrossVolumeUnits() {
        let oz = RecipeCostLine(ingredient: IngredientLine(name: "Gin", amount: 1, unit: "oz"))
        let ml = RecipeCostLine(ingredient: IngredientLine(name: "Gin", amount: 29.5735, unit: "ml"))
        let unmeasured = RecipeCostLine(ingredient: IngredientLine(name: "Gin", amount: 1, unit: "top up"))
        let price = IngredientPackagePrice(price: 30, yield: 750)
        let prices = [oz.priceKey(currency: "USD"): price]

        XCTAssertEqual(oz.priceKey(currency: "USD"), ml.priceKey(currency: "USD"))
        XCTAssertEqual(oz.cost(in: prices, currency: "USD"), ml.cost(in: prices, currency: "USD"))
        XCTAssertEqual(NSDecimalNumber(decimal: oz.cost(in: prices, currency: "USD") ?? 0).doubleValue, 1.18294, accuracy: 0.00001)
        XCTAssertNil(oz.cost(in: prices, currency: "EUR"))
        XCTAssertNil(unmeasured.cost(in: prices, currency: "USD"))
        XCTAssertNil(IngredientPackagePrice(price: 30, yield: 0).cost(for: 1))
    }

    func testCostingKeepsBrandsSeparateAndRequiresMeasuredQuantities() {
        let first = RecipeCostLine(ingredient: IngredientLine(name: "Beefeater", amount: 1, unit: "oz"))
        let second = RecipeCostLine(ingredient: IngredientLine(name: "The Botanist", amount: 1, unit: "oz"))
        let parts = RecipeCostLine(ingredient: IngredientLine(name: "Beefeater", amount: 2, unit: "parts"))
        let bitters = RecipeCostLine(ingredient: IngredientLine(name: "Angostura", amount: 2, unit: "dashes"))
        let fullName = RecipeCostLine(ingredient: IngredientLine(name: "Angostura Bitters", amount: 2, unit: "dashes"))
        let orange = RecipeCostLine(ingredient: IngredientLine(name: "Angostura Orange", amount: 2, unit: "dashes"))
        XCTAssertNotEqual(first.priceKey(currency: "USD"), second.priceKey(currency: "USD"))
        XCTAssertEqual(bitters.priceKey(currency: "USD"), fullName.priceKey(currency: "USD"))
        XCTAssertNotEqual(bitters.priceKey(currency: "USD"), orange.priceKey(currency: "USD"))
        XCTAssertNil(parts.quantity)
        XCTAssertEqual(bitters.quantity, 2)
        XCTAssertEqual(bitters.unit, "dashes")
        XCTAssertFalse(bitters.usesVolume)
    }

    func testCostingAcceptsCountedRinses() {
        let counted = RecipeCostLine(ingredient: IngredientLine(name: "Absinthe", amount: 1, unit: "rinse"))
        let unmeasured = RecipeCostLine(ingredient: IngredientLine(name: "Absinthe", amount: 0, unit: "rinse"))
        let prices = [counted.priceKey(currency: "USD"): IngredientPackagePrice(price: 20, yield: 100)]
        XCTAssertEqual(counted.unit, "rinses")
        XCTAssertEqual(counted.cost(in: prices, currency: "USD"), Decimal(string: "0.2"))
        XCTAssertNil(unmeasured.cost(in: prices, currency: "USD"))
    }

    func testIngredientPricesLoadFromSavedSettings() throws {
        let suite = "PourSTLTests.IngredientPrices.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let key = RecipeCostLine(ingredient: IngredientLine(name: "Gin", amount: 1, unit: "oz"))
            .priceKey(currency: "USD")
        let settings = AppSettings(defaults: defaults)
        settings.ingredientPrices[key] = IngredientPackagePrice(price: 30, yield: 750)

        let reloaded = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(reloaded.ingredientPrices[key]?.price, 30)
        XCTAssertEqual(reloaded.ingredientPrices[key]?.yield, 750)
    }

    func testBatchPrepCSVScalesIngredientsAndEscapesCells() {
        let recipe = Recipe(name: "Event, \"special\"")
        recipe.ingredients = [
            IngredientLine(name: "=test", amount: 1.5, unit: "oz", note: "stir, chill", isOptional: true),
            IngredientLine(name: "Small pour", amount: 0.1, unit: "oz", position: 1),
        ]
        let csv = BatchPrepSheet.csv(for: recipe, servings: 100, unit: .oz)
        XCTAssertTrue(csv.contains("\"Event, \"\"special\"\"\",\"100\",\"'=test\",\"150 oz\",\"Yes\",\"stir, chill\""))
        XCTAssertTrue(csv.hasSuffix("\r\n"))
        XCTAssertTrue(BatchPrepSheet.csv(for: recipe, servings: 6, unit: .oz).contains("\"Small pour\",\"0.6 oz\""))
    }

    func testBatchPrepCSVAddsDilutionAndYieldAndGroupsGarnishLast() {
        let recipe = Recipe(name: "Negroni", method: "Stirred")
        recipe.ingredients = [
            IngredientLine(name: "Orange twist", amount: 1, unit: "twist", isOptional: true, position: 3),
            IngredientLine(name: "Gin", amount: 1, unit: "oz", position: 0),
            IngredientLine(name: "Campari", amount: 1, unit: "oz", position: 1),
            IngredientLine(name: "Sweet Vermouth", amount: 1, unit: "oz", position: 2),
        ]
        let csv = BatchPrepSheet.csv(for: recipe, servings: 10, unit: .oz)
        let lines = csv.split(separator: "\r\n", omittingEmptySubsequences: true)
        // Header, four ingredient rows, water, total volume, pour per serving.
        XCTAssertEqual(lines.count, 8)
        // Required liquids first in build order; the optional garnish is last.
        XCTAssertTrue(lines[1].contains("\"Gin\",\"10 oz\",\"No\""))
        XCTAssertTrue(lines[2].contains("\"Campari\",\"10 oz\""))
        XCTAssertTrue(lines[3].contains("\"Sweet Vermouth\",\"10 oz\""))
        XCTAssertTrue(lines[4].contains("\"Orange twist\",\"10 twists\",\"Yes\""))
        // 30 oz measured at the stirred 20% assumption is 6 oz of water.
        XCTAssertTrue(lines[5].contains("\"Water (dilution)\",\"6 oz\""))
        XCTAssertTrue(lines[5].contains("20%"))
        XCTAssertTrue(lines[6].contains("\"Total batch volume\",\"36 oz\""))
        XCTAssertTrue(lines[7].contains("\"Pour per serving\",\"3.6 oz\""))
    }

    func testBatchPrepCSVIncludesRecipeGarnishUnlessAlreadyListed() {
        let recipe = Recipe(name: "Espresso Martini", method: "Shaken", garnish: "3 coffee beans")
        recipe.ingredients = [IngredientLine(name: "Vodka", amount: 1, unit: "oz")]
        var csv = BatchPrepSheet.csv(for: recipe, servings: 5, unit: .oz)
        XCTAssertTrue(csv.contains(#""3 coffee beans","","Yes","Garnish at service""#))
        recipe.garnish = "Orange twist"
        recipe.ingredients.append(IngredientLine(name: "Orange Twist", amount: 1, unit: "twist", isOptional: true))
        csv = BatchPrepSheet.csv(for: recipe, servings: 5, unit: .oz)
        XCTAssertFalse(csv.contains(#""Orange twist","","Yes","Garnish at service""#))
        XCTAssertTrue(csv.contains(#""Orange Twist","5 twists","Yes""#))
    }

    func testBatchPrepCSVOmitsWaterForBuiltDrinks() {
        let recipe = Recipe(name: "Mule", method: "Built")
        recipe.ingredients = [
            IngredientLine(name: "Vodka", amount: 2, unit: "oz", position: 0),
            IngredientLine(name: "Ginger Beer", amount: 0, unit: "top up", position: 1),
        ]
        let csv = BatchPrepSheet.csv(for: recipe, servings: 1, unit: .oz)
        XCTAssertFalse(csv.contains("Water (dilution)"))
        XCTAssertTrue(csv.contains("Total batch volume"))
        XCTAssertTrue(csv.contains("Pour per serving"))
    }

    func testBatchPrepCSVNotesExcludedNonVolumeLines() {
        let recipe = Recipe(name: "Parts punch", method: "Shaken")
        recipe.ingredients = [
            IngredientLine(name: "Gin", amount: 2, unit: "oz", position: 0),
            IngredientLine(name: "Simple Syrup", amount: 1, unit: "part", position: 1),
        ]
        let csv = BatchPrepSheet.csv(for: recipe, servings: 5, unit: .oz)
        XCTAssertTrue(csv.contains("not included in volume totals"))
        XCTAssertTrue(csv.contains("Water (dilution)"))
    }

    func testPurchaseResultsMapToVisibleStates() {
        XCTAssertEqual(ProPurchaseInterpreter.status(for: .userCancelled), .cancelled)
        XCTAssertEqual(ProPurchaseInterpreter.status(for: .pending), .pending)
        XCTAssertEqual(
            ProPurchaseInterpreter.successStatus(verified: true, unlocksPro: true),
            .succeeded
        )
        XCTAssertEqual(
            ProPurchaseInterpreter.successStatus(verified: false, unlocksPro: true),
            .failed(ProStoreCopy.unverified)
        )
        XCTAssertEqual(
            ProPurchaseInterpreter.successStatus(verified: true, unlocksPro: false),
            .failed(ProStoreCopy.notIncluded)
        )
        XCTAssertEqual(ProPurchaseStatus.pending.message, ProStoreCopy.pending)
        XCTAssertEqual(ProPurchaseStatus.cancelled.message, ProStoreCopy.cancelled)
        XCTAssertEqual(ProPurchaseStatus.succeeded.announcement, ProStoreCopy.proActive)
        XCTAssertEqual(ProRestoreInterpreter.status(isPro: true), .restored)
        XCTAssertEqual(ProRestoreInterpreter.status(isPro: false), .nothingToRestore)
        XCTAssertEqual(ProRestoreStatus.nothingToRestore.message, ProStoreCopy.nothingToRestore)
        XCTAssertEqual(ProRestoreStatus.restored.announcement, ProStoreCopy.restored)
    }
}

@MainActor
final class ProEntitlementStoreTests: XCTestCase {
    private var session: SKTestSession!
    private var store: ProEntitlementStore!
    private var entitlementReader = StoreKitEntitlementReader()
    private static var sharedSession: SKTestSession?
    /// resetToDefaultState() closes an existing Transaction.updates sequence.
    /// Do that once, before the shared listener parks, and use clearTransactions
    /// afterwards so the listener stays attached for the rest of the process.
    private static var didResetSession = false
    /// storekitd syncs a newly installed app once before it answers the first
    /// entitlement query. On hosted runners that takes minutes, so it is paid
    /// here once instead of inside a test's own deadlines.
    private static var firstEntitlementSync = FirstEntitlementSync.notAttempted
    private static let firstEntitlementSyncLimit: TimeInterval = 600
    /// Set when a start() or a read hit the stall limit. Later tests then
    /// fail at once, so a StoreKit service that stays stuck costs one limit
    /// instead of one per test.
    private static var storeKitStalled = false
    /// A StoreKit timeout has already failed this fixture. Teardown still
    /// clears the test service, but must avoid queuing another entitlement read.
    private var entitlementReadIsStuck = false

    private enum FirstEntitlementSync {
        case notAttempted, finished, didNotFinish
    }

    override func setUp() async throws {
        entitlementReader = StoreKitEntitlementReader()
        if Self.sharedSession == nil {
            let url = try XCTUnwrap(
                pourStoreKitURL(for: ProEntitlementStoreTests.self),
                "PourSTL.storekit must be copied into the app or test bundle"
            )
            Self.sharedSession = try SKTestSession(contentsOf: url)
        }
        session = Self.sharedSession
        if !Self.didResetSession {
            session.resetToDefaultState()
            Self.didResetSession = true
        }
        session.disableDialogs = true
        session.askToBuyEnabled = false
        // clearTransactions() is the test service. Do not call AppStore.sync()
        // here: sync() returns, then a StoreKit 2 entitlement read started
        // before the listener is parked never finishes.
        session.clearTransactions()
        XCTAssertTrue(
            session.allTransactions().isEmpty,
            "The StoreKit test service still contains transactions"
        )
        try await finishFirstEntitlementSync()
        store = ProEntitlementStore()
        try await start(store)
    }

    /// A sync that did not finish fails every later test at once. Nothing
    /// starts another read or store behind it.
    private func finishFirstEntitlementSync() async throws {
        guard !Self.storeKitStalled else {
            entitlementReadIsStuck = true
            throw StoreKitFixtureFailure(
                "StoreKit did not answer within \(StoreKitEntitlementReader.defaultTimeoutSeconds) seconds in an earlier test, so this test did not start a store"
            )
        }
        switch Self.firstEntitlementSync {
        case .finished:
            return
        case .didNotFinish:
            entitlementReadIsStuck = true
            throw StoreKitFixtureFailure(
                "StoreKit's first entitlement sync did not finish in an earlier test, so this test did not start a store"
            )
        case .notAttempted:
            let started = ContinuousClock.now
            let first = await StoreKitEntitlementReader().read(
                timeoutNanoseconds: UInt64(Self.firstEntitlementSyncLimit * 1_000_000_000)
            ) {
                await Self.storeKitProductIDs()
            }
            print("StoreKit first entitlement sync took \((ContinuousClock.now - started).components.seconds) seconds")
            guard first != nil else {
                Self.firstEntitlementSync = .didNotFinish
                entitlementReadIsStuck = true
                throw StoreKitFixtureFailure(
                    "StoreKit's first entitlement sync did not finish within \(Int(Self.firstEntitlementSyncLimit)) seconds"
                )
            }
            Self.firstEntitlementSync = .finished
        }
    }

    private func start(_ store: ProEntitlementStore) async throws {
        try await bounded("ProEntitlementStore.start()") { await store.start() }
    }

    private func bounded(
        _ description: String,
        _ operation: @escaping @MainActor () async -> Void
    ) async throws {
        let limit = StoreKitEntitlementReader.defaultTimeoutSeconds
        let finished: Bool? = await raceAgainstDeadline(nanoseconds: UInt64(limit) * 1_000_000_000) {
            await operation()
            return true
        }
        guard finished != nil else {
            entitlementReadIsStuck = true
            Self.storeKitStalled = true
            throw StoreKitFixtureFailure("\(description) did not finish within \(limit) seconds")
        }
    }

    override func tearDown() async throws {
        // Keep the store subscribed until the fixture has checked cleanup.
        defer {
            store?.stop()
            store = nil
            session = nil
        }
        guard let session else { return }
        session.disableDialogs = true
        session.askToBuyEnabled = false
        session.clearTransactions()
        XCTAssertTrue(
            session.allTransactions().isEmpty,
            "The StoreKit test service still contains transactions"
        )
        guard !entitlementReadIsStuck else { return }
        // A read that does not finish has already failed in the helper. It is
        // not evidence of a remaining product, and it is not an empty result.
        // remaining keeps the last set a read did return.
        var latest = await currentStoreKitProductIDs()
        var remaining = latest
        let deadline = ContinuousClock.now + .seconds(StoreKitEntitlementReader.defaultTimeoutSeconds)
        // A subscription status sync that storekitd started before the clear
        // can finish after it and restore the cleared subscription. Clear
        // again before confirming that the verified entitlement is gone.
        while let products = latest, !products.isEmpty, ContinuousClock.now < deadline {
            print("StoreKit still reported \(products.sorted()) after clearTransactions(); clearing again")
            session.clearTransactions()
            try? await Task.sleep(nanoseconds: 200_000_000)
            latest = await currentStoreKitProductIDs()
            if let latest { remaining = latest }
        }
        if let remaining {
            XCTAssertTrue(
                remaining.isEmpty,
                "The local StoreKit fixture did not clear its entitlements. Remaining verified products: \(remaining.sorted())"
            )
        }
    }

    func testLaunchWithoutPurchaseIsNotPro() {
        XCTAssertTrue(ProRuntime.isUnitTestHost)
        XCTAssertTrue(store.hasResolvedEntitlements)
        XCTAssertTrue(store.isObservingTransactions)
        XCTAssertFalse(store.isPro)
        XCTAssertTrue(store.activeProductIDs.isEmpty)
    }

    func testLoadsConfiguredProducts() async throws {
        await store.loadProducts()
        XCTAssertEqual(store.productsState, .loaded)
        XCTAssertEqual(store.offers.map(\.id), ProProductID.ordered)
        for offer in store.offers {
            XCTAssertFalse(offer.title.isEmpty)
            XCTAssertTrue(offer.title.contains(where: \.isNumber))
        }
    }

    func testTransactionUpdatesGrantEntitlement() async throws {
        XCTAssertFalse(store.isPro)
        XCTAssertTrue(store.isObservingTransactions, "start() must wait for the StoreKit listener")
        _ = try await session.buyProduct(identifier: ProProductID.yearly)
        let unlocked = try await waitUntil { [store = self.store!] in
            store.isPro && store.activeProductIDs.contains(ProProductID.yearly)
        }
        let frameworkIDs = await currentStoreKitProductIDs()
        XCTAssertTrue(unlocked, "The ready StoreKit listener did not unlock. Current verified products: \(Self.describe(frameworkIDs)); store products: \(store.activeProductIDs.sorted()); listener active: \(store.isObservingTransactions)")
        XCTAssertTrue(store.activeProductIDs.contains(ProProductID.yearly))
    }

    func testUITestingStoreDoesNotInheritStoreKitTransactions() async throws {
        _ = try await session.buyProduct(identifier: ProProductID.yearly)
        let purchased = try await waitUntil { [store = self.store!] in
            await store.refreshEntitlements()
            return store.isPro
        }
        XCTAssertTrue(purchased, "The real StoreKit fixture must contain a verified subscription")

        let uiStore = ProEntitlementStore.forAppLaunch(uiTesting: true)
        defer { uiStore.stop() }
        try await start(uiStore)
        #if DEBUG
        XCTAssertTrue(uiStore.hasResolvedEntitlements)
        XCTAssertFalse(uiStore.isObservingTransactions)
        XCTAssertFalse(uiStore.isPro)
        await uiStore.refreshEntitlements()
        XCTAssertFalse(uiStore.isPro)
        #else
        // An explicit test argument cannot select a fake account in Release.
        XCTAssertTrue(uiStore.isObservingTransactions)
        XCTAssertTrue(uiStore.isPro)
        #endif
    }

    func testCurrentEntitlementsOnLaunch() async throws {
        _ = try await session.buyProduct(identifier: ProProductID.monthly)
        store.stop()
        let relaunched = ProEntitlementStore()
        defer { relaunched.stop() }
        try await start(relaunched)
        let unlocked = try await waitUntil {
            if relaunched.isPro { return true }
            await relaunched.refreshEntitlements()
            return relaunched.isPro
        }
        XCTAssertTrue(unlocked)
        XCTAssertTrue(relaunched.hasResolvedEntitlements)
        XCTAssertTrue(relaunched.activeProductIDs.contains(ProProductID.monthly))
    }

    func testExpiredSubscriptionRemovesEntitlement() async throws {
        _ = try await session.buyProduct(identifier: ProProductID.monthly)
        let unlocked = try await waitUntil { [store = self.store!] in
            await store.refreshEntitlements()
            return store.isPro
        }
        XCTAssertTrue(unlocked)
        try session.expireSubscription(productIdentifier: ProProductID.monthly)
        let removed = try await waitUntil { [store = self.store!] in
            await store.refreshEntitlements()
            return !store.isPro
        }
        if !removed {
            let frameworkIDs = await currentStoreKitProductIDs()
            XCTFail("Expired subscription stayed active. Current verified products: \(Self.describe(frameworkIDs)); store products: \(store.activeProductIDs.sorted())")
        }
        XCTAssertFalse(
            store.activeProductIDs.contains(ProProductID.monthly),
            "The monthly subscription must be removed after expiration"
        )
    }

    /// Drives a real billing failure in the StoreKit test session. Pro must
    /// stay on only once StoreKit reports grace, the subscription period has
    /// ended and the verified grace deadline is still ahead.
    func testStoreKitBillingGracePeriodKeepsPro() async throws {
        session.billingGracePeriodIsEnabled = true
        session.shouldEnterBillingRetryOnRenewal = true
        defer {
            session.shouldEnterBillingRetryOnRenewal = false
            session.billingGracePeriodIsEnabled = false
        }

        let limit = StoreKitEntitlementReader.defaultTimeoutSeconds
        let purchase: Result<Void, Error>? = await raceAgainstDeadline(
            nanoseconds: UInt64(limit) * 1_000_000_000
        ) { [session = self.session!] in
            do {
                _ = try await session.buyProduct(identifier: ProProductID.monthly)
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        guard let purchase else {
            entitlementReadIsStuck = true
            Self.storeKitStalled = true
            XCTFail("SKTestSession.buyProduct did not finish within \(limit) seconds.")
            return
        }
        try purchase.get()
        let unlocked = try await waitUntil { [store = self.store!] in
            await store.refreshEntitlements()
            return store.isPro
        }
        XCTAssertTrue(unlocked)
        try session.forceRenewalOfSubscription(productIdentifier: ProProductID.monthly)

        var observed = "no verified monthly entitlement"
        let reachedGrace = try await waitUntil {
            for await result in Transaction.currentEntitlements {
                guard let entitlement = ProEntitlementStore.verifiedTransaction(result),
                      entitlement.productID == ProProductID.monthly,
                      let status = await entitlement.subscriptionStatus else { continue }
                let now = Date()
                let renewal = ProEntitlementStore.renewalStatusSnapshot(status)
                let grace = ProGracePeriod.expirationDate(
                    originalTransactionID: entitlement.originalID,
                    productID: entitlement.productID,
                    statuses: [renewal]
                )
                observed = "state \(status.state.rawValue), now \(now), expires \(String(describing: entitlement.expirationDate)), verified grace \(String(describing: grace)), renewal verified \(renewal.renewal != nil)"
                guard status.state == .inGracePeriod,
                      let expiration = entitlement.expirationDate, expiration <= now,
                      let grace, grace > now else { return false }
                return true
            }
            return false
        }
        print("StoreKit billing grace simulation: \(observed)")
        guard reachedGrace else {
            XCTFail("The StoreKit test session did not reach an in-grace status with a past expiration and a future verified grace deadline. Last status: \(observed)")
            return
        }
        // A fresh store has no period-end hold, so only verified grace can grant Pro.
        let relaunched = ProEntitlementStore(restorePurchases: {}, observesTransactionUpdates: false)
        defer { relaunched.stop() }
        try await bounded("ProEntitlementStore.refreshEntitlements()") { [relaunched] in
            await relaunched.refreshEntitlements()
        }
        XCTAssertTrue(relaunched.isPro, "A verified billing grace period must keep PourSTL Pro. \(observed)")
        XCTAssertEqual(relaunched.activeProductIDs, [ProProductID.monthly])
    }

    func testRestoreFindsExternalPurchase() async throws {
        let store = self.store!
        _ = try await session.buyProduct(identifier: ProProductID.yearly)
        let present = try await waitUntil { [store] in
            await store.refreshEntitlements()
            return store.isPro
        }
        XCTAssertTrue(present)
        try await bounded("ProEntitlementStore.restore()") { await store.restore() }
        XCTAssertEqual(store.restoreStatus, .restored)
        XCTAssertTrue(store.isPro)
    }

    func testRestoreWithNoSubscription() async throws {
        let store = self.store!
        try await bounded("ProEntitlementStore.restore()") { await store.restore() }
        XCTAssertEqual(store.restoreStatus, .nothingToRestore)
        XCTAssertFalse(store.isPro)
    }

    func testMissingProductDoesNotGrantEntitlement() async {
        await store.purchase(productID: ProProductID.monthly)
        XCTAssertEqual(store.purchaseStatus, .failed(ProStoreCopy.productMissing))
        XCTAssertFalse(store.isPro)
    }

    /// Stop starting new polls when the polling window closes. Each
    /// in-flight condition gets its own stall limit, so a poll started near
    /// the end of the window can still finish normally.
    private func waitUntil(
        _ condition: @escaping @MainActor () async -> Bool
    ) async throws -> Bool {
        let limit = StoreKitEntitlementReader.defaultTimeoutSeconds
        let deadline = ContinuousClock.now + .seconds(limit)
        while ContinuousClock.now < deadline {
            guard let matched = await raceAgainstDeadline(
                nanoseconds: UInt64(limit) * 1_000_000_000,
                operation: condition
            ) else {
                entitlementReadIsStuck = true
                Self.storeKitStalled = true
                throw StoreKitFixtureFailure("StoreKit condition did not finish within \(limit) seconds")
            }
            if matched { return true }
            if ContinuousClock.now < deadline {
                try await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        return false
    }

    /// nil means the read did not finish. That failure is recorded once here.
    private func currentStoreKitProductIDs() async -> Set<String>? {
        let hadTimedOut = entitlementReader.didTimeOut
        let ids = await entitlementReader.read {
            await Self.storeKitProductIDs()
        }
        if ids == nil, !hadTimedOut {
            entitlementReadIsStuck = true
            Self.storeKitStalled = true
            XCTFail("Transaction.currentEntitlements did not finish within \(StoreKitEntitlementReader.defaultTimeoutSeconds) seconds in this test's StoreKit fixture")
        }
        return ids
    }

    private static func describe(_ productIDs: Set<String>?) -> String {
        productIDs.map { "\($0.sorted())" } ?? "unknown (the read timed out)"
    }

    private static func storeKitProductIDs() async -> Set<String> {
        var ids: Set<String> = []
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result,
                  ProProductID.all.contains(transaction.productID) else { continue }
            ids.insert(transaction.productID)
        }
        return ids
    }
}

/// Unstructured tasks let the caller stop waiting even if the operation
/// ignores cancellation. nil means the deadline came first.
@MainActor
private func raceAgainstDeadline<Value: Sendable>(
    nanoseconds: UInt64,
    operation: @escaping @MainActor () async -> Value
) async -> Value? {
    var operationTask: Task<Void, Never>?
    var deadlineTask: Task<Void, Never>?
    let value: Value? = await withCheckedContinuation { continuation in
        let gate = DeadlineGate(continuation)
        operationTask = Task { @MainActor in
            gate.finish(await operation())
        }
        deadlineTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: nanoseconds)
            } catch {
                return
            }
            gate.finish(nil)
        }
    }
    operationTask?.cancel()
    deadlineTask?.cancel()
    return value
}

@MainActor
private final class StoreKitEntitlementReader {
    /// A stall detector, not a timing assertion. StoreKit syncs receipts
    /// with its test server on every read, at background priority. One
    /// read has taken 70 seconds on a hosted runner, so 8, 10 and 60
    /// second limits failed there.
    nonisolated static let defaultTimeoutSeconds = 300
    /// Latched so one fixture never starts a second read behind a stuck one.
    private(set) var didTimeOut = false

    func read(
        timeoutNanoseconds: UInt64 = UInt64(defaultTimeoutSeconds) * 1_000_000_000,
        operation: @escaping @MainActor () async -> Set<String>
    ) async -> Set<String>? {
        guard !didTimeOut else { return nil }
        let ids = await raceAgainstDeadline(nanoseconds: timeoutNanoseconds, operation: operation)
        didTimeOut = ids == nil
        return ids
    }
}

private struct StoreKitFixtureFailure: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

@MainActor
private final class DeadlineGate<Value> {
    private var continuation: CheckedContinuation<Value?, Never>?

    init(_ continuation: CheckedContinuation<Value?, Never>) {
        self.continuation = continuation
    }

    func finish(_ value: Value?) {
        let pending = continuation
        continuation = nil
        pending?.resume(returning: value)
    }
}

@MainActor
final class ProEntitlementReadTimeoutTests: XCTestCase {
    func testCompletedReadReturnsProducts() async {
        let products = await StoreKitEntitlementReader().read {
            [ProProductID.monthly]
        }
        XCTAssertEqual(products, [ProProductID.monthly])
    }

    func testTimeoutDoesNotPoisonTheNextFixtureOrAcceptLateResults() async {
        let pending = ProSuspendedOperation<Set<String>>()
        let reader = StoreKitEntitlementReader()
        let result = await reader.read(timeoutNanoseconds: 20_000_000) {
            await pending.run()
        }
        XCTAssertNil(result)
        pending.resume(returning: [ProProductID.yearly])
        let repeated = await reader.read { XCTFail("Must not start another wedged read"); return [] }
        XCTAssertNil(repeated)
        let nextFixture = await StoreKitEntitlementReader().read { [] }
        XCTAssertEqual(nextFixture, [])
    }
}

/// Exact outcomes and a controlled clock keep purchase regressions visible even
/// when CI cannot show a signed App Store purchase sheet.
@MainActor
final class ProPurchaseStateTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_700_000_000)

    func testVerifiedPurchaseUnlocksBeforeHistoryCatchesUp() async {
        let store = makeStore()
        defer { store.stop() }
        await store.performPurchase { .verified(self.transaction()) }
        XCTAssertEqual(store.purchaseStatus, .succeeded)
        XCTAssertEqual(store.activeProductIDs, [ProProductID.monthly])
        await store.refreshEntitlements() // Deliberately stale, empty history.
        XCTAssertTrue(store.isPro)
        XCTAssertEqual(store.purchaseStatus, .succeeded)
    }

    func testLateRefreshCannotEraseVerifiedPurchase() async throws {
        let history = ProSuspendedOperation<[ProTransactionSnapshot]>()
        let store = ProEntitlementStore(now: { self.date }, loadEntitlements: {
            await history.run()
        })
        defer { store.stop() }
        let refresh = Task { await store.refreshEntitlements() }
        try await history.waitUntilStarted()
        await store.performPurchase { .verified(self.transaction()) }
        history.resume(returning: [])
        await refresh.value
        XCTAssertTrue(store.isPro)
        XCTAssertEqual(store.purchaseStatus, .succeeded)
    }

    @MainActor
    func testExpirationIsCheckedWithoutAnotherStoreKitEvent() async throws {
        var currentDate = date
        var expiring = transaction()
        expiring.expirationDate = date.addingTimeInterval(0.05)
        let store = ProEntitlementStore(now: { currentDate }, loadEntitlements: { [] })
        defer { store.stop() }
        await store.performPurchase { .verified(expiring) }
        XCTAssertTrue(store.isPro)
        let recorder = ProStatusRecorder(store)
        currentDate = date.addingTimeInterval(1)
        try await waitForObservers(recorder) { $0.contains(false) }
        XCTAssertFalse(store.isPro)
        XCTAssertTrue(store.activeProductIDs.isEmpty)
        await store.refreshEntitlements()
        XCTAssertEqual(store.purchaseStatus, .idle)
    }

    @MainActor
    func testVerifiedGracePeriodKeepsProUntilGraceEnds() async throws {
        var currentDate = date
        var inGrace = transaction()
        inGrace.expirationDate = date.addingTimeInterval(-60)
        inGrace.gracePeriodExpirationDate = date.addingTimeInterval(0.05)
        let store = ProEntitlementStore(now: { currentDate }, loadEntitlements: { [inGrace] })
        defer { store.stop() }
        await store.refreshEntitlements()
        XCTAssertTrue(store.isPro)
        XCTAssertEqual(store.activeProductIDs, [ProProductID.monthly])
        let recorder = ProStatusRecorder(store)
        currentDate = date.addingTimeInterval(1)
        try await waitForObservers(recorder) { $0.contains(false) }
        XCTAssertFalse(store.isPro)
    }

    /// A commit made after the clock moved back re-arms the same period end.
    /// The earlier check must not clear the re-armed check's hold.
    @MainActor
    func testRearmedPeriodEndCheckKeepsItsHold() async throws {
        var currentDate = date
        var renewing = transaction()
        renewing.expirationDate = date.addingTimeInterval(0.05)
        var inGrace = renewing
        inGrace.gracePeriodExpirationDate = date.addingTimeInterval(3_600)
        let firstRead = ProSuspendedOperation<[ProTransactionSnapshot]>()
        let rearmedRead = ProSuspendedOperation<[ProTransactionSnapshot]>()
        var reads = 0
        let store = ProEntitlementStore(
            now: { currentDate },
            loadEntitlements: {
                reads += 1
                return await (reads == 1 ? firstRead : rearmedRead).run()
            },
            restorePurchases: {},
            observesTransactionUpdates: false
        )
        defer { store.stop() }
        store.applyVerifiedTransaction(renewing)
        let recorder = ProStatusRecorder(store)
        currentDate = date.addingTimeInterval(1)
        try await firstRead.waitUntilStarted()
        currentDate = date
        firstRead.resume(returning: [renewing])
        try await rearmedRead.waitUntilStarted()
        currentDate = date.addingTimeInterval(1)
        XCTAssertTrue(store.isPro, "The re-armed check lost its hold.")
        let observedBeforeGrace = recorder.values.count
        rearmedRead.resume(returning: [inGrace])
        try await waitForObservers(recorder) { $0.count > observedBeforeGrace }
        XCTAssertFalse(recorder.values.contains(false), "Observed Pro states: \(recorder.values)")
        // Past the original period end, so this needs the committed grace, not the hold.
        currentDate = date.addingTimeInterval(1_800)
        XCTAssertTrue(store.isPro)
    }

    /// A refresh superseded by a newer one commits nothing, so the period-end
    /// hold must last until the newer read commits.
    @MainActor
    func testSupersededPeriodEndRefreshKeepsHoldingPro() async throws {
        var currentDate = date
        var renewing = transaction()
        renewing.expirationDate = date.addingTimeInterval(0.05)
        var inGrace = renewing
        inGrace.gracePeriodExpirationDate = date.addingTimeInterval(3_600)
        let periodEndRead = ProSuspendedOperation<[ProTransactionSnapshot]>()
        let laterRead = ProSuspendedOperation<[ProTransactionSnapshot]>()
        var reads = 0
        let store = ProEntitlementStore(
            now: { currentDate },
            loadEntitlements: {
                reads += 1
                return await (reads == 1 ? periodEndRead : laterRead).run()
            },
            restorePurchases: {},
            observesTransactionUpdates: false
        )
        defer { store.stop() }
        store.applyVerifiedTransaction(renewing)
        let recorder = ProStatusRecorder(store)
        currentDate = date.addingTimeInterval(1)
        try await periodEndRead.waitUntilStarted()
        let later = Task { await store.refreshEntitlements() }
        try await laterRead.waitUntilStarted()
        periodEndRead.resume(returning: [])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(recorder.values, [], "The hold ended before the newer read committed.")
        XCTAssertTrue(store.isPro)
        laterRead.resume(returning: [inGrace])
        await later.value
        try await waitForObservers(recorder) { !$0.isEmpty }
        XCTAssertFalse(recorder.values.contains(false), "Observed Pro states: \(recorder.values)")
        XCTAssertTrue(store.isPro)
    }

    /// Resuming long after the period end, before the timer task runs, must
    /// not briefly lock a subscription StoreKit may still report in grace.
    @MainActor
    func testResumeLongAfterPeriodEndHoldsProUntilTheCheck() {
        var currentDate = date
        var renewing = transaction()
        renewing.expirationDate = date.addingTimeInterval(0.05)
        let store = ProEntitlementStore(
            now: { currentDate },
            loadEntitlements: { [] },
            restorePurchases: {},
            observesTransactionUpdates: false
        )
        defer { store.stop() }
        store.applyVerifiedTransaction(renewing)
        currentDate = date.addingTimeInterval(3 * 3_600)
        XCTAssertTrue(store.isPro)
    }

    /// When only the wall clock jumps past the period end, long before the
    /// timer is due, nothing holds Pro.
    @MainActor
    func testClockJumpPastPeriodEndDoesNotHoldPro() {
        var currentDate = date
        let store = ProEntitlementStore(
            now: { currentDate },
            loadEntitlements: { [] },
            restorePurchases: {},
            observesTransactionUpdates: false
        )
        defer { store.stop() }
        store.applyVerifiedTransaction(transaction())
        currentDate = date.addingTimeInterval(3_600)
        XCTAssertFalse(store.isPro)
    }

    /// A stalled StoreKit read at the period end must not leave an expired
    /// subscription looking active.
    @MainActor
    func testStalledPeriodEndCheckStillExpiresPro() async throws {
        var currentDate = date
        var expiring = transaction()
        expiring.expirationDate = date.addingTimeInterval(0.05)
        let history = ProSuspendedOperation<[ProTransactionSnapshot]>()
        let store = ProEntitlementStore(
            now: { currentDate },
            loadEntitlements: { await history.run() },
            restorePurchases: {},
            observesTransactionUpdates: false,
            periodEndCheckLimit: .milliseconds(100)
        )
        defer { store.stop() }
        store.applyVerifiedTransaction(expiring)
        let recorder = ProStatusRecorder(store)
        currentDate = date.addingTimeInterval(1)
        try await history.waitUntilStarted()
        XCTAssertTrue(store.isPro, "Pro is held while the period end is re-checked.")
        try await waitForObservers(recorder) { $0.contains(false) }
        XCTAssertFalse(store.isPro)
        history.resume(returning: [])
    }

    /// A renewal applied while the period-end read stalls must still get its
    /// own expiry check once the stalled check times out.
    @MainActor
    func testRenewalDuringStalledPeriodEndCheckSchedulesItsExpiry() async throws {
        var currentDate = date
        var expiring = transaction()
        expiring.expirationDate = date.addingTimeInterval(0.05)
        var renewal = transaction()
        renewal.transactionID = 2
        renewal.purchaseDate = date.addingTimeInterval(1)
        renewal.expirationDate = date.addingTimeInterval(1.3)
        let stalledRead = ProSuspendedOperation<[ProTransactionSnapshot]>()
        let renewalExpiryRead = ProSuspendedOperation<[ProTransactionSnapshot]>()
        var reads = 0
        let store = ProEntitlementStore(
            now: { currentDate },
            loadEntitlements: {
                reads += 1
                return await (reads == 1 ? stalledRead : renewalExpiryRead).run()
            },
            restorePurchases: {},
            observesTransactionUpdates: false,
            periodEndCheckLimit: .milliseconds(100)
        )
        defer { store.stop() }
        store.applyVerifiedTransaction(expiring)
        currentDate = date.addingTimeInterval(1)
        try await stalledRead.waitUntilStarted()
        store.applyVerifiedTransaction(renewal)
        XCTAssertTrue(store.isPro)

        try await renewalExpiryRead.waitUntilStarted()
        XCTAssertTrue(store.isPro)
        stalledRead.resume(returning: [])
        renewalExpiryRead.resume(returning: [])
    }

    func testExpiredSubscriptionWithoutVerifiedGraceIsNotPro() async {
        var expired = transaction()
        expired.expirationDate = date.addingTimeInterval(-60)
        let store = ProEntitlementStore(now: { self.date }, loadEntitlements: { [expired] })
        defer { store.stop() }
        await store.refreshEntitlements()
        XCTAssertFalse(store.isPro)
    }

    func testTransactionUpdateKeepsVerifiedGraceButNotAfterRefund() async {
        var inGrace = transaction()
        inGrace.expirationDate = date.addingTimeInterval(-60)
        inGrace.gracePeriodExpirationDate = date.addingTimeInterval(3_600)
        let store = ProEntitlementStore(now: { self.date }, loadEntitlements: { [inGrace] })
        defer { store.stop() }
        await store.refreshEntitlements()
        var update = inGrace
        update.gracePeriodExpirationDate = nil
        store.applyVerifiedTransaction(update)
        XCTAssertTrue(store.isPro, "A transaction update must not drop the verified grace period")
        var refunded = update
        refunded.revocationDate = date
        store.applyVerifiedTransaction(refunded)
        XCTAssertFalse(store.isPro)
        await store.refreshEntitlements()
        XCTAssertFalse(store.isPro, "Stale history in grace must not undo a refund")
    }

    func testReconciledHistoryCanRemoveAnExpiredSubscription() async {
        var history: [ProTransactionSnapshot] = []
        let store = ProEntitlementStore(now: { self.date }, loadEntitlements: { history })
        defer { store.stop() }
        let purchase = transaction()
        await store.performPurchase { .verified(purchase) }
        history = [purchase]
        await store.refreshEntitlements() // History now acknowledges the purchase.
        history = []
        await store.refreshEntitlements()
        XCTAssertFalse(store.isPro)
    }

    func testSameTransactionWithUpdatedExpiryIsAuthoritative() async {
        var purchase = transaction()
        let store = ProEntitlementStore(now: { self.date }, loadEntitlements: { [purchase] })
        defer { store.stop() }
        store.applyVerifiedTransaction(purchase)
        purchase.expirationDate = date
        await store.refreshEntitlements()
        XCTAssertFalse(store.isPro)
    }

    func testVerifiedRevocationCannotBeUndoneByStaleHistoryOrUpdate() async {
        let purchase = transaction()
        let store = ProEntitlementStore(now: { self.date }, loadEntitlements: { [purchase] })
        defer { store.stop() }
        store.applyVerifiedTransaction(purchase)
        var revoked = purchase
        revoked.revocationDate = date
        store.applyVerifiedTransaction(revoked)
        XCTAssertFalse(store.isPro)
        await store.refreshEntitlements()
        store.applyVerifiedTransaction(purchase)
        XCTAssertFalse(store.isPro)
    }

    func testOlderRevocationCannotRemoveRenewedSubscription() {
        let store = makeStore()
        defer { store.stop() }
        var renewal = transaction()
        renewal.transactionID = 2
        renewal.purchaseDate = date.addingTimeInterval(1)
        store.applyVerifiedTransaction(renewal)
        var oldPurchase = transaction()
        oldPurchase.revocationDate = date
        store.applyVerifiedTransaction(oldPurchase)
        XCTAssertTrue(store.isPro)
    }

    func testUnverifiedAndInvalidTransactionsCannotUnlock() async {
        let store = makeStore()
        defer { store.stop() }
        await store.performPurchase { .unverified }
        XCTAssertEqual(store.purchaseStatus, .failed(ProStoreCopy.unverified))
        XCTAssertFalse(store.isPro)
        var invalid = transaction()
        invalid.productID = "unknown"
        await store.performPurchase { .verified(invalid) }
        XCTAssertEqual(store.purchaseStatus, .failed(ProStoreCopy.notIncluded))
        XCTAssertFalse(store.isPro)
        invalid = transaction()
        invalid.expirationDate = date
        await store.performPurchase { .verified(invalid) }
        XCTAssertEqual(store.purchaseStatus, .failed(ProStoreCopy.notIncluded))
        XCTAssertFalse(store.isPro)
        invalid = transaction()
        invalid.revocationDate = date
        await store.performPurchase { .verified(invalid) }
        XCTAssertEqual(store.purchaseStatus, .failed(ProStoreCopy.notIncluded))
        XCTAssertFalse(store.isPro)
    }

    func testPendingApprovalCompletesThroughVerifiedUpdate() async {
        let store = makeStore()
        defer { store.stop() }
        await store.performPurchase { .pending }
        XCTAssertEqual(store.purchaseStatus, .pending)
        XCTAssertFalse(store.isPro)
        store.resetTransientStatus()
        XCTAssertEqual(store.purchaseStatus, .pending)
        store.applyVerifiedTransaction(transaction())
        XCTAssertEqual(store.purchaseStatus, .succeeded)
        XCTAssertTrue(store.isPro)
    }

    func testApprovalArrivingBeforePendingResultStillSucceeds() async {
        let store = makeStore()
        defer { store.stop() }
        await store.performPurchase {
            store.applyVerifiedTransaction(self.transaction())
            return .pending
        }
        XCTAssertEqual(store.purchaseStatus, .succeeded)
        XCTAssertTrue(store.isPro)
    }

    func testStalePurchaseResultCannotUndoARevocation() async {
        let store = makeStore()
        defer { store.stop() }
        let purchase = transaction()
        var revoked = purchase
        revoked.revocationDate = date
        store.applyVerifiedTransaction(revoked)
        await store.performPurchase { .verified(purchase) }
        XCTAssertEqual(store.purchaseStatus, .failed(ProStoreCopy.notIncluded))
        XCTAssertFalse(store.isPro)
    }

    func testCancellationFailureAndRestoreMessagesResetForNextPresentation() async {
        let store = makeStore()
        defer { store.stop() }
        await store.performPurchase { .cancelled }
        XCTAssertEqual(store.purchaseStatus, .cancelled)
        store.resetTransientStatus()
        XCTAssertEqual(store.purchaseStatus, .idle)
        await store.performPurchase { throw TestFailure.offline }
        XCTAssertEqual(store.purchaseStatus, .failed(ProStoreCopy.purchaseFailed))
        XCTAssertFalse(store.isPro)
        store.resetTransientStatus()
        XCTAssertEqual(store.purchaseStatus, .idle)
        await store.restore()
        XCTAssertEqual(store.restoreStatus, .nothingToRestore)
        store.resetTransientStatus()
        XCTAssertEqual(store.restoreStatus, .idle)
    }

    func testRestoreFailureDoesNotGrantAccess() async {
        let store = ProEntitlementStore(
            now: { self.date }, loadEntitlements: { [] },
            restorePurchases: { throw TestFailure.offline }
        )
        defer { store.stop() }
        await store.restore()
        XCTAssertEqual(store.restoreStatus, .failed(ProStoreCopy.restoreFailed))
        XCTAssertFalse(store.isPro)
    }

    func testOverlappingPurchaseAndRestoreDoNotStart() async throws {
        let result = ProSuspendedOperation<ProPurchaseOutcome>()
        var restores = 0
        var extraPurchases = 0
        let store = ProEntitlementStore(
            now: { self.date }, loadEntitlements: { [] },
            restorePurchases: { restores += 1 }
        )
        defer { store.stop() }
        let purchase = Task {
            await store.performPurchase { await result.run() }
        }
        try await result.waitUntilStarted()
        XCTAssertEqual(store.purchaseStatus, .inProgress)
        store.resetTransientStatus()
        await store.restore()
        await store.performPurchase {
            extraPurchases += 1
            return .cancelled
        }
        XCTAssertEqual(store.purchaseStatus, .inProgress)
        XCTAssertEqual(restores, 0)
        XCTAssertEqual(extraPurchases, 0)
        result.resume(returning: .cancelled)
        await purchase.value
        XCTAssertEqual(store.purchaseStatus, .cancelled)
    }

    /// When the period ends while the app is open, observers must not see an
    /// expired subscription before the refresh has read its billing grace.
    @MainActor
    func testGraceUserIsNeverShownExpiredAtPeriodEnd() async throws {
        var currentDate = date
        var renewing = transaction()
        renewing.expirationDate = date.addingTimeInterval(0.05)
        var inGrace = renewing
        inGrace.gracePeriodExpirationDate = date.addingTimeInterval(3_600)
        let history = ProSuspendedOperation<[ProTransactionSnapshot]>()
        let store = ProEntitlementStore(
            now: { currentDate },
            loadEntitlements: { await history.run() },
            restorePurchases: {},
            observesTransactionUpdates: false
        )
        defer { store.stop() }
        store.applyVerifiedTransaction(renewing)
        XCTAssertTrue(store.isPro)
        let recorder = ProStatusRecorder(store)
        currentDate = date.addingTimeInterval(1)

        try await history.waitUntilStarted()
        XCTAssertEqual(recorder.values, [], "Observers woke before the grace period was read.")
        XCTAssertTrue(store.isPro, "A screen redrawn during the re-check must still see Pro.")
        history.resume(returning: [inGrace])
        try await waitForObservers(recorder) { !$0.isEmpty }

        XCTAssertFalse(recorder.values.contains(false), "Observed Pro states: \(recorder.values)")
        XCTAssertTrue(store.isPro)
    }

    /// A transaction update has no renewal status, so one arriving during the
    /// period-end re-check must not end the hold before grace is read.
    @MainActor
    func testTransactionUpdateDuringPeriodEndCheckKeepsHoldingPro() async throws {
        var currentDate = date
        var renewing = transaction()
        renewing.expirationDate = date.addingTimeInterval(0.05)
        var inGrace = renewing
        inGrace.gracePeriodExpirationDate = date.addingTimeInterval(3_600)
        let periodEndRead = ProSuspendedOperation<[ProTransactionSnapshot]>()
        let laterRead = ProSuspendedOperation<[ProTransactionSnapshot]>()
        var reads = 0
        let store = ProEntitlementStore(
            now: { currentDate },
            loadEntitlements: {
                reads += 1
                return await (reads == 1 ? periodEndRead : laterRead).run()
            },
            restorePurchases: {},
            observesTransactionUpdates: false
        )
        defer { store.stop() }
        store.applyVerifiedTransaction(renewing)
        let recorder = ProStatusRecorder(store)
        currentDate = date.addingTimeInterval(1)

        try await periodEndRead.waitUntilStarted()
        // As the update handler does: apply the update, then refresh.
        store.applyVerifiedTransaction(renewing)
        XCTAssertTrue(store.isPro, "An update without renewal status ended the period-end hold.")
        let later = Task { @MainActor in await store.refreshEntitlements() }
        try await laterRead.waitUntilStarted()
        periodEndRead.resume(returning: [renewing])
        XCTAssertTrue(store.isPro)
        laterRead.resume(returning: [inGrace])
        await later.value
        currentDate = date.addingTimeInterval(1_800)

        XCTAssertFalse(recorder.values.contains(false), "Observed Pro states: \(recorder.values)")
        XCTAssertTrue(store.isPro)
    }

    @MainActor
    private func waitForObservers(
        _ recorder: ProStatusRecorder,
        until condition: ([Bool]) -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(recorder.values), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(recorder.values), "Observed Pro states: \(recorder.values)")
    }

    private func makeStore() -> ProEntitlementStore {
        ProEntitlementStore(now: { self.date }, loadEntitlements: { [] }, restorePurchases: {})
    }

    private func transaction() -> ProTransactionSnapshot {
        ProTransactionSnapshot(
            productID: ProProductID.monthly,
            revocationDate: nil,
            expirationDate: date.addingTimeInterval(3_600),
            transactionID: 1,
            purchaseDate: date
        )
    }

    private enum TestFailure: Error { case offline }
}

/// Records the Pro state each time the store wakes its observers.
@MainActor
private final class ProStatusRecorder {
    private(set) var values: [Bool] = []
    private let store: ProEntitlementStore

    init(_ store: ProEntitlementStore) {
        self.store = store
        track()
    }

    private func track() {
        withObservationTracking { _ = store.isPro } onChange: { [weak self] in
            Task { @MainActor in self?.record() }
        }
    }

    private func record() {
        values.append(store.isPro)
        track()
    }
}

/// A handshake makes interleaving tests deterministic without sleeps or yields.
@MainActor
private final class ProSuspendedOperation<Value> {
    private var hasStarted = false
    private var started: CheckedContinuation<Void, Never>?
    private var result: CheckedContinuation<Value, Never>?

    func run() async -> Value {
        await withCheckedContinuation { continuation in
            result = continuation
            hasStarted = true
            started?.resume()
            started = nil
        }
    }

    /// Throws instead of hanging if the operation never starts, so the test stops.
    func waitUntilStarted(within limit: Duration = .seconds(10)) async throws {
        guard !hasStarted else { return }
        let deadline = Task { @MainActor [weak self] in
            try? await Task.sleep(for: limit)
            guard let self, !self.hasStarted, let waiter = self.started else { return }
            self.started = nil
            waiter.resume()
        }
        await withCheckedContinuation { started = $0 }
        deadline.cancel()
        guard hasStarted else {
            throw StoreKitFixtureFailure("The suspended operation did not start within \(limit).")
        }
    }

    func resume(returning value: Value) {
        result?.resume(returning: value)
        result = nil
    }
}

private func pourStoreKitURL(for testClass: AnyClass) -> URL? {
    for bundle in [Bundle(for: testClass), Bundle.main] {
        if let url = bundle.url(forResource: ProProductID.configurationName, withExtension: "storekit") {
            return url
        }
    }
    return nil
}
