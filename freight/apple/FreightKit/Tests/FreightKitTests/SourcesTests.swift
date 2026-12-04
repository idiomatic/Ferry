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
