import XCTest
@testable import ColdstartCore

final class HuggingFaceParserTests: XCTestCase {
    func testParsesBlobURLAndRewritesToResolve() throws {
        let input = "https://huggingface.co/unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF/blob/main/Qwen3-Coder-30B-A3B-Instruct-UD-Q4_K_XL.gguf?download=true"
        let spec = try ModelCatalog.parseSource(input)

        guard case let .directGGUF(repoID, filename, downloadURL) = spec else {
            return XCTFail("Expected directGGUF, got \(spec)")
        }
        XCTAssertEqual(repoID, "unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF")
        XCTAssertEqual(filename, "Qwen3-Coder-30B-A3B-Instruct-UD-Q4_K_XL.gguf")
        XCTAssertEqual(
            downloadURL.absoluteString,
            "https://huggingface.co/unsloth/Qwen3-Coder-30B-A3B-Instruct-GGUF/resolve/main/Qwen3-Coder-30B-A3B-Instruct-UD-Q4_K_XL.gguf"
        )
    }

    func testParsesRepoURLAndShorthandWithQuantHint() throws {
        let repoSpec = try ModelCatalog.parseSource("https://huggingface.co/bartowski/DeepSeek-R1-Distill-Qwen-32B-GGUF")
        XCTAssertEqual(repoSpec, .huggingFaceRepo(repoID: "bartowski/DeepSeek-R1-Distill-Qwen-32B-GGUF", quantHint: nil))

        let shortSpec = try ModelCatalog.parseSource("unsloth/Qwen3-30B-A3B-GGUF:UD-Q4_K_XL")
        XCTAssertEqual(shortSpec, .huggingFaceRepo(repoID: "unsloth/Qwen3-30B-A3B-GGUF", quantHint: "UD-Q4_K_XL"))

        let hfPrefixSpec = try ModelCatalog.parseSource("hf.co/unsloth/gemma-3-27b-it-GGUF:Q4_K_M")
        XCTAssertEqual(hfPrefixSpec, .huggingFaceRepo(repoID: "unsloth/gemma-3-27b-it-GGUF", quantHint: "Q4_K_M"))
    }

    func testParsesLocalGGUFAndRejectsNonGGUF() throws {
        let localSpec = try ModelCatalog.parseSource("/tmp/my-model-Q4_K_M.gguf")
        XCTAssertEqual(localSpec, .localFile(URL(fileURLWithPath: "/tmp/my-model-Q4_K_M.gguf")))

        XCTAssertThrowsError(try ModelCatalog.parseSource("/tmp/not-a-model.safetensors"))
        XCTAssertThrowsError(try ModelCatalog.parseSource("not a valid spec"))
    }

    func testSelectBestGGUFAdaptsToRAMAndExplicitHint() throws {
        let files = [
            HuggingFaceFile(path: "Model-UD-Q2_K_XL.gguf", size: 11_000_000_000),
            HuggingFaceFile(path: "Model-Q4_K_M.gguf", size: 17_000_000_000),
            HuggingFaceFile(path: "Model-Q6_K.gguf", size: 25_000_000_000),
            HuggingFaceFile(path: "mmproj-Model-BF16.gguf", size: 3_500_000_000)
        ]

        // 16 GB Mac -> picks Q2_K_XL that fits in RAM budget
        let pick16 = try ModelCatalog.selectBestGGUF(from: files, repoID: "org/model", ramGiB: 16)
        XCTAssertEqual(pick16.model.filename, "Model-UD-Q2_K_XL.gguf")
        XCTAssertEqual(pick16.mmproj?.filename, "mmproj-Model-BF16.gguf")

        // 24 GB Mac -> picks Q4_K_M
        let pick24 = try ModelCatalog.selectBestGGUF(from: files, repoID: "org/model", ramGiB: 24)
        XCTAssertEqual(pick24.model.filename, "Model-Q4_K_M.gguf")

        // Explicit quant hint overrides auto selection
        let pickExplicit = try ModelCatalog.selectBestGGUF(from: files, repoID: "org/model", ramGiB: 24, quantHint: "Q6_K")
        XCTAssertEqual(pickExplicit.model.filename, "Model-Q6_K.gguf")
    }

    func testConfigMultiModelSelectionAndRemoval() {
        var cfg = AppConfig()
        XCTAssertEqual(cfg.activeModel.id, ModelCatalog.defaultModelID)
        XCTAssertTrue(cfg.activeModel.isMuseGlimmer)

        let custom = ModelEntry(
            id: "qwen3-coder-q4",
            displayName: "Qwen3-Coder · Q4_K_M",
            alias: "qwen3-coder-q4",
            filename: "Qwen3-Coder-Q4_K_M.gguf",
            repoID: "unsloth/Qwen3-Coder-GGUF",
            localPath: "/tmp/Qwen3-Coder-Q4_K_M.gguf",
            approxBytes: 18_000_000_000,
            isMuseGlimmer: false
        )
        cfg.upsertModel(custom, setActive: true)
        XCTAssertEqual(cfg.activeModel.id, "qwen3-coder-q4")
        XCTAssertEqual(cfg.effectiveAlias, "qwen3-coder-q4")
        XCTAssertEqual(cfg.models.count, 2)

        // Switching back to default Muse works
        XCTAssertTrue(cfg.selectModel(id: ModelCatalog.defaultModelID))
        XCTAssertEqual(cfg.activeModel.id, ModelCatalog.defaultModelID)

        // Removing custom leaves default intact
        XCTAssertNotNil(cfg.removeModel(id: "qwen3-coder-q4"))
        XCTAssertEqual(cfg.models.count, 1)
    }
}
