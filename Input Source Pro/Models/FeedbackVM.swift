import Alamofire
import SwiftUI

@MainActor
final class FeedbackVM: ObservableObject {
    enum Status {
        case hided, editing, sending, sent
    }

    private struct FeedbackResponse: Decodable {
        let ok: Bool
    }

    var isSent: Bool { status == .sent }

    var isSending: Bool { status == .sending }

    var isPresented: Bool { status != .hided }

    @Published private(set) var status = Status.hided

    @Published private(set) var lastError: String?

    @Published var message = ""

    @Published var email = ""

    func show() {
        if status == .hided {
            lastError = nil
            status = .editing
        }
    }

    func hide() {
        if status != .sending {
            status = .hided
        }
    }

    func sendFeedback(using session: Session = .default) async {
        lastError = nil
        withAnimation {
            status = .sending
        }

        let response = await session
            .request(
                "https://inputsource.pro/api/feedback",
                method: .post,
                parameters: [
                    "message": message,
                    "email": email,
                    "version": "\(Bundle.main.shortVersion) \(Bundle.main.buildVersion)",
                    "osVersion": ProcessInfo.processInfo.operatingSystemVersionString,
                ],
                encoder: .json
            )
            .validate(statusCode: 200 ..< 300)
            .serializingDecodable(FeedbackResponse.self)
            .response

        if response.value?.ok == true {
            message = ""
            email = ""

            withAnimation {
                status = .sent
            }
        } else {
            lastError = response.error?.localizedDescription ?? "FeedbackFailureTips".i18n()

            withAnimation {
                status = .editing
            }
        }
    }
}
