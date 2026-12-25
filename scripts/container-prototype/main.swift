import Foundation

// Prototype: builds and signs one extension's container app with the app's own code and no Xcode tools.
// Usage: container-prototype <template> <extension folder> <name> <bundle id> <output .app> [signing identity, default ad-hoc]
let args = CommandLine.arguments
guard args.count >= 6 else { print("usage: container-prototype <template> <extension folder> <name> <bundle id> <output .app> [identity]"); exit(2) }
let source = URL(fileURLWithPath: args[2]), output = URL(fileURLWithPath: args[5])
let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: source.appendingPathComponent("manifest.json"))) as? [String: Any]

try ContainerTemplate.assemble(
    template: URL(fileURLWithPath: args[1]), extensionFiles: source, name: args[3],
    version: manifest?["version"] as? String ?? "1.0", bundleID: args[4], output: output
)
try await SigningManager.shared.sign(targetURL: output, identity: args.count > 6 ? args[6] : "-") { print($0) }
let check = await SigningManager.shared.verifySignature(for: output)
print(check.statusMessage)
exit(check.isValidOnDisk ? 0 : 1)
