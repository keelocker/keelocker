import Darwin
import Foundation
import KeeLockerBrowserProtocol

// stdout is exclusively the native-messaging channel. Never print requests/errors.
do {
    guard let data = try BrowserTransport.readFrame(STDIN_FILENO) else { exit(0) }
    var request = try JSONDecoder().decode(BrowserRequest.self, from: data)
    guard request.isValid else { throw BrowserTransportError.invalidFrame }
    let caller = CommandLine.arguments.dropFirst()
    if caller.contains(BrowserTransport.firefoxID) {
        request.browser = "Firefox"
    } else if caller.contains(where: { $0.hasPrefix("chrome-extension://") }) {
        request.browser = "Chrome"
    } else {
        throw BrowserTransportError.invalidFrame
    }
    let response: BrowserResponse
    do {
        response = try BrowserTransport.exchange(request)
    } catch {
        response = BrowserResponse(id: request.id, result: .unavailable)
    }
    try BrowserTransport.writeFrame(JSONEncoder().encode(response), to: STDOUT_FILENO)
} catch {
    exit(1)
}
