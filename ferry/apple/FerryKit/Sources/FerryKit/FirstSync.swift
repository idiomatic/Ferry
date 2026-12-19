import Foundation
import SwiftUI

/// A library joined here, until a sync reaches another of its devices: its
/// shelves say they're getting the library (`GettingLibrary`), not that it
/// has nothing, and the app syncs again every `soon` seconds, not each
/// `usual`, so a first sync that found no device (a two-second look missing
/// it) or failed doesn't leave them empty for a minute. Kept across
/// launches, by library, in the app's defaults (`Store`).
public struct FirstSync: Equatable, Sendable {
    /// Seconds between syncs while waiting, and otherwise.
    public static let soon: TimeInterval = 5
    public static let usual: TimeInterval = 60

    /// Why the last sync reached no device, while waiting.
    public enum Problem: Equatable, Sendable {
        /// No device of the library was found nearby.
        case noneFound
        /// The first device tried failed, `reason` in words.
        case failed(device: String, reason: String)
    }

    /// A sync's outcome with one device: its name (else its address), and
    /// why it failed, in words, if it did.
    public struct Synced: Equatable, Sendable {
        public let device: String
        public let failure: String?
        public init(device: String, failure: String?) {
            self.device = device
            self.failure = failure
        }
    }

    public private(set) var waiting: Bool
    public private(set) var problem: Problem?

    public init(waiting: Bool) {
        self.waiting = waiting
    }

    /// Seconds until the next sync is due.
    public var interval: TimeInterval { waiting ? Self.soon : Self.usual }

    /// A sync done: waiting ends once one device was reached; else why not.
    public mutating func synced(_ devices: [Synced]) {
        guard waiting else { return }
        if devices.contains(where: { $0.failure == nil }) {
            waiting = false
            problem = nil
        } else if let f = devices.first, let why = f.failure {
            problem = .failed(device: f.device, reason: why)
        } else {
            problem = .noneFound
        }
    }

    /// Libraries joined here that no sync has reached another device of
    /// yet, by ID, in `defaults` (the app's standard ones).
    public struct Store {
        public static let key = "FerryKit.FirstSync.waiting"
        let defaults: UserDefaults
        public init(_ defaults: UserDefaults = .standard) { self.defaults = defaults }

        public func waiting(_ library: String) -> Bool {
            (defaults.stringArray(forKey: Self.key) ?? []).contains(library)
        }

        public func set(_ library: String, waiting: Bool) {
            var all = Set(defaults.stringArray(forKey: Self.key) ?? [])
            if waiting { all.insert(library) } else { all.remove(library) }
            if all.isEmpty { defaults.removeObject(forKey: Self.key) } else { defaults.set(all.sorted(), forKey: Self.key) }
        }
    }
}

/// What an empty shelf says while its library, just joined, is on its way
/// (`FirstSync.waiting`): getting it, a spinner as it keeps trying (but on
/// tvOS, whose Catching Up beneath shows one), and why the last try reached
/// no device, in everyday words, with what to do.
public struct GettingLibrary: View {
    let problem: FirstSync.Problem?
    /// The app's name, as people know it.
    let app: String
    /// Whether what this device kept from before (`EarlierLibraryNote`)
    /// comes over once it's got the library.
    let bringing: Bool

    public init(_ firstSync: FirstSync, app: String, bringing: Bool = false) {
        problem = firstSync.problem
        self.app = app
        self.bringing = bringing
    }

    public var body: some View {
        ContentUnavailableView {
            #if os(tvOS)
            Text("Getting the Library…")
            #else
            Label {
                Text("Getting the Library…")
            } icon: {
                ProgressView().controlSize(.large)
            }
            #endif
        } description: {
            Text(Self.description(problem, app: app, kind: ThisDevice.kind, bringing: bringing))
        }
    }

    /// What it says beneath: where the library comes from, else why it
    /// hasn't and what to do; then, if `bringing`, that what this device
    /// kept from before comes over.
    public static func description(_ problem: FirstSync.Problem?, app: String, kind: String, bringing: Bool = false) -> String {
        let said = described(problem, app: app, kind: kind)
        return bringing ? said + " Then your lists, marks, and places from before come over." : said
    }

    private static func described(_ problem: FirstSync.Problem?, app: String, kind: String) -> String {
        switch problem {
        case nil:
            "From another device in it, on this network. A large library takes a minute or so."
        case .noneFound:
            "No other device in the library was found on this network yet. Open \(app) on one that's in it, on the same network as this \(kind)."
        case .failed(let device, let reason):
            "Couldn't get the library from \(device): \(reason). This \(kind) keeps trying."
        }
    }
}

/// The same, as a row of a list (the iPhone's Home, whose shelves are
/// rows, so it's seen before a shelf is opened): a spinner beside its
/// title, what `GettingLibrary` says beneath.
public struct GettingLibraryRow: View {
    let problem: FirstSync.Problem?
    let app: String
    let bringing: Bool

    public init(_ firstSync: FirstSync, app: String, bringing: Bool = false) {
        problem = firstSync.problem
        self.app = app
        self.bringing = bringing
    }

    public var body: some View {
        HStack(spacing: 12) {
            ProgressView()
            VStack(alignment: .leading, spacing: 4) {
                Text("Getting the Library…").font(.headline)
                Text(GettingLibrary.description(problem, app: app, kind: ThisDevice.kind, bringing: bringing))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// What a first run's welcome says while this device holds what it had
/// before its app's update to a suite of its own, set aside, not yet
/// carried (Ferry's `carry_pending`): that it's kept, and comes over as the
/// device creates or joins a library.
public struct EarlierLibraryNote: View {
    public init() {}

    public var body: some View {
        Label(Self.text(kind: ThisDevice.kind), systemImage: "shippingbox")
            // Whole, on as many lines as it takes.
            .fixedSize(horizontal: false, vertical: true)
    }

    public static func text(kind: String) -> String {
        "This \(kind) kept your lists, marks, and places from before this update. Create the library on one device and join it from the others, and they come over."
    }
}
