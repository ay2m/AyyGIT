import SwiftUI

@main
struct VoiceStudioApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("tab") private var tab = "voices"

    var body: some View {
        if model.client == nil {
            ConnectView()
                .task { await model.autoConnect() }
        } else {
            TabView(selection: $tab) {
                Tab("Voices", systemImage: "person.wave.2", value: "voices") { VoicesView() }
                Tab("Speak", systemImage: "text.bubble", value: "speak") { SpeakView() }
                Tab("History", systemImage: "clock", value: "history") { HistoryView() }
                Tab("Dictate", systemImage: "mic", value: "dictate") { DictateView() }
            }
        }
    }
}

/// A red line of text for whatever just went wrong.
struct ErrorText: View {
    let message: String?

    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.red)
                .font(.callout)
        }
    }
}

struct RecordButton: View {
    let recorder: Recorder

    var body: some View {
        Button {
            Task { await recorder.toggle() }
        } label: {
            HStack {
                Label(recorder.isRecording ? "Stop recording" : "Record",
                      systemImage: recorder.isRecording ? "stop.circle.fill" : "record.circle")
                Spacer()
                Text(Duration.seconds(recorder.seconds).formatted(.time(pattern: .minuteSecond)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .tint(recorder.isRecording ? .red : .accentColor)
    }
}
