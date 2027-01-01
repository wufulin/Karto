import Foundation
import KartoCore

enum InstalledLauncher {
    static func eligible(path: String, writable: Bool, readOnly: Bool, bundleID: String?) -> Bool {
        path == "/Applications/\(BrandConfig.appName).app" && writable && !readOnly &&
            bundleID == BrandConfig.macLauncherBundleID
    }

    static func verified() async throws -> InstalledApp {
        let bundle = Bundle.main
        let url = bundle.bundleURL
        let file = FileManager.default
        let values = try url.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        guard let identifier = bundle.bundleIdentifier,
              eligible(path: url.path, writable: file.isWritableFile(atPath: url.path) &&
                       file.isWritableFile(atPath: url.deletingLastPathComponent().path),
                       readOnly: values.volumeIsReadOnly != false, bundleID: identifier),
              url.resolvingSymlinksInPath().path == url.path,
              let version = bundle.infoDictionary?["KartoReleaseVersion"] as? String,
              let build = bundle.infoDictionary?["KartoBuildNumber"] as? Int,
              (10000...99999999).contains(build),
              bundle.infoDictionary?["CFBundleVersion"] as? String == SparkleTarget.bundleBuild(build)
        else { throw UpdateError.system }
        let runner = SystemCommandRunner()
        let check = await runner.run(executable: "/usr/bin/codesign", arguments: [
            "--verify", "--strict", "--deep", "-R=identifier \"\(identifier)\" and anchor apple generic", url.path
        ])
        let info = await runner.run(executable: "/usr/bin/codesign", arguments: ["-dvv", url.path])
        let assessed = await runner.run(executable: "/usr/sbin/spctl", arguments: [
            "--assess", "--type", "execute", "--verbose=4", url.path
        ])
        guard check.succeeded, info.succeeded,
              info.combinedOutput.contains("Authority=Developer ID Application:"),
              let team = info.combinedOutput.split(separator: "\n")
                .first(where: { $0.hasPrefix("TeamIdentifier=") })?.dropFirst(15),
              team.count == 10, assessed.succeeded, assessed.combinedOutput.contains("Notarized Developer ID")
        else { throw UpdateError.system }
        return InstalledApp(version: version, build: build, team: String(team), path: url.path, bundleID: identifier)
    }
}
