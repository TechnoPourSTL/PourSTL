import AuthenticationServices
import CryptoKit
import Security
import SwiftUI

@MainActor
struct AccountSettingsView: View {
    let accountStore: PourAccountStore

    @State private var mode: EmailMode = .signIn
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var appleNonce: String?
    @State private var isBusy = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var confirmDeletion = false
    @State private var confirmDeletionWithoutAppleRevocation = false
    @State private var needsAppleDeletionAuthorization = false
    @State private var canDeleteWithoutAppleRevocation = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Form {
            if accountStore.isRestoringSession {
                ProgressView("Restoring your account")
            } else if let account = accountStore.account {
                signedInSections(account)
            } else if accountStore.isConfigured {
                signedOutSections
            } else {
                Text("Account sign-in is unavailable in this build.")
            }

            if let statusMessage {
                Text(statusMessage)
                    .foregroundStyle(.secondary)
            }
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
            }
            if isBusy {
                ProgressView("Working")
            }
        }
        .navigationTitle("PourSTL Account")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(PourColor.background)
        .confirmationDialog("Delete your PourSTL account?", isPresented: $confirmDeletion) {
            Button("Delete Account", role: .destructive) {
                if accountStore.account?.hasAppleIdentity == true {
                    needsAppleDeletionAuthorization = true
                    statusMessage = nil
                    errorMessage = nil
                } else {
                    deleteAccount()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently deletes your account and its saved recipes, inventory, favorites, and shopping lists. Manage any active App Store subscription separately in your Apple Account.")
        }
        .confirmationDialog("Delete account without revoking Apple access?", isPresented: $confirmDeletionWithoutAppleRevocation) {
            Button("Delete Account", role: .destructive) {
                deleteAccount(confirmAppleRevocationUnavailable: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your PourSTL account will be deleted. You can remove PourSTL from Sign in with Apple in your Apple Account settings afterward.")
        }
    }

    @ViewBuilder
    private var signedOutSections: some View {
        if mode == .signIn {
            Section {
                SignInWithAppleButton(.signIn, onRequest: prepareAppleSignIn, onCompletion: finishAppleSignIn)
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 44)
                    .disabled(isBusy)
                    .accessibilityIdentifier("account.signInWithApple")
            } footer: {
                Text("Sign in to save your bar and sync it between iPhones.")
            }
        }
        Section {
            if mode == .confirmEmail || mode == .resetPassword {
                LabeledContent("Email", value: cleanEmail)
                TextField("Verification code", text: $code)
                    .textContentType(.oneTimeCode)
                    .keyboardType(.numberPad)
                    .accessibilityIdentifier("account.verificationCode")
            } else {
                TextField("Email address", text: $email)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("account.email")
            }

            if mode == .signIn || mode == .createAccount || mode == .resetPassword {
                SecureField(mode == .resetPassword ? "New password" : "Password", text: $password)
                    .textContentType(mode == .signIn ? .password : .newPassword)
                    .accessibilityIdentifier("account.password")
            }

            Button(mode.actionLabel, action: submitEmail)
                .disabled(!canSubmitEmail)
                .accessibilityIdentifier("account.emailAction")

            switch mode {
            case .signIn:
                Button("Create an account") { select(.createAccount) }
                Button("Forgot password?") { select(.recover) }
            case .confirmEmail:
                Button("Resend code", action: resendVerification)
                Button("Back to sign in") { select(.signIn) }
            case .resetPassword:
                Button("Send a new recovery code", action: requestRecovery)
                Button("Back to sign in") { select(.signIn) }
            case .createAccount, .recover:
                Button("Back to sign in") { select(.signIn) }
            }
        } header: {
            Text(mode.sectionTitle)
        } footer: {
            if mode == .createAccount || mode == .resetPassword {
                Text("Use a password with at least 8 characters.")
            }
        }
        .disabled(isBusy)
    }

    @ViewBuilder
    private func signedInSections(_ account: AccountIdentity) -> some View {
        Section("Signed in") {
            if let email = account.email {
                LabeledContent("Email", value: email)
            }
            Button("Sign Out") {
                run { try await accountStore.signOut() }
            }
            .accessibilityIdentifier("account.signOut")
        }

        Section("Account management") {
            Link("Manage App Store subscriptions", destination: URL(string: "https://apps.apple.com/account/subscriptions")!)
            Button("Delete Account", role: .destructive) {
                confirmDeletion = true
            }
            .accessibilityIdentifier("account.delete")

            if needsAppleDeletionAuthorization {
                Text("Confirm your Apple identity to revoke PourSTL’s access and delete your account.")
                    .font(.subheadline)
                SignInWithAppleButton(.continue, onRequest: { _ in }, onCompletion: finishAppleDeletionAuthorization)
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 44)
                    .accessibilityIdentifier("account.confirmAppleDeletion")

                if canDeleteWithoutAppleRevocation {
                    Button("Continue without revoking Apple access", role: .destructive) {
                        confirmDeletionWithoutAppleRevocation = true
                    }
                }
            }
        }
        .disabled(isBusy)
    }

    private var cleanEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var cleanCode: String {
        code.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSubmitEmail: Bool {
        guard cleanEmail.contains("@"), !cleanEmail.contains(where: \.isWhitespace) else { return false }
        switch mode {
        case .signIn: return !password.isEmpty
        case .createAccount: return password.count >= 8
        case .confirmEmail: return validCode
        case .recover: return true
        case .resetPassword: return validCode && password.count >= 8
        }
    }

    private var validCode: Bool {
        (6...10).contains(cleanCode.count) && cleanCode.allSatisfy { "0123456789".contains($0) }
    }

    private func select(_ mode: EmailMode) {
        self.mode = mode
        password = ""
        code = ""
        errorMessage = nil
        statusMessage = nil
    }

    private func submitEmail() {
        let submittedEmail = cleanEmail
        let submittedPassword = password
        let submittedCode = cleanCode
        switch mode {
        case .signIn:
            run {
                do {
                    try await accountStore.signInWithEmail(submittedEmail, password: submittedPassword)
                    select(.signIn)
                } catch PourAccountError.requestFailed(_, "email_not_confirmed") {
                    select(.confirmEmail)
                    statusMessage = "Enter the code sent to your email, or request a new one."
                }
            }
        case .createAccount:
            run {
                try await accountStore.createEmailAccount(submittedEmail, password: submittedPassword)
                select(.confirmEmail)
                statusMessage = "Check your email for a verification code."
            }
        case .confirmEmail:
            run {
                try await accountStore.confirmEmailAccount(submittedEmail, code: submittedCode)
                select(.signIn)
            }
        case .recover:
            requestRecovery()
        case .resetPassword:
            run {
                try await accountStore.recoverEmailAccount(submittedEmail, code: submittedCode, newPassword: submittedPassword)
                select(.signIn)
            }
        }
    }

    private func requestRecovery() {
        let submittedEmail = cleanEmail
        run {
            try await accountStore.requestEmailRecovery(submittedEmail)
            select(.resetPassword)
            statusMessage = "If this email has a PourSTL account, a password reset code is on its way."
        }
    }

    private func resendVerification() {
        let submittedEmail = cleanEmail
        run {
            try await accountStore.resendEmailVerification(submittedEmail)
            statusMessage = "Check your email for a new verification code."
        }
    }

    private func prepareAppleSignIn(_ request: ASAuthorizationAppleIDRequest) {
        do {
            let nonce = try makeAppleNonce()
            appleNonce = nonce
            request.requestedScopes = [.email]
            request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
        } catch {
            appleNonce = nil
            errorMessage = "PourSTL couldn’t start Sign in with Apple. Please try again."
        }
    }

    private func finishAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        let nonce = appleNonce
        appleNonce = nil
        switch result {
        case .success(let authorization):
            guard let credentials = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let identityToken = credentials.identityToken.flatMap({ String(data: $0, encoding: .utf8) }),
                  let nonce else {
                errorMessage = "PourSTL couldn’t verify Sign in with Apple. Please try again."
                return
            }
            run {
                try await accountStore.signInWithApple(identityToken: identityToken, nonce: nonce)
                select(.signIn)
            }
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code != .canceled {
                errorMessage = "Sign in with Apple is unavailable right now. Please try again."
            }
        }
    }

    private func makeAppleNonce() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let address = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, buffer.count, address)
        }
        guard status == errSecSuccess else { throw PourAccountError.credentialsStorage }
        return Data(bytes).map { String(format: "%02x", $0) }.joined()
    }

    private func finishAppleDeletionAuthorization(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let credentials = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let code = credentials.authorizationCode.flatMap({ String(data: $0, encoding: .utf8) }) else {
                canDeleteWithoutAppleRevocation = true
                errorMessage = PourAccountError.appleRevocationUnavailable.localizedDescription
                return
            }
            deleteAccount(appleAuthorizationCode: code)
        case .failure(let error):
            canDeleteWithoutAppleRevocation = true
            if (error as? ASAuthorizationError)?.code == .canceled {
                errorMessage = "Apple confirmation was canceled. You can try again or continue and remove Apple access afterward."
            } else {
                errorMessage = PourAccountError.appleRevocationUnavailable.localizedDescription
            }
        }
    }

    private func deleteAccount(
        appleAuthorizationCode: String? = nil,
        confirmAppleRevocationUnavailable: Bool = false
    ) {
        run {
            do {
                try await accountStore.deleteAccount(
                    appleAuthorizationCode: appleAuthorizationCode,
                    confirmAppleRevocationUnavailable: confirmAppleRevocationUnavailable
                )
                needsAppleDeletionAuthorization = false
                canDeleteWithoutAppleRevocation = false
                select(.signIn)
                statusMessage = "Your PourSTL account was deleted."
            } catch PourAccountError.appleAuthorizationRequired {
                needsAppleDeletionAuthorization = true
                throw PourAccountError.appleAuthorizationRequired
            } catch PourAccountError.appleRevocationUnavailable {
                needsAppleDeletionAuthorization = true
                canDeleteWithoutAppleRevocation = true
                throw PourAccountError.appleRevocationUnavailable
            }
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        statusMessage = nil
        errorMessage = nil
        Task {
            defer { isBusy = false }
            do {
                try await operation()
            } catch is URLError {
                errorMessage = "Check your connection and try again."
            } catch let error as PourAccountError {
                errorMessage = error.localizedDescription
            } catch {
                errorMessage = "PourSTL couldn’t complete the account request. Please try again."
            }
        }
    }

    private enum EmailMode {
        case signIn
        case createAccount
        case confirmEmail
        case recover
        case resetPassword

        var sectionTitle: String {
            switch self {
            case .signIn: return "Sign in with email"
            case .createAccount: return "Create your account"
            case .confirmEmail: return "Confirm your email"
            case .recover, .resetPassword: return "Recover your account"
            }
        }

        var actionLabel: String {
            switch self {
            case .signIn: return "Sign In"
            case .createAccount: return "Create Account"
            case .confirmEmail: return "Verify Email"
            case .recover: return "Send Recovery Code"
            case .resetPassword: return "Set New Password"
            }
        }
    }
}
