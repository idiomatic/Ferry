// A crawl's or download's cause in words, where it says more than Ferry's
// error (a crawl's `NotFound`, which the API names `Refused`).

public enum FreightCause {
    /// The system's, network's, or Freight's error, by the name the core
    /// gives it, in words, if it's one that says more than Ferry's.
    public static func reason(named name: String) -> String? {
        switch name {
        case "NotFound": "the server has nothing at that address"
        case "AccessDenied": "the server refused access"
        case "ServerError": "the server had a problem"
        case "BadStatus": "the server answered unexpectedly"
        case "ConnectionRefused": "nothing answered there (is the server running?)"
        case "ConnectionTimedOut", "Timeout": "it didn't answer in time"
        case "UnknownHostName", "NameServerFailure", "TemporaryNameServerFailure": "no server by that name was found"
        case "NetworkUnreachable", "HostUnreachable": "it can't be reached from this network"
        case "ProcessFdQuotaExceeded", "SystemFdQuotaExceeded": "too many files are open"
        case "SyntaxError", "UnexpectedToken", "UnexpectedEndOfInput": "its listing couldn't be read"
        case "RedirectedElsewhere", "TooManyHttpRedirects": "it sent this device to another server"
        case "OwnNetwork": "it points at this device's own network, and another device added it"
        default: nil
        }
    }
}
