import XCTest

// Run the same offline fixtures as Tests/run.zsh in an unhosted macOS test
// bundle. No production app launch, global clipboard access or model download.
final class TranslatorTests: XCTestCase {
    @MainActor func testInstallation() async throws { try await testModelStore() }
    @MainActor func testCoordinator() async throws { try await testTranslationManager() }
    @MainActor func testEditor() async throws { try await testTranslationEditor() }
    @MainActor func testSelectionFiltering() { testTranslationSelection() }
    @MainActor func testSelectionPopup() { testSelectionTranslationPopup() }
    @MainActor func testSelectionLifecycle() async throws { try await testAutomaticTranslation() }
    @MainActor func testDoubleCopy() async throws { try await testDoubleCopyTranslation() }
    @MainActor func testServices() async throws { try await testTranslationService() }
}
