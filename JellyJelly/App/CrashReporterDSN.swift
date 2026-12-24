extension CrashReporter {
    /// The address of the app's project in Rustrak, which has one per app and platform. Without it,
    /// nothing is reported. It's not a secret, as it only allows sending reports.
    #if os(macOS)
    static let projectDSN = "https://551b90b24529441bba6653deed1c66e9@rustrak.kittmedia.com/5"
    #elseif os(iOS)
    static let projectDSN = "https://4fe5757d70a24429817fe6f9f844e72e@rustrak.kittmedia.com/6"
    #elseif os(tvOS)
    static let projectDSN = "https://f1a5d68b0aaa44708dfbb89cab0d6c79@rustrak.kittmedia.com/7"
    #endif
}
