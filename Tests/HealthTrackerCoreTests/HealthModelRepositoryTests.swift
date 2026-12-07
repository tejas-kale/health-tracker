import HealthTrackerCore
import Testing

@Test func onlyHuggingFaceRepositoryIDsCanBeUsedForLocalModelStorage() {
    #expect(HealthModelRepository(rawValue: "example/private-model-4bit")?.rawValue == "example/private-model-4bit")
    #expect(HealthModelRepository(rawValue: "../shared") == nil)
    #expect(HealthModelRepository(rawValue: "https://huggingface.co/example/model") == nil)
}
