import Testing
@testable import Slorun

struct AppTabTests {
    @Test
    func primaryDestinationsKeepRunInTheCenter() {
        #expect(AppTab.allCases == [.home, .plan, .run, .progress, .profile])
        #expect(Set(AppTab.allCases.map(\.id)).count == 5)
    }
}
