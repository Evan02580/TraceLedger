import Foundation
import XCTest

@testable import TraceLedger

private final class ServiceCheckStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        var status = 200
        let reply: String
        switch url.host {
        case "api.deepseek.com":
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(url.path, "/chat/completions")
            switch request.value(forHTTPHeaderField: "Authorization") {
            case "Bearer valid":
                reply = #"{"choices":[{"message":{"content":"2025/01/01 12:00|餐饮|12.00|午餐"}}]}"#
            case "Bearer wrong-amount":
                reply = #"{"choices":[{"message":{"content":"2025/01/01 12:00|餐饮|90.00|午餐"}}]}"#
            default:
                status = 401
                reply = #"{"error":"invalid-secret"}"#
            }
        case "restapi.amap.com":
            XCTAssertEqual(url.path, "/v5/place/around")
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(query?.first { $0.name == "location" }?.value, "116.397428,39.909230")
            switch query?.first(where: { $0.name == "key" })?.value {
            case "valid": reply = #"{"status":"1","pois":[]}"#
            case "missing-pois": reply = #"{"status":"1"}"#
            case "invalid-secret": reply = #"{"status":"0","infocode":"10001","info":"invalid-secret"}"#
            case "offline-secret":
                let error = URLError(
                    .notConnectedToInternet, userInfo: [NSLocalizedDescriptionKey: url.absoluteString])
                client?.urlProtocol(self, didFailWithError: error)
                return
            default: reply = #"{"status":"0","infocode":"unknown","pois":[]}"#
            }
        default:
            XCTFail("意外请求")
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class ServiceCheckTests: XCTestCase {
    private func client() -> ServiceClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ServiceCheckStub.self]
        return ServiceClient(session: URLSession(configuration: configuration))
    }

    func testBothServicesAcceptValidResponses() async throws {
        let api = client()
        try await api.test(.deepSeek, key: " valid\n")
        try await api.test(.amap, key: "valid")
    }

    func testLocalRecognitionAndHTTP200CannotMaskServiceFailures() async {
        let api = client()
        for (service, key, reason) in [
            (Secret.deepSeek, "invalid-secret", "密钥"),
            (.deepSeek, "wrong-amount", "金额"),
            (.deepSeek, "bad key", "空格"),
            (.amap, "invalid-secret", "密钥"),
            (.amap, "missing-pois", "查询失败"),
            (.amap, "unrecognized", "查询失败"),
            (.amap, "offline-secret", "网络"),
        ] {
            do {
                try await api.test(service, key: key)
                XCTFail("意外通过服务测试")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(reason))
                XCTAssertFalse(error.localizedDescription.contains(key))
                XCTAssertFalse(error.localizedDescription.contains("本机识别"))
            }
        }
    }
}
