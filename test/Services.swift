// Purchases, passkeys, drawing tools, pictures, films, intents and widgets: what the smaller modules in gaps/ add.
import Accelerate
import Accessibility
import AppIntents
import AuthenticationServices
import AVFoundation
import CoreTransferable
import FinanceKit
import Network
import PassKit
import PencilKit
import StoreKit
import SwiftUI
import WebKit
import WidgetKit

struct SmallIntent: ProgressReportingIntent {
    static let title: LocalizedStringResource = "Small"
    @Parameter(description: "What to say", default: "hello") var text: String
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        progress.totalUnitCount = 2
        progress.completedUnitCount = 1
        return .result(value: text)
    }
}
struct Note: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { (_: Note) in Data("note".utf8) }.suggestedFileName { _ in "note.txt" }
    }
}

extension AddedCheck {
    @MainActor func services() async {
        await step("purchases") { purchases() }
        await step("passkeys") { passkeys() }
        await step("drawing tools") { drawingTools() }
        await step("a blurred picture") { blur() }
        await step("a film") { try await film() }
        await step("intents") { try await intents() }
        await step("settings and payments") {
            let payment = PKPaymentRequest(), store = WKWebsiteDataStore.nonPersistent()
            payment.applePayLaterAvailability = .unavailable(.recurringTransaction)
            store.proxyConfigurations = [ProxyConfiguration(socksv5Proxy: .hostPort(host: "127.0.0.1", port: 1))]
            let status = try await FinanceStore.shared.authorizationStatus()
            check("settings and payments", !AccessibilitySettings.prefersNonBlinkingTextInsertionIndicator && status == .denied && !FinanceStore.isDataAvailable(.financialData))
        }
        await step("a shared item") {
            let item = NSItemProvider()
            item.register(Note())
            check("a shared item", item.registeredTypeIdentifiers == ["public.plain-text"], item.registeredTypeIdentifiers)
        }
    }

    func purchases() {
        let year = Product.SubscriptionPeriod.yearly, half = Product.SubscriptionPeriod.everySixMonths
        check("subscription periods", year.unit == .year && year.value == 1 && half.unit == .month && half.value == 6, "\(year.value) \(half.value)")
        let store = unsafeBitCast(("IND", "143467"), to: Storefront.self)
        check("the store's currency", store.id == "143467" && store.currency?.identifier == "INR", store.currency?.identifier ?? "none")
        check("win-back offers", Product.SubscriptionOffer.OfferType.winBack.rawValue == "winBack" && Message.Reason.winBackOffer != .generic)
    }

    func passkeys() {
        let provider = ASAuthorizationPlatformPublicKeyCredentialProvider(relyingPartyIdentifier: "example.com")
        let input = ASAuthorizationPublicKeyCredentialPRFAssertionInput.inputValues(.init(saltInput1: Data([1]), saltInput2: Data([2])))
        let old = provider.createCredentialAssertionRequest(challenge: Data([3])), new = provider.createCredentialRegistrationRequest(challenge: Data([3]), name: "me", userID: Data([4]))
        old.prf = input
        new.prf = .checkForSupport
        check("passkey secrets", input.inputValues?.saltInput2 == Data([2]) && old.prf == nil && new.prf == nil)
    }

    @MainActor func drawingTools() {
        let tools: [PKToolPickerItem] = [PKToolPickerInkingItem(type: .pen, color: .red, width: 5, identifier: "mine"), PKToolPickerEraserItem(type: .vector), PKToolPickerLassoItem()]
        let picker = PKToolPicker(toolItems: tools), pen = PKInkingTool(.monoline, color: .black, width: 3)
        check("drawing tools", tools.map(\.identifier) == ["mine", "com.apple.eraser", "com.apple.lasso"] && !picker.isVisible, tools.map(\.identifier))
        check("the monoline pen", pen.inkType == .monoline && pen.inkType == .pen, pen.inkType)
    }

    func blur() {
        var before = [UInt8](repeating: 0, count: 100), after = before
        for part in 0..<4 { before[(2 * 5 + 2) * 4 + part] = 200 }
        let kernel: [Float] = [0.25, 0.5, 0.25]
        let error = before.withUnsafeMutableBytes { from in
            after.withUnsafeMutableBytes { to in
                var source = vImage_Buffer(data: from.baseAddress, height: 5, width: 5, rowBytes: 20), result = vImage_Buffer(data: to.baseAddress, height: 5, width: 5, rowBytes: 20)
                return vImageSepConvolve_ARGB8888(&source, &result, nil, 0, 0, kernel, 3, kernel, 3, 0, [0, 0, 0, 0], vImage_Flags(kvImageEdgeExtend))
            }
        }
        let seen = [(2, 2), (2, 1), (1, 1), (0, 0)].map { row, column in (0..<4).map { Int(after[(row * 5 + column) * 4 + $0]) } }
        let good = zip(seen, [50, 25, 12.5, 0]).allSatisfy { parts, wanted in parts.allSatisfy { abs(Double($0) - wanted) <= 1 } }
        check("a blurred picture", error == kvImageNoError && good, seen)
    }

    func film() async throws {
        let from = URL.temporaryDirectory.appending(path: "silence.caf"), to = URL.temporaryDirectory.appending(path: "silence.m4a")
        try? FileManager.default.removeItem(at: to)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!, silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
        silence.frameLength = 44100
        do { try AVAudioFile(forWriting: from, settings: format.settings).write(from: silence) }
        try await AVAssetExportSession(asset: AVURLAsset(url: from), presetName: AVAssetExportPresetAppleM4A)!.export(to: to, as: .m4a)
        let length = try await AVURLAsset(url: to).load(.duration).seconds
        check("an exported film", abs(length - 1) < 0.2, length)
    }

    func intents() async throws {
        let intent = SmallIntent()
        let said = intent.text
        _ = try await intent.perform()
        check("an intent", said == "hello", said)
        let controls = try await ControlCenter.shared.currentControls()
        check("controls", controls.isEmpty)
    }
}
