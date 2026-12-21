import SwiftUI
import AuthenticationServices

/// Sign in or create an account: Apple, Google, or email and password.
/// The option used last time is marked "Last used".
struct AuthView: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.colorScheme) private var scheme

    enum Mode: String, CaseIterable { case signIn = "Sign in", signUp = "Create account" }
    enum Field { case name, email, password }

    @State private var mode: Mode = .signIn
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var busy: AuthMethod?
    @State private var errorText: String?
    @State private var infoText: String?
    @State private var showReset = false
    @State private var appeared = false
    /// Answers from first-run setup, when the person just built their board.
    @State private var setup = SetupAnswers.load()
    @FocusState private var focus: Field?

    var body: some View {
        ZStack {
            AmbientBackground()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 22) {
                        header
                        // While typing, the other sign-in options fold away so the form sits above the keyboard.
                        if focus == nil {
                            socialButtons.transition(.opacity.combined(with: .move(edge: .top)))
                            divider.transition(.opacity)
                        }
                        emailForm
                        if focus == nil { footer.transition(.opacity) }
                    }
                    .animation(.smooth(duration: 0.35), value: focus)
                    .padding(.horizontal, 24)
                    .padding(.top, 28)
                    .padding(.bottom, 32)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 24)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                // Keep the field being typed in, and the button under it, above the keyboard.
                .onChange(of: focus) { _, field in
                    guard field != nil else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        withAnimation(.smooth) { proxy.scrollTo("top", anchor: .top) }
                    }
                }
            }
        }
        .onAppear {
            // Someone who just built their board is most likely new: start on Create account, with their name filled in.
            if let setup, !appeared {
                mode = .signUp
                if name.isEmpty { name = setup.name }
            }
            withAnimation(.spring(response: 0.6, dampingFraction: 0.85).delay(0.05)) { appeared = true }
        }
        .sheet(isPresented: $showReset) {
            ResetPasswordSheet(prefill: email).presentationDetents([.height(320)])
        }
        .animation(.smooth(duration: 0.3), value: mode)
        .animation(.smooth(duration: 0.3), value: errorText)
    }

    // MARK: Sections

    private var header: some View {
        VStack(spacing: 14) {
            Color.clear.frame(height: 0).id("top")
            if focus == nil {
                if let setup {
                    BoardPreview(answers: setup)
                        .environment(\.palette, Palette.named(setup.accent, custom: nil))
                        .padding(.bottom, 6)
                        .transition(.scale(scale: 0.95).combined(with: .opacity))
                } else {
                    LogoMark(size: 64)
                        .shadow(color: .black.opacity(0.15), radius: 16, y: 8)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            Text(headline)
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
                .contentTransition(.opacity)
            Text(setup != nil ? "Save it to an account so your classes, tasks and habits sync with dayboard.dev and your other devices." : mode == .signIn ? "Sign in to sync your day across your phone, laptop and wall display." : "Free forever. Your classes, tasks and habits in one place.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var headline: String {
        if let setup {
            return setup.firstName.isEmpty ? "Your board is ready" : "Your board is ready, \(setup.firstName)"
        }
        return mode == .signIn ? (auth.lastMethod == nil ? "Sign in to DayBoard" : "Welcome back") : "Create your account"
    }

    private var socialButtons: some View {
        VStack(spacing: 12) {
            SignInWithAppleButton(mode == .signIn ? .signIn : .signUp) { request in
                auth.prepareAppleRequest(request)
            } onCompletion: { result in
                run(.apple) { try await auth.completeApple(result) }
            }
            .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
            .frame(height: 54)
            .clipShape(.capsule)
            .overlay(alignment: .topTrailing) { if auth.lastMethod == .apple { LastUsedBadge() } }
            .disabled(busy != nil)

            Button {
                run(.google) { try await auth.signInWithGoogle() }
            } label: {
                HStack(spacing: 10) {
                    if busy == .google { ProgressView() } else { GoogleMark().frame(width: 18, height: 18) }
                    Text("Continue with Google").font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(.primary)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(PressableStyle())
            .overlay(alignment: .topTrailing) { if auth.lastMethod == .google { LastUsedBadge() } }
            .disabled(busy != nil)
        }
    }

    private var divider: some View {
        HStack(spacing: 12) {
            Rectangle().fill(.separator).frame(height: 1)
            Text("or use email").font(.footnote).foregroundStyle(.secondary).fixedSize()
            Rectangle().fill(.separator).frame(height: 1)
        }
    }

    private var emailForm: some View {
        VStack(spacing: 14) {
            Picker("Mode", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            .onChange(of: mode) { errorText = nil; infoText = nil; Haptics.select() }

            VStack(spacing: 0) {
                if mode == .signUp {
                    FieldRow(icon: "person") {
                        TextField("Your name", text: $name, prompt: Text("Alex Morgan"))
                            .textContentType(.name)
                            .submitLabel(.next)
                            .focused($focus, equals: .name)
                            .onSubmit { focus = .email }
                    }
                    Divider().padding(.leading, 48)
                }
                FieldRow(icon: "envelope") {
                    TextField("Email", text: $email, prompt: Text("name@example.com"))
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focus, equals: .email)
                        .onSubmit { focus = .password }
                }
                Divider().padding(.leading, 48)
                FieldRow(icon: "lock") {
                    Group {
                        if showPassword {
                            TextField("Password", text: $password, prompt: Text(mode == .signUp ? "At least 8 characters" : "Your password"))
                        } else {
                            SecureField("Password", text: $password, prompt: Text(mode == .signUp ? "At least 8 characters" : "Your password"))
                        }
                    }
                    .textContentType(mode == .signUp ? .newPassword : .password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focus, equals: .password)
                    .onSubmit(submitEmail)
                    Button { showPassword.toggle() } label: {
                        Image(systemName: showPassword ? "eye.slash" : "eye").foregroundStyle(.secondary)
                    }
                    .accessibilityLabel(showPassword ? "Hide password" : "Show password")
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 18))
            .overlay(alignment: .topTrailing) { if auth.lastMethod == .email { LastUsedBadge() } }

            if let errorText {
                Label(errorText, systemImage: "exclamationmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if let infoText {
                Label(infoText, systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button(action: submitEmail) {
                if busy == .email { ProgressView() } else { Text(mode == .signIn ? "Sign in" : "Create account") }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(busy != nil)
            .id("submit")

            if mode == .signIn {
                Button("Forgot password?") { showReset = true }
                    .font(.footnote.weight(.medium))
            }
        }
    }

    private var footer: some View {
        VStack(spacing: 14) {
            Button {
                Haptics.tap()
                auth.continueAsGuest()
            } label: {
                Text(setup != nil ? "Not now, keep it on this iPhone" : "Continue without an account").font(.subheadline.weight(.semibold))
            }
            Text("Without an account, your data stays on this phone only.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 18) {
                Link("Privacy Policy", destination: Config.privacyPolicy)
                Link("Terms of Service", destination: Config.terms)
            }
            .font(.caption)
        }
        .padding(.top, 6)
    }

    // MARK: Actions

    private func submitEmail() {
        focus = nil
        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
        guard trimmedEmail.contains("@"), trimmedEmail.contains(".") else { return fail("Enter your email address, like name@example.com.") }
        if mode == .signUp {
            guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return fail("Enter your name.") }
            guard password.count >= 8 else { return fail("Use at least 8 characters for your password.") }
        } else {
            guard !password.isEmpty else { return fail("Enter your password.") }
        }
        run(.email) {
            if mode == .signIn {
                try await auth.signIn(email: trimmedEmail, password: password)
            } else if try await auth.signUp(name: name.trimmingCharacters(in: .whitespaces), email: trimmedEmail, password: password) {
                infoText = "Account created. Check \(trimmedEmail) for a confirmation link, then sign in."
                mode = .signIn
            }
        }
    }

    private func fail(_ message: String) {
        Haptics.error()
        infoText = nil
        errorText = message
    }

    private func run(_ method: AuthMethod, _ work: @escaping () async throws -> Void) {
        errorText = nil
        infoText = nil
        busy = method
        Task {
            do {
                try await work()
                Haptics.success()
            } catch {
                if let message = friendlyAuthMessage(error) { fail(message) }
            }
            busy = nil
        }
    }
}

private struct FieldRow<Content: View>: View {
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            content
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 54)
    }
}

private struct LastUsedBadge: View {
    var body: some View {
        Text("Last used")
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(Color.onBrand)
            .background(Color.brand, in: .capsule)
            .offset(x: -14, y: -9)
            .transition(.scale.combined(with: .opacity))
    }
}

/// Google's four-color "G", drawn so no image asset is needed.
private struct GoogleMark: View {
    var body: some View {
        Canvas { context, size in
            let lineWidth = size.width * 0.22
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: lineWidth / 2, dy: lineWidth / 2)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let radius = rect.width / 2
            let segments: [(Double, Double, Color)] = [
                (-40, 45, Color(red: 0.26, green: 0.52, blue: 0.96)),
                (45, 135, Color(red: 0.20, green: 0.66, blue: 0.33)),
                (135, 225, Color(red: 0.98, green: 0.74, blue: 0.02)),
                (225, 320, Color(red: 0.92, green: 0.26, blue: 0.21))
            ]
            for (start, end, color) in segments {
                var arc = Path()
                arc.addArc(center: center, radius: radius, startAngle: .degrees(start), endAngle: .degrees(end), clockwise: false)
                context.stroke(arc, with: .color(color), lineWidth: lineWidth)
            }
            var bar = Path()
            bar.move(to: center)
            bar.addLine(to: CGPoint(x: rect.maxX + lineWidth / 2, y: center.y))
            context.stroke(bar, with: .color(Color(red: 0.26, green: 0.52, blue: 0.96)), lineWidth: lineWidth)
        }
        .accessibilityHidden(true)
    }
}

private struct ResetPasswordSheet: View {
    @Environment(AuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @State var prefill: String
    @State private var sent = false
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Reset your password").font(.title2.bold())
            Text("We'll email you a link to choose a new one.").foregroundStyle(.secondary)
            TextField("Email", text: $prefill, prompt: Text("name@example.com"))
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
            if let errorText { Text(errorText).font(.footnote).foregroundStyle(.red) }
            Button(sent ? "Email sent" : "Send reset link") {
                Task {
                    do {
                        try await auth.sendPasswordReset(email: prefill)
                        Haptics.success()
                        sent = true
                        try? await Task.sleep(for: .seconds(1.2))
                        dismiss()
                    } catch {
                        errorText = friendlyAuthMessage(error)
                    }
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(sent || !prefill.contains("@"))
        }
        .padding(24)
    }
}

#Preview {
    AuthView().environment(AuthStore())
}
