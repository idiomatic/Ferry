import Foundation
#if os(macOS)
import AppKit
import IOKit
#else
import UIKit
#endif

/// How this device describes itself to its person's others (its name until
/// one's set, its class, its model) and what a person calls it ("this
/// Mac"), as every app on Ferry says it.
@MainActor
public enum ThisDevice {
    /// Its name until one's set: the computer's, or the iPhone's or Apple
    /// TV's as its platform gives it.
    public static var name: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }

    /// Its class, as it says of itself (`FerryForm`'s raw value).
    public static var form: Device.Form {
        #if os(tvOS)
        .tv
        #elseif os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? .tablet : .phone
        #else
        model.localizedCaseInsensitiveContains("MacBook") ? .laptop : .desktop
        #endif
    }

    /// What a person calls it ("this Mac"): on iOS, by its form, an iPod
    /// touch by its model.
    public static var kind: String {
        #if os(tvOS)
        "Apple TV"
        #elseif os(iOS)
        if form == .tablet { "iPad" } else if model.hasPrefix("iPod") { "iPod touch" } else { "iPhone" }
        #else
        "Mac"
        #endif
    }

    /// What kind of device it is, for a member's device to show under its
    /// name as it offers to be added: a Mac's own name for its model
    /// ("MacBook Pro (14-inch, 2021)"), else its identifier (`iPhone14,4`),
    /// which Ferry names.
    public nonisolated static var model: String {
        #if targetEnvironment(simulator)
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        #endif
        #if os(macOS)
        // Apple silicon's, in its device tree; an Intel Mac's identifier.
        let product = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        if product != 0 {
            defer { IOObjectRelease(product) }
            if let name = IORegistryEntryCreateCFProperty(product, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data {
                let text = String(decoding: name.prefix { $0 != 0 }, as: UTF8.self)
                if !text.isEmpty { return text }
            }
        }
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var model = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &model, &size, nil, 0) == 0 else { return "" }
        return String(decoding: model.prefix { $0 != 0 }, as: UTF8.self)
        #else
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        #endif
    }
}
