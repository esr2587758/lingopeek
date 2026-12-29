enum AppDistribution {
    #if LINGOPEEK_APP_STORE
    static let isStore = true
    #else
    static let isStore = false
    #endif
}
