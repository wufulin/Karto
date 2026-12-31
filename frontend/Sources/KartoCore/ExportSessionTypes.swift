import Foundation

/// Ordered milestone stages for Mac (①–④) and Android (①–⑤) export sessions (`docs/02-ui-ux-design-spec.md` §4.5).
public enum ExportMilestoneKind: Int, CaseIterable, Codable, Identifiable, Sendable {
    case checkProfileAndExtract = 0
    case rewriteGameCode = 1
    case translateShaders = 2
    case linkAndPackage = 3
    case installAndPushData = 4

    public var id: Int { rawValue }

    public var badgeNumber: String {
        switch self {
        case .checkProfileAndExtract: return "①"
        case .rewriteGameCode: return "②"
        case .translateShaders: return "③"
        case .linkAndPackage: return "④"
        case .installAndPushData: return "⑤"
        }
    }

    public var title: String {
        switch self {
        case .checkProfileAndExtract: return L("检查 Profile 与解包", "Check Profile & Extract")
        case .rewriteGameCode: return L("改写游戏代码", "Rewrite Game Code")
        case .translateShaders: return L("翻译着色器", "Translate Shaders")
        case .linkAndPackage: return L("链接与封装签名包", "Link & Sign Package")
        case .installAndPushData: return L("安装与推送数据", "Install & Push Data")
        }
    }

    public func title(for platform: PlatformTarget) -> String {
        if platform == .iOS {
            switch self {
            case .translateShaders: return L("编译 iOS Metal 着色器", "Compile iOS Metal Shaders")
            case .linkAndPackage: return L("编译游戏框架与签名共享壳", "Build Framework & Sign Shared Shell")
            case .installAndPushData: return L("安装 Karto 壳并同步数据", "Install Karto Shell & Sync Data")
            default: return title
            }
        }
        return title
    }

    public static func milestones(for platform: PlatformTarget) -> [ExportMilestoneKind] {
        switch platform {
        case .macOS:
            return [.checkProfileAndExtract, .rewriteGameCode, .translateShaders, .linkAndPackage]
        case .android, .iOS:
            return [.checkProfileAndExtract, .rewriteGameCode, .translateShaders, .linkAndPackage, .installAndPushData]
        case .windowsX64:
            return []
        }
    }
}

public enum MilestoneRunState: Equatable, Sendable {
    case pending
    case running(detail: String?, fraction: Double?)
    case completed(detail: String?)
    case failed(reason: String)
}

/// Five canonical failure recovery modes from `docs/02-ui-ux-design-spec.md` §4.5.
public enum ExportFailureKind: String, Codable, CaseIterable, Equatable, Sendable {
    case noProfile
    case toolDownloadFailed
    case buildOrLinkFailed
    case installDeniedByUser
    case phoneOutOfSpace
    case iosDeveloperModeRequired
    case iosSigningFailed

    public var defaultMilestone: ExportMilestoneKind {
        switch self {
        case .noProfile, .toolDownloadFailed:
            return .checkProfileAndExtract
        case .buildOrLinkFailed, .iosSigningFailed:
            return .linkAndPackage
        case .installDeniedByUser, .phoneOutOfSpace, .iosDeveloperModeRequired:
            return .installAndPushData
        }
    }

    public var primaryActionTitle: String {
        switch self {
        case .noProfile: return L("尝试实验构建", "Try Experimental Build")
        case .toolDownloadFailed: return L("重试", "Retry")
        case .buildOrLinkFailed: return L("保存完整报告", "Save Full Report")
        case .installDeniedByUser: return L("重新安装", "Reinstall")
        case .phoneOutOfSpace: return L("空间够了，重试", "Space Freed, Retry")
        case .iosDeveloperModeRequired: return L("已开启开发者模式，重试", "Developer Mode Enabled, Retry")
        case .iosSigningFailed: return L("重试签名安装", "Retry Signing & Install")
        }
    }

    public var showsSecondaryRetry: Bool {
        switch self {
        case .noProfile, .buildOrLinkFailed, .iosSigningFailed:
            return true
        case .toolDownloadFailed, .installDeniedByUser, .phoneOutOfSpace, .iosDeveloperModeRequired:
            return false
        }
    }
}

public struct ExportFailureInfo: Equatable, Sendable {
    public let kind: ExportFailureKind
    public let platform: PlatformTarget
    public let milestone: ExportMilestoneKind
    public let headline: String
    public let detail: String

    public init(
        kind: ExportFailureKind,
        platform: PlatformTarget,
        milestone: ExportMilestoneKind,
        headline: String,
        detail: String
    ) {
        self.kind = kind
        self.platform = platform
        self.milestone = milestone
        self.headline = headline
        self.detail = detail
    }
}

public struct ExportPlatformArtifacts: Equatable, Sendable {
    public let platform: PlatformTarget
    public let macAppURL: URL?
    public let androidAPKURL: URL?
    public let androidRomfsURL: URL?
    public let androidPackageID: String?
    public let iosFrameworkURL: URL?
    public let iosRomfsImageURL: URL?
    public let iosShellAppURL: URL?
    public let iosShellBundleID: String?
    public let installedDeviceName: String?

    public init(
        platform: PlatformTarget,
        macAppURL: URL? = nil,
        androidAPKURL: URL? = nil,
        androidRomfsURL: URL? = nil,
        androidPackageID: String? = nil,
        iosFrameworkURL: URL? = nil,
        iosRomfsImageURL: URL? = nil,
        iosShellAppURL: URL? = nil,
        iosShellBundleID: String? = nil,
        installedDeviceName: String? = nil
    ) {
        self.platform = platform
        self.macAppURL = macAppURL
        self.androidAPKURL = androidAPKURL
        self.androidRomfsURL = androidRomfsURL
        self.androidPackageID = androidPackageID
        self.iosFrameworkURL = iosFrameworkURL
        self.iosRomfsImageURL = iosRomfsImageURL
        self.iosShellAppURL = iosShellAppURL
        self.iosShellBundleID = iosShellBundleID
        self.installedDeviceName = installedDeviceName
    }
}

/// Complete immutable configuration passed to `ExportPipelineRunner` after preflight & signing gate pass.
public struct ExportBuildRequest: Equatable, Sendable {
    public let titleID: String
    public let targetTitleID: String
    public let programIndex: Int?
    public let displayName: String
    public let sourceDirectory: URL
    public let switchGeneration: SwitchGeneration
    public let requiresProdKeys: Bool
    public let platforms: [PlatformTarget]
    public let macEngine: MacEngineOption
    public let androidExportOnly: Bool
    public let androidExternalRomfs: Bool
    public let androidTurnipDriverURL: URL?
    public let targetDeviceSerial: String?
    public let targetDeviceName: String?
    public let iosExportOnly: Bool
    public let iosDeviceID: String?
    public let iosDeviceName: String?
    public let iosSigningTeamID: String?
    public let iosShellBundleID: String
    public let exportRootDirectory: URL
    public let experimentalBuild: Bool
    /// Explicit user-designated square app icon (overrides game native icon on supported targets).
    public let customAppIconURL: URL?
    /// Square fallback icon passed via `--fallback-icon` (used only when game lacks native icon).
    public let fallbackAppIconURL: URL?

    public init(
        titleID: String,
        targetTitleID: String? = nil,
        programIndex: Int? = nil,
        displayName: String,
        sourceDirectory: URL,
        switchGeneration: SwitchGeneration,
        requiresProdKeys: Bool,
        platforms: [PlatformTarget],
        macEngine: MacEngineOption,
        androidExportOnly: Bool,
        androidExternalRomfs: Bool,
        targetDeviceSerial: String?,
        targetDeviceName: String?,
        exportRootDirectory: URL,
        experimentalBuild: Bool = false,
        iosExportOnly: Bool = false,
        iosDeviceID: String? = nil,
        iosDeviceName: String? = nil,
        iosSigningTeamID: String? = nil,
        iosShellBundleID: String = BrandConfig.iosShellBundleID,
        androidTurnipDriverURL: URL? = nil,
        customAppIconURL: URL? = nil,
        fallbackAppIconURL: URL? = nil
    ) {
        self.titleID = titleID
        self.targetTitleID = targetTitleID ?? titleID
        self.programIndex = programIndex
        self.displayName = displayName
        self.sourceDirectory = sourceDirectory
        self.switchGeneration = switchGeneration
        self.requiresProdKeys = requiresProdKeys
        self.platforms = platforms
        self.macEngine = macEngine
        self.androidExportOnly = androidExportOnly
        self.androidExternalRomfs = androidExternalRomfs
        self.androidTurnipDriverURL = androidTurnipDriverURL
        self.targetDeviceSerial = targetDeviceSerial
        self.targetDeviceName = targetDeviceName
        self.exportRootDirectory = exportRootDirectory
        self.experimentalBuild = experimentalBuild
        self.iosExportOnly = iosExportOnly
        self.iosDeviceID = iosDeviceID
        self.iosDeviceName = iosDeviceName
        self.iosSigningTeamID = iosSigningTeamID
        self.iosShellBundleID = iosShellBundleID
        self.customAppIconURL = customAppIconURL
        self.fallbackAppIconURL = fallbackAppIconURL
    }
}

/// Inline preflight item displayed before starting a build (`docs/02-ui-ux-design-spec.md` §4.2).
public struct PreflightCheckItem: Identifiable, Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case toolchain
        case deviceAuth
        case freeSpace
        case prodKeys
    }

    public enum Status: Equatable, Sendable {
        case pending
        case checking
        case passed(detail: String)
        case failed(message: String, primaryAction: PreflightFixAction, allowExportOnlyFallback: Bool)
    }

    public var id: String { kind.rawValue }
    public let kind: Kind
    public let label: String
    public var status: Status

    public init(kind: Kind, label: String, status: Status = .pending) {
        self.kind = kind
        self.label = label
        self.status = status
    }
}

public enum PreflightFixAction: Equatable, Sendable {
    case repairToolchain(ToolchainFixKind, buttonTitle: String)
    case openUsbGuide
    case openIOSDeveloperModeGuide
    case retryCheck(buttonTitle: String)
    case importProdKeys
    case switchToExportOnly

    public var buttonTitle: String {
        switch self {
        case .repairToolchain(_, let title): return title
        case .openUsbGuide: return L("如何开启 USB 调试", "How to Enable USB Debugging")
        case .openIOSDeveloperModeGuide: return L("如何开启 iOS 开发者模式", "How to Enable iOS Developer Mode")
        case .retryCheck(let title): return title
        case .importProdKeys: return L("导入 prod.keys", "Import prod.keys")
        case .switchToExportOnly: return L("改为只导出文件", "Switch to Export Files Only")
        }
    }
}
