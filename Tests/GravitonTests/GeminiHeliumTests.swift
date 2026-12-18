import Foundation
import Testing
@testable import Graviton

@Suite("Gemini Helium")
struct GeminiHeliumTests {
    @Test("Antigravity variants share one Helium row and Gemini quota", arguments: [
        "gemini-helium-low", "gemini-helium-medium", "gemini-helium-high", "gemini-helium-xhigh",
        "Gemini Helium (High)", "Gemini Helium (Extra)", "gemini-4-helium", "Helium"
    ])
    func variants(name: String) {
        let display = ModelFormatter.displayName(for: name)
        #expect(display == "Gemini Helium")
        #expect(ModelFormatter.canonicalId(for: name) == "gemini-helium")
        #expect(ModelFormatter.provider(for: display) == "Google")
        #expect(ModelFormatter.color(for: display) != ModelFormatter.color(for: "Gemini 4 Hydrogen"))
        let group = QuotaGroup(name: "Gemini Models", buckets: [])
        #expect(group.matches(modelName: name))
    }

    @Test("Missing LiteLLM fields use Helium rates while supplied prices take priority")
    func partialPricing() {
        let pricing = PricingService(loadCache: false)
        let catalog = """
        {"gemini/gemini-helium": {"input_cost_per_token": 0.000002}}
        """
        pricing.applyPricingJSON(data: Data(catalog.utf8))
        let rate = pricing.rateFor(modelName: "gemini-helium-medium")
        #expect(rate.inputPerMillion == 2)
        #expect(rate.cacheReadPerMillion == 0.075)
        #expect(rate.outputPerMillion == 7.50)

        let cacheOnly = """
        {"vertex_ai/gemini-helium": {"cache_read_input_token_cost": 0.0000002}}
        """
        pricing.applyPricingJSON(data: Data(cacheOnly.utf8))
        let updated = pricing.rateFor(modelName: "gemini-helium-medium")
        #expect(updated.inputPerMillion == 1.50)
        #expect(abs(updated.cacheReadPerMillion - 0.2) < 0.000001)
        #expect(updated.outputPerMillion == 7.50)
    }

    @Test("LiteLLM replaces the offline price until the next catalog omits Helium",
          arguments: ["gemini-helium", "gemini/gemini-helium", "vertex_ai/gemini-helium"])
    func pricing(key: String) {
        let pricing = PricingService(loadCache: false)
        let names = ["gemini-helium-xhigh", "Gemini Helium (Extra)", "gemini-4-helium", "Helium"]
        for name in names {
            let rate = pricing.rateFor(modelName: name)
            #expect(rate.inputPerMillion == 1.50)
            #expect(rate.cacheReadPerMillion == 0.075)
            #expect(rate.outputPerMillion == 7.50)
        }

        // Deliberately different from the built-in prices to verify precedence.
        let catalog = """
        {
          "\(key)": {
            "input_cost_per_token": 0.000002,
            "cache_read_input_token_cost": 0.0000001,
            "output_cost_per_token": 0.000009
          },
          "gemini/gemini-4-helium": {"alias_of": "gemini/gemini-helium"}
        }
        """
        pricing.applyPricingJSON(data: Data(catalog.utf8))
        for name in names {
            let rate = pricing.rateFor(modelName: name)
            #expect(abs(rate.inputPerMillion - 2) < 0.000001)
            #expect(abs(rate.cacheReadPerMillion - 0.1) < 0.000001)
            #expect(abs(rate.outputPerMillion - 9) < 0.000001)
        }

        pricing.applyPricingJSON(data: Data("{}".utf8))
        #expect(pricing.rateFor(modelName: "gemini-helium-xhigh").inputPerMillion == 1.50)
    }
}
