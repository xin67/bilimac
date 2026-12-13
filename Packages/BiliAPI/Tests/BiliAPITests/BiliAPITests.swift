import Testing
import BiliAPI

private func requireSendable<T: Sendable>(_ value: T) -> T {
    value
}

@Test("BiliAPIError conforms to Sendable and Equatable")
func biliAPIErrorSendableAndEquatable() async {
    let invalidURL = requireSendable(BiliAPIError.invalidURL)
    let httpStatus = requireSendable(BiliAPIError.httpStatus(404))
    let apiError = requireSendable(BiliAPIError.apiError(code: -400, message: "Bad Request"))
    let decodingFailed = requireSendable(BiliAPIError.decodingFailed("Missing key"))

    let transferred = await Task.detached {
        apiError
    }.value

    #expect(invalidURL == .invalidURL)
    #expect(httpStatus == .httpStatus(404))
    #expect(httpStatus != .httpStatus(500))
    #expect(transferred == .apiError(code: -400, message: "Bad Request"))
    #expect(transferred != .apiError(code: -403, message: "Bad Request"))
    #expect(decodingFailed == .decodingFailed("Missing key"))
    #expect(invalidURL != decodingFailed)
}
