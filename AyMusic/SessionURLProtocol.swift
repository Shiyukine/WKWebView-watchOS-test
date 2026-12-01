import Foundation

/// Loads the web view's requests with `URLSession`.
///
/// On a real watch, `UIWebView`'s own networking fails with "The Internet
/// connection appears to be offline" while `URLSession` works, which leaves a
/// white page. The simulator does not have this restriction.
///
/// Only what goes through the URL loading system is covered. WebSockets and
/// the media player do their own networking.
final class SessionURLProtocol: URLProtocol, URLSessionDataDelegate {
    private static let handledKey = "SessionURLProtocolHandled"
    private static let session = URLSession(configuration: .default)

    private var dataTask: URLSessionDataTask?
    /// The rest of a redirect response is not for the web view.
    private var redirected = false
    /// `client` must be called back on the thread that started the load.
    private var clientRunLoop: CFRunLoop?

    static func install() {
        URLProtocol.registerClass(SessionURLProtocol.self)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let scheme = request.url?.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { return false }
        return property(forKey: handledKey, in: request) == nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        clientRunLoop = CFRunLoopGetCurrent()
        let marked = (request as NSURLRequest).mutableCopy() as! NSMutableURLRequest
        Self.setProperty(true, forKey: Self.handledKey, in: marked)
        if marked.httpBody == nil, let stream = marked.httpBodyStream {
            marked.httpBody = Self.read(stream)
        }
        let task = Self.session.dataTask(with: marked as URLRequest)
        task.delegate = self
        dataTask = task
        task.resume()
    }

    override func stopLoading() {
        dataTask?.cancel()
        dataTask = nil
        clientRunLoop = nil
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if !redirected {
            onClientThread { $0.client?.urlProtocol($0, didReceive: response, cacheStoragePolicy: .notAllowed) }
        }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if !redirected {
            onClientThread { $0.client?.urlProtocol($0, didLoad: data) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Hand the redirect to the web view, which then asks for the new address.
        let unmarked = (request as NSURLRequest).mutableCopy() as! NSMutableURLRequest
        Self.removeProperty(forKey: Self.handledKey, in: unmarked)
        onClientThread {
            $0.client?.urlProtocol($0, wasRedirectedTo: unmarked as URLRequest, redirectResponse: response)
        }
        redirected = true
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // Cancelled means the web view stopped the load.
        if redirected || (error as? URLError)?.code == .cancelled { return }
        onClientThread {
            if let error {
                $0.client?.urlProtocol($0, didFailWithError: error)
            } else {
                $0.client?.urlProtocolDidFinishLoading($0)
            }
        }
    }

    private func onClientThread(_ work: @escaping (SessionURLProtocol) -> Void) {
        guard let runLoop = clientRunLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) { [self] in
            // Nothing may be reported after `stopLoading`.
            if clientRunLoop != nil { work(self) }
        }
        CFRunLoopWakeUp(runLoop)
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(buffer, count: count)
        }
        return data
    }
}
