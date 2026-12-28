"""Small deterministic playback tests. Does not open a player or use the GPU."""
from pathlib import Path
import runpy
import unittest

try:
    import vapoursynth as vs
except ImportError:
    vs = None


@unittest.skipIf(vs is None, 'Optional VapourSynth runtime required')
class LiveRemaster(unittest.TestCase):
    def setUp(self):
        self.api = runpy.run_path(str(
            Path(__file__).resolve().parents[1] / 'assets/anime4k/Remaster.vpy'))

    def test_work_budgets(self):
        size = self.api['work_size']
        for model, max_pixels in [('cugan', 448 * 252), ('animeVideoV2', 640 * 360)]:
            for w, h in [(1280, 720), (848, 480), (640, 360), (360, 480)]:
                small = size(w, h, 'performance', model)
                medium = size(w, h, 'balanced', model)
                self.assertLessEqual(small[0] * small[1], medium[0] * medium[1])
                self.assertLessEqual(medium[0] * medium[1], max_pixels)
                self.assertEqual(size(w, h, 'quality', model), (w, h))
                self.assertEqual(size(w, h, None, model), (w, h))
                self.assertFalse(any(x % 2 for x in (*small, *medium)))
            self.assertEqual(size(128, 96, 'performance', model), (128, 96))

    def test_cached_frames_preserve_time_and_chroma(self):
        def still(chroma):
            return vs.core.std.BlankClip(width=128, height=96, format=vs.YUV420P8,
                                         length=4, color=[75, chroma, 130])
        clip = still(118) + still(119) + still(118)
        calls = []

        def stamp(n, f):
            frame = f.copy()
            frame.props['FrameIndex'] = n
            return frame

        def process(n, f):
            calls.append(n)
            return f

        src = clip.std.ModifyFrame(clips=clip, selector=stamp)
        processed = src.std.ModifyFrame(clips=src, selector=process)
        result = self.api['reuse_identical'](src, processed).std.CopyFrameProps(src)
        for n in range(12):
            with result.get_frame(n) as frame:
                self.assertEqual(frame.props['FrameIndex'], n)
                self.assertEqual(bytes(frame[1])[0], 119 if 4 <= n < 8 else 118)
        self.assertEqual(calls, [0, 4, 8])


if __name__ == '__main__':
    unittest.main()
