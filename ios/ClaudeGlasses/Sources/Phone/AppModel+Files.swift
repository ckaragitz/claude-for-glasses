import ClaudeKit
import Foundation

// Files an agent finished: always kept on this iPhone (Files → On My iPhone → Claude), and put in the
// wearer's own Google Drive when they've connected it.

struct RunFile: Identifiable, Equatable {
  var name: String
  var url: URL
  var driveId: String?
  var driveLink: URL?
  var id: String { name }
}

extension AppModel {
  /// Nil until Google Drive is connected in Settings.
  var drive: GoogleDrive? { driveConnected ? GoogleDrive(clientId: settings.googleClientId) : nil }

  func connectedDrive(clientId: String, refreshToken: String) {
    settings.googleClientId = clientId
    driveConnected = KeyStore.save(refreshToken, .google)
  }

  /// False when Google couldn't be told, so its side still lists this app.
  @discardableResult
  func disconnectDrive() async -> Bool {
    var told = true
    if let drive, let token = KeyStore.load(.google) { told = await drive.revoke(token) }
    KeyStore.delete(.google)
    driveConnected = false
    return told
  }

  /// Puts a file in Drive that didn't make it the first time.
  func saveToDrive(_ file: RunFile, from model: RunModel) {
    guard let drive, let token = KeyStore.load(.google), let data = try? Data(contentsOf: file.url) else { return }
    finishing { [self] in
      do {
        let s = try await drive.save(data, name: file.name, type: Self.type(of: file.name), replacing: file.driveId, refreshToken: token)
        if let i = model.files.firstIndex(where: { $0.name == file.name }) { model.files[i].driveId = s.id; model.files[i].driveLink = s.link }
        model.feed.apply(.note("In your Google Drive: \(file.name)"))
        await record(model)
      } catch { model.feed.apply(.note("Not in Drive yet. \(error.localizedDescription)")) }
    }
  }

  /// Fetches what an agent made. Files with a name this run used before are new versions of it.
  func save(_ files: [MadeFile], from model: RunModel) {
    let before = model.saving
    let mine = epoch
    model.saving = Task { @MainActor in
      await before?.value
      for f in files {
        do {
          let data = try await fetch(f, from: model)
          guard epoch == mine else { return }
          let name = Self.safeName(f.name)
          let old = model.files.first { $0.name == name }
          var saved = RunFile(name: name, url: try Self.keep(data, name: name, at: old?.url), driveId: old?.driveId, driveLink: old?.driveLink)
          var note = "On your iPhone: \(name)"
          if let drive, let token = KeyStore.load(.google) {
            do {
              let s = try await drive.save(data, name: name, type: Self.type(of: name), replacing: old?.driveId, refreshToken: token)
              saved.driveId = s.id
              saved.driveLink = s.link
              note = "In your Google Drive: \(name)"
            } catch { note = "On your iPhone, not in Drive. \(error.localizedDescription)" }
          }
          model.files.removeAll { $0.name == name }
          model.files.append(saved)
          model.fileIds.append(f.id)
          model.missing.removeAll { $0.id == f.id }
          await record(model)
          model.feed.apply(.note(note))
        } catch {
          if !model.missing.contains(where: { $0.id == f.id }) { model.missing.append(f) }
          model.feed.apply(.note("Couldn't get \(f.name) yet. It's safe with the agent, and you can fetch it from the app."))
        }
        scheduleRender()
      }
    }
  }

  private func fetch(_ f: MadeFile, from model: RunModel) async throws -> Data {
    for wait in [2.0, 6] {
      if let data = try? await model.run.download(f) { return data }
      try? await Task.sleep(for: .seconds(wait))
    }
    return try await model.run.download(f)
  }

  /// The name came from an agent, so it never gets to pick a folder.
  static func safeName(_ raw: String) -> String {
    let last = raw.split(whereSeparator: { "/\\:".contains($0) }).last.map(String.init) ?? ""
    let clean = String(last.drop { $0 == "." || $0 == " " }.prefix(120))
    return clean.isEmpty ? "File" : clean
  }

  /// Where finished files live. iOS can move this folder between updates.
  static func folder() throws -> URL { try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true) }

  private static func keep(_ data: Data, name: String, at old: URL?) throws -> URL {
    let fm = FileManager.default
    let dir = try folder()
    var url = old ?? dir.appendingPathComponent(name)
    if old == nil {
      let ext = url.pathExtension, base = url.deletingPathExtension().lastPathComponent
      var n = 2
      while fm.fileExists(atPath: url.path) {
        url = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
        n += 1
      }
    }
    #if os(iOS)
    try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    #else
    try data.write(to: url, options: .atomic)
    #endif
    var v = URLResourceValues()
    v.isExcludedFromBackup = true
    try? url.setResourceValues(v)
    return url
  }

  private static func type(of name: String) -> String {
    switch (name as NSString).pathExtension.lowercased() {
    case "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation"
    case "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    case "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    case "pdf": "application/pdf"
    case "png": "image/png"
    case "jpg", "jpeg": "image/jpeg"
    case "md", "txt": "text/plain"
    case "csv": "text/csv"
    default: "application/octet-stream"
    }
  }
}
