import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';

/// Mixes a color: a rainbow picks the hue, the field above it how strong and
/// how bright it is.
class ColorMixer extends StatefulWidget {
  const ColorMixer({super.key, required this.initialColor, required this.fieldHeight, required this.onChanged});

  final Color initialColor;
  final double fieldHeight;
  final ValueChanged<Color> onChanged;

  @override
  State<ColorMixer> createState() => _ColorMixerState();
}

class _ColorMixerState extends State<ColorMixer> {
  /// Kept here, since black, white and the grays have no hue to read back.
  late HSVColor _color = HSVColor.fromColor(widget.initialColor);

  void _mix(HSVColor color) {
    setState(() => _color = color);
    widget.onChanged(color.toColor());
  }

  void _pick(Offset at, Size field) => _mix(
    _color
        .withSaturation((at.dx / field.width).clamp(0, 1))
        .withValue(1 - (at.dy / field.height).clamp(0, 1).toDouble()),
  );

  @override
  Widget build(BuildContext context) {
    final hue = HSVColor.fromAHSV(1, _color.hue, 1, 1).toColor();
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, space) {
            final size = Size(space.maxWidth, widget.fieldHeight);
            return RawGestureDetector(
              gestures: {
                _TouchRecognizer: GestureRecognizerFactoryWithHandlers<_TouchRecognizer>(
                  _TouchRecognizer.new,
                  (touch) => touch
                    ..onDown = ((details) => _pick(details.localPosition, size))
                    ..onUpdate = ((details) => _pick(details.localPosition, size)),
                ),
              },
              child: CustomPaint(size: size, painter: _FieldPainter(_color, hue)),
            );
          },
        ),
        const SizedBox(height: 4),
        SliderTheme(
          data: const SliderThemeData(
            trackHeight: 20,
            trackShape: _RainbowTrack(),
            thumbShape: _Knob(),
            overlayShape: RoundSliderOverlayShape(overlayRadius: 20),
          ),
          child: Slider(
            value: _color.hue,
            max: 360,
            thumbColor: hue,
            semanticFormatterCallback: (value) => '${FlutterI18n.translate(context, "color_hue")} ${value.round()}°',
            onChanged: (value) => _mix(_color.withHue(value)),
          ),
        ),
      ],
    );
  }
}

/// Takes every touch at once, or the list around it would scroll instead.
class _TouchRecognizer extends PanGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

const double _knobRadius = 12;

void _paintKnob(Canvas canvas, Offset center, Color color) {
  canvas
    ..drawCircle(center, _knobRadius + 1, Paint()..color = Colors.black38)
    ..drawCircle(center, _knobRadius, Paint()..color = Colors.white)
    ..drawCircle(center, _knobRadius - 3, Paint()..color = color);
}

class _FieldPainter extends CustomPainter {
  const _FieldPainter(this.color, this.hue);

  final HSVColor color;
  final Color hue;

  @override
  void paint(Canvas canvas, Size size) {
    final field = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(field, const Radius.circular(12));
    for (final gradient in [
      LinearGradient(colors: [Colors.white, hue]),
      const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x00000000), Color(0xFF000000)],
      ),
    ]) {
      canvas.drawRRect(shape, Paint()..shader = gradient.createShader(field));
    }
    _paintKnob(canvas, Offset(color.saturation * size.width, (1 - color.value) * size.height), color.toColor());
  }

  @override
  bool shouldRepaint(_FieldPainter old) => color != old.color;
}

/// As wide as the field, with room for the knob at both ends.
class _RainbowTrack extends SliderTrackShape {
  const _RainbowTrack();

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) => Rect.fromCenter(
    center: offset + parentBox.size.center(Offset.zero),
    width: parentBox.size.width - sliderTheme.trackHeight!,
    height: sliderTheme.trackHeight!,
  );

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    final track = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme);
    final rainbow = LinearGradient(
      colors: [for (var hue = 0.0; hue <= 360; hue += 60) HSVColor.fromAHSV(1, hue, 1, 1).toColor()],
    );
    final end = track.height / 2;
    context.canvas.drawRRect(
      RRect.fromLTRBR(track.left - end, track.top, track.right + end, track.bottom, Radius.circular(end)),
      Paint()..shader = rainbow.createShader(track),
    );
  }
}

class _Knob extends SliderComponentShape {
  const _Knob();

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size.fromRadius(_knobRadius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) => _paintKnob(context.canvas, center, sliderTheme.thumbColor!);
}
