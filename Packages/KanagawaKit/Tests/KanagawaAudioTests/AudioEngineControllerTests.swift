import Testing
@testable import KanagawaAudio

@Test func engineGraphRaisesMaxFramesPerSliceBeforePrepare() {
    let controller = AudioEngineController()
    controller.prepareForTesting()

    for frames in controller.graphMaximumFramesPerSlice {
        #expect(frames >= AudioEngineController.minimumMaxFramesPerSlice)
    }
}
