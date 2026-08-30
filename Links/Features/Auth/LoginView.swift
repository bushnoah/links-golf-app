import SwiftUI

struct LoginView: View {
    @State private var email = ""
    @State private var password = ""
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showingSignUp = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                VStack(spacing: 12) {
                    Image(systemName: "flag.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(LinksTheme.accent)
                        .frame(width: 88, height: 88)
                        .background(LinksTheme.accent.opacity(0.12), in: Circle())
                    Text("Links")
                        .font(.largeTitle.bold())
                    Text("Play with friends, anywhere.")
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 40)

                VStack(spacing: 12) {
                    TextField("Email", text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .autocapitalization(.none)
                        .textFieldStyle(.roundedBorder)

                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .textFieldStyle(.roundedBorder)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    Button {
                        Task { await signIn() }
                    } label: {
                        if isLoading {
                            ProgressView()
                        } else {
                            Text("Sign In")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(email.isEmpty || password.isEmpty || isLoading)

                    Button("Create an account") {
                        showingSignUp = true
                    }
                    .font(.footnote)
                }
                .padding(.horizontal, 32)

                Spacer()
            }
            .sheet(isPresented: $showingSignUp) {
                SignUpView()
            }
        }
    }

    private func signIn() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            try await AuthService.shared.signIn(email: email, password: password)
        } catch {
            errorMessage = AuthService.userFacingMessage(for: error)
        }
    }
}

#Preview {
    LoginView()
}
