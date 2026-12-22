import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// How the app reaches Claude: straight from the phone to Anthropic, with the
/// wearer's own API key. No server of ours, and nothing goes to Meta.
public struct ClaudeConfig: Sendable, Equatable {
  public var apiKey: String
  public var baseURL: URL
  public var model: String
  /// Chat effort. Opus 5.5 always thinks; `low` keeps spoken answers quick.
  public var chatEffort: String
  /// Let chat search the web for current info (queries go via Anthropic's search tool).
  public var webSearch: Bool
  public var apiVersion: String

  public init(
    apiKey: String,
    baseURL: URL = URL(string: "https://api.anthropic.com")!,
    model: String = "claude-opus-5-5",
    chatEffort: String = "low",
    webSearch: Bool = true,
    apiVersion: String = "2026-10-21"
  ) {
    self.apiKey = apiKey
    self.baseURL = baseURL
    self.model = model
    self.chatEffort = chatEffort
    self.webSearch = webSearch
    self.apiVersion = apiVersion
  }
}

public struct ClaudeAPIError: Error, Sendable, Equatable, CustomStringConvertible {
  public let status: Int
  public let type: String?
  public let message: String

  /// Rate limits, overload and server errors are worth retrying.
  public var retryable: Bool { status == 429 || status == 529 || status >= 500 || status == 0 }

  public var description: String {
    switch status {
    case 401: return "Claude rejected the API key. Check it in Settings."
    case 403: return "This API key can't use that feature."
    case 429: return "Claude is rate limited right now. Try again in a moment."
    case 529: return "Claude is busy right now. Try again in a moment."
    case 0: return "Can't reach Claude. Check the phone's connection."
    default: return message.isEmpty ? "Claude returned an error (\(status))." : message
    }
  }

  static func from(status: Int, body: Data) -> ClaudeAPIError {
    let json = try? JSON.parse(body)
    return ClaudeAPIError(
      status: status,
      type: json?["error"]?["type"]?.string,
      message: json?["error"]?["message"]?.string ?? String(decoding: body.prefix(300), as: UTF8.self)
    )
  }
}

/// A small HTTP client for the Claude API: JSON requests and SSE streams.
/// Streaming uses a data delegate so the same code runs on iOS and Linux.
public struct ClaudeHTTP: Sendable {
  public let config: ClaudeConfig

  public init(config: ClaudeConfig) {
    self.config = config
  }

  func request(_ method: String, _ path: String, body: JSON? = nil, betas: [String] = [], query: [URLQueryItem] = [])
    throws -> URLRequest
  {
    var components = URLComponents(url: config.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
    if !query.isEmpty { components.queryItems = query }
    var req = URLRequest(url: components.url!)
    req.httpMethod = method
    req.timeoutInterval = 600
    req.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
    req.setValue(config.apiVersion, forHTTPHeaderField: "anthropic-version")
    if !betas.isEmpty { req.setValue(betas.joined(separator: ","), forHTTPHeaderField: "anthropic-beta") }
    if let body {
      req.setValue("application/json", forHTTPHeaderField: "content-type")
      req.httpBody = try body.encoded()
    }
    return req
  }

  /// Send a request and decode the JSON reply.
  @discardableResult
  public func send(_ method: String, _ path: String, body: JSON? = nil, betas: [String] = [], query: [URLQueryItem] = []) async throws -> JSON {
    let req = try request(method, path, body: body, betas: betas, query: query)
    let (data, status) = try await perform(req)
    guard (200..<300).contains(status) else { throw ClaudeAPIError.from(status: status, body: data) }
    return data.isEmpty ? .null : try JSON.parse(data)
  }

  /// Upload files as multipart form data.
  func upload(_ path: String, files: [(path: String, data: Data)]) async throws -> JSON {
    var req = try request("POST", path)
    let boundary = "glasses-\(UUID().uuidString)"
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "content-type")
    var body = Data()
    for f in files {
      body.append(Data("--\(boundary)\r\ncontent-disposition: form-data; name=\"files[]\"; filename=\"\(f.path)\"\r\ncontent-type: application/octet-stream\r\n\r\n".utf8))
      body.append(f.data)
      body.append(Data("\r\n".utf8))
    }
    body.append(Data("--\(boundary)--\r\n".utf8))
    req.httpBody = body
    let (data, status) = try await perform(req)
    guard (200..<300).contains(status) else { throw ClaudeAPIError.from(status: status, body: data) }
    return try JSON.parse(data)
  }

  /// Download a file's bytes.
  public func data(_ path: String) async throws -> Data {
    let (data, status) = try await perform(try request("GET", path))
    guard (200..<300).contains(status) else { throw ClaudeAPIError.from(status: status, body: data) }
    return data
  }

  private func perform(_ req: URLRequest) async throws -> (Data, Int) {
    try await withCheckedThrowingContinuation { cont in
      let task = URLSession.shared.dataTask(with: req) { data, response, error in
        if let error {
          cont.resume(throwing: ClaudeAPIError(status: 0, type: nil, message: error.localizedDescription))
          return
        }
        cont.resume(returning: (data ?? Data(), (response as? HTTPURLResponse)?.statusCode ?? 0))
      }
      task.resume()
    }
  }

  /// Open a Server-Sent Events stream and yield each `data:` payload as JSON.
  public func events(_ method: String, _ path: String, body: JSON? = nil, betas: [String] = [], query: [URLQueryItem] = [])
    throws -> AsyncThrowingStream<JSON, Error>
  {
    var req = try request(method, path, body: body, betas: betas, query: query)
    req.setValue("text/event-stream", forHTTPHeaderField: "accept")
    let request = req
    return AsyncThrowingStream { continuation in
      let delegate = SSEDelegate(continuation: continuation)
      let queue = OperationQueue()
      queue.maxConcurrentOperationCount = 1
      let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: queue)
      let task = session.dataTask(with: request)
      continuation.onTermination = { _ in
        task.cancel()
        session.invalidateAndCancel()
      }
      task.resume()
    }
  }
}

/// Splits a streamed response into lines and yields SSE `data:` payloads.
/// Callbacks are serialized on a one-at-a-time delegate queue.
final class SSEDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let continuation: AsyncThrowingStream<JSON, Error>.Continuation
  private var buffer = Data()
  private var status = 0
  private var errorBody = Data()

  init(continuation: AsyncThrowingStream<JSON, Error>.Continuation) {
    self.continuation = continuation
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    status = (response as? HTTPURLResponse)?.statusCode ?? 0
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    guard status == 200 else {
      errorBody.append(data)
      return
    }
    buffer.append(data)
    while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
      let line = buffer[buffer.startIndex..<newline]
      buffer.removeSubrange(buffer.startIndex...newline)
      handle(line: String(decoding: line, as: UTF8.self))
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    defer { session.finishTasksAndInvalidate() }
    if let error {
      let cancelled = (error as? URLError)?.code == .cancelled
      continuation.finish(
        throwing: cancelled ? CancellationError() : ClaudeAPIError(status: 0, type: nil, message: error.localizedDescription))
      return
    }
    guard status == 200 else {
      continuation.finish(throwing: ClaudeAPIError.from(status: status, body: errorBody))
      return
    }
    if !buffer.isEmpty { handle(line: String(decoding: buffer, as: UTF8.self)) }
    continuation.finish()
  }

  private func handle(line: String) {
    let line = line.hasSuffix("\r") ? String(line.dropLast()) : line
    guard line.hasPrefix("data:") else { return }
    let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
    guard !payload.isEmpty, payload != "[DONE]", let json = try? JSON.parse(payload) else { return }
    if json["type"]?.string == "error" {
      let err = json["error"]
      continuation.finish(
        throwing: ClaudeAPIError(
          status: err?["type"]?.string == "overloaded_error" ? 529 : 500,
          type: err?["type"]?.string,
          message: err?["message"]?.string ?? "Stream error"))
      return
    }
    continuation.yield(json)
  }
}
