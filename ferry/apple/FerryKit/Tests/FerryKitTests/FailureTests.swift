import Foundation
import Testing
@testable import FerryKit

@Suite struct FailureTests {
    /// ferry.h's `FerryError`, its cases' names in order.
    static func declared() throws -> [String] {
        let header = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../include/ferry.h")
        let text = try String(contentsOf: header, encoding: .utf8)
        let body = try #require(text.firstRange(of: /typedef enum \{\n    FERRY_ERROR_NONE[^}]*\} FerryError;/))
        return text[body].matches(of: /FERRY_ERROR_([A-Z_]+)/).map { String($0.output.1) }
    }

    @Test func mirrorsTheHeader() throws {
        let pascal = try Self.declared().map { $0.split(separator: "_").map { $0.prefix(1) + $0.dropFirst().lowercased() }.joined() }
        #expect(pascal == FerryFailure.allCases.map(\.name))
    }

    @Test func everyErrorHasWords() {
        for f in FerryFailure.allCases where f != .none && f != .other {
            let words = f.words(app: "Hal")
            #expect(words != nil, "\(f.name)")
            #expect(words != f.name && words != FerryFailure.words(f.name), "\(f.name)")
        }
    }

    @Test func namesTheApp() {
        #expect(FerryFailure.reason(FerryFailure.storage.rawValue, name: "Storage", app: "Hal").hasSuffix("quit and reopen Hal"))
        #expect(FerryFailure.reason(named: "Suite", app: "Hal") == "Hal asked its library for something it can't do (a bug: please report it)")
    }

    @Test func theSystemsByName() {
        #expect(FerryFailure.reason(FerryFailure.other.rawValue, name: "ConnectionResetByPeer", app: "Hal") == "connection reset by peer")
        #expect(FerryFailure.reason(named: "NoSuchKey", app: "Hal") == "it's no longer in the library")
    }
}
