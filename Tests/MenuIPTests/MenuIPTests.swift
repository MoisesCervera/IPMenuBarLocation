import Testing
@testable import MenuIP

@Test
func compactDescriptionUsesAvailableParts() {
    let data = IPGeoData(city: "Austin", region: "Texas", country: "US", isp: "Example ISP")
    #expect(LocationFormatter.compactDescription(from: data) == "Austin, Texas, US")
}

@Test
func compactDescriptionFallsBackWhenMissingValues() {
    let data = IPGeoData(city: " ", region: nil, country: nil, isp: nil)
    #expect(LocationFormatter.compactDescription(from: data) == "Unknown location")
}

@Test
func ispDescriptionFallsBackWhenMissingValue() {
    let data = IPGeoData(city: nil, region: nil, country: nil, isp: " ")
    #expect(ISPFormatter.description(from: data) == "Unknown ISP")
}

@Test
func menuBarTitleCanHideLocationAndISP() {
    let title = MenuBarTitleFormatter.title(
        ip: "203.0.113.7",
        location: "Austin, TX, US",
        isp: "Example ISP",
        showLocation: false,
        showISP: false
    )
    #expect(title == "203.0.113.7")
}
