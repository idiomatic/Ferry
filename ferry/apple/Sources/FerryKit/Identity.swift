/// What FerryKit needs of an app that Ferry doesn't know: the app group it
/// shares with its extensions. Its suite, service type, and strings are given
/// to Ferry as it opens its suite (`FerryApp`).
public struct Identity: Sendable, Equatable {
    /// The app group the app shares with its extensions (a widget or Top
    /// Shelf extension); not where its data directory is.
    public let appGroup: String

    public enum Invalid: Error, Equatable {
        case appGroup(String)
    }

    /// Refuses an app group not starting `group.`.
    public init(appGroup: String) throws(Invalid) {
        guard appGroup.hasPrefix("group."), appGroup.count > "group.".count else {
            throw .appGroup(appGroup)
        }
        self.appGroup = appGroup
    }
}
