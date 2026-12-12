import AppKit

struct InstallerWindow {
    let title: String
    private let process: String

    init?(file: URL) {
        switch file.lastPathComponent.lowercased() {
        case "vc_redist.x86.exe": title = "Visual C++ (32-bit)"
        case "vc_redist.x64.exe": title = "Visual C++ (64-bit)"
        case "epic.msi": title = "Epic Games Launcher"
        default: return nil
        }
        process = file.pathExtension.lowercased() == "msi" ? "msiexec.exe" : file.lastPathComponent.lowercased()
    }

    // The redistributable starts a second process for its UI. The initial
    // bootstrapper can run for tens of seconds without presenting a window.
    @MainActor func find(excluding existing: Set<pid_t>) -> NSRunningApplication? {
        let candidates = NSWorkspace.shared.runningApplications.filter { app in
            guard !existing.contains(app.processIdentifier), app.activationPolicy != .prohibited else { return false }
            var name = [CChar](repeating: 0, count: 1024)
            return proc_name(app.processIdentifier, &name, UInt32(name.count)) > 0 &&
                String(cString: name).lowercased() == process
        }
        guard !candidates.isEmpty,
              let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]]
        else { return nil }
        for window in windows {
            guard window[kCGWindowLayer as String] as? Int == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width >= 120, rect.height >= 60 else { continue }
            if let app = candidates.first(where: { $0.processIdentifier == pid }) { return app }
        }
        return nil
    }
}
