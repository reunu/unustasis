import 'package:flutter/material.dart';
import 'package:flutter_i18n/flutter_i18n.dart';

import '../../domain/scooter_colors.dart';
import '../../domain/scooter_state.dart';
import '../widgets/scooter_3d/scooter_3d_visual.dart';
import '../widgets/scooter_color_swatch.dart';

/// Picks one of the [scooterColors] or mixes any other, on the 3D scooter itself.
class ColorPickerDialog extends StatefulWidget {
  final ScooterColorSelection initialValue;
  final String scooterName;

  const ColorPickerDialog({super.key, required this.initialValue, required this.scooterName});

  @override
  State<ColorPickerDialog> createState() => _ColorPickerDialogState();
}

class _ColorPickerDialogState extends State<ColorPickerDialog> {
  late ScooterColorSelection _selected = widget.initialValue;

  /// The mixed color, kept while looking at others.
  late ScooterPaint? _mixed = widget.initialValue.paint;

  late final List<int> _colors = {
    for (var i = 0; i < 7; i++) i,
    if (widget.scooterName == magic("Rpyvcfr")) 7,
    if (widget.scooterName == magic("Xbev")) 8,
    if (widget.scooterName == magic("Ubire")) 9,
    widget.initialValue.color,
  }.toList();

  void _mix(ScooterPaint paint) => setState(() {
    _mixed = paint;
    _selected = ScooterColorSelection.custom(paint);
  });

  @override
  Widget build(BuildContext context) {
    final mixing = _selected.paint;
    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          leading: CloseButton(onPressed: () => Navigator.of(context).pop()),
          title: Text(widget.scooterName),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(_selected),
              child: Text(FlutterI18n.translate(context, "stats_rename_save")),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          top: false,
          child: LayoutBuilder(
            builder: (context, space) => Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Scooter3DVisual(
                      state: ScooterState.ready,
                      scanning: false,
                      blinkerLeft: false,
                      blinkerRight: false,
                      color: _selected.color,
                      paint: mixing,
                      interactive: true,
                      turntable: true,
                      headlights: false,
                      showcase: true,
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: 480, maxHeight: space.maxHeight * 0.65),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: AnimatedSize(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeInOut,
                      alignment: Alignment.topCenter,
                      child: Column(
                        children: [
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 4,
                            runSpacing: 12,
                            children: [for (final color in _colors) _preset(scooterColors[color]!), _custom()],
                          ),
                          if (mixing != null) _mixer(mixing),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _preset(ScooterColor color) => _option(
    name: color.simpleName,
    paint: color.paint,
    selected: _selected.paint == null && _selected.color == color.value,
    onTap: () => setState(() => _selected = ScooterColorSelection(color.value)),
  );

  Widget _custom() {
    // Mixing starts from the color the scooter has.
    final paint = _mixed ?? scooterColors[_selected.color]!.paint;
    final selected = _selected.paint != null;
    return _option(
      name: "custom",
      paint: paint,
      selected: selected,
      onTap: () => _mix(paint),
      child: Icon(
        Icons.tune,
        color: ThemeData.estimateBrightnessForColor(paint.color) == Brightness.dark ? Colors.white : Colors.black,
      ),
    );
  }

  Widget _option({
    required String name,
    required ScooterPaint paint,
    required bool selected,
    required VoidCallback onTap,
    Widget? child,
  }) => Semantics(
    button: true,
    selected: selected,
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: SizedBox(
        width: 78,
        child: Column(
          children: [
            ScooterColorSwatch(paint, selected: selected, child: child),
            const SizedBox(height: 4),
            Text(
              FlutterI18n.translate(context, "color_$name"),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ],
        ),
      ),
    ),
  );

  Widget _mixer(ScooterPaint paint) {
    final rgb = paint.color.toARGB32();
    return Column(
      children: [
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(child: Text(paint.hex.toUpperCase(), style: Theme.of(context).textTheme.titleMedium)),
            SegmentedButton(
              showSelectedIcon: false,
              segments: [
                for (final glossy in [false, true])
                  ButtonSegment(
                    value: glossy,
                    label: Text(FlutterI18n.translate(context, glossy ? "color_glossy" : "color_matte")),
                  ),
              ],
              selected: {paint.glossy},
              onSelectionChanged: (glossy) => _mix(ScooterPaint(paint.color, glossy: glossy.single)),
            ),
          ],
        ),
        for (final (name, color, shift) in const [('R', Colors.red, 16), ('G', Colors.green, 8), ('B', Colors.blue, 0)])
          Row(
            children: [
              SizedBox(width: 16, child: Text(name)),
              Expanded(
                child: Slider(
                  value: (rgb >> shift & 0xFF).toDouble(),
                  max: 255,
                  activeColor: color,
                  semanticFormatterCallback: (value) => '$name ${value.round()}',
                  onChanged: (value) =>
                      _mix(ScooterPaint(Color(rgb & ~(0xFF << shift) | value.round() << shift), glossy: paint.glossy)),
                ),
              ),
              SizedBox(width: 32, child: Text('${rgb >> shift & 0xFF}', textAlign: TextAlign.end)),
            ],
          ),
      ],
    );
  }

  String magic(String input) {
    return input
        .split('')
        .map((char) {
          if (RegExp(r'[a-z]').hasMatch(char)) {
            return String.fromCharCode(((char.codeUnitAt(0) - 97 + 13) % 26) + 97);
          } else if (RegExp(r'[A-Z]').hasMatch(char)) {
            return String.fromCharCode(((char.codeUnitAt(0) - 65 + 13) % 26) + 65);
          } else {
            return char;
          }
        })
        .join('');
  }
}

Future<ScooterColorSelection?> showColorDialog(
  ScooterColorSelection initialValue,
  String scooterName,
  BuildContext context,
) => showDialog(
  context: context,
  builder: (context) => ColorPickerDialog(initialValue: initialValue, scooterName: scooterName),
);
