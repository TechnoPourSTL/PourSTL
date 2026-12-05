import SwiftUI
import SwiftData

enum SiteLinks {
    static let home = URL(string: "https://pourstl.com")!
    static let privacy = URL(string: "https://pourstl.com/privacy")!
    static let support = URL(string: "https://pourstl.com/support")!
}

struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(ProEntitlementStore.self) private var pro
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(PourAccountStore.self) private var account
    @Environment(BarCloudSync.self) private var sync
    @Environment(\.personalBarAccess) private var access
    @Environment(\.barSyncActions) private var syncActions
    @State private var confirmLegacyImport = false
    @State private var showVenue = false
    @State private var showAssistant = false
    @State private var showPro = false
    @State private var showResetConfirm = false

    private var proStatus: String {
        guard pro.hasResolvedEntitlements else { return "Checking" }
        return pro.isPro ? "Active" : "Upgrade"
    }

    private var proAccessibilityLabel: String {
        guard pro.hasResolvedEntitlements else { return "PourSTL Pro, checking subscription" }
        return pro.isPro ? "PourSTL Pro, active" : "PourSTL Pro upgrade"
    }

    private var syncIsBusy: Bool { sync.status == .syncing || sync.status == .importing }

    private var syncStatus: String {
        switch sync.status {
        case .idle: return "Waiting"
        case .syncing: return "Syncing"
        case .synced: return "Up to date"
        case .failed: return "Couldn’t sync"
        case .importing: return "Importing"
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    private func siteLink(_ title: String, systemImage: String, url: URL) -> some View {
        Link(destination: url) {
            Label(title, systemImage: systemImage)
                .foregroundStyle(PourColor.textPrimary)
        }
        .accessibilityLabel(title)
        .accessibilityHint("Opens \(url.host() ?? "the website") in your browser")
        .accessibilityIdentifier(url.absoluteString)
    }

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section("Account") {
                    NavigationLink {
                        AccountSettingsView(accountStore: account)
                    } label: {
                        Label(account.account == nil ? "Create an account or sign in" : "Manage account",
                              systemImage: "person.crop.circle")
                    }
                    if account.account != nil {
                        LabeledContent("Cloud sync", value: syncStatus)
                        Button("Sync now") { Task { await syncActions.syncNow() } }
                            .disabled(syncIsBusy)
                        if syncActions.hasLegacyData() {
                            Button("Import data from this iPhone") { confirmLegacyImport = true }
                                .disabled(syncIsBusy)
                        }
                    }
                }

                Section("Appearance") {
                    AdaptiveSegmentedPicker(
                        title: "Appearance",
                        selection: $settings.appearance,
                        options: AppAppearance.allCases,
                        optionTitle: { $0.displayName }
                    )
                }

                Section("Measurement") {
                    AdaptiveSegmentedPicker(
                        title: "Preferred units",
                        selection: $settings.unit,
                        options: UnitPreference.allCases,
                        optionTitle: { $0.rawValue }
                    )
                }

                Section("Assistant") {
                    Button {
                        showAssistant = true
                    } label: {
                        Label("Bar Assistant", systemImage: "sparkles")
                            .foregroundStyle(PourColor.textPrimary)
                    }
                    .accessibilityLabel("Bar Assistant")
                    .accessibilityHint("Recipe helper using the recipes and My Bar data available on this iPhone")
                    .accessibilityAddTraits(.isButton)
                }

                Section("Bar") {
                    Button {
                        access.save { showVenue = true }
                    } label: {
                        Label("Venue check-in", systemImage: "mappin.and.ellipse")
                            .foregroundStyle(PourColor.textPrimary)
                    }
                    .accessibilityLabel("Check in to venue")
                    .accessibilityAddTraits(.isButton)
                }

                Section("Pro") {
                    Button {
                        showPro = true
                    } label: {
                        HStack {
                            Label("PourSTL Pro", systemImage: "crown")
                                .foregroundStyle(PourColor.gold)
                            Spacer()
                            Text(proStatus)
                                .font(.subheadline)
                                .foregroundStyle(pro.isPro ? PourColor.canMake : PourColor.textSecondary)
                        }
                    }
                    .accessibilityLabel(proAccessibilityLabel)
                    .accessibilityAddTraits(.isButton)
                    ForEach(ProGate.features) { feature in
                        Label(feature.text, systemImage: feature.symbol)
                            .font(.subheadline)
                            .foregroundStyle(PourColor.textSecondary)
                    }
                }

                Section("Support") {
                    siteLink("Get support", systemImage: "questionmark.bubble", url: SiteLinks.support)
                    siteLink("Privacy policy", systemImage: "hand.raised", url: SiteLinks.privacy)
                    siteLink("PourSTL website", systemImage: "safari", url: SiteLinks.home)
                    Button {
                        showResetConfirm = true
                    } label: {
                        Label("Replay onboarding", systemImage: "arrow.counterclockwise")
                            .foregroundStyle(PourColor.textPrimary)
                    }
                    .accessibilityLabel("Replay onboarding")
                    .accessibilityAddTraits(.isButton)
                }

                Section("About") {
                    HStack {
                        Text("Version")
                        Spacer()
                        Text(appVersion).foregroundStyle(PourColor.textSecondary)
                    }
                    .accessibilityLabel("Version \(appVersion)")
                    Text("Your account syncs custom recipes, My Bar inventory, favorites, and shopping lists. The Bar Assistant runs on this iPhone.")
                        .font(.caption)
                        .foregroundStyle(PourColor.textTertiary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(PourColor.background)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityLabel("Done")
                        .accessibilityAddTraits(.isButton)
                }
            }
            .sheet(isPresented: $showVenue) { VenueSheet() }
            .sheet(isPresented: $showAssistant) { AssistantSheet() }
            .sheet(isPresented: $showPro) { ProUpsellView() }
            .confirmationDialog("Import saved bar data?", isPresented: $confirmLegacyImport) {
                Button("Import into this account") {
                    Task { await syncActions.importLegacy() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Import the recipes, favorites, inventory, and shopping items saved by your previous PourSTL install.")
            }
            .confirmationDialog("Replay onboarding on next launch?", isPresented: $showResetConfirm) {
                Button("Replay onboarding") {
                    settings.hasCompletedOnboarding = false
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .preferredColorScheme(settings.appearance.colorScheme)
    }
}
