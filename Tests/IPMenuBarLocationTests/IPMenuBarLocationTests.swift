import Testing
@testable import IPMenuBarLocation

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
