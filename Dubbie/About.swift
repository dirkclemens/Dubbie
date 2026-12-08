import AboutKit
import Foundation

extension AboutConfiguration {
    /// Contents of the “About Dubbie” window (AboutKit).
    static let app = AboutConfiguration(
        tagline: String(localized: "Find, review and traceably archive duplicate and similar photos and videos."),
        links: [
            .sourceCode(URL(string: "https://github.com/dirkclemens/Dubbie")!),
            .website(URL(string: "https://www.adcore.de/public/Dubbie/landing.html")!),
            .feedback(URL(string: "https://github.com/dirkclemens/Dubbie/issues")!)
        ],
        license: "PolyForm Noncommercial 1.0.0",
        publisher: "adcore.de",
        copyright: "© 2026 Dirk Clemens"
    )
}
