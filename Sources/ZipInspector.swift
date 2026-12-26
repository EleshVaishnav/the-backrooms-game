import Foundation

enum ZipInspector {
    /// Looks for a Backrooms zip or folder in common local locations.
    static func autoDetectSource() -> URL? {
        let fm = FileManager.default
        let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let candidates = [
            downloads?.appendingPathComponent("The_Backrooms_Game_Windows_64bit.zip"),
            downloads?.appendingPathComponent("The_Backrooms_Game_Windows_64bit"),
            AppPaths.extractedGameDir
        ].compactMap { $0 }

        for url in candidates where fm.fileExists(atPath: url.path) {
            if url.pathExtension.lowercased() == "zip" { return url }
            if findDataDirectory(inside: url) != nil { return url }
        }
        return nil
    }

    static func findDataDirectory(inside folder: URL) -> URL? {
        let fm = FileManager.default
        let direct = folder.appendingPathComponent("The Backrooms Game_Data")
        if fm.fileExists(atPath: direct.path) { return direct }
        if let items = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for item in items where item.lastPathComponent.hasSuffix("_Data") {
                return item
            }
            for item in items {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue {
                    if let nested = try? fm.contentsOfDirectory(at: item, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]),
                       let match = nested.first(where: { $0.lastPathComponent.hasSuffix("_Data") }) {
                        return match
                    }
                }
            }
        }
        return nil
    }

    static func inspect(url: URL) throws -> GameFilesReport {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw NSError(domain: "ZipInspector", code: 1, userInfo: [NSLocalizedDescriptionKey: "Selected path does not exist."])
        }
        if isDir.boolValue {
            return try inspectFolder(url: url)
        } else {
            return try inspectZip(url: url)
        }
    }

    private static func inspectZip(url: URL) throws -> GameFilesReport {
        let listOutput = try runCapture("/usr/bin/unzip", ["-l", url.path])
        let lines = listOutput.split(separator: "\n").map(String.init)

        var entries: [String] = []
        var totalBytes: Int64 = 0
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let first = trimmed.first, first.isNumber else { continue }
            let parts = trimmed.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: { $0.isWhitespace })
            guard parts.count == 4 else { continue }
            if parts[1] == "files" || parts[1] == "file" { continue }
            if let size = Int64(parts[0]) { totalBytes += size }
            entries.append(String(parts[3]))
        }

        let appInfoPath = entries.first { $0.hasSuffix("_Data/app.info") }
        let ggmPath = entries.first { $0.hasSuffix("_Data/globalgamemanagers") }
        let isMono = entries.contains { $0.hasSuffix("_Data/Managed/Assembly-CSharp.dll") }

        var studio = ""
        var game = ""
        if let appInfoPath, let text = try? runCapture("/usr/bin/unzip", ["-p", url.path, appInfoPath]) {
            let infoLines = text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }
            if infoLines.count >= 1 { studio = infoLines[0] }
            if infoLines.count >= 2 { game = infoLines[1] }
        }

        var unityVersion = ""
        if let ggmPath, let data = try? runCaptureData("/usr/bin/unzip", ["-p", url.path, ggmPath]) {
            unityVersion = extractUnityVersion(from: data)
        }

        let standardNames: Set<String> = [
            "UnityPlayer.dll", "mono-2.0-bdwgc.dll", "MonoPosixHelper.dll",
            "The Backrooms Game.exe", "UnityCrashHandler64.exe"
        ]
        let unexpectedPlugins = entries.filter { path in
            let lower = path.lowercased()
            guard lower.hasSuffix(".dll") || lower.hasSuffix(".exe") else { return false }
            if path.contains("/Managed/") { return false }
            let name = (path as NSString).lastPathComponent
            return !standardNames.contains(name)
        }

        return buildReport(
            sourceURL: url,
            isZip: true,
            studio: studio,
            game: game,
            unityVersion: unityVersion,
            isMono: isMono,
            fileCount: entries.count,
            bytes: totalBytes,
            unexpectedPlugins: unexpectedPlugins
        )
    }

    private static func inspectFolder(url: URL) throws -> GameFilesReport {
        let fm = FileManager.default
        guard let dataDir = findDataDirectory(inside: url) else {
            throw NSError(domain: "ZipInspector", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not find a Unity *_Data folder inside this directory."])
        }
        let appInfoURL = dataDir.appendingPathComponent("app.info")
        let ggmURL = dataDir.appendingPathComponent("globalgamemanagers")
        let assemblyURL = dataDir.appendingPathComponent("Managed/Assembly-CSharp.dll")

        var studio = ""
        var game = ""
        if let text = try? String(contentsOf: appInfoURL, encoding: .utf8) {
            let infoLines = text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespaces) }
            if infoLines.count >= 1 { studio = infoLines[0] }
            if infoLines.count >= 2 { game = infoLines[1] }
        }

        var unityVersion = ""
        if let data = try? Data(contentsOf: ggmURL) {
            unityVersion = extractUnityVersion(from: data)
        }

        let isMono = fm.fileExists(atPath: assemblyURL.path)

        var fileCount = 0
        var totalBytes: Int64 = 0
        var unexpectedPlugins: [String] = []
        let standardNames: Set<String> = [
            "UnityPlayer.dll", "mono-2.0-bdwgc.dll", "MonoPosixHelper.dll",
            "The Backrooms Game.exe", "UnityCrashHandler64.exe"
        ]
        if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let fileURL as URL in enumerator {
                guard let vals = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                      vals.isRegularFile == true else { continue }
                fileCount += 1
                totalBytes += Int64(vals.fileSize ?? 0)
                let ext = fileURL.pathExtension.lowercased()
                if (ext == "dll" || ext == "exe") && !fileURL.path.contains("/Managed/") {
                    let name = fileURL.lastPathComponent
                    if !standardNames.contains(name) {
                        unexpectedPlugins.append(name)
                    }
                }
            }
        }

        return buildReport(
            sourceURL: url,
            isZip: false,
            studio: studio,
            game: game,
            unityVersion: unityVersion,
            isMono: isMono,
            fileCount: fileCount,
            bytes: totalBytes,
            unexpectedPlugins: unexpectedPlugins
        )
    }

    private static func buildReport(
        sourceURL: URL,
        isZip: Bool,
        studio: String,
        game: String,
        unityVersion: String,
        isMono: Bool,
        fileCount: Int,
        bytes: Int64,
        unexpectedPlugins: [String]
    ) -> GameFilesReport {
        var checks: [GameFilesReport.CheckItem] = []
        checks.append(.init(
            status: !game.isEmpty ? .ok : .problem,
            title: "Unity Game Metadata",
            detail: !game.isEmpty ? "\(game) · \(studio)" : "Missing app.info inside *_Data/"
        ))
        checks.append(.init(
            status: !unityVersion.isEmpty ? .ok : .warning,
            title: "Engine Version",
            detail: !unityVersion.isEmpty ? "Unity \(unityVersion)" : "Could not detect Unity version"
        ))
        checks.append(.init(
            status: isMono ? .ok : .problem,
            title: "Scripting Backend",
            detail: isMono ? "Mono (Assembly-CSharp.dll — clean C# rip)" : "Not Mono — IL2CPP/unsupported"
        ))
        checks.append(.init(
            status: unexpectedPlugins.isEmpty ? .ok : .warning,
            title: "Third-Party Native Plugins",
            detail: unexpectedPlugins.isEmpty
                ? "None — only standard UnityPlayer & Mono runtime"
                : "Found \(unexpectedPlugins.count): \(unexpectedPlugins.prefix(3).joined(separator: ", "))"
        ))
        checks.append(.init(
            status: .ok,
            title: isZip ? "Archive Footprint" : "Extracted Footprint",
            detail: "\(fileCount) files · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
        ))

        return GameFilesReport(
            sourceURL: sourceURL,
            isZip: isZip,
            studioName: studio,
            gameName: game,
            unityVersion: unityVersion,
            isMono: isMono,
            fileCount: fileCount,
            uncompressedBytes: bytes,
            unexpectedPlugins: unexpectedPlugins,
            checks: checks
        )
    }

    private static func extractUnityVersion(from data: Data) -> String {
        let prefix = data.prefix(256)
        guard let str = String(data: prefix, encoding: .ascii) ?? String(data: prefix, encoding: .isoLatin1) else {
            return ""
        }
        let pattern = #"20\d{2}\.\d+\.\d+[a-z]\d+"#
        if let range = str.range(of: pattern, options: .regularExpression) {
            return String(str[range])
        }
        let altPattern = #"20\d{2}\.\d+\.\d+"#
        if let range = str.range(of: altPattern, options: .regularExpression) {
            return String(str[range])
        }
        return ""
    }

    private static func runCapture(_ executable: String, _ args: [String]) throws -> String {
        let data = try runCaptureData(executable, args)
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func runCaptureData(_ executable: String, _ args: [String]) throws -> Data {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0 else {
            throw NSError(domain: "ZipInspector", code: Int(proc.terminationStatus), userInfo: [
                NSLocalizedDescriptionKey: "\(URL(fileURLWithPath: executable).lastPathComponent) exited with code \(proc.terminationStatus). Check macOS Downloads folder permission if prompted."
            ])
        }
        return data
    }
}
