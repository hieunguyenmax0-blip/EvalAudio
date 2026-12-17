import 'package:eval_audio/ui/theme/eval_theme.dart';
import 'package:flutter/material.dart';

/// Authentic 5x7 circular Dot-Matrix LED renderer inspired by Nothing OS &
/// Teenage Engineering hardware displays. Works 100% offline with zero font
/// dependencies and crisp vector precision at any DPI.
class DotMatrixDisplay extends StatelessWidget {
  const DotMatrixDisplay({
    super.key,
    required this.text,
    this.dotRadius = 1.6,
    this.dotSpacing = 4.2,
    this.charSpacing = 6.0,
    this.activeColor = EvalColors.textPrimary,
    this.inactiveColor = const Color(0xFF1F1F22),
    this.showInactiveDots = true,
  });

  final String text;
  final double dotRadius;
  final double dotSpacing;
  final double charSpacing;
  final Color activeColor;
  final Color inactiveColor;
  final bool showInactiveDots;

  static const int _rows = 7;

  double _computeWidth() {
    if (text.isEmpty) return 0;
    final upper = text.toUpperCase();
    var totalWidth = 0.0;
    for (var i = 0; i < upper.length; i++) {
      final cols = _glyphFor(upper[i])[0].length;
      totalWidth += (cols - 1) * dotSpacing + dotRadius * 2;
      if (i < upper.length - 1) {
        totalWidth += charSpacing;
      }
    }
    return totalWidth;
  }

  @override
  Widget build(BuildContext context) {
    final width = _computeWidth();
    final height = (_rows - 1) * dotSpacing + dotRadius * 2;

    return Semantics(
      label: text,
      child: SizedBox(
        width: width,
        height: height,
        child: CustomPaint(
          painter: _DotMatrixTextPainter(
            text: text.toUpperCase(),
            dotRadius: dotRadius,
            dotSpacing: dotSpacing,
            charSpacing: charSpacing,
            activeColor: activeColor,
            inactiveColor: inactiveColor,
            showInactiveDots: showInactiveDots,
          ),
        ),
      ),
    );
  }
}

class _DotMatrixTextPainter extends CustomPainter {
  const _DotMatrixTextPainter({
    required this.text,
    required this.dotRadius,
    required this.dotSpacing,
    required this.charSpacing,
    required this.activeColor,
    required this.inactiveColor,
    required this.showInactiveDots,
  });

  final String text;
  final double dotRadius;
  final double dotSpacing;
  final double charSpacing;
  final Color activeColor;
  final Color inactiveColor;
  final bool showInactiveDots;

  @override
  void paint(Canvas canvas, Size size) {
    final onPaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.fill;
    final offPaint = Paint()
      ..color = inactiveColor
      ..style = PaintingStyle.fill;

    var offsetX = dotRadius;
    for (var i = 0; i < text.length; i++) {
      final glyph = _glyphFor(text[i]);
      final cols = glyph[0].length;

      for (var row = 0; row < glyph.length; row++) {
        final cy = dotRadius + row * dotSpacing;
        for (var col = 0; col < cols; col++) {
          final isOn = glyph[row][col] == '1';
          if (!isOn && !showInactiveDots) continue;
          final cx = offsetX + col * dotSpacing;
          canvas.drawCircle(
            Offset(cx, cy),
            dotRadius,
            isOn ? onPaint : offPaint,
          );
        }
      }

      offsetX += (cols - 1) * dotSpacing + dotRadius * 2 + charSpacing;
    }
  }

  @override
  bool shouldRepaint(covariant _DotMatrixTextPainter oldDelegate) {
    return oldDelegate.text != text ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.dotRadius != dotRadius ||
        oldDelegate.showInactiveDots != showInactiveDots;
  }
}

/// Subtle tactile hardware dot-grid backdrop rendered behind Bento cards.
class DotGridBackdrop extends StatelessWidget {
  const DotGridBackdrop({
    super.key,
    required this.child,
    this.spacing = 22,
    this.dotColor = const Color(0xFF19191C),
  });

  final Widget child;
  final double spacing;
  final Color dotColor;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DotGridBackdropPainter(spacing: spacing, dotColor: dotColor),
      child: child,
    );
  }
}

class _DotGridBackdropPainter extends CustomPainter {
  const _DotGridBackdropPainter({
    required this.spacing,
    required this.dotColor,
  });

  final double spacing;
  final Color dotColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = dotColor
      ..style = PaintingStyle.fill;

    for (var y = spacing / 2; y < size.height; y += spacing) {
      for (var x = spacing / 2; x < size.width; x += spacing) {
        canvas.drawCircle(Offset(x, y), 1.0, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DotGridBackdropPainter oldDelegate) {
    return oldDelegate.spacing != spacing || oldDelegate.dotColor != dotColor;
  }
}

List<String> _glyphFor(String char) {
  return _kGlyphs[char] ?? _kGlyphs[' ']!;
}

const Map<String, List<String>> _kGlyphs = {
  '0': [
    '01110',
    '10001',
    '10011',
    '10101',
    '11001',
    '10001',
    '01110',
  ],
  '1': [
    '00100',
    '01100',
    '00100',
    '00100',
    '00100',
    '00100',
    '01110',
  ],
  '2': [
    '01110',
    '10001',
    '00001',
    '00110',
    '01000',
    '10000',
    '11111',
  ],
  '3': [
    '01110',
    '10001',
    '00001',
    '00110',
    '00001',
    '10001',
    '01110',
  ],
  '4': [
    '00010',
    '00110',
    '01010',
    '10010',
    '11111',
    '00010',
    '00010',
  ],
  '5': [
    '11111',
    '10000',
    '11110',
    '00001',
    '00001',
    '10001',
    '01110',
  ],
  '6': [
    '00110',
    '01000',
    '10000',
    '11110',
    '10001',
    '10001',
    '01110',
  ],
  '7': [
    '11111',
    '00001',
    '00010',
    '00100',
    '01000',
    '01000',
    '01000',
  ],
  '8': [
    '01110',
    '10001',
    '10001',
    '01110',
    '10001',
    '10001',
    '01110',
  ],
  '9': [
    '01110',
    '10001',
    '10001',
    '01111',
    '00001',
    '00010',
    '01100',
  ],
  ':': [
    '00',
    '01',
    '01',
    '00',
    '01',
    '01',
    '00',
  ],
  '-': [
    '00000',
    '00000',
    '00000',
    '11111',
    '00000',
    '00000',
    '00000',
  ],
  '/': [
    '00001',
    '00010',
    '00010',
    '00100',
    '01000',
    '01000',
    '10000',
  ],
  '.': [
    '00',
    '00',
    '00',
    '00',
    '00',
    '01',
    '01',
  ],
  ' ': [
    '000',
    '000',
    '000',
    '000',
    '000',
    '000',
    '000',
  ],
  'A': [
    '01110',
    '10001',
    '10001',
    '11111',
    '10001',
    '10001',
    '10001',
  ],
  'E': [
    '11111',
    '10000',
    '10000',
    '11110',
    '10000',
    '10000',
    '11111',
  ],
  'H': [
    '10001',
    '10001',
    '10001',
    '11111',
    '10001',
    '10001',
    '10001',
  ],
  'I': [
    '01110',
    '00100',
    '00100',
    '00100',
    '00100',
    '00100',
    '01110',
  ],
  'L': [
    '10000',
    '10000',
    '10000',
    '10000',
    '10000',
    '10000',
    '11111',
  ],
  'N': [
    '10001',
    '11001',
    '10101',
    '10011',
    '10001',
    '10001',
    '10001',
  ],
  'O': [
    '01110',
    '10001',
    '10001',
    '10001',
    '10001',
    '10001',
    '01110',
  ],
  'P': [
    '11110',
    '10001',
    '10001',
    '11110',
    '10000',
    '10000',
    '10000',
  ],
  'R': [
    '11110',
    '10001',
    '10001',
    '11110',
    '10100',
    '10010',
    '10001',
  ],
  'S': [
    '01111',
    '10000',
    '10000',
    '01110',
    '00001',
    '00001',
    '11110',
  ],
  'U': [
    '10001',
    '10001',
    '10001',
    '10001',
    '10001',
    '10001',
    '01110',
  ],
  'V': [
    '10001',
    '10001',
    '10001',
    '10001',
    '10001',
    '01010',
    '00100',
  ],
};
