#!/usr/bin/env python3
"""Reproducible evaluation & benchmark script for BioSense 2.0.

This script:
1. Reads the REAL held-out ESC-50 animal audio evaluation report
   (`research/evaluation/biosense-esc50-mlp-v1.json`) without modifying or
   fabricating any audio classification metrics.
2. Evaluates a reference Python mirror of BioSense 2.0's Dart detection filter
   (`BioSenseDetectionFilter`) and multi-object tracker (`MultiObjectTracker`)
   on deterministic, explicitly-labeled synthetic tracking & counting sequences.
3. Evaluates a reference Python mirror of BioSense 2.0's pure-Dart DSP
   `VoiceActivityDetector` on deterministic synthetic WAV-equivalent signals.
4. Explicitly marks unmeasured / unbundled subsystems (`visual_detection_on_device`,
   `pose_estimation`, real-microphone `audio_vad`) as pending or unbundled.
5. Writes `research/evaluation/biosense_v2_benchmark.json` and copies it to
   `apps/flutter_app/assets/reports/biosense-v2-benchmark.json`.
"""

from __future__ import annotations

import argparse
import cmath
from dataclasses import dataclass, field
import json
import math
from pathlib import Path
import shutil
from typing import Any


ROOT = Path(__file__).resolve().parents[1]
DEFAULT_ESC50_REPORT = ROOT / "research" / "evaluation" / "biosense-esc50-mlp-v1.json"
DEFAULT_OUTPUT_REPORT = ROOT / "research" / "evaluation" / "biosense_v2_benchmark.json"
DEFAULT_FLUTTER_ASSET_REPORT = (
    ROOT / "apps" / "flutter_app" / "assets" / "reports" / "biosense-v2-benchmark.json"
)

LIVING_ANIMAL_CLASSES = frozenset(
    {
        "bird",
        "cat",
        "dog",
        "horse",
        "sheep",
        "cow",
        "elephant",
        "bear",
        "zebra",
        "giraffe",
    }
)
SCREEN_CONTAINER_CLASSES = frozenset({"tv", "laptop", "cell phone"})


@dataclass(frozen=True)
class BioSenseBox:
    """2D bounding box in image pixel coordinates (never metric distance)."""

    left: float
    top: float
    right: float
    bottom: float

    @property
    def width(self) -> float:
        return max(0.0, self.right - self.left)

    @property
    def height(self) -> float:
        return max(0.0, self.bottom - self.top)

    @property
    def area(self) -> float:
        return self.width * self.height

    @property
    def center_x(self) -> float:
        return (self.left + self.right) / 2.0

    @property
    def center_y(self) -> float:
        return (self.top + self.bottom) / 2.0

    def iou_with(self, other: BioSenseBox) -> float:
        inter_left = max(self.left, other.left)
        inter_top = max(self.top, other.top)
        inter_right = min(self.right, other.right)
        inter_bottom = min(self.bottom, other.bottom)
        inter_w = max(0.0, inter_right - inter_left)
        inter_h = max(0.0, inter_bottom - inter_top)
        inter_area = inter_w * inter_h
        union_area = self.area + other.area - inter_area
        if union_area <= 0.0:
            return 0.0
        return inter_area / union_area

    def containment_ratio_in(self, container: BioSenseBox) -> float:
        if self.area <= 0.0:
            return 0.0
        inter_left = max(self.left, container.left)
        inter_top = max(self.top, container.top)
        inter_right = min(self.right, container.right)
        inter_bottom = min(self.bottom, container.bottom)
        inter_w = max(0.0, inter_right - inter_left)
        inter_h = max(0.0, inter_bottom - inter_top)
        return (inter_w * inter_h) / self.area

    def horizontal_position(self, image_width: int) -> str:
        if image_width <= 0:
            return "unknown"
        if self.center_x < image_width / 3.0:
            return "left"
        if self.center_x > image_width * 2.0 / 3.0:
            return "right"
        return "center"


@dataclass(frozen=True)
class RawDetection:
    label: str
    score: float
    left: float
    top: float
    right: float
    bottom: float


@dataclass(frozen=True)
class FilteredDetection:
    category: str
    model_class: str
    confidence: float
    box: BioSenseBox
    horizontal_position: str
    partial_visibility: bool


@dataclass(frozen=True)
class FilterResult:
    detections: list[FilteredDetection]
    suppressed_screen_detections: int
    suppressed_nms_detections: int
    ignored_unsupported_count: int


def category_for_class(raw_label: str) -> str | None:
    normalized = raw_label.strip().lower()
    if normalized == "person":
        return "person"
    if normalized in LIVING_ANIMAL_CLASSES:
        return "animal"
    return None


class BioSenseDetectionFilter:
    """Reference Python mirror of `BioSenseDetectionFilter` in `detection_filter.dart`."""

    def __init__(
        self,
        person_min_score: float = 0.45,
        animal_min_score: float = 0.40,
        screen_min_score: float = 0.40,
        min_box_dimension: float = 8.0,
        screen_containment_threshold: float = 0.70,
        border_margin_ratio: float = 0.02,
        border_margin_px: float = 4.0,
        iou_threshold: float = 0.45,
    ) -> None:
        self.person_min_score = person_min_score
        self.animal_min_score = animal_min_score
        self.screen_min_score = screen_min_score
        self.min_box_dimension = min_box_dimension
        self.screen_containment_threshold = screen_containment_threshold
        self.border_margin_ratio = border_margin_ratio
        self.border_margin_px = border_margin_px
        self.iou_threshold = iou_threshold

    def filter(
        self,
        objects: list[RawDetection],
        image_width: int,
        image_height: int,
    ) -> FilterResult:
        if image_width <= 0 or image_height <= 0 or not objects:
            return FilterResult([], 0, 0, 0)

        max_w = float(image_width)
        max_h = float(image_height)
        screen_boxes: list[BioSenseBox] = []
        living_candidates: list[tuple[str, str, float, BioSenseBox]] = []
        ignored_unsupported = 0

        for obj in objects:
            normalized = obj.label.strip().lower()
            if normalized in SCREEN_CONTAINER_CLASSES:
                if math.isfinite(obj.score) and obj.score >= self.screen_min_score:
                    clamped = self._clamp_box(obj, max_w, max_h)
                    if clamped is not None and clamped.area > 0.0:
                        screen_boxes.append(clamped)
                continue

            category = category_for_class(normalized)
            if category is None:
                ignored_unsupported += 1
                continue

            min_score = (
                self.person_min_score if category == "person" else self.animal_min_score
            )
            if not math.isfinite(obj.score) or obj.score < min_score:
                continue

            clamped = self._clamp_box(obj, max_w, max_h)
            if (
                clamped is None
                or clamped.width < self.min_box_dimension
                or clamped.height < self.min_box_dimension
            ):
                continue

            living_candidates.append((category, normalized, obj.score, clamped))

        suppressed_screens = 0
        after_screen_guard: list[tuple[str, str, float, BioSenseBox]] = []
        for candidate in living_candidates:
            box = candidate[3]
            if any(
                box.containment_ratio_in(screen) >= self.screen_containment_threshold
                for screen in screen_boxes
            ):
                suppressed_screens += 1
            else:
                after_screen_guard.append(candidate)

        after_screen_guard.sort(key=lambda c: c[2], reverse=True)

        suppressed_nms = 0
        kept: list[FilteredDetection] = []
        margin_x = max(self.border_margin_px, max_w * self.border_margin_ratio)
        margin_y = max(self.border_margin_px, max_h * self.border_margin_ratio)

        for category, model_class, confidence, box in after_screen_guard:
            if any(
                existing.model_class == model_class
                and existing.box.iou_with(box) >= self.iou_threshold
                for existing in kept
            ):
                suppressed_nms += 1
                continue

            partial_visibility = (
                box.left <= margin_x
                or (max_w - box.right) <= margin_x
                or box.top <= margin_y
                or (max_h - box.bottom) <= margin_y
            )
            kept.append(
                FilteredDetection(
                    category=category,
                    model_class=model_class,
                    confidence=confidence,
                    box=box,
                    horizontal_position=box.horizontal_position(image_width),
                    partial_visibility=partial_visibility,
                )
            )

        return FilterResult(
            detections=kept,
            suppressed_screen_detections=suppressed_screens,
            suppressed_nms_detections=suppressed_nms,
            ignored_unsupported_count=ignored_unsupported,
        )

    @staticmethod
    def _clamp_box(obj: RawDetection, max_w: float, max_h: float) -> BioSenseBox | None:
        left = min(max(float(obj.left), 0.0), max_w)
        top = min(max(float(obj.top), 0.0), max_h)
        right = min(max(float(obj.right), 0.0), max_w)
        bottom = min(max(float(obj.bottom), 0.0), max_h)
        if right <= left or bottom <= top:
            return None
        return BioSenseBox(left=left, top=top, right=right, bottom=bottom)


@dataclass
class _TrackState:
    category: str
    model_class: str
    confidence: float
    box: BioSenseBox
    horizontal_position: str
    first_detected_ms: int
    last_detected_ms: int
    partial_visibility: bool
    is_confirmed: bool
    track_id: str | None = None
    visibility_status: str = "visible"
    motion_status: str = "unknown"
    motion_direction: str = "unknown"
    hit_count: int = 1
    missed_frames: int = 0
    history: list[tuple[float, float, float]] = field(default_factory=list)

    def __post_init__(self) -> None:
        if not self.history:
            self.history.append((self.box.center_x, self.box.center_y, self.box.width))

    def predicted_box(self, max_w: float, max_h: float) -> BioSenseBox:
        if len(self.history) < 2:
            return self.box
        prev_cx, prev_cy, _ = self.history[-2]
        curr_cx, curr_cy, _ = self.history[-1]
        vx = curr_cx - prev_cx
        vy = curr_cy - prev_cy
        return BioSenseBox(
            left=min(max(self.box.left + vx, 0.0), max_w),
            top=min(max(self.box.top + vy, 0.0), max_h),
            right=min(max(self.box.right + vx, 0.0), max_w),
            bottom=min(max(self.box.bottom + vy, 0.0), max_h),
        )


@dataclass(frozen=True)
class TrackedEntity:
    track_id: str
    category: str
    model_class: str
    confidence: float
    box: BioSenseBox
    visibility_status: str
    motion_status: str
    motion_direction: str


@dataclass(frozen=True)
class TrackingSnapshot:
    entities: list[TrackedEntity]
    visible_people: int
    visible_animals: int
    active_track_count: int
    session_tracks_created: int
    suppressed_screen_detections: int
    suppressed_duplicate_detections: int


class MultiObjectTracker:
    """Reference Python mirror of `MultiObjectTracker` in `multi_object_tracker.dart`."""

    def __init__(
        self,
        min_hits_to_confirm: int = 2,
        max_missed_frames: int = 3,
        max_occlusion_age_ms: int = 1800,
        iou_match_threshold: float = 0.25,
        max_normalized_centroid_distance: float = 0.22,
        duplicate_iou_threshold: float = 0.55,
        center_history_limit: int = 6,
    ) -> None:
        self.min_hits_to_confirm = min_hits_to_confirm
        self.max_missed_frames = max_missed_frames
        self.max_occlusion_age_ms = max_occlusion_age_ms
        self.iou_match_threshold = iou_match_threshold
        self.max_normalized_centroid_distance = max_normalized_centroid_distance
        self.duplicate_iou_threshold = duplicate_iou_threshold
        self.center_history_limit = center_history_limit
        self._tracks: list[_TrackState] = []
        self._class_counters: dict[str, int] = {}
        self._session_tracks_created = 0

    def update(
        self,
        filtered: FilterResult,
        image_width: int,
        image_height: int,
        timestamp_ms: int,
    ) -> TrackingSnapshot:
        detections = filtered.detections
        safe_w = float(image_width) if image_width > 0 else 1.0
        safe_h = float(image_height) if image_height > 0 else 1.0

        candidates: list[tuple[float, int, int]] = []
        for ti, track in enumerate(self._tracks):
            pred_box = track.predicted_box(safe_w, safe_h)
            for di, det in enumerate(detections):
                if track.model_class != det.model_class:
                    continue
                iou = track.box.iou_with(det.box)
                pred_iou = pred_box.iou_with(det.box)
                last_dist = self._normalized_distance(
                    track.box.center_x,
                    track.box.center_y,
                    det.box.center_x,
                    det.box.center_y,
                    safe_w,
                    safe_h,
                )
                pred_dist = self._normalized_distance(
                    pred_box.center_x,
                    pred_box.center_y,
                    det.box.center_x,
                    det.box.center_y,
                    safe_w,
                    safe_h,
                )
                best_iou = max(iou, pred_iou)
                best_dist = min(last_dist, pred_dist)
                if (
                    best_iou >= self.iou_match_threshold
                    or best_dist <= self.max_normalized_centroid_distance
                ):
                    cost = pred_dist - pred_iou
                    candidates.append((cost, ti, di))

        candidates.sort(key=lambda item: item[0])

        matched_tracks: set[int] = set()
        matched_detections: set[int] = set()
        matched_track_detections: dict[int, int] = {}

        for _, ti, di in candidates:
            if ti in matched_tracks or di in matched_detections:
                continue
            matched_tracks.add(ti)
            matched_detections.add(di)
            matched_track_detections[ti] = di

        for ti, di in matched_track_detections.items():
            track = self._tracks[ti]
            det = detections[di]
            track.confidence = det.confidence
            track.box = det.box
            track.horizontal_position = det.horizontal_position
            track.last_detected_ms = timestamp_ms
            track.visibility_status = "visible"
            track.partial_visibility = det.partial_visibility
            track.missed_frames = 0
            track.hit_count += 1
            track.history.append((det.box.center_x, det.box.center_y, det.box.width))
            if len(track.history) > self.center_history_limit:
                track.history.pop(0)

            if not track.is_confirmed and track.hit_count >= self.min_hits_to_confirm:
                track.is_confirmed = True
                if track.track_id is None:
                    track.track_id = self._allocate_track_id(track.model_class)
                self._session_tracks_created += 1

            self._update_motion(track, image_width, image_height)

        surviving: list[_TrackState] = []
        for ti, track in enumerate(self._tracks):
            if ti in matched_tracks:
                surviving.append(track)
                continue
            if not track.is_confirmed:
                continue
            track.missed_frames += 1
            age_ms = timestamp_ms - track.last_detected_ms
            if track.missed_frames > self.max_missed_frames or age_ms > self.max_occlusion_age_ms:
                continue
            track.visibility_status = "occluded"
            track.motion_status = "unknown"
            track.motion_direction = "unknown"
            surviving.append(track)
        self._tracks = surviving

        suppressed_duplicates = 0
        for di, det in enumerate(detections):
            if di in matched_detections:
                continue
            overlaps_matched = any(
                detections[matched_track_detections[orig_ti]].model_class == det.model_class
                and detections[matched_track_detections[orig_ti]].box.iou_with(det.box)
                >= self.duplicate_iou_threshold
                for orig_ti in matched_tracks
            )
            if overlaps_matched:
                suppressed_duplicates += 1
                continue

            confirmed = self.min_hits_to_confirm <= 1
            assigned_id = None
            if confirmed:
                assigned_id = self._allocate_track_id(det.model_class)
                self._session_tracks_created += 1

            self._tracks.append(
                _TrackState(
                    category=det.category,
                    model_class=det.model_class,
                    confidence=det.confidence,
                    box=det.box,
                    horizontal_position=det.horizontal_position,
                    first_detected_ms=timestamp_ms,
                    last_detected_ms=timestamp_ms,
                    partial_visibility=det.partial_visibility,
                    is_confirmed=confirmed,
                    track_id=assigned_id,
                )
            )

        entities: list[TrackedEntity] = []
        visible_people = 0
        visible_animals = 0
        for track in self._tracks:
            if not track.is_confirmed or track.track_id is None:
                continue
            if track.visibility_status == "visible":
                if track.category == "person":
                    visible_people += 1
                else:
                    visible_animals += 1
            entities.append(
                TrackedEntity(
                    track_id=track.track_id,
                    category=track.category,
                    model_class=track.model_class,
                    confidence=track.confidence,
                    box=track.box,
                    visibility_status=track.visibility_status,
                    motion_status=track.motion_status,
                    motion_direction=track.motion_direction,
                )
            )

        return TrackingSnapshot(
            entities=entities,
            visible_people=visible_people,
            visible_animals=visible_animals,
            active_track_count=len(entities),
            session_tracks_created=self._session_tracks_created,
            suppressed_screen_detections=filtered.suppressed_screen_detections,
            suppressed_duplicate_detections=suppressed_duplicates,
        )

    def _allocate_track_id(self, model_class: str) -> str:
        next_idx = self._class_counters.get(model_class, 0) + 1
        self._class_counters[model_class] = next_idx
        display = (
            "Entity"
            if not model_class
            else f"{model_class[0].upper()}{model_class[1:]}"
        )
        return f"{display} #{next_idx}"

    @staticmethod
    def _normalized_distance(
        x1: float, y1: float, x2: float, y2: float, width: float, height: float
    ) -> float:
        dx = (x1 - x2) / width
        dy = (y1 - y2) / height
        return math.sqrt(dx * dx + dy * dy)

    @staticmethod
    def _update_motion(track: _TrackState, image_width: int, image_height: int) -> None:
        history = track.history
        if len(history) < 2 or image_width <= 0 or image_height <= 0:
            track.motion_status = "unknown"
            track.motion_direction = "unknown"
            return

        split = len(history) // 2
        old_slice = history[:split]
        new_slice = history[split:]
        old_cx = sum(s[0] for s in old_slice) / len(old_slice)
        old_cy = sum(s[1] for s in old_slice) / len(old_slice)
        new_cx = sum(s[0] for s in new_slice) / len(new_slice)
        new_cy = sum(s[1] for s in new_slice) / len(new_slice)
        avg_box_w = max(1.0, sum(s[2] for s in history) / len(history))

        dx_px = new_cx - old_cx
        dy_px = new_cy - old_cy
        norm_dx = dx_px / image_width
        norm_dy = dy_px / image_height
        box_norm_dx = dx_px / avg_box_w
        total_disp = math.sqrt(norm_dx * norm_dx + norm_dy * norm_dy)

        if total_disp < 0.015 and abs(box_norm_dx) < 0.08:
            track.motion_status = "stationary"
            track.motion_direction = "stationary"
            return

        track.motion_status = "moving"
        if norm_dx <= -0.012 or box_norm_dx <= -0.06:
            track.motion_direction = "left"
        elif norm_dx >= 0.012 or box_norm_dx >= 0.06:
            track.motion_direction = "right"
        else:
            track.motion_direction = "unknown"


@dataclass(frozen=True)
class GroundTruthObject:
    gt_id: str
    model_class: str
    box: BioSenseBox


@dataclass(frozen=True)
class SyntheticFrame:
    timestamp_ms: int
    raw_detections: list[RawDetection]
    ground_truth: list[GroundTruthObject]


@dataclass(frozen=True)
class SyntheticSequence:
    sequence_id: str
    description: str
    image_width: int
    image_height: int
    frames: list[SyntheticFrame]


def build_synthetic_tracking_sequences() -> list[SyntheticSequence]:
    """Builds 8 deterministic synthetic multi-object tracking & counting scenarios."""
    w, h = 640, 480
    dt = 200

    # 1. Empty scene (including unsupported non-living objects)
    seq_empty = SyntheticSequence(
        sequence_id="empty_scene",
        description="Empty room with non-living objects only (chair, bottle)",
        image_width=w,
        image_height=h,
        frames=[
            SyntheticFrame(
                timestamp_ms=i * dt,
                raw_detections=[
                    RawDetection("chair", 0.85, 50, 120, 180, 340),
                    RawDetection("bottle", 0.72, 300, 200, 340, 290),
                ],
                ground_truth=[],
            )
            for i in range(6)
        ],
    )

    # 2. Single person moving left-to-right
    seq_single = SyntheticSequence(
        sequence_id="single_person",
        description="Single person walking left-to-right across 10 frames",
        image_width=w,
        image_height=h,
        frames=[
            SyntheticFrame(
                timestamp_ms=i * dt,
                raw_detections=[
                    RawDetection(
                        "person",
                        0.90,
                        80 + i * 28,
                        100,
                        180 + i * 28,
                        380,
                    )
                ],
                ground_truth=[
                    GroundTruthObject(
                        "gt_person_1",
                        "person",
                        BioSenseBox(80 + i * 28, 100, 180 + i * 28, 380),
                    )
                ],
            )
            for i in range(10)
        ],
    )

    # 3. Multi-person (3 stationary/slightly-jittering people)
    seq_multi = SyntheticSequence(
        sequence_id="multi_person",
        description="Three people simultaneously visible across left, center, and right",
        image_width=w,
        image_height=h,
        frames=[
            SyntheticFrame(
                timestamp_ms=i * dt,
                raw_detections=[
                    RawDetection("person", 0.91, 40 + (i % 2) * 2, 90, 140 + (i % 2) * 2, 380),
                    RawDetection("person", 0.88, 270, 80 + (i % 2) * 2, 370, 370 + (i % 2) * 2),
                    RawDetection("person", 0.86, 500 - (i % 2) * 2, 95, 595 - (i % 2) * 2, 385),
                ],
                ground_truth=[
                    GroundTruthObject("gt_p1", "person", BioSenseBox(40, 90, 140, 380)),
                    GroundTruthObject("gt_p2", "person", BioSenseBox(270, 80, 370, 370)),
                    GroundTruthObject("gt_p3", "person", BioSenseBox(500, 95, 595, 385)),
                ],
            )
            for i in range(8)
        ],
    )

    # 4. Mixed people + animals
    seq_mixed = SyntheticSequence(
        sequence_id="mixed_people_animals",
        description="Two people with one dog and one cat visible across 8 frames",
        image_width=w,
        image_height=h,
        frames=[
            SyntheticFrame(
                timestamp_ms=i * dt,
                raw_detections=[
                    RawDetection("person", 0.92, 60 + i * 4, 70, 160 + i * 4, 380),
                    RawDetection("person", 0.89, 440 - i * 3, 75, 540 - i * 3, 385),
                    RawDetection("dog", 0.84, 210 + i * 5, 280, 310 + i * 5, 400),
                    RawDetection("cat", 0.78, 340, 310, 410, 410),
                ],
                ground_truth=[
                    GroundTruthObject(
                        "gt_p1", "person", BioSenseBox(60 + i * 4, 70, 160 + i * 4, 380)
                    ),
                    GroundTruthObject(
                        "gt_p2", "person", BioSenseBox(440 - i * 3, 75, 540 - i * 3, 385)
                    ),
                    GroundTruthObject(
                        "gt_dog_1", "dog", BioSenseBox(210 + i * 5, 280, 310 + i * 5, 400)
                    ),
                    GroundTruthObject("gt_cat_1", "cat", BioSenseBox(340, 310, 410, 410)),
                ],
            )
            for i in range(8)
        ],
    )

    # 5. Crossing tracks (two people passing in opposite directions)
    crossing_frames: list[SyntheticFrame] = []
    for i in range(10):
        # Person A walks left->right in upper-mid band; Person B walks right->left in lower-mid band
        # so they pass horizontally at frame 4-5 while velocity prediction keeps identities separated.
        ax1 = 90.0 + i * 42.0
        bx1 = 490.0 - i * 42.0
        box_a = BioSenseBox(ax1, 80.0, ax1 + 85.0, 290.0)
        box_b = BioSenseBox(bx1, 175.0, bx1 + 85.0, 395.0)
        crossing_frames.append(
            SyntheticFrame(
                timestamp_ms=i * dt,
                raw_detections=[
                    RawDetection("person", 0.90, box_a.left, box_a.top, box_a.right, box_a.bottom),
                    RawDetection("person", 0.89, box_b.left, box_b.top, box_b.right, box_b.bottom),
                ],
                ground_truth=[
                    GroundTruthObject("gt_cross_a", "person", box_a),
                    GroundTruthObject("gt_cross_b", "person", box_b),
                ],
            )
        )
    seq_crossing = SyntheticSequence(
        sequence_id="crossing_tracks",
        description="Two people walking in opposite horizontal directions and crossing paths",
        image_width=w,
        image_height=h,
        frames=crossing_frames,
    )

    # 6. Temporary 2-frame occlusion (frames 4 & 5 missing, track preserved)
    occlusion_frames: list[SyntheticFrame] = []
    for i in range(10):
        visible = i not in (4, 5)
        box = BioSenseBox(220.0 + i * 4.0, 90.0, 330.0 + i * 4.0, 390.0)
        occlusion_frames.append(
            SyntheticFrame(
                timestamp_ms=i * dt,
                raw_detections=(
                    [RawDetection("person", 0.91, box.left, box.top, box.right, box.bottom)]
                    if visible
                    else []
                ),
                ground_truth=(
                    [GroundTruthObject("gt_occluded_p1", "person", box)] if visible else []
                ),
            )
        )
    seq_occlusion = SyntheticSequence(
        sequence_id="temporary_2_frame_occlusion",
        description="Person occluded for 2 frames (<= maxMissedFrames=3) and re-identified cleanly",
        image_width=w,
        image_height=h,
        frames=occlusion_frames,
    )

    # 7. Duplicate overlapping boxes on the same person
    seq_duplicates = SyntheticSequence(
        sequence_id="duplicate_overlapping_boxes",
        description="Duplicate overlapping boxes around a single person suppressed by NMS/tracker",
        image_width=w,
        image_height=h,
        frames=[
            SyntheticFrame(
                timestamp_ms=i * dt,
                raw_detections=[
                    RawDetection("person", 0.93, 220, 90, 340, 390),
                    # High-IoU duplicate (>0.45) suppressed by NMS
                    RawDetection("person", 0.74, 228, 95, 345, 392),
                    # Shifted overlapping duplicate (~0.56 IoU)
                    RawDetection("person", 0.68, 250, 95, 370, 395),
                ],
                ground_truth=[
                    GroundTruthObject("gt_single_dup", "person", BioSenseBox(220, 90, 340, 390))
                ],
            )
            for i in range(8)
        ],
    )

    # 8. Screen-contained photo suppression (tv containing person + dog, plus 1 real person)
    seq_screen = SyntheticSequence(
        sequence_id="screen_contained_photo_suppression",
        description="TV screen containing person & dog detections suppressed while real person counts",
        image_width=w,
        image_height=h,
        frames=[
            SyntheticFrame(
                timestamp_ms=i * dt,
                raw_detections=[
                    RawDetection("tv", 0.87, 40, 60, 260, 260),
                    RawDetection("person", 0.88, 70, 80, 230, 240),
                    RawDetection("dog", 0.81, 90, 130, 210, 235),
                    RawDetection("person", 0.92, 390, 90, 510, 400),
                ],
                ground_truth=[
                    GroundTruthObject("gt_real_person", "person", BioSenseBox(390, 90, 510, 400))
                ],
            )
            for i in range(6)
        ],
    )

    return [
        seq_empty,
        seq_single,
        seq_multi,
        seq_mixed,
        seq_crossing,
        seq_occlusion,
        seq_duplicates,
        seq_screen,
    ]


def evaluate_tracking_sequences(
    sequences: list[SyntheticSequence] | None = None,
) -> dict[str, Any]:
    """Runs the BioSense 2.0 filter + tracker on synthetic sequences and computes metrics."""
    seqs = sequences if sequences is not None else build_synthetic_tracking_sequences()

    total_frames = 0
    total_abs_error = 0
    exact_count_frames = 0
    overcount_frames = 0
    undercount_frames = 0

    total_tp = 0
    total_fp = 0
    total_fn = 0
    total_id_switches = 0
    total_fragmentation = 0
    total_suppressed_screen = 0
    total_suppressed_nms = 0
    total_suppressed_dup = 0

    per_sequence_results: list[dict[str, Any]] = []

    for seq in seqs:
        det_filter = BioSenseDetectionFilter()
        tracker = MultiObjectTracker()

        seq_frames = len(seq.frames)
        seq_abs_error = 0
        seq_exact = 0
        seq_tp = 0
        seq_fp = 0
        seq_fn = 0
        seq_id_switches = 0
        seq_fragmentation = 0
        seq_suppressed_screen = 0
        seq_suppressed_nms = 0
        seq_suppressed_dup = 0

        # Track history per gt_id across visible frames: list of matched track_id or None
        gt_match_history: dict[str, list[str | None]] = {}

        for frame in seq.frames:
            filtered = det_filter.filter(
                frame.raw_detections, seq.image_width, seq.image_height
            )
            snapshot = tracker.update(
                filtered, seq.image_width, seq.image_height, frame.timestamp_ms
            )

            seq_suppressed_screen += snapshot.suppressed_screen_detections
            seq_suppressed_nms += filtered.suppressed_nms_detections
            seq_suppressed_dup += snapshot.suppressed_duplicate_detections

            pred_visible = [
                e for e in snapshot.entities if e.visibility_status == "visible"
            ]
            pred_count = snapshot.visible_people + snapshot.visible_animals
            gt_count = len(frame.ground_truth)

            err = abs(pred_count - gt_count)
            seq_abs_error += err
            if err == 0:
                seq_exact += 1
            elif pred_count > gt_count:
                overcount_frames += 1
            else:
                undercount_frames += 1

            # Greedy IoU matching between predicted visible entities and GT objects (IoU >= 0.30)
            pairs: list[tuple[float, int, int]] = []
            for gi, gt in enumerate(frame.ground_truth):
                for pi, pred in enumerate(pred_visible):
                    if gt.model_class != pred.model_class:
                        continue
                    iou = gt.box.iou_with(pred.box)
                    if iou >= 0.30:
                        pairs.append((iou, gi, pi))
            pairs.sort(key=lambda x: x[0], reverse=True)

            matched_gt: dict[int, int] = {}
            matched_pred: set[int] = set()
            for _, gi, pi in pairs:
                if gi in matched_gt or pi in matched_pred:
                    continue
                matched_gt[gi] = pi
                matched_pred.add(pi)

            tp = len(matched_gt)
            fp = len(pred_visible) - tp
            fn = len(frame.ground_truth) - tp
            seq_tp += tp
            seq_fp += fp
            seq_fn += fn

            for gi, gt in enumerate(frame.ground_truth):
                history = gt_match_history.setdefault(gt.gt_id, [])
                if gi in matched_gt:
                    history.append(pred_visible[matched_gt[gi]].track_id)
                else:
                    history.append(None)

        for history in gt_match_history.values():
            prev_matched_id: str | None = None
            seen_first_match = False
            in_gap = False
            for tid in history:
                if tid is not None:
                    if prev_matched_id is not None and tid != prev_matched_id:
                        seq_id_switches += 1
                    if seen_first_match and in_gap:
                        seq_fragmentation += 1
                    prev_matched_id = tid
                    seen_first_match = True
                    in_gap = False
                elif seen_first_match:
                    in_gap = True

        seq_prec = seq_tp / (seq_tp + seq_fp) if (seq_tp + seq_fp) > 0 else 1.0
        seq_rec = seq_tp / (seq_tp + seq_fn) if (seq_tp + seq_fn) > 0 else 1.0
        seq_f1 = (
            (2.0 * seq_prec * seq_rec / (seq_prec + seq_rec))
            if (seq_prec + seq_rec) > 0
            else (1.0 if seq_tp == 0 and seq_fp == 0 and seq_fn == 0 else 0.0)
        )

        per_sequence_results.append(
            {
                "id": seq.sequence_id,
                "description": seq.description,
                "frames": seq_frames,
                "mean_absolute_count_error": seq_abs_error / seq_frames,
                "count_accuracy": seq_exact / seq_frames,
                "id_switches": seq_id_switches,
                "track_fragmentation": seq_fragmentation,
                "association_f1": seq_f1,
                "suppressed_screen_detections": seq_suppressed_screen,
                "suppressed_nms_detections": seq_suppressed_nms,
                "suppressed_duplicate_detections": seq_suppressed_dup,
            }
        )

        total_frames += seq_frames
        total_abs_error += seq_abs_error
        exact_count_frames += seq_exact
        total_tp += seq_tp
        total_fp += seq_fp
        total_fn += seq_fn
        total_id_switches += seq_id_switches
        total_fragmentation += seq_fragmentation
        total_suppressed_screen += seq_suppressed_screen
        total_suppressed_nms += seq_suppressed_nms
        total_suppressed_dup += seq_suppressed_dup

    assoc_precision = (
        total_tp / (total_tp + total_fp) if (total_tp + total_fp) > 0 else 1.0
    )
    assoc_recall = (
        total_tp / (total_tp + total_fn) if (total_tp + total_fn) > 0 else 1.0
    )
    assoc_f1 = (
        2.0 * assoc_precision * assoc_recall / (assoc_precision + assoc_recall)
        if (assoc_precision + assoc_recall) > 0
        else 0.0
    )

    return {
        "benchmark_label": (
            "Synthetic multi-object tracking & counting benchmark (not real camera footage)"
        ),
        "data_is_synthetic": True,
        "sequence_count": len(seqs),
        "total_frames": total_frames,
        "counting": {
            "mean_absolute_count_error": total_abs_error / total_frames,
            "count_accuracy": exact_count_frames / total_frames,
            "overcount_rate": overcount_frames / total_frames,
            "undercount_rate": undercount_frames / total_frames,
        },
        "tracking": {
            "id_switches": total_id_switches,
            "track_fragmentation": total_fragmentation,
            "association_precision": assoc_precision,
            "association_recall": assoc_recall,
            "association_f1": assoc_f1,
        },
        "guards": {
            "suppressed_screen_detections": total_suppressed_screen,
            "suppressed_nms_detections": total_suppressed_nms,
            "suppressed_duplicate_detections": total_suppressed_dup,
        },
        "sequences": per_sequence_results,
    }


def _radix2_fft(samples: list[complex]) -> list[complex]:
    n = len(samples)
    if n <= 1:
        return samples
    even = _radix2_fft(samples[0::2])
    odd = _radix2_fft(samples[1::2])
    out = [0j] * n
    for k in range(n // 2):
        twiddle = cmath.exp(-2j * math.pi * k / n) * odd[k]
        out[k] = even[k] + twiddle
        out[k + n // 2] = even[k] - twiddle
    return out


def detect_voice_activity_dsp(
    samples: list[float],
    sample_rate: int = 8000,
    speech_low_hz: float = 300.0,
    speech_high_hz: float = 3400.0,
    min_speech_band_ratio: float = 0.55,
    min_speech_frame_ratio: float = 0.20,
    min_peak_rms_db: float = -45.0,
    silence_rms_db_threshold: float = -55.0,
) -> dict[str, Any]:
    """Reference Python mirror of `VoiceActivityDetector.detect` in `voice_activity_detector.dart`."""
    frame_size = round(sample_rate * 0.025)
    hop = max(1, round(sample_rate * 0.010))
    if sample_rate <= 0 or frame_size < 16 or len(samples) < frame_size:
        return {
            "status": "uncertain",
            "speech_frame_ratio": 0.0,
            "peak_rms_db": -120.0,
            "mean_rms_db": -120.0,
            "analyzed_frames": 0,
        }

    nfft = 1 << (int(math.floor(math.log2(frame_size - 1))) + 1)
    window = [
        0.54 - 0.46 * math.cos(2.0 * math.pi * i / (frame_size - 1))
        for i in range(frame_size)
    ]

    frame_rms_db: list[float] = []
    frame_band_ratios: list[float] = []
    frame_zcr_hz: list[float] = []

    nyquist_bins = nfft // 2
    start = 0
    while start + frame_size <= len(samples):
        sum_sq = 0.0
        crossings = 0
        prev = samples[start]
        for i in range(frame_size):
            s = samples[start + i]
            sum_sq += s * s
            if i > 0 and ((prev >= 0.0 and s < 0.0) or (prev < 0.0 and s >= 0.0)):
                crossings += 1
            prev = s

        rms = math.sqrt(sum_sq / frame_size)
        rms_db = 20.0 * math.log10(max(rms, 1e-6))
        zcr_hz = crossings * sample_rate / (2.0 * (frame_size - 1))

        padded = [0j] * nfft
        for i in range(frame_size):
            padded[i] = complex(samples[start + i] * window[i], 0.0)
        spectrum = _radix2_fft(padded)

        total_energy = 0.0
        speech_energy = 0.0
        for k in range(1, nyquist_bins + 1):
            power = spectrum[k].real ** 2 + spectrum[k].imag ** 2
            total_energy += power
            freq = k * sample_rate / nfft
            if speech_low_hz <= freq <= speech_high_hz:
                speech_energy += power

        band_ratio = speech_energy / total_energy if total_energy > 1e-12 else 0.0
        frame_rms_db.append(rms_db)
        frame_band_ratios.append(band_ratio)
        frame_zcr_hz.append(zcr_hz)
        start += hop

    analyzed_frames = len(frame_rms_db)
    sorted_db = sorted(frame_rms_db)
    noise_floor_db = sorted_db[int(len(sorted_db) * 0.15)]
    peak_rms_db = sorted_db[-1]
    mean_rms_db = sum(frame_rms_db) / analyzed_frames

    active_speech_frames = 0
    low_snr_speech_frames = 0
    for db, band_ratio, zcr_hz in zip(frame_rms_db, frame_band_ratios, frame_zcr_hz):
        plausible = (
            band_ratio >= min_speech_band_ratio and 50.0 <= zcr_hz <= 4500.0
        )
        if not plausible:
            continue
        above_noise_floor = noise_floor_db >= min_peak_rms_db or db > noise_floor_db + 6.0
        if db > -48.0 and above_noise_floor:
            active_speech_frames += 1
        elif db > silence_rms_db_threshold:
            low_snr_speech_frames += 1

    speech_frame_ratio = active_speech_frames / analyzed_frames
    low_snr_ratio = low_snr_speech_frames / analyzed_frames

    if peak_rms_db <= silence_rms_db_threshold:
        status = "no_speech"
    elif analyzed_frames < 5:
        status = "uncertain"
    elif speech_frame_ratio >= min_speech_frame_ratio and peak_rms_db > min_peak_rms_db:
        status = "speech_detected"
    elif speech_frame_ratio > 0.05 or low_snr_ratio >= 0.10:
        status = "uncertain"
    else:
        status = "no_speech"

    return {
        "status": status,
        "speech_frame_ratio": speech_frame_ratio,
        "peak_rms_db": peak_rms_db,
        "mean_rms_db": mean_rms_db,
        "analyzed_frames": analyzed_frames,
    }


def evaluate_synthetic_vad_dsp() -> dict[str, Any]:
    """Verifies the pure-DSP VAD baseline on deterministic synthetic audio waveforms."""
    rate = 8000
    n_samples = int(0.5 * rate)

    cases = [
        (
            "silence_zero_signal",
            "no_speech",
            [0.0] * n_samples,
        ),
        (
            "speech_band_harmonic_1000hz",
            "speech_detected",
            [
                0.15 * math.sin(2.0 * math.pi * 450.0 * i / rate)
                + 0.15 * math.sin(2.0 * math.pi * 1050.0 * i / rate)
                + 0.10 * math.sin(2.0 * math.pi * 1850.0 * i / rate)
                for i in range(n_samples)
            ],
        ),
        (
            "high_freq_non_speech_3800hz",
            "no_speech",
            [0.25 * math.sin(2.0 * math.pi * 3800.0 * i / rate) for i in range(n_samples)],
        ),
        (
            "low_freq_rumble_100hz",
            "no_speech",
            [0.25 * math.sin(2.0 * math.pi * 100.0 * i / rate) for i in range(n_samples)],
        ),
    ]

    details: list[dict[str, Any]] = []
    passed = 0
    for case_id, expected, waveform in cases:
        out = detect_voice_activity_dsp(waveform, sample_rate=rate)
        ok = out["status"] == expected
        if ok:
            passed += 1
        details.append(
            {
                "id": case_id,
                "expected": expected,
                "observed": out["status"],
                "passed": ok,
                "speech_frame_ratio": out["speech_frame_ratio"],
                "peak_rms_db": out["peak_rms_db"],
                "analyzed_frames": out["analyzed_frames"],
            }
        )

    return {
        "benchmark_label": (
            "Synthetic DSP voice activity verification (not real mobile microphone recordings)"
        ),
        "data_is_synthetic": True,
        "cases_evaluated": len(cases),
        "cases_passed": passed,
        "details": details,
    }


def load_esc50_summary(esc50_report_path: Path) -> dict[str, Any]:
    """Reads the real committed held-out ESC-50 evaluation report."""
    raw = json.loads(esc50_report_path.read_text(encoding="utf-8"))
    test = raw["test"]
    split = raw["split"]
    labels = [str(label) for label in test["labels"]]
    precisions = [float(v) for v in test["precision"]]
    recalls = [float(v) for v in test["recall"]]
    f1s = [float(v) for v in test["f1"]]

    per_class = [
        {
            "label": labels[i],
            "precision": precisions[i],
            "recall": recalls[i],
            "f1": f1s[i],
        }
        for i in range(len(labels))
    ]

    return {
        "experiment_id": raw["experiment_id"],
        "model_version": raw["configuration"]["model"]["model_version"],
        "data_is_synthetic": bool(raw.get("data_is_synthetic", False)),
        "dataset_source": raw["dataset_source"],
        "license": "CC BY-NC 3.0 (non-commercial research only)",
        "train_samples": int(split["train_samples"]),
        "val_samples": int(split["val_samples"]),
        "test_samples": int(test["samples"]),
        "accuracy": float(test["accuracy"]),
        "macro_f1": float(test["macro_f1"]),
        "per_class": per_class,
        "source_report": str(esc50_report_path.relative_to(ROOT))
        if esc50_report_path.is_relative_to(ROOT)
        else str(esc50_report_path),
    }


def build_benchmark_report(esc50_report_path: Path) -> dict[str, Any]:
    """Builds the complete BioSense 2.0 subsystem evaluation report."""
    esc50 = load_esc50_summary(esc50_report_path)
    tracking = evaluate_tracking_sequences()
    vad = evaluate_synthetic_vad_dsp()

    return {
        "schema": "biosense_v2_benchmark_v1",
        "benchmark_id": "biosense-v2-multimodal-benchmark",
        "generated_by": "scripts/evaluate_biosense_v2.py",
        "audio_esc50_is_synthetic": esc50["data_is_synthetic"],
        "data_is_synthetic_for_tracking": True,
        "subsystem_status": {
            "audio_esc50_classification": "held_out_esc50_evaluated_experimental",
            "audio_yamnet_classification": "yamnet_521_bundled_mobile_eval_pending",
            "counting_and_tracking": "synthetic_sequence_evaluated_real_video_pending",
            "audio_vad": "synthetic_dsp_verified_real_mobile_pending",
            "visual_detection_on_device": "not_measured_device_and_annotated_mobile_set_pending",
            "pose_estimation": "pose_landmarker_lite_bundled_mobile_eval_pending",
        },
        "honesty_notes": [
            "ESC-50 metrics come from the real held-out 83-clip test split (CC BY-NC 3.0 non-commercial research).",
            "YAMNet (521 AudioSet classes, Apache 2.0) is bundled via Android TFLite; mobile accuracy is unmeasured until device evaluation.",
            "Counting and tracking metrics are evaluated on deterministic synthetic sequences, not local mobile camera video.",
            "Visual detection precision/recall/mAP on mobile camera footage is unmeasured until an annotated device test set is collected.",
            "Voice activity detection is a pure-DSP baseline verified on synthetic signals; real mobile microphone validation is pending.",
            "MediaPipe Pose Landmarker Lite (Apache 2.0) is bundled for coarse standing/sitting/other posture; mobile pose accuracy is unmeasured until device evaluation.",
        ],
        "audio_esc50": esc50,
        "synthetic_tracking_and_counting": tracking,
        "synthetic_vad_dsp": vad,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Evaluate BioSense 2.0 subsystems and export benchmark JSON."
    )
    parser.add_argument(
        "--esc50-report",
        type=Path,
        default=DEFAULT_ESC50_REPORT,
        help="Path to committed biosense-esc50-mlp-v1.json report.",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=DEFAULT_OUTPUT_REPORT,
        help="Path to write research/evaluation/biosense_v2_benchmark.json.",
    )
    parser.add_argument(
        "--flutter-asset",
        type=Path,
        default=DEFAULT_FLUTTER_ASSET_REPORT,
        help="Path to copy benchmark JSON for Flutter Research Lab asset.",
    )
    args = parser.parse_args(argv)

    report = build_benchmark_report(args.esc50_report)
    rendered = json.dumps(report, indent=2) + "\n"

    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(rendered, encoding="utf-8")

    if args.flutter_asset is not None:
        args.flutter_asset.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(args.output, args.flutter_asset)

    counting = report["synthetic_tracking_and_counting"]["counting"]
    tracking = report["synthetic_tracking_and_counting"]["tracking"]
    esc50 = report["audio_esc50"]
    vad = report["synthetic_vad_dsp"]
    print(
        f"BioSense 2.0 benchmark written to {args.output} "
        f"(ESC-50 acc={esc50['accuracy']:.4f}, macro_f1={esc50['macro_f1']:.4f}, "
        f"test_samples={esc50['test_samples']}; "
        f"synthetic tracking MAE={counting['mean_absolute_count_error']:.4f}, "
        f"assoc_f1={tracking['association_f1']:.4f}, "
        f"id_switches={tracking['id_switches']}; "
        f"VAD DSP={vad['cases_passed']}/{vad['cases_evaluated']})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
