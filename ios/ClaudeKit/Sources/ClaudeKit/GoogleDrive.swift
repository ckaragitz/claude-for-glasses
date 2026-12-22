import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct GoogleDriveError: Error, Equatable, CustomStringConvertible, LocalizedError {
  public let description: String
  public init(_ d: String) { description = d }
  public var errorDescription: String? { description }
}

/// Puts finished files in the wearer's own Google Drive, straight from the phone. It uses the
/// wearer's own Google client ID and the `drive.file` permission, which only reaches files this app made.
public struct GoogleDrive: Sendable {
  public struct Saved: Sendable, Equatable { public let id: String; public let link: URL? }

  public static let scope = "https://www.googleapis.com/auth/drive.file"
  public let clientId: String
  private let tokenURL: URL
  private let revokeURL: URL
  private let uploadURL: URL

  /// Nil unless it looks like a Google client ID.
  public init?(clientId raw: String, tokenURL: URL = URL(string: "https://oauth2.googleapis.com/token")!,
               revokeURL: URL = URL(string: "https://oauth2.googleapis.com/revoke")!,
               uploadURL: URL = URL(string: "https://www.googleapis.com/upload/drive/v3/files")!) {
    let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let suffix = ".apps.googleusercontent.com"
    guard id.hasSuffix(suffix), id.count > suffix.count,
          id.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-.".unicodeScalars.contains($0)) }) else { return nil }
    clientId = id
    self.tokenURL = tokenURL
    self.revokeURL = revokeURL
    self.uploadURL = uploadURL
  }

  /// Google sends the wearer back to the app through this scheme.
  public var scheme: String { "com.googleusercontent.apps." + clientId.dropLast(".apps.googleusercontent.com".count) }
  private var redirect: String { scheme + ":/oauth2redirect" }

  // MARK: Signing in (OAuth with PKCE, so there's no client secret to keep)

  /// `challenge` is the base64url SHA-256 of the verifier later given to `finish`.
  public func signInURL(state: String, challenge: String) -> URL {
    var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    c.queryItems = [
      URLQueryItem(name: "client_id", value: clientId), URLQueryItem(name: "redirect_uri", value: redirect),
      URLQueryItem(name: "response_type", value: "code"), URLQueryItem(name: "scope", value: Self.scope),
      URLQueryItem(name: "state", value: state), URLQueryItem(name: "code_challenge", value: challenge),
      URLQueryItem(name: "code_challenge_method", value: "S256"),
    ]
    return c.url!
  }

  /// Trades Google's reply for a refresh token to keep in the Keychain.
  public func finish(_ callback: URL, state: String, verifier: String) async throws -> String {
    let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func item(_ n: String) -> String? { items.first { $0.name == n }?.value }
    guard item("state") == state else { throw GoogleDriveError("That sign-in didn't match. Try again.") }
    guard let code = item("code") else { throw GoogleDriveError("Google Drive wasn't connected.") }
    let r = try await token(["grant_type": "authorization_code", "code": code, "code_verifier": verifier, "redirect_uri": redirect])
    guard r["scope"]?.string?.contains(Self.scope) == true, let refresh = r["refresh_token"]?.string else {
      throw GoogleDriveError("Google didn't give permission to save files. Try again and allow it.")
    }
    return refresh
  }

  /// Takes the permission back on Google's side. False if Google couldn't be asked.
  @discardableResult public func revoke(_ refreshToken: String) async -> Bool {
    guard let (_, http) = try? await perform(form(revokeURL, ["token": refreshToken])) else { return false }
    // 400 means it was no longer good for anything.
    return http.statusCode == 200 || http.statusCode == 400
  }

  // MARK: Saving

  /// Uploads a file, as a new version of `replacing` when it's a change to something already saved.
  public func save(_ data: Data, name: String, type: String, replacing: String? = nil, refreshToken: String) async throws -> Saved {
    let access = try await token(["grant_type": "refresh_token", "refresh_token": refreshToken])["access_token"]?.string ?? ""
    func start(_ id: String?) async throws -> (Data, HTTPURLResponse) {
      var c = URLComponents(url: id.map { uploadURL.appendingPathComponent($0) } ?? uploadURL, resolvingAgainstBaseURL: false)!
      c.queryItems = [URLQueryItem(name: "uploadType", value: "resumable"), URLQueryItem(name: "fields", value: "id,webViewLink")]
      var req = URLRequest(url: c.url!)
      req.httpMethod = id == nil ? "POST" : "PATCH"
      req.setValue("Bearer \(access)", forHTTPHeaderField: "authorization")
      req.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "content-type")
      req.setValue(type, forHTTPHeaderField: "x-upload-content-type")
      req.httpBody = try JSON.object(["name": .string(name)]).encoded()
      return try await perform(req)
    }
    var (body, http) = try await start(replacing)
    // They deleted the earlier one: save this as a new file.
    if replacing != nil, http.statusCode == 404 { (body, http) = try await start(nil) }
    guard http.statusCode == 200, let to = http.value(forHTTPHeaderField: "location").flatMap(URL.init(string:)) else { throw problem(body, http) }
    var put = URLRequest(url: to)
    put.httpMethod = "PUT"
    put.timeoutInterval = 300
    put.setValue(type, forHTTPHeaderField: "content-type")
    put.httpBody = data
    let (done, reply) = try await perform(put)
    guard (200..<300).contains(reply.statusCode), let json = try? JSON.parse(done), let id = json["id"]?.string else { throw problem(done, reply) }
    return Saved(id: id, link: json["webViewLink"]?.string.flatMap(URL.init(string:)))
  }

  // MARK: Plumbing

  private func token(_ fields: [String: String]) async throws -> JSON {
    let (data, http) = try await perform(form(tokenURL, fields.merging(["client_id": clientId]) { a, _ in a }))
    let json = (try? JSON.parse(data)) ?? .null
    guard http.statusCode == 200 else {
      throw GoogleDriveError(json["error"]?.string == "invalid_grant" ? "Google signed you out. Connect Drive again in Settings."
        : "Google didn't accept the sign-in. Check the client ID in Settings.")
    }
    return json
  }

  private func problem(_ data: Data, _ http: HTTPURLResponse) -> GoogleDriveError {
    let said = (try? JSON.parse(data))?["error"]?["message"]?.string
    return GoogleDriveError(said.map { "Google Drive said: \($0)" } ?? "Google Drive returned an error (\(http.statusCode)).")
  }

  private func form(_ url: URL, _ fields: [String: String]) -> URLRequest {
    var ok = CharacterSet(charactersIn: "-._~")
    ok.insert(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    var req = URLRequest(url: url)
    req.httpMethod = "POST"
    req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "content-type")
    req.httpBody = Data(fields.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: ok) ?? "")" }.joined(separator: "&").utf8)
    return req
  }

  private func perform(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
    try await withCheckedThrowingContinuation { cont in
      quietSession.dataTask(with: req) { data, response, _ in
        guard let http = response as? HTTPURLResponse else { cont.resume(throwing: GoogleDriveError("Can't reach Google Drive.")); return }
        cont.resume(returning: (data ?? Data(), http))
      }.resume()
    }
  }
}
