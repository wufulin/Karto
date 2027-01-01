import Foundation
import KartoCore

@MainActor
public protocol UpdateInstalling: AnyObject {
    func supports(_ target: UpdateTarget) -> Bool
    func begin(_ target: UpdateTarget)
    func confirmRestart()
    func cancel()
    func retryRecovery()
}

public enum InstallPresentation: Equatable {
    case checking, downloading(UInt64), extracting, confirm, restarting, quitBlocked, cancelling
    case cancelled, blocked, failed(UpdateError), unresolved, installed, repaired

    public var active: Bool {
        switch self {
        case .checking, .downloading, .extracting, .confirm, .restarting, .quitBlocked, .cancelling: true
        default: false
        }
    }
}

extension AppStore {
    public var blocksInstall: Bool {
        exportSession.phase == .running || exportSession.showSigningKeyModal ||
            exportSession.signingModalBusy || exportSession.preflightBusy ||
            storageStore.isFreeing || saveCenter.activeOperation != nil || saveCenter.pendingPreview != nil
    }

    public func closeInformationalSheets() {
        deviceStore.showUsbGuideSheet = false
        if saveCenterSheetGameID != nil { closeSaveCenter() }
        if freeSpaceSheetGameID != nil { closeFreeSpace() }
    }
}
