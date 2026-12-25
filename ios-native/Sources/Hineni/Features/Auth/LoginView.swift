#if canImport(SwiftUI)
import AppLanguage
import SwiftUI
import HineniCore

struct LoginView: View {
    @EnvironmentObject private var appState: AppState

    @State private var email = ""
    @State private var password = ""
    @State private var showPassword = false
    @FocusState private var focus: Field?
    @State private var isSubmitting = false
    @State private var signInSuccess = false
    @State private var errorMessage: String?
    @State private var showForgotPassword = false
    @State private var showPublicQR = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    // Ambient brand header
                    VStack(spacing: 12) {
                        Image("FirstLoveLogo", bundle: .module)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 116, height: 116)
                            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .shadow(color: HineniTheme.brandPink.opacity(0.28), radius: 16, x: 0, y: 7)
                        Text(tr("Hineni"))
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(HineniTheme.foreground)
                        Text(tr("First Love Church Check-In"))
                            .font(.subheadline)
                            .foregroundStyle(HineniTheme.mutedForeground)
                    }
                    .padding(.top, 28)

                    HineniCard(padding: 20) {
                        VStack(alignment: .leading, spacing: 16) {
                            Text(tr("Leader Sign In"))
                                .font(.title3.weight(.bold))
                                .foregroundStyle(HineniTheme.foreground)

                            VStack(alignment: .leading, spacing: 6) {
                                Text(tr("Email"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(HineniTheme.mutedForeground)
                                TextField(tr("leader@firstlovecenter.com"), text: $email)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .keyboardType(.emailAddress)
                                    .textContentType(.username)
                                    .submitLabel(.next)
                                    .focused($focus, equals: .email)
                                    .onSubmit { focus = .password }
                                    .padding(12)
                                    .background(HineniTheme.secondarySurface)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text(tr("Password"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(HineniTheme.mutedForeground)
                                HStack {
                                    Group {
                                        if showPassword {
                                            TextField(tr("Enter your password"), text: $password)
                                        } else {
                                            SecureField(tr("Enter your password"), text: $password)
                                        }
                                    }
                                    .textContentType(.password)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .submitLabel(.go)
                                    .focused($focus, equals: .password)
                                    .onSubmit { if canSubmit { Task { await submit() } } }
                                    Button {
                                        showPassword.toggle()
                                    } label: {
                                        Image(systemName: showPassword ? "eye.slash" : "eye")
                                            .foregroundStyle(HineniTheme.mutedForeground)
                                    }
                                }
                                .padding(12)
                                .background(HineniTheme.secondarySurface)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            HStack {
                                Spacer()
                                Button(tr("Forgot password?")) {
                                    showForgotPassword = true
                                }
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(HineniTheme.brandPink)
                            }

                            if let errorMessage {
                                BannerAlert(kind: .error, message: errorMessage)
                            }

                            ProgressMorphButton(
                                state: signInSuccess ? .success : (isSubmitting ? .loading : .idle),
                                idleTitle: "Sign In",
                                loadingTitle: "Signing In…",
                                successTitle: "Signed In",
                                systemImage: "arrow.right.circle.fill",
                                isDisabled: email.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty
                            ) {
                                Task { await submit() }
                            }

                            BiometricLoginButton { errorMessage = $0 }
                        }
                    }

                    Button {
                        showPublicQR = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode")
                            Text(tr("Open Venue QR / PIN Display"))
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(HineniTheme.brandPink)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 18)
                        .background(HineniTheme.brandPink.opacity(0.1))
                        .clipShape(Capsule())
                    }

                    Text(tr("For First Love Church leaders & administrators."))
                        .font(.caption)
                        .foregroundStyle(HineniTheme.mutedForeground)
                        .padding(.bottom, 20)
                }
                .padding(.horizontal, 20)
            }
            .background(HineniTheme.background.ignoresSafeArea())
            .sheet(isPresented: $showForgotPassword) {
                NavigationStack {
                    ForgotPasswordView()
                }
            }
            .sheet(isPresented: $showPublicQR) {
                NavigationStack {
                    QRDisplayView(initialEventId: nil)
                }
            }
        }
    }

    private enum Field { case email, password }

    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespaces).isEmpty && !password.isEmpty && !isSubmitting
    }

    private func submit() async {
        focus = nil
        errorMessage = nil
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            try await appState.signIn(email: email, password: password)
            BiometricLogin.shared.signedIn(email: email, password: password)
            signInSuccess = true
            Haptics.success()
        } catch {
            Haptics.error()
            errorMessage = error.userMessage
        }
    }
}

struct ForgotPasswordView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var isSubmitting = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var showResetView = false

    var body: some View {
        Form {
            Section {
                Text(tr("Enter your First Love Church account email. We will send a reset token to your inbox."))
                    .font(.subheadline)
                    .foregroundStyle(HineniTheme.mutedForeground)
                TextField(tr("Email address"), text: $email)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .submitLabel(.done)
            }

            if let errorMessage {
                Section {
                    BannerAlert(kind: .error, message: errorMessage)
                }
            }
            if let statusMessage {
                Section {
                    BannerAlert(kind: .success, message: statusMessage)
                }
            }

            Section {
                HineniPrimaryButton(
                    title: "Send Reset Link",
                    isLoading: isSubmitting,
                    isDisabled: email.trimmingCharacters(in: .whitespaces).isEmpty
                ) {
                    Task { await send() }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section {
                Button(tr("I already have a reset token")) {
                    showResetView = true
                }
            }
        }
        .navigationTitle(tr("Forgot Password"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(tr("Close")) { dismiss() }
            }
        }
        .navigationDestination(isPresented: $showResetView) {
            ResetPasswordView()
        }
    }

    private func send() async {
        errorMessage = nil
        statusMessage = nil
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            try await AuthService.shared.forgotPassword(email: email)
            statusMessage = "If an account exists for \(email), reset instructions have been sent."
        } catch {
            errorMessage = error.userMessage
        }
    }
}

struct ResetPasswordView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var isSubmitting = false
    @State private var signInSuccess = false
    @State private var errorMessage: String?
    @State private var success = false

    var body: some View {
        Form {
            Section(tr("Reset Token")) {
                TextField(tr("Paste token from email"), text: $token)
                    .submitLabel(.done)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section(tr("New Password")) {
                SecureField(tr("New password"), text: $newPassword).textContentType(.newPassword).submitLabel(.done)
                SecureField(tr("Confirm new password"), text: $confirmPassword).textContentType(.newPassword).submitLabel(.done)
            }
            if let errorMessage {
                Section {
                    BannerAlert(kind: .error, message: errorMessage)
                }
            }
            if success {
                Section {
                    BannerAlert(kind: .success, message: "Password updated. You can now sign in.")
                }
            }
            Section {
                HineniPrimaryButton(
                    title: "Update Password",
                    isLoading: isSubmitting,
                    isDisabled: token.isEmpty || newPassword.isEmpty || newPassword != confirmPassword
                ) {
                    Task { await reset() }
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(tr("Reset Password"))
    }

    private func reset() async {
        errorMessage = nil
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            try await AuthService.shared.resetPassword(token: token, newPassword: newPassword)
            success = true
            Haptics.success()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            dismiss()
        } catch {
            errorMessage = error.userMessage
        }
    }
}
#endif
