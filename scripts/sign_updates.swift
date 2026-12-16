import CryptoKit
import Foundation

let plist = try Data(contentsOf: URL(fileURLWithPath: "macos/Runner/Info.plist"))
let settings = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
guard let encoded = ProcessInfo.processInfo.environment["SPARKLE_ED_PRIVATE_KEY"],
      let seed = Data(base64Encoded: encoded), seed.count == 32,
      let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed),
      key.publicKey.rawRepresentation.base64EncodedString() == settings?["SUPublicEDKey"] as? String else {
    FileHandle.standardError.write(Data("更新签名密钥无效或与应用公钥不匹配。\n".utf8))
    exit(1)
}

for path in CommandLine.arguments.dropFirst() {
    let archive = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
    let signature = try key.signature(for: archive)
    print(signature.base64EncodedString())
}
