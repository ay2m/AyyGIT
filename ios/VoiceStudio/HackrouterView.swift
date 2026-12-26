import SwiftUI

/// Configures the hackrouter.ai API key, model selection, and system prompt for AI voice conversations.
struct HackrouterSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var isVerifying = false
    @State private var isRefreshingModels = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "brain")
                        .font(.system(size: 30))
                        .foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.pink.gradient))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "hackrouter.ai")
                            .font(.headline)
                        Text("Unified LLM API for DeepSeek, Kimi, GLM, and Qwen with one key and prepaid balance.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                if let url = URL(string: "https://hackrouter.ai") {
                    Link(destination: url) {
                        Label("Open hackrouter.ai", systemImage: "arrow.up.right.square")
                    }
                }
            }

            Section {
                apiKeyField

                HStack(spacing: 16) {
                    Button("Paste key", systemImage: "doc.on.clipboard") {
                        pasteKey()
                    }
                    .buttonStyle(.borderless)
                    .font(.subheadline)

                    if model.isHackrouterConfigured {
                        Spacer()
                        Button("Clear", systemImage: "xmark.circle", role: .destructive) {
                            model.hackrouterAPIKey = ""
                            statusMessage = nil
                            errorMessage = nil
                        }
                        .buttonStyle(.borderless)
                        .font(.subheadline)
                    }
                }

                Button {
                    Task { await verifyAccount() }
                } label: {
                    if isVerifying {
                        HStack {
                            ProgressView()
                            Text("Verifying key…")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Label("Verify key & check balance", systemImage: "checkmark.shield")
                    }
                }
                .disabled(!model.isHackrouterConfigured || isVerifying)

                if let account = model.hackrouterAccount {
                    LabeledContent("Balance") {
                        Text(verbatim: "$\(account.balance)")
                            .monospacedDigit()
                            .foregroundStyle(.green)
                    }
                    if let limit = account.apiKey?.monthlyLimit {
                        LabeledContent("Monthly limit") {
                            Text(verbatim: "$\(limit)")
                                .monospacedDigit()
                        }
                    }
                }
            } header: {
                Text("API key")
            } footer: {
                Text("Stored securely in your device Keychain and sent only to api.hackrouter.ai.")
            }

            Section {
                Picker("Model", selection: $model.hackrouterModelID) {
                    ForEach(model.hackrouterModels) { item in
                        Text(verbatim: item.id).tag(item.id)
                    }
                }

                if let selected = model.selectedHackrouterModel {
                    if let context = selected.formattedContextLength {
                        LabeledContent("Context window", value: context)
                    }
                    if let pricing = selected.priceSummary {
                        LabeledContent("Pricing (in / out)", value: pricing)
                    }
                }

                Button {
                    Task { await refreshModels() }
                } label: {
                    if isRefreshingModels {
                        HStack {
                            ProgressView()
                            Text("Refreshing models…")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Label("Refresh model list", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(isRefreshingModels)
            } header: {
                Text("Model")
            }

            Section {
                Toggle("Use Hackrouter in AI conversation", isOn: $model.useHackrouterInConversation)

                VStack(alignment: .leading, spacing: 6) {
                    Text("System prompt")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("System prompt", text: $model.hackrouterSystemPrompt, axis: .vertical)
                        .lineLimit(3...6)
                }

                if model.hackrouterSystemPrompt != HackrouterClient.defaultSystemPrompt {
                    Button("Reset prompt", systemImage: "arrow.counterclockwise") {
                        model.resetHackrouterSystemPrompt()
                    }
                    .font(.subheadline)
                }
            } header: {
                Text("AI voice conversation")
            } footer: {
                Text("Recorded speech is transcribed on your server, answered by hackrouter.ai, and spoken back in your chosen voice.")
            }

            if statusMessage != nil || errorMessage != nil {
                Section {
                    if let statusMessage {
                        Label(statusMessage, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.callout)
                    }
                    ErrorText(message: errorMessage)
                }
            }
        }
        .navigationTitle("Hackrouter AI")
        .inlineNavigationTitle()
        .task {
            await loadModelsQuietly()
        }
    }

    private var apiKeyField: some View {
        @Bindable var model = model
        let field = SecureField("API key (hr-…)", text: $model.hackrouterAPIKey)
            .autocorrectionDisabled()
            .submitLabel(.done)
            .onSubmit {
                if model.isHackrouterConfigured {
                    Task { await verifyAccount() }
                }
            }
        #if os(iOS)
        return field
            .textInputAutocapitalization(.never)
            .keyboardType(.asciiCapable)
        #else
        return field
        #endif
    }

    private func pasteKey() {
        guard let pasted = Clipboard.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !pasted.isEmpty else {
            errorMessage = String(localized: "Clipboard is empty.")
            statusMessage = nil
            return
        }
        model.hackrouterAPIKey = pasted
        errorMessage = nil
        statusMessage = String(localized: "API key pasted.")
    }

    private func verifyAccount() async {
        isVerifying = true
        errorMessage = nil
        statusMessage = nil
        defer { isVerifying = false }
        do {
            let account = try await model.verifyHackrouterAccount()
            statusMessage = String(localized: "Connected to hackrouter.ai (balance: $\(account.balance)).")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refreshModels() async {
        isRefreshingModels = true
        errorMessage = nil
        statusMessage = nil
        defer { isRefreshingModels = false }
        do {
            try await model.refreshHackrouterModels()
            statusMessage = String(localized: "Loaded \(model.hackrouterModels.count) models from hackrouter.ai.")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadModelsQuietly() async {
        try? await model.refreshHackrouterModels()
    }
}
