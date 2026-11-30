import AppKit

@MainActor
public enum NativeWindowProbe {
    public static func observeExistingWindow() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let window = app.windows.first(where: { $0.isVisible && $0.canBecomeKey })
            let result: [String: Any] = [
                "event": "native-window-probe",
                "runtime": "SwiftUI",
                "windowVisible": window?.isVisible == true,
                "width": Int(window?.frame.width ?? 0),
                "height": Int(window?.frame.height ?? 0),
                "electron": false
            ]
            if let data = try? JSONSerialization.data(withJSONObject: result),
               let json = String(data: data, encoding: .utf8) {
                FileHandle.standardOutput.write(Data((json + "\n").utf8))
            }
            app.terminate(nil)
            exit(window?.isVisible == true ? 0 : 2)
        }
    }
}
