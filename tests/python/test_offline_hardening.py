"""Offline ISL fallback: dropout interpolation, normalization, strict OOV gate."""

import unittest

from neurosense_isl.multimodal_features import (
    UpperBodyPoseObservation,
    extract_multimodal_frame,
)
from neurosense_isl.offline_hardening import (
    interpolate_hand_dropouts,
    strict_oov_gate,
)


def make_frames(count=7, hand_count=2):
    frames = []
    for i in range(count):
        frame = [float(i) / 10.0] * 86
        frame[84] = 1.0 if hand_count >= 1 else 0.0
        frame[85] = 1.0 if hand_count >= 2 else 0.0
        frames.append(frame)
    return frames


def drop_hands(frames, indexes, hand="both"):
    for index in indexes:
        if hand in ("both", "left"):
            frames[index][84] = 0.0
        if hand in ("both", "right"):
            frames[index][85] = 0.0


class DropoutInterpolationTests(unittest.TestCase):
    def test_one_to_three_frame_dropouts_are_interpolated(self):
        frames = make_frames()
        original = [list(frame) for frame in frames]
        drop_hands(frames, [2, 3, 4])
        repaired = interpolate_hand_dropouts(frames)
        self.assertFalse(repaired.paused)
        self.assertEqual(repaired.repaired_frames, 6)
        self.assertEqual(repaired.hand_counts, [2] * 7)
        for index in (2, 3, 4):
            alpha = (index - 1) / 4.0  # anchors at frames 1 and 5
            expected = original[1][0] * (1 - alpha) + original[5][0] * alpha
            self.assertAlmostEqual(repaired.frames[index][0], expected, places=6)
        # Input rows are never mutated.
        self.assertEqual(frames[2][84], 0.0)

    def test_single_hand_dropout_interpolates_only_that_hand(self):
        frames = make_frames()
        drop_hands(frames, [3], hand="left")
        repaired = interpolate_hand_dropouts(frames)
        self.assertEqual(repaired.repaired_frames, 1)
        self.assertEqual(repaired.hand_counts[3], 2)
        self.assertAlmostEqual(repaired.frames[3][0], (frames[2][0] + frames[4][0]) / 2)

    def test_leading_or_trailing_dropout_is_not_invented(self):
        frames = make_frames()
        drop_hands(frames, [0, 6])
        repaired = interpolate_hand_dropouts(frames)
        self.assertEqual(repaired.repaired_frames, 0)
        self.assertEqual(repaired.hand_counts[0], 0)

    def test_long_dropout_pauses_inference_window(self):
        frames = make_frames()
        drop_hands(frames, [1, 2, 3, 4, 5, 6])
        repaired = interpolate_hand_dropouts(frames)
        self.assertTrue(repaired.paused)

    def test_window_without_hands_pauses(self):
        repaired = interpolate_hand_dropouts(make_frames(hand_count=0))
        self.assertTrue(repaired.paused)


class NormalizationTests(unittest.TestCase):
    def test_pose_features_are_invariant_to_camera_distance(self):
        def pose(scale):
            def point(x, y):
                return (0.5 + (x - 0.5) * scale, 0.5 + (y - 0.5) * scale)

            points = tuple(
                point(*p)
                for p in (
                    (0.5, 0.4),  # nose
                    (0.4, 0.5),  # left shoulder
                    (0.6, 0.5),  # right shoulder
                    (0.3, 0.6),  # left elbow
                    (0.7, 0.6),  # right elbow
                    (0.35, 0.55),
                    (0.65, 0.55),
                    (0.45, 0.75),
                    (0.55, 0.75),
                )
            )
            return UpperBodyPoseObservation(points=points, visibility=(1.0,) * 9)

        near = extract_multimodal_frame([], pose(1.0))
        far = extract_multimodal_frame([], pose(2.0))
        self.assertTrue(near.pose_valid)
        self.assertTrue(far.pose_valid)
        for index in range(93, 111):
            self.assertAlmostEqual(near.features[index], far.features[index], places=5)


class StrictOOVGateTests(unittest.TestCase):
    def test_accepts_strong_prediction_with_two_window_consensus(self):
        result = strict_oov_gate([0.91, 0.40, 0.05], 7, [7])
        self.assertTrue(result.accepted)
        self.assertEqual(result.reason, "accepted")

    def test_rejects_low_top1(self):
        self.assertEqual(strict_oov_gate([0.70, 0.20], 7, [7]).reason, "low_top1")

    def test_rejects_narrow_margin(self):
        self.assertEqual(strict_oov_gate([0.90, 0.70], 7, [7]).reason, "low_margin")

    def test_rejects_missing_temporal_consensus(self):
        self.assertEqual(
            strict_oov_gate([0.95, 0.50], 7, [3]).reason, "no_temporal_consensus"
        )
        self.assertEqual(
            strict_oov_gate([0.95, 0.50], 7, []).reason, "no_temporal_consensus"
        )

    def test_three_window_consensus_requires_two_prior_winners(self):
        self.assertFalse(strict_oov_gate([0.95, 0.5], 7, [7], consensus_windows=3).accepted)
        self.assertTrue(
            strict_oov_gate([0.95, 0.5], 7, [7, 7], consensus_windows=3).accepted
        )


if __name__ == "__main__":
    unittest.main()
