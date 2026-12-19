import Alamofire
import XCTest
@testable import Input_Source_Pro

final class FeedbackVMTests: XCTestCase {
    @MainActor
    func testRejectedFeedbackKeepsDraftUntilSuccessfulRetry() async {
        let feedback = FeedbackVM()
        feedback.show()
        feedback.message = "Please support my editor"
        feedback.email = "sender@example.com"

        await feedback.sendFeedback(using: session(for: RejectedFeedback.self))

        XCTAssertEqual(feedback.status, .editing)
        XCTAssertFalse(feedback.lastError?.isEmpty ?? true)
        XCTAssertEqual(feedback.message, "Please support my editor")
        XCTAssertEqual(feedback.email, "sender@example.com")

        await feedback.sendFeedback(using: session(for: AcceptedFeedback.self))

        XCTAssertTrue(feedback.isSent)
        XCTAssertNil(feedback.lastError)
        XCTAssertEqual(feedback.message, "")
        XCTAssertEqual(feedback.email, "")
    }

    private func session(for stub: URLProtocol.Type) -> Session {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [stub]
        return Session(configuration: configuration)
    }
}

private class RejectedFeedback: URLProtocol {
    var body: String { #"{"ok":false}"# }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class AcceptedFeedback: RejectedFeedback {
    override var body: String { #"{"ok":true,"feedbackId":42}"# }
}
