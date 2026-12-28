import Foundation

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

/// A voice Claude can have at ElevenLabs.
public struct SpeakingVoice: Sendable, Equatable, Identifiable {
  public let id: String
  public let name: String
  public let about: String

  /// British ones that stay. ElevenLabs retires its older defaults (George, Alice, Daniel and Lily) on December 31, 2026, and these take their place.
  public static let british = [
    SpeakingVoice(id: "6WwXjDDEMyNmFG95zycZ", name: "Eldrin", about: "Crisp and deep"),
    SpeakingVoice(id: "BFd5oBc2DDna33pSi4Gf", name: "Alicia", about: "Polished, like a news anchor"),
    SpeakingVoice(id: "fnYMz3F5gMEDGMWcH1ex", name: "Finley", about: "Older and measured"),
    SpeakingVoice(id: "22N9cF8z0o7y23njdyaY", name: "Florence", about: "Warm, like a storyteller"),
  ]
}

/// What went wrong at ElevenLabs, in words the wearer can do something with.
public struct SpeechError: Error, Sendable, Equatable, CustomStringConvertible {
  public let status: Int
  /// ElevenLabs' own name for it, like "voice_not_found".
  public let code: String
  public let message: String

  /// The key itself is wrong, not what it's allowed to do.
  public var badKey: Bool { ["invalid_api_key", "missing_api_key"].contains(code) || status == 401 && !notAllowed && !outOfCredits }
  private var outOfCredits: Bool { ["insufficient_credits", "quota_exceeded"].contains(code) || status == 402 && code != "paid_plan_required" }
  private var notAllowed: Bool { ["insufficient_permissions", "missing_permissions"].contains(code) }

  public var description: String {
    if notAllowed { return "That key isn't allowed to do text to speech. Turn that on for it at elevenlabs.io, under API keys." }
    if outOfCredits { return "You're out of ElevenLabs credits, or this key reached its limit." }
    if badKey { return "ElevenLabs didn't accept that key. Copy the whole thing and try again." }
    if ["subscription_required", "feature_not_available", "model_access_denied", "paid_plan_required"].contains(code) || message.lowercased().contains("free users") {
      return "This voice needs a paid ElevenLabs plan."
    }
    if ["voice_not_found", "voice_access_denied"].contains(code) { return "Your ElevenLabs account can't use this voice yet. Add it to My Voices at elevenlabs.io, or pick another one." }
    switch status {
    case 0: return "Can't reach ElevenLabs. Check the phone's connection."
    case 429, 500...: return "ElevenLabs is busy right now. Try again in a moment."
    default: return message.isEmpty ? "ElevenLabs returned an error (\(status))." : "ElevenLabs says: \(message)"
    }
  }

  static func from(status: Int, body: Data) -> SpeechError {
    let detail = (try? JSON.parse(body))?["detail"]
    return SpeechError(status: status, code: detail?["code"]?.string ?? detail?["status"]?.string ?? "",
                       message: detail?["message"]?.string ?? detail?.string ?? "")
  }
}

/// Turns text into Claude's voice, straight from the phone to ElevenLabs with the wearer's own key.
public struct ElevenLabs: Sendable {
  /// Plain samples, one channel.
  public static let rate = 24_000.0
  let key: String
  let baseURL: URL

  public init(key: String, baseURL: URL = URL(string: "https://api.elevenlabs.io")!) {
    self.key = key
    self.baseURL = baseURL
  }

  /// The sound of `text`, as it's made. The first of it comes long before the last.
  public func speak(_ text: String, voice: String) -> AsyncThrowingStream<[Float], Error> {
    let first = request(text, voice: voice)
    return AsyncThrowingStream { out in
      let work = Task {
        var heard = false
        for last in [false, true] {
          do {
            for try await sound in SoundStreams.shared.start(first) {
              heard = true
              out.yield(sound)
            }
            return out.finish()
          } catch {
            // A connection that sat unused may be gone, and iOS only finds out by using it. A new one works right away.
            guard !last, !heard, !Task.isCancelled, (error as? SpeechError)?.status == 0 else { return out.finish(throwing: error) }
          }
        }
      }
      out.onTermination = { _ in work.cancel() }
    }
  }

  func request(_ text: String, voice: String) -> URLRequest {
    var c = URLComponents(url: baseURL.appendingPathComponent("v1/text-to-speech/\(voice)/stream"), resolvingAgainstBaseURL: false)!
    c.queryItems = [URLQueryItem(name: "output_format", value: "pcm_24000")]
    var r = URLRequest(url: c.url!)
    r.httpMethod = "POST"
    r.timeoutInterval = 10
    r.setValue(key, forHTTPHeaderField: "xi-api-key")
    r.setValue("application/json", forHTTPHeaderField: "content-type")
    r.httpBody = try? JSON.object(["text": .string(text), "model_id": "eleven_v4_turbo"]).encoded()
    return r
  }

  /// Opens the connection while they're still talking, so the voice doesn't wait for it. Sends nothing, not even the key.
  public func getReady() {
    var r = URLRequest(url: baseURL)
    r.httpMethod = "HEAD"
    r.timeoutInterval = 5
    SoundStreams.shared.touch(r)
  }
}

/// Whole samples from however the bytes were cut up on the way.
struct SampleReader {
  private var odd: UInt8?

  mutating func take(_ data: Data) -> [Float] {
    var bytes = [UInt8](data)
    if let odd { bytes.insert(odd, at: 0) }
    odd = bytes.count % 2 == 1 ? bytes.removeLast() : nil
    return stride(from: 0, to: bytes.count, by: 2).map { Float(Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8)) / 32768 }
  }
}

/// One session for every sentence, so they share a connection. It hands each reply to whoever asked for it.
private final class SoundStreams: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  static let shared = SoundStreams()

  private struct Reply {
    let out: AsyncThrowingStream<[Float], Error>.Continuation
    var status = 0
    var reader = SampleReader()
    var problem = Data()
  }
  private let lock = NSLock()
  private var replies: [Int: Reply] = [:]
  private var session: URLSession!

  override init() {
    super.init()
    let c = URLSessionConfiguration.ephemeral
    c.urlCache = nil
    c.httpCookieStorage = nil
    session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
  }

  func start(_ request: URLRequest) -> AsyncThrowingStream<[Float], Error> {
    AsyncThrowingStream { out in
      let task = session.dataTask(with: request)
      lock.withLock { replies[task.taskIdentifier] = Reply(out: out) }
      out.onTermination = { _ in task.cancel() }
      task.resume()
    }
  }

  /// For the connection, not the reply.
  func touch(_ request: URLRequest) { session.dataTask(with: request).resume() }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
    lock.withLock { replies[dataTask.taskIdentifier]?.status = (response as? HTTPURLResponse)?.statusCode ?? 0 }
    completionHandler(.allow)
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    let sound: (AsyncThrowingStream<[Float], Error>.Continuation, [Float])? = lock.withLock {
      guard var r = replies[dataTask.taskIdentifier] else { return nil }
      defer { replies[dataTask.taskIdentifier] = r }
      guard r.status == 200 else { r.problem.append(data); return nil }
      return (r.out, r.reader.take(data))
    }
    if let sound, !sound.1.isEmpty { sound.0.yield(sound.1) }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard let r = lock.withLock({ replies.removeValue(forKey: task.taskIdentifier) }) else { return }
    if let error {
      r.out.finish(throwing: (error as? URLError)?.code == .cancelled ? CancellationError() : SpeechError(status: 0, code: "", message: error.localizedDescription))
    } else {
      r.out.finish(throwing: r.status == 200 ? nil : SpeechError.from(status: r.status, body: r.problem))
    }
  }
}
