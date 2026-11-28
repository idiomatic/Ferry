import Testing
@testable import FerryKit

@Test func takesAnAppsOwnGroup() throws {
    let id = try Identity(appGroup: "group.org.example.hal")
    #expect(id.appGroup == "group.org.example.hal")
}

@Test func refusesAnAppGroupThatIsNotOne() {
    for group in ["org.example.perihelion", "group."] {
        #expect(throws: Identity.Invalid.appGroup(group)) {
            try Identity(appGroup: group)
        }
    }
}
