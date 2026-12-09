import SwiftUI
import ReplayKit

@main
struct PhoneMirrorApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image(systemName: "rectangle.on.rectangle")
                .font(.system(size: 56, weight: .light))
                .foregroundColor(.accentColor)
            Text("PhoneMirror")
                .font(.largeTitle.bold())

            VStack(alignment: .leading, spacing: 14) {
                Step(n: 1, text: "Plug this iPhone into your PC with a cable and tap Trust if asked.")
                Step(n: 2, text: "Open PhoneMirror on the PC.")
                Step(n: 3, text: "Tap the round button below, pick PhoneMirror, then Start Broadcast.")
            }
            .padding(.horizontal, 28)

            BroadcastButton()
                .frame(width: 84, height: 84)
                .background(Circle().fill(Color.accentColor.opacity(0.12)))

            Text("Tap the same button (or the red pill at the top of the screen) to stop.")
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Spacer()
        }
    }
}

private struct Step: View {
    let n: Int
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(n)")
                .font(.headline)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
            Text(text).font(.body)
        }
    }
}

/// Apple's system "start broadcast" button, pre-pointed at our extension.
struct BroadcastButton: UIViewRepresentable {
    func makeUIView(context: Context) -> RPSystemBroadcastPickerView {
        let picker = RPSystemBroadcastPickerView(frame: CGRect(x: 0, y: 0, width: 84, height: 84))
        picker.showsMicrophoneButton = false
        // Look the extension's bundle ID up at runtime, because sideloading tools
        // (AltStore, Sideloadly...) rewrite bundle IDs when they re-sign the IPA.
        if let plugins = Bundle.main.builtInPlugInsURL,
           let items = try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil),
           let appex = items.first(where: { $0.pathExtension == "appex" }),
           let ext = Bundle(url: appex) {
            picker.preferredExtension = ext.bundleIdentifier
        }
        return picker
    }

    func updateUIView(_ uiView: RPSystemBroadcastPickerView, context: Context) {}
}
