import Foundation

public enum BiliAPIError: Error, LocalizedError, Sendable, Equatable {
    case invalidURL
    case httpStatus(Int)
    case apiError(code: Int, message: String)
    case decodingFailed(String)
    case keychainError(Int32)
    case unauthenticated

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "无效的请求地址"
        case let .httpStatus(code):
            return "网络请求失败（HTTP \(code)）"
        case let .apiError(code, message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == String(code) {
                return "接口错误（code: \(code)）"
            }
            return "\(trimmed)（code: \(code)）"
        case let .decodingFailed(reason):
            return "响应数据解析失败：\(reason)"
        case let .keychainError(status):
            return "系统钥匙串访问失败（OSStatus: \(status)）"
        case .unauthenticated:
            return "请先登录账号"
        }
    }
}
