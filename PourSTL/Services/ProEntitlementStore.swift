import StoreKit
import UIKit

/// StoreKit requests never block the free offline tools. Verified transactions
/// unlock immediately; entitlement refreshes reconcile the App Store history.
@MainActor
@Observable
final class ProEntitlementStore {
    private(set) var products: [Product] = []
    private(set) var productsState: ProProductsState = .idle
    private(set) var purchaseStatus: ProPurchaseStatus = .idle
    private(set) var restoreStatus: ProRestoreStatus = .idle
    private(set) var hasResolvedEntitlements = false
    private(set) var isObservingTransactions = false
    private(set) var notice: String?

    var activeProductIDs: Set<String> {
        // An expiry wakes observers even when StoreKit sends no new transaction.
        _ = entitlementRevision
        return ProEntitlementDecision.activeProductIDs(
            in: entitlementSnapshots, knownProductIDs: ProProductID.all, now: decisionDate()
        )
    }

    var isPro: Bool { !activeProductIDs.isEmpty }

    var offers: [ProProductOffer] {
        products.map { product in
            ProProductOffer(id: product.id, title: ProProductFormatting.offerTitle(for: product))
        }
    }

    private var entitlementSnapshots: [ProTransactionSnapshot] = []
    private var entitlementRevision = 0
    // Keep a directly verified transaction until currentEntitlements catches up.
    private var unreconciledTransactions: [String: ProTransactionSnapshot] = [:]
    private var expirationTask: Task<Void, Never>?
    /// The next period end. Until its re-check finishes, a subscription that
    /// reaches it stays active, so a billing grace period StoreKit has not yet
    /// reported cannot briefly lock Pro and close a Pro screen.
    private var periodEndCheck: Date?
    /// When the period-end timer is due. It counts time asleep, so it is due
    /// right after a resume, but not when only the wall clock jumps forward.
    private var periodEndTimerDue: ContinuousClock.Instant?
    private var periodEndCompletion: PeriodEndCheckCompletion?
    private let periodEndCheckLimit: Duration
    private var hasStarted = false
    private var refreshGeneration = 0
    private var operationInProgress = false
    private let now: () -> Date
    private let loadEntitlements: () async -> [ProTransactionSnapshot]
    private let restorePurchases: () async throws -> Void
    private let observesTransactionUpdates: Bool

    init(
        now: @escaping () -> Date = Date.init,
        loadEntitlements: (() async -> [ProTransactionSnapshot])? = nil,
        restorePurchases: (() async throws -> Void)? = nil,
        observesTransactionUpdates: Bool = true,
        periodEndCheckLimit: Duration = .seconds(10)
    ) {
        self.now = now
        self.periodEndCheckLimit = periodEndCheckLimit
        self.loadEntitlements = loadEntitlements ?? { await Self.currentEntitlements() }
        self.restorePurchases = restorePurchases ?? { try await AppStore.sync() }
        self.observesTransactionUpdates = observesTransactionUpdates
    }

    /// UI navigation tests use an explicitly free or paid fixture. Their app process
    /// must not inherit receipts from StoreKit unit tests on the same simulator.
    /// Release always uses the real App Store, regardless of launch arguments.
    static func forAppLaunch(uiTesting: Bool, testsWithPro: Bool = false) -> ProEntitlementStore {
        #if DEBUG
        if uiTesting {
            return ProEntitlementStore(
                loadEntitlements: {
                    testsWithPro ? [
                        ProTransactionSnapshot(productID: ProProductID.monthly, revocationDate: nil, expirationDate: nil),
                    ] : []
                },
                restorePurchases: {},
                observesTransactionUpdates: false
            )
        }
        #endif
        return ProEntitlementStore()
    }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        if observesTransactionUpdates {
            // Subscribe before parking so a transaction that is already queued
            // is applied to this store. start() returns only once that consumer
            // is suspended inside Transaction.updates.
            isObservingTransactions = true
            TransactionUpdateCenter.shared.subscribe(self)
            await TransactionUpdateCenter.shared.arm()
            guard hasStarted else {
                TransactionUpdateCenter.shared.unsubscribe(self)
                isObservingTransactions = false
                return
            }
        }
        guard hasStarted else { return }
        await refreshEntitlements()
    }

    func stop() {
        // Leave the process-wide StoreKit consumer running. Cancelling it does
        // not leave Transaction.updates, and the next consumer then misses the
        // purchase or deadlocks currentEntitlements during fixture cleanup.
        TransactionUpdateCenter.shared.unsubscribe(self)
        isObservingTransactions = false
        expirationTask?.cancel()
        expirationTask = nil
        periodEndCheck = nil
        periodEndTimerDue = nil
        periodEndCompletion?.resume()
        periodEndCompletion = nil
        refreshGeneration += 1
        hasStarted = false
    }

    func loadProducts() async {
        guard productsState != .loading else { return }
        productsState = .loading
        do {
            let loaded = try await Product.products(for: ProProductID.ordered)
            products = Self.sorted(loaded)
            productsState = products.isEmpty ? .unavailable : .loaded
        } catch {
            products = []
            productsState = .unavailable
        }
    }

    func purchase(productID: String) async {
        guard !operationInProgress else { return }
        guard let product = products.first(where: { $0.id == productID }) else {
            purchaseStatus = .failed(ProStoreCopy.productMissing)
            Haptics.error()
            return
        }
        var transactionToFinish: Transaction?
        await performPurchase {
            switch try await product.purchase() {
            case .success(let verification):
                guard let transaction = Self.verifiedTransaction(verification) else {
                    return .unverified
                }
                transactionToFinish = transaction
                return .verified(Self.snapshot(transaction))
            case .pending:
                return .pending
            case .userCancelled:
                return .cancelled
            @unknown default:
                return .unexpected
            }
        }
        // Access is applied before finishing or awaiting another StoreKit query.
        await transactionToFinish?.finish()
    }

    /// The StoreKit adapter above supplies verified outcomes. Tests inject the
    /// same outcomes to cover successful, pending and failed purchase behavior.
    func performPurchase(_ purchase: () async throws -> ProPurchaseOutcome) async {
        guard !operationInProgress else { return }
        operationInProgress = true
        defer { operationInProgress = false }
        purchaseStatus = .inProgress
        restoreStatus = .idle
        notice = nil
        do {
            switch try await purchase() {
            case .verified(let transaction):
                applyVerifiedTransaction(transaction)
                let unlocks = ProEntitlementDecision.isActive(
                    transaction, knownProductIDs: ProProductID.all, now: now()
                ) && activeProductIDs.contains(transaction.productID)
                purchaseStatus = ProPurchaseInterpreter.successStatus(verified: true, unlocksPro: unlocks)
                if unlocks { Haptics.success() } else { Haptics.error() }
            case .unverified:
                purchaseStatus = .failed(ProStoreCopy.unverified)
                Haptics.error()
            case .pending:
                // Approval can arrive through Transaction.updates while the
                // purchase sheet is returning its pending result.
                purchaseStatus = isPro ? .succeeded : .pending
                if !isPro { Haptics.warning() }
            case .cancelled:
                purchaseStatus = .cancelled
            case .unexpected:
                purchaseStatus = .failed(ProStoreCopy.unexpected)
                Haptics.error()
            }
        } catch {
            purchaseStatus = .failed(ProStoreCopy.purchaseFailed)
            Haptics.error()
        }
    }

    func restore() async {
        guard !operationInProgress else { return }
        operationInProgress = true
        defer { operationInProgress = false }
        restoreStatus = .inProgress
        purchaseStatus = .idle
        notice = nil
        do {
            try await restorePurchases()
            await refreshEntitlements()
            restoreStatus = ProRestoreInterpreter.status(isPro: isPro)
            if isPro { Haptics.success() }
        } catch {
            restoreStatus = .failed(ProStoreCopy.restoreFailed)
            Haptics.error()
        }
    }

    func resetTransientStatus() {
        guard !operationInProgress else { return }
        // An approval request remains pending until StoreKit resolves it.
        if purchaseStatus != .pending { purchaseStatus = .idle }
        restoreStatus = .idle
        notice = nil
    }

    func manageSubscriptions() async {
        guard !operationInProgress else { return }
        guard let scene = Self.foregroundScene() else {
            notice = ProStoreCopy.manageUnavailable
            return
        }
        do {
            try await AppStore.showManageSubscriptions(in: scene)
            notice = nil
            await refreshEntitlements()
        } catch {
            notice = ProStoreCopy.manageFailed
        }
    }

    func refreshEntitlements() async {
        refreshGeneration += 1
        let generation = refreshGeneration
        var snapshots = await loadEntitlements()
        guard generation == refreshGeneration else { return }
        for (productID, pending) in unreconciledTransactions {
            let current = snapshots.filter { $0.productID == productID }
            if current.contains(where: { Self.reconciles($0, pending: pending) }) {
                unreconciledTransactions[productID] = nil
            } else {
                snapshots.removeAll { $0.productID == productID }
                snapshots.append(pending)
            }
        }
        entitlementSnapshots = snapshots
        hasResolvedEntitlements = true
        resolvePendingPurchase()
        scheduleExpiration()
    }

    /// Only call with the result of StoreKit verification. A late entitlement
    /// query must never overwrite a purchase or revocation received meanwhile.
    func applyVerifiedTransaction(_ transaction: ProTransactionSnapshot) {
        guard ProProductID.all.contains(transaction.productID) else { return }
        var transaction = transaction
        if let current = entitlementSnapshots.first(where: {
            $0.productID == transaction.productID && $0.transactionID != nil && $0.transactionID == transaction.transactionID
        }) {
            if current.revocationDate != nil, transaction.revocationDate == nil { return }
            if current.isUpgraded, !transaction.isUpgraded { return }
            // A transaction update carries no renewal status. Keep the verified
            // grace period until the next entitlement refresh re-reads it.
            if transaction.gracePeriodExpirationDate == nil {
                transaction.gracePeriodExpirationDate = current.gracePeriodExpirationDate
            }
        }
        if let newer = entitlementSnapshots.first(where: {
            $0.productID == transaction.productID && Self.isNewer($0, than: transaction)
        }), newer.transactionID != transaction.transactionID { return }
        refreshGeneration += 1
        unreconciledTransactions[transaction.productID] = transaction
        entitlementSnapshots.removeAll { $0.productID == transaction.productID }
        entitlementSnapshots.append(transaction)
        hasResolvedEntitlements = true
        resolvePendingPurchase()
        // An update carries no renewal status, so it can't end a period-end
        // check; the refresh that follows it reschedules when it commits.
        if periodEndCompletion == nil { scheduleExpiration() }
    }

    private func resolvePendingPurchase() {
        if purchaseStatus == .pending, isPro {
            purchaseStatus = .succeeded
            Haptics.success()
        }
        if !isPro {
            if purchaseStatus == .succeeded { purchaseStatus = .idle }
            if restoreStatus == .restored { restoreStatus = .idle }
        }
    }

    private func scheduleExpiration() {
        // Entitlements were just committed, so a pending period-end check is done.
        periodEndCompletion?.resume()
        periodEndCompletion = nil
        expirationTask?.cancel()
        let currentDate = now()
        guard let expiration = entitlementSnapshots.compactMap({ transaction -> Date? in
            guard ProEntitlementDecision.isActive(transaction, knownProductIDs: ProProductID.all, now: currentDate) else { return nil }
            return ProEntitlementDecision.accessEndDate(transaction)
        }).min() else {
            expirationTask = nil
            periodEndCheck = nil
            periodEndTimerDue = nil
            return
        }
        periodEndCheck = expiration
        let delay = max(0, expiration.timeIntervalSince(currentDate))
        periodEndTimerDue = .now + .seconds(delay)
        expirationTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            await self.checkPeriodEnd(expiration)
        }
    }

    private func decisionDate() -> Date {
        let date = now()
        guard let periodEnd = periodEndCheck, date >= periodEnd else { return date }
        // Hold while the check runs or its timer is due (including after a
        // resume). Being due allows `periodEndCheckLimit` of slack so the wall
        // clock reaching the period end just before the timer fires doesn't
        // flicker; a wall-clock jump further ahead of the timer gets no hold.
        let timerIsDue = periodEndTimerDue.map { .now >= $0 - periodEndCheckLimit } ?? false
        guard periodEndCompletion != nil || timerIsDue else { return date }
        return periodEnd.addingTimeInterval(-0.001)
    }

    /// Re-read before waking observers, so billing grace is known first. The
    /// check ends when any refresh or update commits entitlements, or after
    /// `periodEndCheckLimit` if StoreKit stalls.
    private func checkPeriodEnd(_ periodEnd: Date) async {
        let finished = PeriodEndCheckCompletion()
        periodEndCompletion = finished
        await withCheckedContinuation { continuation in
            finished.continuation = continuation
            Task { @MainActor [weak self] in await self?.refreshEntitlements() }
            Task { @MainActor [limit = self.periodEndCheckLimit] in
                try? await Task.sleep(for: limit)
                finished.resume()
            }
        }
        // After a commit, scheduleExpiration already set the next hold. After a
        // timeout, schedule from what is known, including any update applied.
        if periodEndCompletion === finished {
            periodEndCompletion = nil
            scheduleExpiration()
        }
        entitlementRevision += 1
    }


    private static func currentEntitlements() async -> [ProTransactionSnapshot] {
        var snapshots: [ProTransactionSnapshot] = []
        for await result in Transaction.currentEntitlements {
            guard let transaction = verifiedTransaction(result) else { continue }
            var current = snapshot(transaction)
            if transaction.productType == .autoRenewable,
               let expirationDate = transaction.expirationDate, expirationDate <= Date(),
               let status = await transaction.subscriptionStatus {
                current.gracePeriodExpirationDate = ProGracePeriod.expirationDate(
                    originalTransactionID: transaction.originalID,
                    productID: transaction.productID,
                    statuses: [renewalStatusSnapshot(status)]
                )
            }
            snapshots.append(current)
        }
        return snapshots
    }

    static func renewalStatusSnapshot(_ status: Product.SubscriptionInfo.Status) -> ProRenewalStatusSnapshot {
        var snapshot = ProRenewalStatusSnapshot(isInGracePeriod: status.state == .inGracePeriod)
        if let transaction = verifiedTransaction(status.transaction) {
            snapshot.transaction = .init(originalID: transaction.originalID, productID: transaction.productID)
        }
        if let renewal = verifiedTransaction(status.renewalInfo) {
            snapshot.renewal = .init(
                originalTransactionID: renewal.originalTransactionID,
                gracePeriodExpirationDate: renewal.gracePeriodExpirationDate
            )
        }
        return snapshot
    }

    fileprivate static func snapshot(_ transaction: Transaction) -> ProTransactionSnapshot {
        ProTransactionSnapshot(
            productID: transaction.productID,
            revocationDate: transaction.revocationDate,
            expirationDate: transaction.expirationDate,
            transactionID: transaction.id,
            purchaseDate: transaction.purchaseDate,
            isUpgraded: transaction.isUpgraded
        )
    }

    private static func isNewer(_ current: ProTransactionSnapshot, than pending: ProTransactionSnapshot) -> Bool {
        guard let currentDate = current.purchaseDate, let pendingDate = pending.purchaseDate else { return false }
        return currentDate > pendingDate
    }

    private static func reconciles(_ current: ProTransactionSnapshot, pending: ProTransactionSnapshot) -> Bool {
        if isNewer(current, than: pending) { return true }
        guard let transactionID = pending.transactionID, current.transactionID == transactionID else {
            return current == pending
        }
        // Do not undo a revocation or upgrade with a stale copy of the same ID.
        if pending.revocationDate != nil, current.revocationDate == nil { return false }
        if pending.isUpgraded, !current.isUpgraded { return false }
        return true
    }

    static func verifiedTransaction<T>(_ result: VerificationResult<T>) -> T? {
        guard case .verified(let value) = result else { return nil }
        return value
    }

    private static func sorted(_ products: [Product]) -> [Product] {
        let order = ProProductID.ordered
        return products.sorted { lhs, rhs in
            let left = order.firstIndex(of: lhs.id) ?? order.count
            let right = order.firstIndex(of: rhs.id) ?? order.count
            if left == right { return lhs.id < rhs.id }
            return left < right
        }
    }

    private static func foregroundScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }
}

/// One StoreKit consumer for the process. `Transaction.updates` does not replay
/// events that arrive before `next()` is waiting, and a cancelled iterator stays
/// attached until the next event. Per-test listeners therefore either miss the
/// purchase or wedge `Transaction.currentEntitlements` while the fixture is cleared.
@MainActor
private final class TransactionUpdateCenter {
    static let shared = TransactionUpdateCenter()

    private final class Subscriber {
        weak var store: ProEntitlementStore?
        init(_ store: ProEntitlementStore) { self.store = store }
    }

    private var listenerTask: Task<Void, Never>?
    private var subscribers: [ObjectIdentifier: Subscriber] = [:]
    private var waitEpoch = 0
    private var parkedEpoch = -1
    private var armWaiters: [CheckedContinuation<Void, Never>] = []

    func subscribe(_ store: ProEntitlementStore) {
        subscribers[ObjectIdentifier(store)] = Subscriber(store)
    }

    func unsubscribe(_ store: ProEntitlementStore) {
        subscribers.removeValue(forKey: ObjectIdentifier(store))
    }

    /// Returns only when the shared consumer is suspended in `Transaction.updates`.
    func arm() async {
        if parkedEpoch == waitEpoch { return }
        await withCheckedContinuation { continuation in
            armWaiters.append(continuation)
            guard listenerTask == nil else { return }
            listenerTask = Task { @MainActor in
                await self.consumeUpdates()
            }
        }
    }

    private func consumeUpdates() async {
        defer { resumeArmWaiters() }
        while !Task.isCancelled {
            var iterator = Transaction.updates.makeAsyncIterator()
            while !Task.isCancelled {
                let epoch = waitEpoch
                Task { @MainActor in self.markParked(epoch) }
                guard let update = await iterator.next() else {
                    markBusy()
                    break
                }
                markBusy()
                await handle(update)
            }
        }
    }

    private func markParked(_ epoch: Int) {
        // Ignore a signal scheduled for an iterator call that already resumed.
        guard waitEpoch == epoch else { return }
        parkedEpoch = epoch
        resumeArmWaiters()
    }

    private func markBusy() {
        waitEpoch += 1
        parkedEpoch = -1
    }

    private func resumeArmWaiters() {
        let waiters = armWaiters
        armWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func handle(_ update: VerificationResult<Transaction>) async {
        guard let transaction = ProEntitlementStore.verifiedTransaction(update) else { return }
        let snapshot = ProEntitlementStore.snapshot(transaction)
        let stores = subscribers.values.compactMap(\.store).filter(\.isObservingTransactions)
        for store in stores {
            store.applyVerifiedTransaction(snapshot)
        }
        await transaction.finish()
        for store in stores where store.isObservingTransactions {
            await store.refreshEntitlements()
        }
    }
}

@MainActor
private final class PeriodEndCheckCompletion {
    var continuation: CheckedContinuation<Void, Never>?

    func resume() {
        continuation?.resume()
        continuation = nil
    }
}
