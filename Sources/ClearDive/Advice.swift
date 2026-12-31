import DiveCore
import Foundation

/// A stronger model that thinks about one request while the quick one goes on with it. It keeps the conversation, so that a
/// second question can build on the first.
actor Advice {
    private let source: (any DriverSource)?
    private var driver: (any Driver)?

    init(_ source: (any DriverSource)?) { self.source = source }

    deinit { driver?.end() }

    func answer(_ question: String, _ picture: Data?) async throws -> AsyncThrowingStream<String, Error> {
        guard let source else { throw DriverError.missing("There is nobody to ask.") }
        if driver == nil { driver = try await source.next() }
        return driver!.look(question, picture: picture)
    }
}
