import 'dart:math' as math;

import 'package:flutter/rendering.dart';

import '../../../core/theme/app_tokens.dart';
import '../domain/biosense_entity.dart';

/// Paints bounding boxes, anonymous session-local track IDs, class labels,
/// and optional confidence pills for BioSense 2.0 living-being detections.
class BioSenseOverlayPainter extends CustomPainter {
  const BioSenseOverlayPainter({
    required this.entities,
    required this.imageSize,
    this.showConfidence = true,
    this.mirror = false,
  });

  final List<BioSenseEntity> entities;
  final Size imageSize;
  final bool showConfidence;
  final bool mirror;

  static const Color personColor = Color(0xFF22D3EE);
  static const Color animalColor = Color(0xFF2DD4BF);

  @override
  void paint(Canvas canvas, Size size) {
    if (entities.isEmpty ||
        imageSize.width <= 0 ||
        imageSize.height <= 0 ||
        size.width <= 0 ||
        size.height <= 0) {
      return;
    }

    final scaleX = size.width / imageSize.width;
    final scaleY = size.height / imageSize.height;

    for (final entity in entities) {
      if (entity.visibilityStatus == BioSenseVisibilityStatus.expired) {
        continue;
      }

      final box = entity.boundingBox;
      final rawLeft = box.left * scaleX;
      final rawRight = box.right * scaleX;
      final mappedLeft = mirror ? (size.width - rawRight) : rawLeft;
      final mappedRight = mirror ? (size.width - rawLeft) : rawRight;

      final left = mappedLeft.clamp(0.0, size.width);
      final right = mappedRight.clamp(0.0, size.width);
      final top = (box.top * scaleY).clamp(0.0, size.height);
      final bottom = (box.bottom * scaleY).clamp(0.0, size.height);
      if (right - left < 2.0 || bottom - top < 2.0) continue;

      final rect = Rect.fromLTRB(left, top, right, bottom);
      final isOccluded =
          entity.visibilityStatus == BioSenseVisibilityStatus.occluded;
      final baseColor =
          entity.category == BioSenseCategory.person ? personColor : animalColor;
      final strokeColor = isOccluded
          ? baseColor.withValues(alpha: 0.55)
          : baseColor;

      final strokePaint = Paint()
        ..color = strokeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = isOccluded ? 1.8 : 2.5;

      if (isOccluded) {
        _drawDashedRect(canvas, rect, strokePaint);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(6)),
          strokePaint,
        );
      }

      final confPct = '${(entity.confidence * 100).round()}%';
      final idAndClass =
          entity.trackId.toLowerCase().startsWith(entity.modelClass.toLowerCase())
              ? entity.trackId
              : '${entity.trackId} · ${entity.displayClass}';
      final labelText = showConfidence ? '$idAndClass · $confPct' : idAndClass;
      final badgeText = isOccluded ? '$labelText (occluded)' : labelText;

      final textPainter = TextPainter(
        text: TextSpan(
          text: badgeText,
          style: TextStyle(
            color: AppTokens.dark.ink,
            fontSize: 11,
            fontWeight: FontWeight.w600,
            height: 1.2,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(40.0, size.width - 8.0));

      const padH = 6.0;
      const padV = 3.0;
      final pillW = math.min(size.width, textPainter.width + padH * 2);
      final pillH = textPainter.height + padV * 2;

      final maxBadgeLeft = math.max(0.0, size.width - pillW);
      final badgeLeft = left.clamp(0.0, maxBadgeLeft);
      final preferredTop = top - pillH - 2.0;
      final maxBadgeTop = math.max(0.0, size.height - pillH);
      final badgeTop = (preferredTop >= 0.0 ? preferredTop : top + 2.0)
          .clamp(0.0, maxBadgeTop);

      final pillRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(badgeLeft, badgeTop, pillW, pillH),
        const Radius.circular(6),
      );

      final bgPaint = Paint()
        ..color = AppTokens.dark.background.withValues(alpha: isOccluded ? 0.72 : 0.86)
        ..style = PaintingStyle.fill;
      final borderPaint = Paint()
        ..color = strokeColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;

      canvas.drawRRect(pillRect, bgPaint);
      canvas.drawRRect(pillRect, borderPaint);
      textPainter.paint(canvas, Offset(badgeLeft + padH, badgeTop + padV));
    }
  }

  void _drawDashedRect(Canvas canvas, Rect rect, Paint paint) {
    const dashLen = 6.0;
    const gapLen = 4.0;
    _drawDashedLine(canvas, rect.topLeft, rect.topRight, dashLen, gapLen, paint);
    _drawDashedLine(canvas, rect.topRight, rect.bottomRight, dashLen, gapLen, paint);
    _drawDashedLine(canvas, rect.bottomRight, rect.bottomLeft, dashLen, gapLen, paint);
    _drawDashedLine(canvas, rect.bottomLeft, rect.topLeft, dashLen, gapLen, paint);
  }

  void _drawDashedLine(
    Canvas canvas,
    Offset start,
    Offset end,
    double dashLen,
    double gapLen,
    Paint paint,
  ) {
    final dx = end.dx - start.dx;
    final dy = end.dy - start.dy;
    final length = math.sqrt(dx * dx + dy * dy);
    if (length <= 0.0) return;
    final ux = dx / length;
    final uy = dy / length;
    var distance = 0.0;
    while (distance < length) {
      final nextEnd = math.min(distance + dashLen, length);
      canvas.drawLine(
        Offset(start.dx + ux * distance, start.dy + uy * distance),
        Offset(start.dx + ux * nextEnd, start.dy + uy * nextEnd),
        paint,
      );
      distance += dashLen + gapLen;
    }
  }

  @override
  bool shouldRepaint(covariant BioSenseOverlayPainter oldDelegate) {
    return oldDelegate.entities != entities ||
        oldDelegate.imageSize != imageSize ||
        oldDelegate.showConfidence != showConfidence ||
        oldDelegate.mirror != mirror;
  }
}
