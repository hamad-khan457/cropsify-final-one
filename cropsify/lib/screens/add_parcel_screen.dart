import 'package:flutter/material.dart';
import '../theme.dart';
import '../widgets/common.dart';

class AddParcelScreen extends StatefulWidget {
  const AddParcelScreen({super.key});
  @override
  State<AddParcelScreen> createState() => _AddParcelScreenState();
}

class _AddParcelScreenState extends State<AddParcelScreen> {
  int step = 1;
  final points = <Offset>[];
  final name = TextEditingController();
  final ph = TextEditingController();
  final npk = TextEditingController();
  String soil = 'Loam';
  String irrigation = 'Canal';

  static const soilOptions = ['Loam', 'Clay loam', 'Sandy loam', 'Silt'];
  static const irrOptions = ['Canal', 'Tube-well', 'Rain-fed', 'Drip'];

  double get area {
    if (points.length < 3) return 0;
    double a = 0;
    for (var i = 0; i < points.length; i++) {
      final p1 = points[i];
      final p2 = points[(i + 1) % points.length];
      a += p1.dx * p2.dy - p2.dx * p1.dy;
    }
    return (a.abs() / 2 * 0.0016);
  }

  void _next() {
    if (step == 1) {
      if (points.length < 3) {
        showToast(context, 'Tap the map to mark at least three boundary points');
        return;
      }
      setState(() => step = 2);
    } else if (step == 2) {
      if (name.text.trim().isEmpty) {
        showToast(context, 'Give the parcel a name');
        return;
      }
      setState(() => step = 3);
    } else {
      showToast(context, 'Parcel registered and activated');
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  void _back() {
    if (step > 1) {
      setState(() => step--);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
    name.dispose();
    ph.dispose();
    npk.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              child: Row(
                children: [
                  BackSquareButton(onTap: _back),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Kicker('Step $step of 3', color: AppColors.brass),
                      const SizedBox(height: 2),
                      Text('Register parcel', style: AppText.serif(size: 22)),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Row(
                children: List.generate(3, (i) {
                  final on = step >= i + 1;
                  return Expanded(
                    child: Container(
                      margin: EdgeInsets.only(right: i < 2 ? 5 : 0),
                      height: 2,
                      color: on ? AppColors.forest : AppColors.line2,
                    ),
                  );
                }),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
                children: [
                  if (step == 1) ..._step1(),
                  if (step == 2) ..._step2(),
                  if (step == 3) ..._step3(),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
              decoration: const BoxDecoration(color: AppColors.paper, border: Border(top: BorderSide(color: AppColors.line))),
              child: PrimaryButton(label: step == 3 ? 'Save and activate' : 'Continue', onTap: _next),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _step1() {
    return [
      Text('Tap the map to mark boundary points around the field. Add at least three to close the polygon.',
          style: AppText.sans(size: 13, color: AppColors.muted, weight: FontWeight.w400, height: 1.6)),
      const SizedBox(height: 14),
      GestureDetector(
        onTapUp: (details) => setState(() => points.add(details.localPosition)),
        child: Container(
          height: 280,
          width: double.infinity,
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(color: const Color(0xFF2A3D30), border: Border.all(color: AppColors.line)),
          child: Stack(
            children: [
              CustomPaint(size: Size.infinite, painter: _PolyPainter(points)),
              Positioned(
                top: 12,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(border: Border.all(color: Colors.white.withOpacity(.4))),
                  child: Text('${points.length} points', style: AppText.kicker(color: AppColors.cream, size: 8.5)),
                ),
              ),
            ],
          ),
        ),
      ),
      Container(
        padding: const EdgeInsets.symmetric(vertical: 18),
        margin: const EdgeInsets.only(top: 6),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Kicker('Calculated area', size: 8.5),
                const SizedBox(height: 4),
                Text.rich(TextSpan(
                  children: [
                    TextSpan(text: area.toStringAsFixed(1), style: AppText.serif(size: 32, color: AppColors.forest)),
                    TextSpan(text: ' acres', style: AppText.sans(size: 14, color: AppColors.muted, weight: FontWeight.w400)),
                  ],
                )),
              ],
            ),
            Row(
              children: [
                _smallBtn('Undo', () => setState(() { if (points.isNotEmpty) points.removeLast(); })),
                const SizedBox(width: 8),
                _smallBtn('Reset', () => setState(points.clear)),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  Widget _smallBtn(String label, VoidCallback onTap) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: Color(0xFFCFC7B6)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      ),
      child: Text(label.toUpperCase(), style: AppText.kicker(size: 9)),
    );
  }

  List<Widget> _step2() {
    return [
      UnderlineField(label: 'Parcel name', hint: 'e.g. Chak 45 South', controller: name),
      const SizedBox(height: 22),
      FieldLabel('Soil type'),
      const SizedBox(height: 10),
      _chips(soilOptions, soil, (v) => setState(() => soil = v)),
      const SizedBox(height: 22),
      Row(
        children: [
          Expanded(child: UnderlineField(label: 'Soil pH', hint: '7.2', controller: ph, keyboardType: TextInputType.number)),
          const SizedBox(width: 16),
          Expanded(child: UnderlineField(label: 'NPK kg/ac', hint: '120-60-60', controller: npk)),
        ],
      ),
      const SizedBox(height: 22),
      FieldLabel('Irrigation source'),
      const SizedBox(height: 10),
      _chips(irrOptions, irrigation, (v) => setState(() => irrigation = v)),
    ];
  }

  Widget _chips(List<String> options, String value, ValueChanged<String> onPick) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: options.map((o) {
        final on = o == value;
        return OutlinedButton(
          onPressed: () => onPick(o),
          style: OutlinedButton.styleFrom(
            side: BorderSide(color: on ? AppColors.brass : const Color(0xFFDFD8CA)),
            backgroundColor: on ? AppColors.brassWash : Colors.transparent,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          ),
          child: Text(o, style: AppText.sans(size: 12, color: on ? AppColors.brassDeep : AppColors.muted, weight: FontWeight.w600)),
        );
      }).toList(),
    );
  }

  List<Widget> _step3() {
    return [
      Column(
        children: [
          const Icon(Icons.check_circle_outline, size: 52, color: AppColors.brass),
          const SizedBox(height: 14),
          Text('Ready to activate', style: AppText.serif(size: 26)),
          const SizedBox(height: 6),
          Text('Review the details before registering.', style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400)),
        ],
      ),
      Container(
        margin: const EdgeInsets.only(top: 20),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
        child: Column(
          children: [
            _reviewRow('Name', name.text.isEmpty ? '—' : name.text),
            _reviewRow('Area', '${area.toStringAsFixed(1)} acres'),
            _reviewRow('Soil', soil),
            _reviewRow('Irrigation', irrigation),
          ],
        ),
      ),
    ];
  }

  Widget _reviewRow(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Kicker(label, size: 9.5),
          Text(value, style: AppText.serif(size: 16)),
        ],
      ),
    );
  }
}

class _PolyPainter extends CustomPainter {
  final List<Offset> points;
  _PolyPainter(this.points);
  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    if (points.length >= 3) {
      final path = Path()..addPolygon(points, true);
      canvas.drawPath(path, Paint()..color = AppColors.brass.withOpacity(.28));
      canvas.drawPath(
        path,
        Paint()
          ..color = AppColors.cream
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
    for (final p in points) {
      canvas.drawCircle(p, 5, Paint()..color = AppColors.cream);
      canvas.drawCircle(p, 5, Paint()..color = AppColors.brass..style = PaintingStyle.stroke..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(covariant _PolyPainter oldDelegate) => true;
}
