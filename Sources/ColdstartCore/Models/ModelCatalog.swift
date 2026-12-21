import Foundation

public enum ModelQuant: String, CaseIterable, Codable, Identifiable, Sendable {
    case udQ2KXL = "UD-Q2_K_XL"
    case udQ3KXL = "UD-Q3_K_XL"
    case udQ4KXL = "UD-Q4_K_XL"
    case udQ6KXL = "UD-Q6_K_XL"

    public var id: String { rawValue }

    public var filename: String {
        "Muse-Glimmer-1.5-30B-\(rawValue).gguf"
    }

    public var downloadURL: URL {
        URL(string: "https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/resolve/main/\(filename)")!
    }

    public var approxBytes: UInt64 {
        switch self {
        case .udQ2KXL: return 12_440_000_000
        case .udQ3KXL: return 14_120_000_000
        case .udQ4KXL: return 15_686_273_120
        case .udQ6KXL: return 24_200_000_000
        }
    }

    public var approxGiB: Double {
        Double(approxBytes) / (1024.0 * 1024.0 * 1024.0)
    }

    public var summary: String {
        switch self {
        case .udQ2KXL: return "Ultra-compact 2-bit (~11.6 GiB) — emergency fit for 16 GB Macs"
        case .udQ3KXL: return "Compact 3-bit (~13.2 GiB) — extra multitasking headroom on 24 GB"
        case .udQ4KXL: return "QAT-aligned 4-bit (~14.6 GiB) — matches Meta's native INT4 quality"
        case .udQ6KXL: return "High-precision 6-bit (~22.5 GiB) — for 48 GB+ Pro/Max Macs"
        }
    }
}

/// Represents any installed or configured GGUF model (default Muse Glimmer 1.5 or any Hugging Face / local GGUF).
public struct ModelEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public var displayName: String
    public var alias: String
    public var filename: String
    public var repoID: String?
    public var downloadURL: String?
    public var localPath: String?
    public var mmprojPath: String?
    public var approxBytes: UInt64
    public var isMuseGlimmer: Bool

    public init(
        id: String,
        displayName: String,
        alias: String,
        filename: String,
        repoID: String? = nil,
        downloadURL: String? = nil,
        localPath: String? = nil,
        mmprojPath: String? = nil,
        approxBytes: UInt64 = 0,
        isMuseGlimmer: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.alias = alias
        self.filename = filename
        self.repoID = repoID
        self.downloadURL = downloadURL
        self.localPath = localPath
        self.mmprojPath = mmprojPath
        self.approxBytes = approxBytes
        self.isMuseGlimmer = isMuseGlimmer
    }

    public static func defaultMuse(quant: ModelQuant = .udQ4KXL) -> ModelEntry {
        ModelEntry(
            id: ModelCatalog.defaultModelID,
            displayName: "Muse Glimmer 1.5 (30B · \(quant.rawValue))",
            alias: ModelCatalog.defaultAlias,
            filename: quant.filename,
            repoID: ModelCatalog.repoID,
            downloadURL: quant.downloadURL.absoluteString,
            localPath: nil,
            mmprojPath: nil,
            approxBytes: quant.approxBytes,
            isMuseGlimmer: true
        )
    }
}

/// Parsed user-provided model source (Hugging Face file URL, repo URL, `owner/repo[:quant]`, or local `.gguf` file).
public enum ModelSourceSpec: Equatable, Sendable {
    case directGGUF(repoID: String?, filename: String, downloadURL: URL)
    case huggingFaceRepo(repoID: String, quantHint: String?)
    case localFile(URL)
}

public enum HuggingFaceError: Error, LocalizedError, Equatable {
    case invalidSource(String)
    case apiRequestFailed(repoID: String, status: Int)
    case noGGUFFilesFound(repoID: String)
    case quantNotFound(repoID: String, quant: String, available: [String])

    public var errorDescription: String? {
        switch self {
        case .invalidSource(let raw):
            return "Could not parse model source '\(raw)'. Pass a Hugging Face URL, 'owner/repo', 'owner/repo:Q4_K_M', or a local .gguf path."
        case let .apiRequestFailed(repo, status):
            return "Hugging Face API request failed for \(repo) (HTTP \(status)). Check the repo URL and network connection."
        case .noGGUFFilesFound(let repo):
            return "No .gguf files found in Hugging Face repository '\(repo)'."
        case let .quantNotFound(repo, quant, available):
            let list = available.prefix(8).joined(separator: ", ")
            return "Quant '\(quant)' not found in \(repo). Available: \(list)"
        }
    }
}

public struct HuggingFaceFile: Equatable, Sendable {
    public let path: String
    public let size: UInt64

    public init(path: String, size: UInt64) {
        self.path = path
        self.size = size
    }

    public var filename: String {
        URL(fileURLWithPath: path).lastPathComponent
    }

    public var isVisionProjector: Bool {
        filename.lowercased().contains("mmproj")
    }
}

public enum ModelCatalog {
    public static let defaultModelID = "muse-glimmer-1.5"
    public static let repoID = "unsloth/Muse-Glimmer-1.5-30B-GGUF"
    public static let defaultAlias = "muse-glimmer-1.5"
    public static let llamaRepoURL = URL(string: "https://github.com/ggml-org/llama.cpp.git")!

    public static let visionProjectorFilename = "mmproj-Muse-Glimmer-1.5-30B-BF16.gguf"
    public static let visionProjectorURL = URL(string: "https://huggingface.co/unsloth/Muse-Glimmer-1.5-30B-GGUF/resolve/main/\(visionProjectorFilename)")!
    public static let visionProjectorApproxBytes: UInt64 = 3_850_000_000

    /// Parses any Hugging Face URL (`blob` or `resolve` or repo page), `owner/repo[:quant]`, or local `.gguf` path.
    public static func parseSource(_ rawInput: String) throws -> ModelSourceSpec {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw HuggingFaceError.invalidSource(rawInput) }

        // 1. Local .gguf path (absolute or tilde)
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~/") || trimmed.hasPrefix("./") {
            let expanded = (trimmed as NSString).expandingTildeInPath
            guard expanded.lowercased().hasSuffix(".gguf") else {
                throw HuggingFaceError.invalidSource(rawInput)
            }
            return .localFile(URL(fileURLWithPath: expanded).standardizedFileURL)
        }

        // 2. Full URL (https://huggingface.co/... or direct .gguf URL)
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            guard var components = URLComponents(string: trimmed),
                  let host = components.host?.lowercased()
            else {
                throw HuggingFaceError.invalidSource(rawInput)
            }

            // Strip query params like ?download=true for clean parsing
            components.query = nil
            components.fragment = nil

            let parts = components.path.split(separator: "/").map(String.init)

            if host == "huggingface.co" || host == "hf.co" || host == "www.huggingface.co" {
                guard parts.count >= 2 else { throw HuggingFaceError.invalidSource(rawInput) }
                let repoID = "\(parts[0])/\(parts[1])"

                // Direct file link: /owner/repo/(blob|resolve)/branch/path/to/file.gguf
                if parts.count >= 5 && (parts[2] == "blob" || parts[2] == "resolve") {
                    let branch = parts[3]
                    let filePath = parts.dropFirst(4).joined(separator: "/")
                    guard filePath.lowercased().hasSuffix(".gguf") else {
                        throw HuggingFaceError.invalidSource(rawInput)
                    }
                    let resolveURL = URL(string: "https://huggingface.co/\(repoID)/resolve/\(branch)/\(filePath)")!
                    let filename = URL(fileURLWithPath: filePath).lastPathComponent
                    return .directGGUF(repoID: repoID, filename: filename, downloadURL: resolveURL)
                }

                // Repo URL (e.g. https://huggingface.co/unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF)
                return .huggingFaceRepo(repoID: repoID, quantHint: nil)
            }

            // Generic direct .gguf URL from any host
            if let url = URL(string: trimmed), components.path.lowercased().hasSuffix(".gguf") {
                let filename = URL(fileURLWithPath: components.path).lastPathComponent
                return .directGGUF(repoID: nil, filename: filename, downloadURL: url)
            }

            throw HuggingFaceError.invalidSource(rawInput)
        }

        // 3. Shorthand: `hf.co/owner/repo[:quant]` or `owner/repo[:quant]`
        let withoutPrefix = trimmed
            .replacingOccurrences(of: "hf.co/", with: "")
            .replacingOccurrences(of: "huggingface.co/", with: "")

        let colonSplit = withoutPrefix.split(separator: ":", maxSplits: 1).map(String.init)
        let repoPart = colonSplit[0]
        let quantHint = colonSplit.count == 2 && !colonSplit[1].isEmpty ? colonSplit[1] : nil

        let repoSegments = repoPart.split(separator: "/").map(String.init)
        if repoSegments.count == 2 && !repoSegments[0].isEmpty && !repoSegments[1].isEmpty {
            return .huggingFaceRepo(repoID: "\(repoSegments[0])/\(repoSegments[1])", quantHint: quantHint)
        }

        throw HuggingFaceError.invalidSource(rawInput)
    }

    /// Selects the best `.gguf` file from a Hugging Face repo for the user's Mac unified memory
    /// (or matches an explicit quant hint such as `Q4_K_M` or `UD-Q4_K_XL`).
    public static func selectBestGGUF(
        from files: [HuggingFaceFile],
        repoID: String,
        ramGiB: Double,
        quantHint: String? = nil
    ) throws -> (model: HuggingFaceFile, mmproj: HuggingFaceFile?) {
        let ggufs = files.filter { $0.path.lowercased().hasSuffix(".gguf") }
        let modelFiles = ggufs.filter { !$0.isVisionProjector && !$0.filename.lowercased().contains("-00002-of-") && !$0.filename.lowercased().contains("-00003-of-") }
        let mmprojFiles = ggufs.filter { $0.isVisionProjector }

        guard !modelFiles.isEmpty else {
            throw HuggingFaceError.noGGUFFilesFound(repoID: repoID)
        }

        let preferredMMProj = mmprojFiles.first(where: { $0.filename.lowercased().contains("bf16") })
            ?? mmprojFiles.first(where: { $0.filename.lowercased().contains("f16") })
            ?? mmprojFiles.first

        if let hint = quantHint, !hint.isEmpty {
            let lowerHint = hint.lowercased()
            if let exact = modelFiles.first(where: { $0.filename.lowercased() == lowerHint || $0.filename.lowercased() == "\(lowerHint).gguf" }) {
                return (exact, preferredMMProj)
            }
            if let matched = modelFiles.first(where: { $0.filename.lowercased().contains(lowerHint) }) {
                return (matched, preferredMMProj)
            }
            throw HuggingFaceError.quantNotFound(repoID: repoID, quant: hint, available: modelFiles.map(\.filename))
        }

        // Hardware-aware quant priority list
        let preferences: [String]
        if ramGiB < 20.0 {
            preferences = ["ud-q2_k_xl", "iq2_xxs", "q2_k", "iq3_xs", "ud-q3_k_xl", "q3_k_m", "iq4_xs", "q4_k_m"]
        } else if ramGiB < 44.0 {
            preferences = ["ud-q4_k_xl", "q4_k_m", "iq4_xs", "q4_k_s", "ud-q3_k_xl", "q3_k_m", "q5_k_m", "q8_0"]
        } else {
            preferences = ["ud-q4_k_xl", "q4_k_m", "ud-q6_k_xl", "q6_k", "q5_k_m", "q8_0"]
        }

        // Budget ceiling (~72% of RAM for weights)
        let maxComfortableBytes = UInt64(max(ramGiB * 0.72, 8.0) * 1024 * 1024 * 1024)

        for pref in preferences {
            if let match = modelFiles.first(where: {
                $0.filename.lowercased().contains(pref) && ($0.size == 0 || $0.size <= maxComfortableBytes)
            }) {
                return (match, preferredMMProj)
            }
        }

        // Fallback: largest model that fits in memory budget, or smallest overall
        let fitting = modelFiles.filter { $0.size > 0 && $0.size <= maxComfortableBytes }.sorted { $0.size > $1.size }
        if let best = fitting.first {
            return (best, preferredMMProj)
        }
        let smallest = modelFiles.sorted { $0.size < $1.size }
        return (smallest[0], preferredMMProj)
    }

    /// Queries Hugging Face Hub API for `.gguf` files in a repository.
    public static func fetchRepoGGUFFiles(repoID: String) async throws -> [HuggingFaceFile] {
        guard let url = URL(string: "https://huggingface.co/api/models/\(repoID)/tree/main?recursive=true") else {
            throw HuggingFaceError.invalidSource(repoID)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("Coldstart/1.0", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            throw HuggingFaceError.apiRequestFailed(repoID: repoID, status: status)
        }

        guard let rawItems = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw HuggingFaceError.noGGUFFilesFound(repoID: repoID)
        }

        var results: [HuggingFaceFile] = []
        for item in rawItems {
            guard let path = item["path"] as? String, path.lowercased().hasSuffix(".gguf") else { continue }
            var size: UInt64 = 0
            if let s = item["size"] as? UInt64 {
                size = s
            } else if let s = item["size"] as? Int, s > 0 {
                size = UInt64(s)
            } else if let lfs = item["lfs"] as? [String: Any], let s = lfs["size"] as? Int, s > 0 {
                size = UInt64(s)
            }
            results.append(HuggingFaceFile(path: path, size: size))
        }
        return results
    }

    /// Generates a clean, URL/API-safe alias & display name from any GGUF filename.
    public static func deriveNames(from filename: String, repoID: String?) -> (id: String, alias: String, displayName: String) {
        let stem = filename.replacingOccurrences(of: ".gguf", with: "", options: .caseInsensitive)
        let cleanID = stem
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9._-]+"#, with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let shortDisplay = repoID.map { "\($0.split(separator: "/").last ?? Substring(stem)) · \(extractQuantLabel(stem))" } ?? stem
        return (id: cleanID, alias: cleanID, displayName: shortDisplay)
    }

    private static func extractQuantLabel(_ stem: String) -> String {
        let upper = stem.uppercased()
        let patterns = ["UD-Q[0-9]_K_[A-Z]+", "IQ[0-9]_[A-Z0-9]+", "Q[0-9]_K_[A-Z]+", "Q[0-9]_[0-9]", "BF16", "F16"]
        for p in patterns {
            if let r = upper.range(of: p, options: .regularExpression) {
                return String(upper[r])
            }
        }
        return stem
    }
}
