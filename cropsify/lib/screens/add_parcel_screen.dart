import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../theme.dart';
import '../widgets/common.dart';

enum _DrawPhase { place, connect }

class AddParcelScreen extends StatefulWidget {
  const AddParcelScreen({super.key});
  @override
  State<AddParcelScreen> createState() => _AddParcelScreenState();
}

class _AddParcelScreenState extends State<AddParcelScreen> {
  static const soilOptions = ['Loam', 'Clay loam', 'Sandy loam', 'Silt'];
  static const irrOptions = ['Canal', 'Tube-well', 'Rain-fed', 'Drip'];
  static const places = [
    'Multan District, Punjab',
    'Bahawalpur, Punjab',
    'Muzaffargarh, Punjab',
    'Kot Addu, Punjab',
    'Lodhran, Punjab',
    'Vehari, Punjab',
    'Rahim Yar Khan, Punjab',
    'Dera Ghazi Khan, Punjab',
  ];

  int step = 1;

  // Boundary drawing: points are dropped first, then joined in order.
  final points = <Offset>[];
  final connectOrder = <int>[];
  _DrawPhase phase = _DrawPhase.place;
  bool closed = false;

  String placeName = 'Multan District, Punjab';
  final placeQuery = TextEditingController();

  final name = TextEditingController();
  final ph = TextEditingController();
  final npk = TextEditingController();
  String soil = 'Loam';
  String irrigation = 'Canal';

  @override
  void dispose() {
    placeQuery.dispose();
    name.dispose();
    ph.dispose();
    npk.dispose();
    super.dispose();
  }

  List<Offset> get _orderedPoints =>
      connectOrder.where((i) => i < points.length).map((i) => points[i]).toList();

  double get area {
    final pts = closed ? _orderedPoints : points;
    if (!closed || pts.length < 3) return 0;
    double a = 0;
    for (var i = 0; i < pts.length; i++) {
      final p1 = pts[i];
      final p2 = pts[(i + 1) % pts.length];
      a += p1.dx * p2.dy - p2.dx * p1.dy;
    }
    return a.abs() / 2 * 0.0016;
  }

  bool get canConnect => points.length >= 3 && phase == _DrawPhase.place;

  String get mapHint => closed
      ? 'Boundary complete — save below or reset to redo.'
      : phase == _DrawPhase.connect
          ? 'Tap dots in order to join them. Tap the first dot again to close the boundary.'
          : 'Tap the satellite map to drop boundary points around the field.';

  String get phaseBadge => closed
      ? 'Closed'
      : phase == _DrawPhase.connect
          ? 'Step 2 — connect'
          : 'Step 1 — place';

  void _pickPlace(String value) {
    setState(() {
      placeName = value;
      placeQuery.clear();
      points.clear();
      connectOrder.clear();
      phase = _DrawPhase.place;
      closed = false;
    });
    showToast(context, 'Centred on ${value.split(',').first}');
  }

  void _tapMap(Offset local) {
    if (closed) return;
    if (phase == _DrawPhase.place) {
      setState(() => points.add(local));
      return;
    }
    // Connect phase: find the dot under the tap.
    for (var i = 0; i < points.length; i++) {
      if ((points[i] - local).distance > 18) continue;
      if (connectOrder.isNotEmpty && i == connectOrder.first && connectOrder.length >= 3) {
        setState(() => closed = true);
        showToast(context, 'Boundary closed — ready to save');
        return;
      }
      if (connectOrder.contains(i)) return;
      setState(() => connectOrder.add(i));
      return;
    }
  }

  void _startConnect() => setState(() {
        phase = _DrawPhase.connect;
        connectOrder.clear();
      });

  void _undo() => setState(() {
        if (phase == _DrawPhase.connect) {
          if (connectOrder.isNotEmpty) connectOrder.removeLast();
          closed = false;
        } else if (points.isNotEmpty) {
          points.removeLast();
        }
      });

  void _reset() => setState(() {
        points.clear();
        connectOrder.clear();
        phase = _DrawPhase.place;
        closed = false;
      });

  void _next() {
    if (step == 1) {
      if (!closed) {
        showToast(context, 'Close the boundary before continuing');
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
                      Kicker('Step $step of 3', color: AppColors.brass, size: 9, track: .18),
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
              decoration: const BoxDecoration(
                color: AppColors.paper,
                border: Border(top: BorderSide(color: AppColors.line)),
              ),
              child: PrimaryButton(label: step == 3 ? 'Save and activate' : 'Continue', onTap: _next),
            ),
          ],
        ),
      ),
    );
  }

  // ---- Step 1: locate and draw ----

  List<Widget> _step1() {
    final q = placeQuery.text.trim().toLowerCase();
    final suggestions =
        q.isEmpty ? <String>[] : places.where((p) => p.toLowerCase().contains(q)).toList();

    return [
      // `border:1px solid hair;background:card;border-radius:3px;padding:0 12px;height:44px`
      Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AppColors.card,
          border: Border.all(color: AppColors.hair),
          borderRadius: BorderRadius.circular(3),
        ),
        child: Row(
          children: [
            const Icon(Icons.search, size: 16, color: AppColors.label),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: placeQuery,
                onChanged: (_) => setState(() {}),
                style: AppText.sans(size: 13.5, weight: FontWeight.w400),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  hintText: 'Search a place — Multan, Bahawalpur…',
                  hintStyle: AppText.sans(size: 13.5, color: AppColors.faint, weight: FontWeight.w400),
                ),
              ),
            ),
          ],
        ),
      ),
      if (suggestions.isNotEmpty) ...[
        const SizedBox(height: 2),
        Container(
          decoration: BoxDecoration(
            color: const Color(0xFFFFFDF8),
            border: Border.all(color: AppColors.hair),
            boxShadow: [
              BoxShadow(color: AppColors.forest.withOpacity(.12), blurRadius: 24, offset: const Offset(0, 12)),
            ],
          ),
          child: Column(
            children: suggestions
                .map((p) => InkWell(
                      onTap: () => _pickPlace(p),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: const BoxDecoration(
                            border: Border(bottom: BorderSide(color: Color(0xFFEDE7D6)))),
                        child: Row(
                          children: [
                            const Icon(Icons.place_outlined, size: 14, color: AppColors.brass),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(p, style: AppText.sans(size: 13, weight: FontWeight.w500)),
                            ),
                          ],
                        ),
                      ),
                    ))
                .toList(),
          ),
        ),
      ],
      const SizedBox(height: 12),
      Text(mapHint,
          style: AppText.sans(size: 13, color: AppColors.body, weight: FontWeight.w400, height: 1.6)),
      const SizedBox(height: 10),
      GestureDetector(
        onTapUp: (d) => _tapMap(d.localPosition),
        child: Container(
          height: 280,
          width: double.infinity,
          clipBehavior: Clip.hardEdge,
          decoration: BoxDecoration(color: const Color(0xFF3A5140), border: Border.all(color: AppColors.line)),
          child: Stack(
            children: [
              CustomPaint(
                size: Size.infinite,
                painter: _PolyPainter(
                  points: points,
                  order: connectOrder,
                  ordered: _orderedPoints,
                  closed: closed,
                  connecting: phase == _DrawPhase.connect,
                ),
              ),
              Positioned(top: 12, left: 12, child: _mapChip('🛰 $placeName')),
              Positioned(top: 12, right: 12, child: _phaseChip(phaseBadge)),
              Positioned(bottom: 12, left: 12, child: _mapChip('${points.length} points')),
            ],
          ),
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          if (canConnect) ...[
            Expanded(child: _smallBtn('Connect the dots →', _startConnect, accent: true)),
            const SizedBox(width: 8),
          ],
          _smallBtn('Undo', _undo),
          const SizedBox(width: 8),
          _smallBtn('Reset', _reset),
        ],
      ),
      Container(
        padding: const EdgeInsets.fromLTRB(0, 18, 0, 4),
        margin: const EdgeInsets.only(top: 6),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Kicker('Calculated area', size: 8.5, track: .18),
                const SizedBox(height: 4),
                Text.rich(TextSpan(
                  children: [
                    TextSpan(
                        text: area.toStringAsFixed(1),
                        style: AppText.serif(size: 32, color: AppColors.forest)),
                    TextSpan(
                        text: ' acres',
                        style: AppText.sans(size: 14, color: AppColors.muted, weight: FontWeight.w400)),
                  ],
                )),
              ],
            ),
            if (closed)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(border: Border.all(color: const Color(0xFFB6C7B4))),
                child: Text('✓ Boundary saved'.toUpperCase(),
                    style: AppText.kicker(size: 8.5, color: AppColors.moss, letterSpacing: .16)),
              ),
          ],
        ),
      ),
    ];
  }

  /// `background:rgba(22,40,30,.55);padding:5px 10px` — the map overlay chips.
  Widget _mapChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      color: AppColors.forest.withOpacity(.55),
      child: Text(text.toUpperCase(),
          style: AppText.kicker(size: 8.5, color: const Color(0xFFEDE7D6), letterSpacing: .16)),
    );
  }

  /// The inverted badge in the map's top-right corner.
  Widget _phaseChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      color: AppColors.cream,
      child: Text(text.toUpperCase(),
          style: AppText.kicker(
              size: 8, color: AppColors.forest, weight: FontWeight.w700, letterSpacing: .16)),
    );
  }

  Widget _smallBtn(String label, VoidCallback onTap, {bool accent = false}) {
    // The accent button is filled forest and stretches; the two utility
    // buttons are hair-outlined and sized to their label.
    if (accent) {
      return Material(
        color: AppColors.forest,
        borderRadius: BorderRadius.circular(3),
        child: InkWell(
          borderRadius: BorderRadius.circular(3),
          onTap: onTap,
          child: Container(
            height: 39,
            alignment: Alignment.center,
            child: Text(label.toUpperCase(),
                style: AppText.kicker(size: 9.5, color: AppColors.cream, letterSpacing: .18)),
          ),
        ),
      );
    }
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: AppColors.hair),
        backgroundColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(label.toUpperCase(),
          style: AppText.kicker(color: AppColors.ink, size: 9, letterSpacing: .14)),
    );
  }

  // ---- Step 2: details ----

  List<Widget> _step2() {
    return [
      UnderlineField(label: 'Parcel name', hint: 'e.g. Chak 45 South', controller: name),
      const SizedBox(height: 22),
      const FieldLabel('Soil type'),
      const SizedBox(height: 10),
      _chips(soilOptions, soil, (v) => setState(() => soil = v)),
      const SizedBox(height: 22),
      Row(
        children: [
          Expanded(
              child: UnderlineField(
                  label: 'Soil pH', hint: '7.2', controller: ph, keyboardType: TextInputType.number)),
          const SizedBox(width: 16),
          Expanded(child: UnderlineField(label: 'NPK kg/ac', hint: '120-60-60', controller: npk)),
        ],
      ),
      const SizedBox(height: 22),
      const FieldLabel('Irrigation source'),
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
          child: Text(o,
              style: AppText.sans(
                  size: 12, color: on ? AppColors.brassDeep : AppColors.muted, weight: FontWeight.w600)),
        );
      }).toList(),
    );
  }

  // ---- Step 3: confirm ----

  List<Widget> _step3() {
    return [
      Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 4),
        child: Column(
          children: [
            const Icon(Icons.eco_outlined, size: 52, color: AppColors.brass),
            const SizedBox(height: 14),
            Text('Ready to activate', style: AppText.serif(size: 26)),
            const SizedBox(height: 6),
            Text('Review the details before registering.',
                style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400)),
          ],
        ),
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
          Kicker(label, size: 9.5, track: .16),
          Text(value, style: AppText.serif(size: 16)),
        ],
      ),
    );
  }
}

class _PolyPainter extends CustomPainter {
  final List<Offset> points;
  final List<int> order;
  final List<Offset> ordered;
  final bool closed;
  final bool connecting;
  _PolyPainter({
    required this.points,
    required this.order,
    required this.ordered,
    required this.closed,
    required this.connecting,
  });

  /// The mock's five hard-edged `radial-gradient` blobs, as
  /// `(cx%, cy%, radius% of the farthest corner, colour)`.
  static const _blobs = <(double, double, double, int)>[
    (.22, .30, .14, 0xFF4E6B4A),
    (.68, .22, .12, 0xFF5B7A4E),
    (.40, .68, .16, 0xFF6B5B3A),
    (.82, .74, .15, 0xFF41573C),
    (.12, .82, .12, 0xFF5E7B50),
  ];

  void _paintTerrain(Canvas canvas, Size size) {
    for (final (fx, fy, fr, colour) in _blobs) {
      final c = Offset(size.width * fx, size.height * fy);
      // CSS sizes a `circle` gradient to its farthest corner.
      final far = [
        (c - Offset.zero).distance,
        (c - Offset(size.width, 0)).distance,
        (c - Offset(0, size.height)).distance,
        (c - Offset(size.width, size.height)).distance,
      ].reduce(math.max);
      canvas.drawCircle(c, far * fr, Paint()..color = Color(colour));
    }
    // Two diagonal hatches at 58deg / -38deg, then a 34px white grid.
    _hatch(canvas, size, 58, 20, const Color(0xFF141E14).withOpacity(.5 * .35));
    _hatch(canvas, size, -38, 26, const Color(0xFF141E14).withOpacity(.4 * .35));
    final grid = Paint()
      ..color = Colors.white.withOpacity(.15 * .25)
      ..strokeWidth = 1;
    for (var y = 0.0; y < size.height; y += 34) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    for (var x = 0.0; x < size.width; x += 34) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
  }

  void _hatch(Canvas canvas, Size size, double degrees, double step, Color colour) {
    final paint = Paint()
      ..color = colour
      ..strokeWidth = 1;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.rotate(degrees * math.pi / 180);
    final reach = size.width + size.height;
    for (var d = -reach; d < reach; d += step) {
      canvas.drawLine(Offset(-reach, d), Offset(reach, d), paint);
    }
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    _paintTerrain(canvas, size);
    if (closed && ordered.length >= 3) {
      canvas.drawPath(
        Path()..addPolygon(ordered, true),
        Paint()..color = AppColors.brass.withOpacity(.32),
      );
      canvas.drawPath(
        Path()..addPolygon(ordered, true),
        Paint()
          ..color = AppColors.cream
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
    } else if (ordered.length >= 2) {
      // `stroke-dasharray="4 3"` on the in-progress polyline.
      final stroke = Paint()
        ..color = AppColors.cream
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6;
      for (final metric in (Path()..addPolygon(ordered, false)).computeMetrics()) {
        var d = 0.0;
        while (d < metric.length) {
          canvas.drawPath(metric.extractPath(d, math.min(d + 4, metric.length)), stroke);
          d += 7;
        }
      }
    }
    for (var i = 0; i < points.length; i++) {
      final isHead = order.isNotEmpty && order.first == i;
      final fill = isHead && !closed
          ? AppColors.brass
          : order.contains(i)
              ? const Color(0xFF7FA88A)
              : AppColors.cream;
      final radius = isHead && connecting && !closed ? 7.0 : 5.0;
      canvas.drawCircle(points[i], radius, Paint()..color = fill);
      canvas.drawCircle(
        points[i],
        radius,
        Paint()
          ..color = AppColors.forest
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PolyPainter oldDelegate) => true;
}
