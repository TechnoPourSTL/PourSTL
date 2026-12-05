import SwiftUI
import SwiftData

enum AppTab: String {
    case home, bar, shopping, favorites
}

/// Routes `pourstl://` deep links, with existing `pour://` links supported:
/// - pourstl://tab/bar, pourstl://tab/shopping, pourstl://tab/favorites
/// - pourstl://recipe?name=Negroni
@Observable
final class DeepLinkRouter {
    var pendingTab: AppTab? = nil
    var pendingRecipeName: String? = nil

    func handle(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["pourstl", "pour"].contains(scheme) else { return }
        switch url.host {
        case "tab":
            if let raw = url.pathComponents.dropFirst().first,
               let tab = AppTab(rawValue: raw) {
                pendingTab = tab
            }
        case "recipe":
            if let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "name" })?.value,
               !name.isEmpty {
                pendingTab = .home
                pendingRecipeName = name
            } else if let raw = url.pathComponents.dropFirst().first {
                pendingTab = .home
                pendingRecipeName = raw.removingPercentEncoding
            }
        default:
            break
        }
    }
}

/// Opens the same persistent store on every attempt. A failed open never creates
/// a replacement store, clears data, or mounts views that could seed new data.
@Observable
final class PersistentStoreController {
    private(set) var container: ModelContainer?
    private(set) var hasAttemptedOpen = false
    private let openContainer: () throws -> ModelContainer

    init(openContainer: @escaping () throws -> ModelContainer) {
        self.openContainer = openContainer
    }

    convenience init() {
        self.init(openContainer: PersistentStoreController.openDefaultContainer)
    }

    func openIfNeeded() {
        guard !hasAttemptedOpen else { return }
        retry()
    }

    func retry() {
        // Keep a successfully loaded store and its active contexts intact.
        guard container == nil else { return }
        do {
            container = try openContainer()
        } catch {
            // Leave the original store untouched so a later attempt can recover.
        }
        hasAttemptedOpen = true
    }

    private static var barSchema: Schema {
        Schema([
            Recipe.self,
            IngredientLine.self,
            InventoryItem.self,
            ShoppingListItem.self,
            Venue.self,
        ])
    }

    private static func openDefaultContainer() throws -> ModelContainer {
        if !LaunchConfiguration.usesEphemeralStore {
            try FileManager.default.createDirectory(
                at: .applicationSupportDirectory, withIntermediateDirectories: true
            )
        }
        let schema = barSchema
        let configuration = ModelConfiguration(
            schema: schema, isStoredInMemoryOnly: LaunchConfiguration.usesEphemeralStore
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    static func openGuestContainer() throws -> ModelContainer {
        let schema = barSchema
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    static func openAccountContainer(_ id: UUID) throws -> ModelContainer {
        let folder = accountFolder(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let schema = Schema([
            Recipe.self,
            IngredientLine.self,
            InventoryItem.self,
            ShoppingListItem.self,
            Venue.self,
            BarSyncCheckpoint.self,
        ])
        let configuration = ModelConfiguration(
            schema: schema, url: folder.appending(path: "Bar.store"), cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    static func removeAccountData(_ id: UUID) throws {
        let folder = accountFolder(id)
        if FileManager.default.fileExists(atPath: folder.path()) {
            try FileManager.default.removeItem(at: folder)
        }
        UserDefaults.standard.removePersistentDomain(forName: accountPreferencesName(id))
    }

    static func accountPreferencesName(_ id: UUID) -> String {
        "bar.pourstl.app.account.\(id.uuidString.lowercased())"
    }

    private static func accountFolder(_ id: UUID) -> URL {
        URL.applicationSupportDirectory
            .appending(path: "Accounts", directoryHint: .isDirectory)
            .appending(path: id.uuidString.lowercased(), directoryHint: .isDirectory)
    }
}

@main
struct PourSTLApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @AppStorage("pourstl.pendingLocalAccountDeletion") private var pendingDeletion = ""
    @State private var legacyStore = PersistentStoreController()
    @State private var guestStore = PersistentStoreController(
        openContainer: PersistentStoreController.openGuestContainer
    )
    @State private var accountStore: PersistentStoreController?
    @State private var selectedAccountID: UUID?
    @State private var settings: AppSettings
    @State private var router = DeepLinkRouter()
    @State private var pro: ProEntitlementStore
    @State private var account = PourAccountStore()
    @State private var sync = BarCloudSync()
    @State private var showSignIn = false
    @State private var finishedSessionRestore = false
    @State private var removalError = false
    @State private var showDeletionConfirmation = false

    init() {
        let settings = AppSettings(defaults: LaunchConfiguration.settingsDefaults)
        if LaunchConfiguration.isUITesting {
            settings.hasCompletedOnboarding = true
        }
        _settings = State(initialValue: settings)
        _pro = State(initialValue: ProEntitlementStore.forAppLaunch(
            uiTesting: LaunchConfiguration.isUITesting, testsWithPro: LaunchConfiguration.testsWithPro
        ))
    }

    var body: some Scene {
        @Bindable var account = account
        WindowGroup {
            Group {
                if finishedSessionRestore, let activeStore {
                    if let container = activeStore.container {
                        ContentView()
                            .modelContainer(container)
                            .id(selectedAccountID)
                    } else if activeStore.hasAttemptedOpen {
                        StoreRecoveryView { activeStore.retry() }
                    } else {
                        openProgress
                    }
                } else {
                    openProgress
                }
            }
            .environment(settings)
            .environment(router)
            .environment(pro)
            .environment(account)
            .environment(sync)
            .environment(\.personalBarAccess, PersonalBarAccess(
                canSave: LaunchConfiguration.usesLocalPersonalBar || selectedAccountID != nil,
                requestSignIn: { showSignIn = true }
            ))
            .environment(\.barSyncActions, BarSyncActions(
                hasLegacyData: hasLegacyData, syncNow: syncNow, importLegacy: importLegacy
            ))
            .preferredColorScheme(settings.appearance.colorScheme)
            .tint(PourColor.accent)
            .task {
                if !LaunchConfiguration.isUITesting && !ProRuntime.isUnitTestHost {
                    await account.restoreSession()
                }
                selectStore(for: account.account?.id)
                finishedSessionRestore = true
                if !pendingDeletion.isEmpty { removeDeletedAccountData() }
            }
            .task {
                // XCTest hosts this app. Tests open the StoreKit session themselves.
                guard !ProRuntime.isUnitTestHost else { return }
                await pro.start()
            }
            .task(id: syncScope) {
                guard syncScope.isActive, syncScope.accountID != nil else { return }
                while !Task.isCancelled {
                    await synchronize(force: false)
                    do { try await Task.sleep(for: .seconds(5)) }
                    catch { return }
                }
            }
            .sheet(isPresented: $showSignIn) {
                NavigationStack {
                    AccountSettingsView(accountStore: account)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { showSignIn = false }
                            }
                        }
                }
            }
            .alert("Remove PourSTL from Sign in with Apple", isPresented: $account.needsManualAppleRevocation) {
                Button("Open Apple Account") {
                    if let url = URL(string: "https://account.apple.com/") { openURL(url) }
                }
                Button("Done", role: .cancel) {}
            } message: {
                Text("Your PourSTL account was deleted. In your Apple Account under Sign-In and Security, open Sign in with Apple and remove PourSTL.")
            }
            .alert("PourSTL account deleted", isPresented: $showDeletionConfirmation) {
                Button("Done", role: .cancel) {}
            } message: {
                Text("Your synced bar data and account have been deleted.")
            }
            .alert("Local account data couldn’t be removed", isPresented: $removalError) {
                Button("Retry") { removeDeletedAccountData() }
                Button("Close", role: .cancel) {}
            } message: {
                Text("Your account was deleted online. Try again to remove its saved data from this iPhone.")
            }
            .onChange(of: account.account?.id) { _, id in
                selectStore(for: id)
                if id != nil { showSignIn = false }
            }
            .onChange(of: account.deletedAccountID) { _, id in
                guard let id else { return }
                pendingDeletion = id.uuidString
                removeDeletedAccountData()
                if !account.needsManualAppleRevocation && !removalError { showDeletionConfirmation = true }
            }
            .onOpenURL { router.handle($0) }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active,
                      !ProRuntime.isUnitTestHost,
                      !LaunchConfiguration.isUITesting else { return }
                Task { await pro.refreshEntitlements() }
            }
        }
    }

    private var activeStore: PersistentStoreController? {
        if LaunchConfiguration.usesLocalPersonalBar { return legacyStore }
        if account.account?.id != selectedAccountID { return nil }
        return selectedAccountID == nil ? guestStore : accountStore
    }

    private var openProgress: some View {
        ProgressView("Opening your bar…")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PourColor.background)
    }

    private var syncScope: SyncScope {
        SyncScope(accountID: selectedAccountID, isActive: scenePhase == .active)
    }

    private func selectStore(for id: UUID?) {
        guard selectedAccountID != id || activeStore?.hasAttemptedOpen != true else { return }
        sync.activate(accountID: id)
        selectedAccountID = id
        if let id {
            let store = PersistentStoreController {
                try PersistentStoreController.openAccountContainer(id)
            }
            accountStore = store
            settings = AppSettings(
                personalDefaults: UserDefaults(suiteName: PersistentStoreController.accountPreferencesName(id))
            )
            store.openIfNeeded()
            legacyStore.openIfNeeded()
        } else {
            accountStore = nil
            if !LaunchConfiguration.isUITesting {
                settings = AppSettings()
            }
            activeStore?.openIfNeeded()
        }
    }

    private func removeDeletedAccountData() {
        guard let id = UUID(uuidString: pendingDeletion), account.account?.id != id else { return }
        selectStore(for: account.account?.id)
        do {
            try PersistentStoreController.removeAccountData(id)
            pendingDeletion = ""
        } catch {
            removalError = true
        }
    }

    private func hasLegacyData() -> Bool {
        guard let id = selectedAccountID, let container = legacyStore.container else { return false }
        return sync.hasLegacyData(in: container, for: id)
    }

    private func syncNow() async {
        await synchronize(force: true)
    }

    private func synchronize(force: Bool) async {
        guard let id = selectedAccountID, let container = accountStore?.container,
              account.account?.id == id else { return }
        do {
            let authorization = try await account.authorizedAccount()
            guard authorization.accountID == id, !Task.isCancelled else { return }
            await sync.synchronize(account: authorization, container: container, force: force)
        } catch {
            sync.reportConnectivityIssue(for: id)
        }
    }

    private func importLegacy() async {
        guard let id = selectedAccountID, let source = legacyStore.container,
              let destination = accountStore?.container, account.account?.id == id else { return }
        do {
            let authorization = try await account.authorizedAccount()
            guard authorization.accountID == id, !Task.isCancelled else { return }
            if await sync.importLegacy(account: authorization, from: source, to: destination),
               selectedAccountID == id {
                let previous = AppSettings()
                settings.ingredientPrices.merge(previous.ingredientPrices) { current, _ in current }
            }
        } catch {
            sync.reportConnectivityIssue(for: id)
        }
    }
}

private struct SyncScope: Equatable {
    let accountID: UUID?
    let isActive: Bool
}

private struct StoreRecoveryView: View {
    let retry: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.system(size: 48))
                    .foregroundStyle(PourColor.accent)
                    .accessibilityHidden(true)
                Text("Your bar needs a moment")
                    .font(.pourTitle)
                    .foregroundStyle(PourColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("PourSTL couldn’t open your saved recipes and inventory. Your data has not been erased. Try again, or close and reopen PourSTL.")
                    .font(.body)
                    .foregroundStyle(PourColor.textSecondary)
                Button("Retry", action: retry)
                    .buttonStyle(PourPrimaryButtonStyle())
                Link("Get help", destination: SiteLinks.support)
                    .font(.body.weight(.semibold))
                    .frame(minHeight: 44)
            }
            .multilineTextAlignment(.center)
            .padding(28)
            .frame(maxWidth: 480)
            .frame(maxWidth: .infinity)
            .padding(.top, 72)
        }
        .background(PourColor.background)
    }
}
