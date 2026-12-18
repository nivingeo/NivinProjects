import SwiftUI

struct BusyView: View {
    let text: String
    var body: some View {
        VStack(spacing: 16) {
            ProgressView().controlSize(.large).tint(Theme.teal)
            Text(text).font(.headline).foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ProblemView: View {
    @EnvironmentObject var model: AppModel
    let text: String
    let retry: () -> Void
    let showPage: (() -> Void)?
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 40)).foregroundStyle(Theme.accent)
            Text(text).font(.body).multilineTextAlignment(.center).foregroundStyle(Theme.ink)
            Button("Try again", action: retry).buttonStyle(.borderedProminent).tint(Theme.teal)
            if let showPage { Button("Show PSOhub's page", action: showPage).buttonStyle(.bordered) }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct LoginView: View {
    @EnvironmentObject var model: AppModel
    let error: String?
    @State private var email = Settings.email
    @State private var password = ""
    @State private var remember = true
    @FocusState private var focus: Int?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("PSO Timesheet").font(.largeTitle.bold()).foregroundStyle(Theme.teal).padding(.top, 40)
                Text("Sign in with your PSOhub email and password.").foregroundStyle(Theme.muted)
                if let error {
                    Text(error).font(.subheadline).foregroundStyle(.red)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.red.opacity(0.08)))
                }
                VStack(spacing: 12) {
                    TextField("Email", text: $email)
                        .textContentType(.username).keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: 0).submitLabel(.next).onSubmit { focus = 1 }
                    SecureField("Password", text: $password)
                        .textContentType(.password).focused($focus, equals: 1).submitLabel(.go).onSubmit(go)
                }
                .textFieldStyle(.roundedBorder)
                Toggle("Keep me signed in on this iPhone", isOn: $remember).tint(Theme.green)
                Button(action: go) {
                    Text("Sign in").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent).tint(Theme.teal)
                .disabled(email.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                Button("Sign in on PSOhub's page") {
                    model.showWeb("Sign in here, then tap Back to app.") { Task { await model.openTimesheet() } }
                }
                .frame(maxWidth: .infinity)
                Text("Your password is kept in this iPhone's Keychain and is only sent to PSOhub.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            .padding(24)
            .duoReadable()
        }
    }

    func go() {
        focus = nil
        let e = email.trimmingCharacters(in: .whitespaces), p = password
        guard !e.isEmpty, !p.isEmpty else { return }
        Task { await model.signIn(e, p, remember: remember) }
    }
}
