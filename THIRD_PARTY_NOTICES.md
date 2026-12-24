# Third-party notices

| Part | From | License |
| --- | --- | --- |
| `third_party/ipadecrypt-helper/` | [londek/ipadecrypt](https://github.com/londek/ipadecrypt) | MIT, `third_party/ipadecrypt-helper/LICENSE` |
| `shims/observation/` | [Swift](https://github.com/swiftlang/swift), modified | Apache 2.0 with Runtime Library Exception, `docs/licenses/swift.txt` |
| `scripts/modern/swiftrt/proto/` | Ports of parts of the Swift 6.4 runtime and standard library, modified | same |
| `shims/modern/swift/Foundation/`, `shims/synchronization/` | API and parts of [swift-foundation](https://github.com/swiftlang/swift-foundation) and Swift, modified | same |
| Opus, linked into the libraries when built | [Opus](https://opus-codec.org) | BSD, `docs/licenses/opus.txt` |

`scripts/modern/swiftrt/fetch_sources.sh` and `scripts/modern/foundation/upstream.py` download further Swift sources at build time.
