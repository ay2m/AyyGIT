import SwiftUI

struct ConnectView: View {
    @Environment(AppModel.self) private var model
    @State private var pasteFeedback: String?

    private var canConnect: Bool {
        !model.isConnecting && !model.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "waveform.circle.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AyyGit")
                                .font(.headline)
                            Text("Voice cloning, synthesis, dictation, vocal cleaning, and AI conversation over Wi-Fi.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    addressField
                    pinField
                    Picker("Server type", selection: $model.backendPreference) {
                        ForEach(BackendPreference.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    Button("Paste share link", systemImage: "doc.on.clipboard") {
                        pasteShareLink()
                    }
                    if let pasteFeedback {
                        Text(pasteFeedback)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Your computer")
                } footer: {
                    Text("Connect to either a VoiceStudio server (:3901) or a VoiceStudio-Integrated server (:8000) on the same Wi-Fi.")
                }

                Section {
                    Button {
                        Task { await model.connect() }
                    } label: {
                        HStack {
                            if model.isConnecting {
                                ProgressView()
                                Text("Connecting…")
                                    .foregroundStyle(.secondary)
                            } else {
                                Label("Connect", systemImage: "antenna.radiowaves.left.and.right")
                            }
                        }
                    }
                    .disabled(!canConnect)
                    ErrorText(message: model.errorMessage)
                }

                if !model.recentAddresses.isEmpty {
                    Section("Recent servers") {
                        ForEach(model.recentAddresses, id: \.self) { recent in
                            Button {
                                model.address = recent
                                Task { await model.connect() }
                            } label: {
                                HStack {
                                    Label(recent, systemImage: "desktopcomputer")
                                        .foregroundStyle(Color.primary)
                                    Spacer()
                                    if recent == model.address {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                            .disabled(model.isConnecting)
                            .swipeActions {
                                Button("Remove", role: .destructive) {
                                    model.removeRecentAddress(recent)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("AyyGit")
        }
    }

    private var addressField: some View {
        @Bindable var model = model
        let field = TextField("Address, for example 192.168.1.5", text: $model.address)
            .autocorrectionDisabled()
            .submitLabel(.next)
            .onChange(of: model.address) { _, newValue in
                extractPinIfPresent(from: newValue)
            }
        #if os(iOS)
        return field
            .textInputAutocapitalization(.never)
            .keyboardType(.URL)
        #else
        return field
        #endif
    }

    private var pinField: some View {
        @Bindable var model = model
        let field = SecureField("PIN", text: $model.pin)
            .submitLabel(.go)
            .onSubmit {
                if canConnect { Task { await model.connect() } }
            }
        #if os(iOS)
        return field
            .keyboardType(.asciiCapable)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #else
        return field
        #endif
    }

    private func extractPinIfPresent(from raw: String) {
        guard raw.contains("?"), let parsed = APIClient.parseShareLink(raw), let parsedPin = parsed.pin else {
            return
        }
        model.address = parsed.address
        model.pin = parsedPin
        pasteFeedback = String(localized: "Filled address and PIN from share link.")
    }

    private func pasteShareLink() {
        guard let clipboard = Clipboard.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !clipboard.isEmpty else {
            pasteFeedback = String(localized: "Clipboard is empty.")
            return
        }
        guard let parsed = APIClient.parseShareLink(clipboard) else {
            pasteFeedback = String(localized: "Clipboard doesn't contain a valid server link.")
            return
        }
        model.address = parsed.address
        if let parsedPin = parsed.pin {
            model.pin = parsedPin
            pasteFeedback = String(localized: "Filled address and PIN from share link.")
        } else {
            pasteFeedback = String(localized: "Filled address from clipboard.")
        }
    }
}
