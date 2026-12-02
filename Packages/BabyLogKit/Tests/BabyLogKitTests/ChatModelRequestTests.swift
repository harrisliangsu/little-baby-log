import Foundation
import Testing
@testable import BabyLogKit

struct ChatModelRequestTests {
    // A fixture records the request only; no network or real credentials.
    private final class Stub: AITransport, @unchecked Sendable {
        var requests: [URLRequest] = []
        func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            requests.append(request)
            return (Data("fixture".utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                          httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test func eachDisplayedDepthProducesSupportedWireParameters() async throws {
        for provider in AIProviderID.allCases {
            let card = AIProviderConfiguration(provider: provider, model: provider.model)
            for model in AIModelCatalog.choices(for: provider) {
                let choices = AIModelCatalog.depths(for: provider, model: model.rawID)
                #expect(choices.contains(.off) == (provider == .deepseek))
                for depth in choices {
                    let selection = AIChatRequestSelection(configuration: card, model: model.rawID, depth: depth)
                    let preview = AISendPreview(provider: provider, task: .recordDraft, userText: "approved text",
                                                removedBabyNames: false).selecting(selection)
                    let transport = Stub()
                    _ = try await AIClient(transport: transport).send(provider: provider, preview: preview,
                                                                       token: "fixture-key", approved: preview)
                    let request = try #require(transport.requests.first)
                    let data = try #require(request.httpBody)
                    let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                    #expect(request.url == provider.endpoint)
                    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key")
                    #expect(!String(decoding: data, as: UTF8.self).contains("fixture-key"))
                    #expect((json["model"] as? String) == model.rawID)
                    #expect(json["tools"] == nil)
                    let messages = try #require(json["messages"] as? [[String: String]])
                    #expect(messages.map { $0["role"] ?? "" } == ["system", "user"])
                    #expect(messages.last?["content"] == "approved text")
                    let thinking = (json["thinking"] as? [String: String])?["type"]
                    let effort = json["reasoning_effort"] as? String
                    if depth == .automatic {
                        #expect(thinking == nil && effort == nil)
                    } else if depth == .off {
                        #expect(thinking == "disabled" && effort == nil)
                    } else {
                        #expect(effort == depth.rawValue)
                        #expect(thinking == (provider == .deepseek ? "enabled" : nil))
                        #expect(json["max_tokens"] == nil)
                    }
                }
            }
        }
    }

    @Test func changingRouteEffortOrTranscriptInvalidatesApproval() async throws {
        let card = AIProviderConfiguration(provider: .kimiCN, model: "kimi-k3.1-pro")
        let preview = AISendPreview(provider: .kimiCN, task: .recordDraft, userText: "current only", removedBabyNames: true)
        let original = preview.selecting(AIChatRequestSelection(configuration: card, depth: .high))
        let other = AIProviderConfiguration(provider: .kimiCN, model: card.model)
        var changedText = original
        changedText.userText += "\nextra private conversation"
        let transport = Stub()
        let client = AIClient(transport: transport)
        for new in [preview.selecting(AIChatRequestSelection(configuration: card, model: "kimi-k3")),
                    preview.selecting(AIChatRequestSelection(configuration: card, depth: .max)),
                    preview.selecting(AIChatRequestSelection(configuration: other, depth: .high)),
                    changedText] {
            do {
                _ = try await client.send(provider: .kimiCN, preview: new, token: "test", approved: original)
                Issue.record("Must not send a preview not approved by the person")
            } catch AIClientError.wrongHost {}
        }
        do {
            _ = try await client.send(provider: .kimiCN, preview: original, token: "test",
                                      approved: original, model: "kimi-k3")
            Issue.record("Must not override the approved model")
        } catch AIClientError.noActiveProvider {}
        #expect(transport.requests.isEmpty)
    }

    @Test func cardSnapshotIsIndependentOfGlobalDefaultAndFailsClosedWhenDeletedOrReplaced() throws {
        let active = AIProviderConfiguration(provider: .deepseek, model: "deepseek-flash")
        let other = AIProviderConfiguration(provider: .kimiAI, model: "kimi-k3.1-pro")
        let catalog = AIConfigurationCatalog(items: [active, other], activeID: active.id)
        let choice = AIChatRequestSelection(configuration: other, model: "kimi-k3", depth: .off)
        #expect(choice.depth == .automatic)  // Kimi is always thinking.
        #expect(choice.isAvailable(in: catalog))
        #expect(catalog.active == active)
        #expect(!choice.isAvailable(in: catalog.deleting(other.id)))
        var changed = catalog
        changed.items[1].model = "kimi-k3.1-pro-highspeed"
        #expect(!choice.isAvailable(in: changed))
        let roundTrip = try JSONDecoder().decode(AIChatRequestSelection.self, from: JSONEncoder().encode(choice))
        #expect(roundTrip == choice)
        #expect(AIModelCatalog.depths(for: .kimiAI, model: "future-model") == [.automatic])
    }
}
