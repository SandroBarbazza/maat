@_spi(UserInterface) import MaatCore
import Testing

@Suite("WP_0001 C10 UserConfirmation über SPI")
struct WP0001UserConfirmationSPITests {
    private static func accept(_ confirmation: UserConfirmation) -> Bool { true }

    @Test("UserConfirmation lässt sich mit @_spi(UserInterface) import MaatCore erzeugen")
    func createWithSPI() {
        #expect(Self.accept(UserConfirmation()))
    }
}
