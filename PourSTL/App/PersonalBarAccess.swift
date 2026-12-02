import SwiftUI

struct PersonalBarAccess {
    let canSave: Bool
    let requestSignIn: () -> Void

    func save(_ action: () -> Void) {
        if canSave { action() }
        else { requestSignIn() }
    }
}

struct BarSyncActions {
    let hasLegacyData: () -> Bool
    let syncNow: () async -> Void
    let importLegacy: () async -> Void
}

private enum PersonalBarAccessKey: EnvironmentKey {
    static let defaultValue = PersonalBarAccess(canSave: true, requestSignIn: {})
}

private enum BarSyncActionsKey: EnvironmentKey {
    static let defaultValue = BarSyncActions(hasLegacyData: { false }, syncNow: {}, importLegacy: {})
}

extension EnvironmentValues {
    var personalBarAccess: PersonalBarAccess {
        get { self[PersonalBarAccessKey.self] }
        set { self[PersonalBarAccessKey.self] = newValue }
    }

    var barSyncActions: BarSyncActions {
        get { self[BarSyncActionsKey.self] }
        set { self[BarSyncActionsKey.self] = newValue }
    }
}

struct PersonalBarSignInPrompt: View {
    @Environment(\.personalBarAccess) private var access
    let title: String
    let symbol: String
    let message: String

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: symbol)
                        .font(.largeTitle)
                        .foregroundStyle(PourColor.accent)
                        .accessibilityHidden(true)
                    Text(message)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(PourColor.textSecondary)
                    Button("Create an account or sign in", action: access.requestSignIn)
                        .buttonStyle(PourPrimaryButtonStyle())
                }
                .padding(24)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .background(PourColor.background)
            .navigationTitle(title)
        }
    }
}
