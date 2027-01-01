import Foundation

@main enum ReleaseAssetTests {
    static func main() throws {
        let sum = String(repeating: "a", count: 64)
        let json = """
        {"tag_name":"v5.10.0","draft":false,"prerelease":false,"assets":[{"state":"uploaded","name":"Stremio-5.10.0.ipa","size":2048,"digest":"sha256:\(sum)"}]}
        """
        let release = try ReleaseAsset.newer(Data(json.utf8), installed: "5.9.0")
        precondition(release?.url.lastPathComponent == "Stremio-5.10.0.ipa" && release?.sha256 == sum)
        for current in ["5.10.0", "5.11.0", "6.0.0"] {
            let value = try ReleaseAsset.newer(Data(json.utf8), installed: current)
            precondition(value == nil)
        }
        for (old, bad) in [("false","true"), ("uploaded","pending"), ("ipa","apk"), (sum,"xyz"), ("2048","-1"), ("v5.10.0","v5.10.0-beta"), ("v5.10.0","v../5.10.0")] {
            let value = json.replacingOccurrences(of: old, with: bad)
            do { _ = try ReleaseAsset.newer(Data(value.utf8), installed: "5.0.0"); fatalError("Bad release accepted") }
            catch {}
        }
        print("iPhone release selection, version ordering, digest format and asset validation passed")
    }
}
