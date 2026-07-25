import XCTest

/// Screenshot-automation for marketing. Navigates by NORMALIZED coordinates (robust to the
/// custom glass tab bar not exposing standard accessibility elements) and saves each screen as
/// a keep-always attachment. Extract with: xcrun xcresulttool export attachments.
/// Not a correctness test — pure capture. Offsets derived from the 1206x2622 Home screenshot.
final class CaptureUITests: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = true
    }

    private func snap(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func tap(_ dx: CGFloat, _ dy: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy)).tap()
        usleep(1_300_000)
    }

    func testCaptureScreens() {
        app.launch()
        usleep(2_500_000)
        snap("01-home")

        // tab bar: Inicio .18 / Biblioteca .39 / Nube .60 / Ajustes .82  @ dy .939
        tap(0.39, 0.939); snap("02-biblioteca")
        tap(0.60, 0.939); snap("03-nube")
        tap(0.82, 0.939); snap("04-ajustes")

        // back to Inicio, open the new-scan flow (scan-type sheet)
        tap(0.18, 0.939); usleep(600_000)
        tap(0.50, 0.245); snap("05-nuevo-escaneo")

        // if a scan-type option is present, pick the first to reveal the next screen
        tap(0.28, 0.45); snap("06-scan-detail")
    }
}
