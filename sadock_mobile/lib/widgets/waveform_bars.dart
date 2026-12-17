import "dart:math" as math;

import "package:flutter/material.dart";

/// Animated equalizer bars used for listening and playback states.
class WaveformBars extends StatelessWidget {
  const WaveformBars({
    super.key,
    required this.progress,
    required this.color,
    this.bars = 7,
    this.barWidth = 4,
    this.maxHeight = 40,
    this.minHeight = 10,
    this.inputLevel,
  });

  final double progress;
  final Color color;
  final int bars;
  final double barWidth;
  final double maxHeight;
  final double minHeight;
  final double? inputLevel;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: List.generate(bars, (index) {
        final phase =
            (progress * math.pi * 2 * 2 + index * 0.75) % (math.pi * 2);
        final wave = 0.5 + 0.5 * math.sin(phase);
        final input = inputLevel?.clamp(0.0, 1.0).toDouble();
        final amplitude = inputLevel == null
            ? wave
            : (0.25 + 0.75 * input!) * (0.35 + 0.65 * wave);
        final height = minHeight + (maxHeight - minHeight) * amplitude;
        return Container(
          width: barWidth,
          height: height,
          margin: const EdgeInsets.symmetric(horizontal: 1.5),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(barWidth),
          ),
        );
      }),
    );
  }
}
