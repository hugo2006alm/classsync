import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// The six folios of the academic atlas. Numbers mirror the desktop shortcuts.
enum AtlasFolio {
  desk('01', 'Daybook'),
  classes('02', 'Subject index'),
  library('03', 'Reading room'),
  academic('04', 'Almanac'),
  queue('05', 'Dispatch'),
  settings('06', 'Instrument panel');

  const AtlasFolio(this.number, this.name);
  final String number;
  final String name;
}

/// A compact cover plate. The contour print is decoration and never sits
/// behind the heading (especially important with large accessibility text).
class AtlasHeading extends StatelessWidget {
  const AtlasHeading({
    required this.folio,
    required this.title,
    this.subtitle,
    this.compact = false,
    super.key,
  });
  final AtlasFolio folio;
  final String title;
  final String? subtitle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final ink = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xff242e42)
        : const Color(0xff253753);
    return LayoutBuilder(
      builder: (context, bounds) {
        final spacious = bounds.maxWidth >= 520;
        return ClipRRect(
          borderRadius: const BorderRadius.only(
            topRight: Radius.circular(23),
            bottomLeft: Radius.circular(4),
          ),
          child: ColoredBox(
            color: ink,
            child: Stack(
              children: [
                PositionedDirectional(
                  end: 0,
                  top: 0,
                  bottom: 0,
                  width: spacious ? 170 : 53,
                  child: ExcludeSemantics(
                    child: CustomPaint(painter: _FieldLines(folio.index)),
                  ),
                ),
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    spacious ? 26 : 18,
                    compact
                        ? 9
                        : spacious
                        ? 20
                        : 15,
                    spacious ? 184 : 63,
                    compact
                        ? 9
                        : spacious
                        ? 22
                        : 16,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${folio.number}  /  ${folio.name.toUpperCase()}',
                        style: text.labelSmall?.copyWith(
                          color: const Color(0xffd5ec9b),
                          letterSpacing: 1.6,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: compact ? 3 : 8),
                      Semantics(
                        header: true,
                        child: Text(
                          title,
                          style:
                              (spacious && !compact
                                      ? text.headlineLarge
                                      : text.headlineSmall)
                                  ?.copyWith(
                                    color: const Color(0xfffffcf0),
                                    height: 1.08,
                                  ),
                        ),
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          subtitle!,
                          style: text.bodyMedium?.copyWith(
                            color: const Color(0xffe1e5ef),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// One stationary, layered print, cut differently in each section. No assets,
/// animation loops or network reads; illustrations scale to the header height.
class _FieldLines extends CustomPainter {
  const _FieldLines(this.phase);
  final int phase;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final pen = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    for (var k = -12; k < 18; k++) {
      final path = Path();
      for (var x = -2; x <= size.width + 3; x += 3) {
        final t = x / math.max(size.width, 1);
        final y =
            (k + 6) * 8.0 +
            math.sin(t * 3.8 + phase * .55 + k * .055) * size.height * .25 +
            math.cos(t * 6.5 + phase * .3) * size.height * .13;
        if (x == -2) {
          path.moveTo(x.toDouble(), y);
        } else {
          path.lineTo(x.toDouble(), y);
        }
      }
      pen.color = k % 5 == 0
          ? const Color(0xffd5ec9b)
          : const Color(0xff7c9aab);
      canvas.drawPath(path, pen);
    }
  }

  @override
  bool shouldRepaint(_FieldLines old) => old.phase != phase;
}
