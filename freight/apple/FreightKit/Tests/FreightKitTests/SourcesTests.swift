import Testing
@testable import FreightKit

@Test func anAddressTypedDifferentlyIsTheSameSource() {
    let saved = "http://nas.local/My%20Videos/"
    for typed in ["http://nas.local/My Videos/", "HTTP://NAS.local/My%20Videos", "http://nas.local:80/My Videos/", " http://nas.local/My%20Videos/ "] {
        #expect(sourceAddress(typed) == sourceAddress(saved), "\(typed)")
    }
    for other in ["http://nas.local/My Videos/Movies/", "https://nas.local/My Videos/", "http://nas.local:8080/My Videos/", "http://hal.local/My Videos/"] {
        #expect(sourceAddress(other) != sourceAddress(saved), "\(other)")
    }
    #expect(sourceAddress("nas.local/Video") == nil)
    #expect(sourceAddress("ftp://nas.local/Video/") == nil)
}

@Test func anAddressTypedIsMadeAWebAddress() {
    #expect(webAddress(" nas.local/Video/Movies ") == "http://nas.local/Video/Movies/")
    #expect(webAddress("https://nas.local/Video/") == "https://nas.local/Video/")
    #expect(webAddress("") == nil)
    #expect(webAddress("ftp://nas.local/Video/") == nil)
}

// A copy's path within its source, from its URL as served: a device's own
// source's token dropped, decoded, and nothing outside it or climbing out.
@Test func aCopysPathDropsItsTokenAndDecodes() {
    let base = "http://hal.local:8008/downloads/"
    #expect(copyPath("http://hal.local:8008/downloads/HQ%202160p60/Arrival%20(2016).m4v?ferry=abc123", under: base) == "HQ 2160p60/Arrival (2016).m4v")
    #expect(copyPath("http://hal.local:8008/downloads/Ex%20Machina.m4v", under: base) == "Ex Machina.m4v")
    #expect(copyPath("http://hal.local:8008/downloads/Ex%20Machina.m4v#t=10", under: base) == "Ex Machina.m4v")
    // A question mark in a name is encoded, so kept.
    #expect(copyPath("http://hal.local:8008/downloads/Why%3F.m4v?ferry=abc", under: base) == "Why?.m4v")
    #expect(copyPath("http://perihelion.local/Video/Ex%20Machina.m4v", under: base) == nil)
    #expect(copyPath("http://hal.local:8008/downloads/%2E%2E/secret", under: base) == nil)
    #expect(copyPath("http://hal.local:8008/downloads/a/../b", under: base) == nil)
    // The source itself, or a path made absolute: none.
    #expect(copyPath("http://hal.local:8008/downloads/?ferry=abc", under: base) == nil)
    #expect(copyPath("http://hal.local:8008/downloads/%2Fetc/passwd", under: base) == nil)
}
