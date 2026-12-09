import SpektraEngine
import Testing
@testable import SpektraMac

/// Where the Exposure strip draws its dots (``ExposureStrip/dots(of:within:leading:)``): a dot for
/// each run of readings near enough that their dots would touch, which a click on it puts the
/// exposure on, so the exposure's line lands on the dot (#359). It's at the reading of the mark a
/// photo opens at if that's one of them (#364, #363), and otherwise at its first mark's: the
/// exposure on a dot is on a mark's reading, which a crop moves it with.
struct ExposureStripTests {
    @Test(.tags(.logic)) func nearReadingsShareADotAtTheFirstsReading() {
        // People and Faces 0.2 stops apart, Objects 0.3 over Faces: a run of three, as each is
        // within 0.4 stops of the one before, its dot on Objects, the first of them. As shot far
        // from them.
        let readings: [(mark: MeteringMark, ev: Double)] = [(.asShot, -2), (.people, 0.5), (.faces, 0.3), (.objects, 0.8)]
        let dots = ExposureStrip.dots(of: readings, within: 0.4, leading: .asShot)
        #expect(dots.map(\.marks) == [[.asShot], [.objects, .people, .faces]])
        #expect(dots[0].value == -2)
        #expect(dots[1].value == 0.8)
    }

    @Test(.tags(.logic)) func aDotWithTheStartingMarkIsAtItsReading() {
        // Centre-weighted 0.3 over As shot and Objects 0.2 over that: one run, its dot on the mark a
        // photo opens at. Faces far from them, at its own.
        let readings: [(mark: MeteringMark, ev: Double)] = [(.objects, 0.5), (.asShot, 0), (.centreWeighted, 0.3), (.faces, 2)]
        let asShot = ExposureStrip.dots(of: readings, within: 0.4, leading: .asShot)
        #expect(asShot.map(\.marks) == [[.asShot, .centreWeighted, .objects], [.faces]])
        #expect(asShot.map(\.value) == [0, 2])
        let centreWeighted = ExposureStrip.dots(of: readings, within: 0.4, leading: .centreWeighted)
        #expect(centreWeighted.map(\.marks) == asShot.map(\.marks))
        #expect(centreWeighted.map(\.value) == [0.3, 2])
    }
}
