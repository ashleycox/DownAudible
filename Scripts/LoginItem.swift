import AppKit

@main
struct LoginItem {
    @MainActor static func main() async throws {
        let app = (0..<4).reduce(Bundle.main.bundleURL) { path, _ in path.deletingLastPathComponent() }
        guard let identifier = Bundle(url: app)?.bundleIdentifier,
              identifier + ".login" == Bundle.main.bundleIdentifier,
              NSRunningApplication.runningApplications(withBundleIdentifier: identifier).isEmpty else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.arguments = ["--background"]
        try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }
}
