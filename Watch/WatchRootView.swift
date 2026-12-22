import SwiftUI

struct WatchRootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            switch app.phase {
            case .launching:
                ProgressView()
            case .signedOut:
                WatchLoginView()
            case .signedIn:
                WatchHomeView()
            }
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { app.errorMessage != nil },
            set: { if !$0 { app.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(app.errorMessage ?? "")
        }
    }
}

/// Signs in to a server: with the help of the iPhone, which approves a Quick Connect code, by approving the code in
/// another Jellyfin app, or with a username and password.
struct WatchLoginView: View {
    @Environment(AppModel.self) private var app

    private enum Step: Hashable {
        case server
        case signIn
    }

    @State private var step = Step.server
    @State private var serverInput = ""
    @State private var serverURL: URL?
    @State private var serverName: String?
    @State private var quickConnectAvailable = false
    @State private var quickConnectCode: String?
    /// Why the iPhone couldn't approve the code, which then needs approving in another Jellyfin app.
    @State private var phoneProblem: String?
    @State private var isAskingPhone = false
    /// Whether the iPhone approves the Quick Connect code.
    @State private var signsInWithPhone = false
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?
    @State private var quickConnectTask: Task<Void, Never>?

    private var link: CompanionLink { CompanionLink.shared }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    switch step {
                    case .server:
                        serverForm
                    case .signIn:
                        signInForm
                    }
                    if let error {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }
                }
            }
            .navigationTitle("JellyJelly")
        }
        .onAppear {
            serverInput = app.lastServerURL
        }
        .onDisappear {
            quickConnectTask?.cancel()
        }
    }

    // MARK: - Server

    private var serverForm: some View {
        VStack(spacing: 10) {
            if let phoneServer = link.phoneServerURL {
                // The iPhone knows the server and approves the sign-in, so there's nothing to type.
                Button {
                    serverInput = phoneServer.absoluteString
                    connect(withPhone: true)
                } label: {
                    Label("Sign In with iPhone", systemImage: "iphone")
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
                Text(phoneServer.host() ?? phoneServer.absoluteString)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Divider()
                    .padding(.vertical, 4)
            }
            Text("Connect to your Jellyfin server")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            TextField("Server Address", text: $serverInput)
                .textContentType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button {
                connect(withPhone: false)
            } label: {
                if busy {
                    ProgressView()
                } else {
                    Text("Connect")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || serverInput.isEmpty)
        }
    }

    private func connect(withPhone: Bool) {
        guard let url = JellyfinClient.normalizedServerURL(serverInput) else {
            error = APIError.invalidURL.localizedDescription
            return
        }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            let client = JellyfinClient(serverURL: url)
            do {
                let info = try await client.publicSystemInfo()
                serverURL = url
                serverName = info.serverName
                quickConnectAvailable = await client.quickConnectEnabled()
                signsInWithPhone = withPhone && quickConnectAvailable
                step = .signIn
                if quickConnectAvailable {
                    startQuickConnect()
                } else if withPhone {
                    self.error = String(localized: "Quick Connect is turned off on this server, so your iPhone can't sign you in. Sign in with your username and password instead.")
                }
            } catch {
                self.error = String(localized: "Could not reach a Jellyfin server at \(url.host ?? serverInput). \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Signing in

    private var signInForm: some View {
        VStack(spacing: 10) {
            Text("Sign in to \(serverName ?? "Jellyfin")")
                .font(.headline)
                .multilineTextAlignment(.center)
            if let quickConnectCode {
                quickConnect(code: quickConnectCode)
                Divider()
                    .padding(.vertical, 4)
            }
            TextField("Username", text: $username)
                .textContentType(.username)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            SecureField("Password", text: $password)
                .textContentType(.password)
            Button(action: signIn) {
                if busy {
                    ProgressView()
                } else {
                    Text("Sign In")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || username.isEmpty)
            Button("Change Server") {
                quickConnectTask?.cancel()
                quickConnectCode = nil
                error = nil
                step = .server
            }
            .font(.footnote)
        }
    }

    private func quickConnect(code: String) -> some View {
        VStack(spacing: 6) {
            if isAskingPhone {
                Label("Signing in with your iPhone…", systemImage: "iphone")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                ProgressView()
            } else {
                Text("Enter this code in another signed-in Jellyfin app under Quick Connect:")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Text(code)
                    .font(.system(size: 30, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.tint)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                if let phoneProblem {
                    Text(phoneProblem)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
            }
        }
    }

    private func startQuickConnect() {
        guard let serverURL else {
            return
        }
        let client = JellyfinClient(serverURL: serverURL)
        quickConnectTask?.cancel()
        phoneProblem = nil
        quickConnectTask = Task {
            do {
                let initial = try await client.quickConnectInitiate()
                guard let secret = initial.secret, let code = initial.code else {
                    return
                }
                quickConnectCode = code
                if signsInWithPhone {
                    isAskingPhone = true
                    phoneProblem = await link.approveOnPhone(code: code, serverURL: serverURL)
                    isAskingPhone = false
                }
                while !Task.isCancelled {
                    let state = try await client.quickConnectState(secret: secret)
                    if state.authenticated == true {
                        let result = try await client.authenticateWithQuickConnect(secret: secret)
                        await app.completeSignIn(serverURL: serverURL, result: result)
                        return
                    }
                    try await Task.sleep(for: .seconds(2))
                }
            } catch is CancellationError {
                return
            } catch {
                quickConnectCode = nil
                isAskingPhone = false
                self.error = error.localizedDescription
            }
        }
    }

    private func signIn() {
        guard let serverURL, !username.isEmpty else {
            return
        }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let result = try await JellyfinClient(serverURL: serverURL).authenticate(username: username, password: password)
                quickConnectTask?.cancel()
                await app.completeSignIn(serverURL: serverURL, result: result)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
