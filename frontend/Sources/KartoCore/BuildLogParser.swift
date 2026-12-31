import Foundation

/// Structured event extracted from a single stdout/stderr line of `droidplay-core` build scripts.
public struct BuildProgressUpdate: Equatable, Sendable {
    public let milestone: ExportMilestoneKind?
    public let fraction: Double?
    public let detailText: String?
    public let transferSpeedMiBPerSec: Double?
    public let reusedSeed: Bool
    public let waitingForPhoneConfirm: Bool
    public let hashSkippedPush: Bool
    public let displayLogLine: String?

    public init(
        milestone: ExportMilestoneKind? = nil,
        fraction: Double? = nil,
        detailText: String? = nil,
        transferSpeedMiBPerSec: Double? = nil,
        reusedSeed: Bool = false,
        waitingForPhoneConfirm: Bool = false,
        hashSkippedPush: Bool = false,
        displayLogLine: String? = nil
    ) {
        self.milestone = milestone
        self.fraction = fraction
        self.detailText = detailText
        self.transferSpeedMiBPerSec = transferSpeedMiBPerSec
        self.reusedSeed = reusedSeed
        self.waitingForPhoneConfirm = waitingForPhoneConfirm
        self.hashSkippedPush = hashSkippedPush
        self.displayLogLine = displayLogLine
    }
}

/// Parses both `--progress json` NDJSON events and plain console output from `droidplay-core`,
/// classifies the 5 canonical failure modes, and redacts sensitive data from diagnostic exports.
public enum BuildLogParser {
    public static func parseLine(_ rawLine: String, platform: PlatformTarget) -> BuildProgressUpdate? {
        let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ev = obj["ev"] as? String {
            return parseJSONEvent(ev: ev, obj: obj, platform: platform)
        }
        return parsePlainLine(trimmed, platform: platform)
    }

    private static func parseJSONEvent(
        ev: String,
        obj: [String: Any],
        platform: PlatformTarget
    ) -> BuildProgressUpdate? {
        let name = (obj["name"] as? String) ?? ""
        let step = (obj["step"] as? String) ?? ""
        let msg = (obj["msg"] as? String) ?? ""
        let summary = (obj["summary"] as? String) ?? ""
        let frac = obj["frac"] as? Double
        let combined = "\(name) \(step) \(msg) \(summary)".lowercased()

        let milestone = mapStageNameToMilestone(combined, platform: platform)
        let reusedSeed = combined.contains("seed") && (combined.contains("reus") || combined.contains("cached") || combined.contains("build-seed"))
        let waitingConfirm = combined.contains("confirm on phone") || combined.contains("installing apk") || combined.contains("coloros")
        let hashSkipped = combined.contains("skipping push") || combined.contains("up to date") || combined.contains("already on phone")
        let speed = extractSpeedMiBPerSec(from: "\(step) \(msg) \(summary)")

        switch ev {
        case "stage":
            let logText = "[\(platform.rawValue)] \(name)"
            return BuildProgressUpdate(
                milestone: milestone,
                fraction: 0.0,
                detailText: reusedSeed ? L("已复用解包种子", "Reused extracted seed") : nil,
                reusedSeed: reusedSeed,
                displayLogLine: logText
            )
        case "step":
            var detail = step
            if waitingConfirm {
                detail = L("请在手机上确认安装（ColorOS 可能需验证密码）", "Confirm installation on your phone (ColorOS may ask for your password)")
            } else if hashSkipped {
                detail = L("同哈希数据已跳过推送", "Identical hash — skipped push")
            }
            return BuildProgressUpdate(
                milestone: milestone,
                fraction: frac,
                detailText: detail.isEmpty ? nil : detail,
                transferSpeedMiBPerSec: speed,
                reusedSeed: reusedSeed,
                waitingForPhoneConfirm: waitingConfirm,
                hashSkippedPush: hashSkipped,
                displayLogLine: "[\(platform.rawValue)] \(name) · \(step)"
            )
        case "progress":
            var detail: String?
            if let done = obj["done"] as? Int, let total = obj["total"] as? Int, total > 0 {
                let unit = (obj["unit"] as? String) ?? ""
                if unit == "B" {
                    detail = "\(ByteFormatter.format(UInt64(max(0, done)))) / \(ByteFormatter.format(UInt64(total)))"
                } else {
                    detail = "\(done) / \(total)"
                }
            } else if !step.isEmpty {
                detail = step
            }
            if waitingConfirm {
                detail = L("请在手机上确认安装（ColorOS 可能需验证密码）", "Confirm installation on your phone (ColorOS may ask for your password)")
            }
            return BuildProgressUpdate(
                milestone: milestone,
                fraction: frac,
                detailText: detail,
                transferSpeedMiBPerSec: speed,
                reusedSeed: reusedSeed,
                waitingForPhoneConfirm: waitingConfirm,
                hashSkippedPush: hashSkipped,
                displayLogLine: nil
            )
        case "stage_end":
            let ok = (obj["ok"] as? Bool) ?? true
            let prefix = ok ? "✓" : "✕"
            return BuildProgressUpdate(
                milestone: milestone,
                fraction: ok ? 1.0 : nil,
                detailText: reusedSeed ? L("已复用", "Reused") : (summary.isEmpty ? nil : summary),
                reusedSeed: reusedSeed,
                hashSkippedPush: hashSkipped,
                displayLogLine: "[\(platform.rawValue)] \(prefix) \(name)\(summary.isEmpty ? "" : " · \(summary)")"
            )
        case "say":
            return BuildProgressUpdate(
                milestone: milestone,
                detailText: hashSkipped ? L("同哈希数据已跳过推送", "Identical hash — skipped push") : (waitingConfirm ? L("请在手机上确认安装（ColorOS 可能需验证密码）", "Confirm installation on your phone (ColorOS may ask for your password)") : nil),
                transferSpeedMiBPerSec: speed,
                reusedSeed: reusedSeed,
                waitingForPhoneConfirm: waitingConfirm,
                hashSkippedPush: hashSkipped,
                displayLogLine: msg.isEmpty ? nil : "[\(platform.rawValue)] \(msg)"
            )
        default:
            return nil
        }
    }

    private static func parsePlainLine(_ line: String, platform: PlatformTarget) -> BuildProgressUpdate? {
        let lower = line.lowercased()
        let milestone = mapStageNameToMilestone(lower, platform: platform)
        let speed = extractSpeedMiBPerSec(from: line)
        let waitingConfirm = lower.contains("confirm on phone") || lower.contains("pm install")
        let hashSkipped = lower.contains("skipping push") || lower.contains("hash match")
        let reusedSeed = lower.contains("seed") && (lower.contains("reus") || lower.contains("already") || lower.contains("cached"))

        var detail: String?
        if waitingConfirm {
            detail = L("请在手机上确认安装（ColorOS 可能需验证密码）", "Confirm installation on your phone (ColorOS may ask for your password)")
        } else if hashSkipped {
            detail = L("同哈希数据已跳过推送", "Identical hash — skipped push")
        } else if let speed {
            detail = L(String(format: "推送 .romfs %.1f MiB/s", speed), String(format: "Pushing .romfs %.1f MiB/s", speed))
        }
        return BuildProgressUpdate(
            milestone: milestone,
            detailText: detail,
            transferSpeedMiBPerSec: speed,
            reusedSeed: reusedSeed,
            waitingForPhoneConfirm: waitingConfirm,
            hashSkippedPush: hashSkipped,
            displayLogLine: line
        )
    }

    public static func mapStageNameToMilestone(_ lowerText: String, platform: PlatformTarget) -> ExportMilestoneKind? {
        if lowerText.contains("install") || lowerText.contains("adb") || lowerText.contains("devicectl")
            || lowerText.contains("transferring") || lowerText.contains("正在安装 karto") || lowerText.contains("正在推送 romfs")
            || lowerText.contains("pushing ") || lowerText.contains("verified push") || lowerText.contains("chunk checksum")
            || lowerText.contains("receipt on phone") || (lowerText.contains("romfs") && lowerText.contains("push"))
            || lowerText.contains("跳过重复传输") || lowerText.contains("同步 dlc") {
            return (platform == .android || platform == .iOS) ? .installAndPushData : nil
        }
        if lowerText.contains("game framework") || lowerText.contains("game app") || lowerText.contains("pack")
            || lowerText.contains("apk") || lowerText.contains("host") || lowerText.contains("link")
            || lowerText.contains("codesign") || lowerText.contains("mac app") || lowerText.contains("xcodebuild")
            || lowerText.contains("kartoshell") || lowerText.contains("dmmsltr1") || lowerText.contains("着色器尾部") {
            return .linkAndPackage
        }
        if lowerText.contains("shader") || lowerText.contains("spv") || lowerText.contains("metal") || lowerText.contains("xlate") || lowerText.contains("msl") {
            return .translateShaders
        }
        if lowerText.contains("patch") || lowerText.contains("rewrite") || lowerText.contains("nso") || lowerText.contains("disasm") {
            return .rewriteGameCode
        }
        if lowerText.contains("extract") || lowerText.contains("profile") || lowerText.contains("unpack") || lowerText.contains("nsz") || lowerText.contains("seed") {
            return .checkProfileAndExtract
        }
        return nil
    }

    public static func extractSpeedMiBPerSec(from text: String) -> Double? {
        let pattern = #"(\d+(?:\.\d+)?)\s*(?:MiB/s|MB/s)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return Double(text[range])
    }

    /// Maps build logs + exit code into the 5 structured failure recovery cards from `docs/02-ui-ux-design-spec.md` §4.5.
    public static func classifyFailure(
        logs: [String],
        platform: PlatformTarget,
        lastMilestone: ExportMilestoneKind
    ) -> ExportFailureInfo {
        let joined = logs.suffix(80).joined(separator: "\n")
        let lower = joined.lowercased()

        if platform == .iOS && (lower.contains("developer mode") || lower.contains("开发者模式") || lower.contains("enable developer mode")) {
            return ExportFailureInfo(
                kind: .iosDeveloperModeRequired,
                platform: platform,
                milestone: .installAndPushData,
                headline: L("iPhone / iPad 尚未开启「开发者模式」", "Developer Mode is off on iPhone / iPad"),
                detail: L("请在设备上打开 设置 → 隐私与安全性 → 开发者模式 并重启后重试；已编译好的游戏框架不会重做", "Enable Settings → Privacy & Security → Developer Mode on the device, restart, and retry. Compiled game frameworks will be reused.")
            )
        }

        if platform == .iOS && (lower.contains("provisioning") || lower.contains("signing") || lower.contains("code sign") || lower.contains("签名编译失败") || lower.contains("development team")) {
            return ExportFailureInfo(
                kind: .iosSigningFailed,
                platform: platform,
                milestone: .linkAndPackage,
                headline: L("iOS 共享壳签名未通过", "iOS Shared Shell signing failed"),
                detail: L("请在 Xcode → Settings → Accounts 确认 Apple ID 登录状态并勾选目标开发团队后重试", "Verify your Apple ID sign-in in Xcode → Settings → Accounts and select a valid signing team, then retry.")
            )
        }

        if lower.contains("no space left on device") || lower.contains("install_failed_insufficient_storage") || lower.contains("insufficient storage") {
            return ExportFailureInfo(
                kind: .phoneOutOfSpace,
                platform: platform,
                milestone: .installAndPushData,
                headline: L("手机剩余空间不足，无法完成安装或推送", "Not enough free storage on device to install or push data"),
                detail: platform == .iOS
                    ? L("清理 iPhone / iPad 空间后点「空间够了，重试」，已编译的游戏框架与着色器不会重做", "Free up space on your iPhone / iPad and tap Retry; compiled frameworks and shaders will be reused.")
                    : L("清理手机空间后点「空间够了，重试」，已编译完成的 APK 和着色器不会重做", "Free up space on your phone and tap Retry; the built APK and shaders will be reused.")
            )
        }

        if lower.contains("[-99]") || lower.contains("install_failed_user_restricted") || lower.contains("cancelled by user")
            || lower.contains("confirmation timed out") || lower.contains("user denied")
            || (lower.contains("pm install") && lower.contains("no answer from the phone")) {
            return ExportFailureInfo(
                kind: .installDeniedByUser,
                platform: platform,
                milestone: .installAndPushData,
                headline: L("安装未在手机端确认（或已超时取消）", "Installation was not confirmed on your phone (or timed out)"),
                detail: L("请解锁手机，点击「重新安装」后在 ColorOS 安装页点击「继续安装」", "Unlock your phone, click Reinstall, and confirm the installation prompt on your device.")
            )
        }

        if lower.contains("no profile") || lower.contains("unsupported game") || lower.contains("unknown title") || lower.contains("not in dm/games") {
            return ExportFailureInfo(
                kind: .noProfile,
                platform: platform,
                milestone: .checkProfileAndExtract,
                headline: L("这款游戏还没有现成 Profile", "No dedicated profile exists for this game yet"),
                detail: L("可以尝试自动分析生成实验构建，不保证能进入游戏", "You can try an experimental auto-analyzed build; boot compatibility is not guaranteed.")
            )
        }

        if lower.contains("failed to download") || lower.contains("connection reset") || lower.contains("timed out") && lastMilestone == .checkProfileAndExtract || lower.contains("urlopen error") || lower.contains("could not resolve host") {
            return ExportFailureInfo(
                kind: .toolDownloadFailed,
                platform: platform,
                milestone: .checkProfileAndExtract,
                headline: L("构建组件或依赖下载失败：网络连接中断", "Failed to download build components: network interrupted"),
                detail: L("已下载的内容会保留，检查网络后点击重试", "Downloaded files are preserved. Check your connection and retry.")
            )
        }

        let tailSnippet = logs.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? L("请保存完整报告排查具体错误", "Save the full report to inspect the exact error")
        return ExportFailureInfo(
            kind: .buildOrLinkFailed,
            platform: platform,
            milestone: lastMilestone,
            headline: L("构建失败：\(lastMilestone.title)阶段出错", "Build failed during \(lastMilestone.title)"),
            detail: sanitizeDiagnosticLog(tailSnippet)
        )
    }

    /// Strips local usernames (`/Users/<name>`), ADB serial numbers, and hex cryptographic key values
    /// before copying or exporting diagnostic summaries (`docs/02-ui-ux-design-spec.md` §4.5).
    public static func sanitizeDiagnosticLog(_ raw: String, knownSerials: [String] = []) -> String {
        var text = raw
        // Strip macOS home path /Users/<username>
        text = text.replacingOccurrences(
            of: #"/Users/[^/\s"'\\]+"#,
            with: "~",
            options: .regularExpression
        )
        // Strip explicit ADB serial tokens (-s <serial>)
        text = text.replacingOccurrences(
            of: #"(-s\s+|--serial(?:=|\s+))[^\s"']+"#,
            with: "$1<REDACTED_SERIAL>",
            options: .regularExpression
        )
        for serial in knownSerials where !serial.isEmpty {
            text = text.replacingOccurrences(of: serial, with: "<REDACTED_SERIAL>")
        }
        // Strip prod.keys-style key assignments (key_name = <32+ hex>)
        text = text.replacingOccurrences(
            of: #"(?im)^([a-z0-9_]*key[a-z0-9_]*\s*=\s*)[0-9a-f]{16,}$"#,
            with: "$1<REDACTED_KEY>",
            options: .regularExpression
        )
        return text
    }
}
