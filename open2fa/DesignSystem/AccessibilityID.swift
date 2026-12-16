import Foundation

/// Accessibility identifiers shared with `open2faUITests/Support/A11y.swift`.
enum AccessibilityID {
    static let privacyCover = "privacy.appSwitcher"

    // MARK: - Login & Onboarding
    static let loginPassword = "login.password"
    static let loginConfirm = "login.confirm"
    static let loginSubmit = "login.submit"
    static let loginPolicy = "login.policyHint"
    static let loginVaultBadge = "login.vaultBadge"
    static let loginBiometricRetry = "login.biometricRetry"
    static let loginBiometricToggle = "login.biometricToggle"
    static let loginCloudToggle = "login.cloudToggle"
    static let loginRecovery = "login.recovery"
    static let loginSwitchToPassword = "login.switchToPassword"
    static let loginInlineError = "login.inlineError"

    static let onboardingCreate = "onboarding.create"
    static let onboardingRestore = "onboarding.restore"
    static let onboardingRestoreCloud = "onboarding.restoreCloud"
    static let onboardingRestoreFile = "onboarding.restoreFile"
    static let onboardingContinue = "onboarding.continue"

    static let cloudRestore = "cloudImport.restore"
    static let cloudDelete = "cloudImport.delete"
    static let cloudDisable = "cloudImport.disable"

    // MARK: - Codes List
    static let listAdd = "list.add"
    static let listPreferences = "list.preferences"
    static let rowCountdown = "list.rowCountdown"
    static let resetFilters = "list.resetFilters"
    static let conflictDetailsPrefix = "conflict.details."
    static let conflictShortcutsID = "conflict.shortcutsID"
    static let cloudReview = "cloud.review"
    static let cloudStatus = "cloud.status"
    static let listEmptyAdd = "list.emptyAdd"
    static let listEmpty = "list.empty"
    static let listLoading = "list.loading"
    static let listUndecryptable = "list.undecryptableBanner"
    static let listBackup = "list.backupBanner"
    static let listBackupDismiss = "list.backupDismiss"
    static let dockSearch = "dock.search"
    static let liveCyclePill = "list.liveCyclePill"
    static let copiedToast = "list.copiedToast"

    static func filterPill(_ tag: String) -> String { "filter.\(tag)" }
    static let filterAll = "filter.all"
    static let sidebarAll = "sidebar.all"
    static let sidebarPinned = "sidebar.pinned"
    static func sidebarTag(_ tag: String) -> String { "sidebar.tag.\(tag)" }
    static let toggleInspector = "toolbar.inspector"

    // MARK: - Context Menu
    static let menuCopy = "menu.copy"
    static let menuNext = "menu.next"
    static let menuFavorite = "menu.favorite"
    static let menuDetails = "menu.details"
    static let menuEdit = "menu.edit"
    static let menuDelete = "menu.delete"

    // MARK: - Row & Code
    static func row(_ issuer: String, _ name: String) -> String { "row.\(issuer).\(name)" }
    static func code(_ issuer: String, _ name: String) -> String { "code.\(issuer).\(name)" }
    static let codeNext = "code.next"
    static let advanceHOTP = "code.advanceHOTP"

    // MARK: - Detail & Transfer
    static let detailEdit = "detail.edit"
    static let detailCode = "detail.code"
    static let detailCopy = "detail.copy"
    static let detailPin = "detail.pin"
    static let detailNextHOTP = "detail.nextHOTP"
    static let detailRevealSecret = "detail.revealSecret"
    static let detailDelete = "detail.delete"
    static let detailShortcutsID = "detail.shortcutsID"

    static let authPassword = "auth.password"
    static let authBiometric = "auth.biometric"
    static let authUnlock = "auth.unlock"
    static let authClose = "auth.close"
    static let transferQR = "transfer.qr"
    static let transferTimer = "transfer.timer"
    static let transferCopySecret = "transfer.copySecret"
    static let transferClose = "transfer.close"

    // MARK: - Add Flow
    static let scannerClose = "scanner.close"
    static let scannerTorch = "scanner.torch"
    static let photoReadCancel = "photo.readCancel"
    static let addSheetScanQR = "addSheet.scanQR"
    static let addSheetImageQR = "addSheet.imageQR"
    static let addSheetManual = "addSheet.manual"
    static let addSheetImport = "addSheet.import"
    static let addSheetClipboard = "addSheet.clipboard"

    static let addSubmit = "add.submit"
    static let addName = "add.name"
    static let addIssuer = "add.issuer"
    static let addSecret = "add.secret"
    static let addType = "add.type"
    static let addDigits = "add.digits"
    static let addPeriod = "add.period"
    static let addAlgorithm = "add.algorithm"
    static let addCounter = "add.counter"
    static let addSteam = "add.steam"
    static let addTags = "add.tags"
    static let addPaste = "add.paste"
    static let addSave = "add.save"
    static let addLivePreview = "add.livePreview"

    // MARK: - Edit
    static let editName = "edit.name"
    static let editIssuer = "edit.issuer"
    static let editPeriod = "edit.period"
    static let editTags = "edit.tags"
    static let editFavorite = "edit.favorite"
    static let editPickIcon = "edit.pickIcon"
    static let iconAutomatic = "icon.automatic"
    static func icon(_ key: String) -> String { "icon.\(key)" }
    static let editSave = "edit.save"
    static let editDelete = "edit.delete"

    // MARK: - Settings, Backup, Import & Change Password
    static let prefsBiometricError = "prefs.biometricError"
    static let prefsBiometric = "prefs.biometric"
    static let prefsHide = "prefs.hideCodes"
    static let prefsTimeout = "prefs.timeout"
    static let prefsChange = "prefs.changePassword"
    static let prefsSync = "prefs.sync"
    static let prefsConflicts = "prefs.conflicts"
    static let prefsSyncStatus = "prefs.syncStatus"
    static let prefsReconnect = "prefs.reconnect"
    static let prefsKeepSyncOff = "prefs.keepSyncOff"
    static let prefsDeleteCloud = "prefs.deleteCloud"
    static let prefsExport = "prefs.export"
    static let prefsImport = "prefs.import"
    static let prefsCredits = "prefs.credits"

    static let changeCurrent = "changePassword.current"
    static let changeNew = "changePassword.new"
    static let changeConfirm = "changePassword.confirm"
    static let changeSubmit = "changePassword.submit"

    static let exportUnavailable = "export.unavailable"
    static let exportPassword = "export.password"
    static let exportSubmit = "export.submit"

    static let importPassword = "import.password"
    static let importNewPassword = "import.newPassword"
    static let importConfirmPassword = "import.confirmPassword"
    static let importUpdate = "import.update"
    static let importSubmit = "import.submit"
    static let importBiometric = "import.biometric"
    static let importConfirm = "import.confirm"

    static func timeout(_ seconds: Int) -> String { "timeout.\(seconds)" }
}
