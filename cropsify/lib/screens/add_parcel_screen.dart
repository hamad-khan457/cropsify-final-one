import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/parcel_model.dart';
import '../data/models/place_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import 'plan_limit_prompt.dart';

enum _DrawPhase { place, connect }

/// Which part of an existing parcel [AddParcelScreen] corrects.
enum ParcelEditSection { boundary, details }

/// Registers a parcel in three steps — or, given [editing], corrects one that
/// was registered wrongly: just the boundary (the map step) or just the details
/// (name, soil, pH, NPK, irrigation), saved with `PATCH /parcels/:id`. Pops with
/// the saved [ParcelModel] when an edit is saved.
class AddParcelScreen extends StatefulWidget {
  final ParcelModel? editing;
  final ParcelEditSection section;
  const AddParcelScreen({super.key, this.editing, this.section = ParcelEditSection.boundary});
  @override
  State<AddParcelScreen> createState() => _AddParcelScreenState();
}

class _AddParcelScreenState extends State<AddParcelScreen> {
  static const soilOptions = ['Loam', 'Clay loam', 'Sandy loam', 'Silt'];
  static const irrOptions = ['Canal', 'Tube-well', 'Rain-fed', 'Drip'];

  /// Offered before anything is typed, and matched by name when search is
  /// offline. Anything else goes through place search.
  static const _quickPicks = <PlaceResult>[
    PlaceResult(name: 'Multan', subtitle: 'Multan District, Punjab', kind: 'city',
        lat: 30.1575, lon: 71.5249, area: 'Multan', district: 'Multan'),
    PlaceResult(name: 'Bahawalpur', subtitle: 'Bahawalpur District, Punjab', kind: 'city',
        lat: 29.3956, lon: 71.6836, area: 'Bahawalpur', district: 'Bahawalpur'),
    PlaceResult(name: 'Muzaffargarh', subtitle: 'Muzaffargarh District, Punjab', kind: 'city',
        lat: 30.0703, lon: 71.1933, area: 'Muzaffargarh', district: 'Muzaffargarh'),
    PlaceResult(name: 'Kot Addu', subtitle: 'Kot Addu District, Punjab', kind: 'city',
        lat: 30.4700, lon: 70.9660, area: 'Kot Addu', district: 'Kot Addu'),
    PlaceResult(name: 'Lodhran', subtitle: 'Lodhran District, Punjab', kind: 'city',
        lat: 29.5339, lon: 71.6324, area: 'Lodhran', district: 'Lodhran'),
    PlaceResult(name: 'Vehari', subtitle: 'Vehari District, Punjab', kind: 'city',
        lat: 30.0445, lon: 72.3556, area: 'Vehari', district: 'Vehari'),
    PlaceResult(name: 'Rahim Yar Khan', subtitle: 'Rahim Yar Khan District, Punjab', kind: 'city',
        lat: 28.4202, lon: 70.2952, area: 'Rahim Yar Khan', district: 'Rahim Yar Khan'),
    PlaceResult(name: 'Dera Ghazi Khan', subtitle: 'Dera Ghazi Khan District, Punjab', kind: 'city',
        lat: 30.0561, lon: 70.6348, area: 'Dera Ghazi Khan', district: 'Dera Ghazi Khan'),
  ];

  /// ESRI World Imagery: satellite tiles with no API key (same as the previous app).
  static const _imageryUrl =
      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  static const _labelsUrl =
      'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}';
  static const _userAgentPackage = 'com.cropsify.cropsify';

  int step = 1;

  // Boundary drawing: points are dropped first, then joined in order.
  final _map = MapController();
  final points = <LatLng>[];
  final connectOrder = <int>[];
  _DrawPhase phase = _DrawPhase.place;
  bool closed = false;
  int? _dragging;

  String placeName = 'Multan District, Punjab';

  /// What the parcel's "Location / village" field is pre-filled with — the
  /// picked place and its district ("Alipur, Islamabad"). Null for a bare
  /// coordinate, which says nothing a person would call a location.
  String? _placeLocation = 'Multan';

  final placeQuery = TextEditingController();
  final _queryFocus = FocusNode();
  List<PlaceResult> _searchResults = const [];
  bool _searching = false;
  String? _searchError;
  Timer? _searchDebounce;

  /// Increments per request, so a slow answer to "kot" cannot replace the
  /// answer to "kot addu" that arrived first.
  int _searchSeq = 0;
  bool _locating = false;

  final name = TextEditingController();
  final location = TextEditingController();
  final ph = TextEditingController();
  final npk = TextEditingController();
  /// Null only when correcting a parcel that never had one recorded — a chip
  /// is not pre-selected then, so saving does not quietly invent a soil.
  String? soil = 'Loam';
  String? irrigation = 'Canal';
  String? _nameError, _phError, _npkError;
  bool _saving = false;

  /// The acreage the backend measured from the saved boundary. PostGIS measures
  /// it geodesically from the stored polygon, so once it arrives it replaces the
  /// local estimate; [polygonAcres] only drives the live readout before that.
  double? _serverArea;

  bool get _editing => widget.editing != null;

  /// Correcting a stored soil type the add flow does not offer (Clay, Sandy)
  /// must still show it selected, so editing offers every type the server takes.
  List<String> get _soilChoices => _editing ? ParcelModel.soilCodes.keys.toList() : soilOptions;
  List<String> get _irrigationChoices =>
      _editing ? ParcelModel.irrigationCodes.keys.toList() : irrOptions;

  @override
  void initState() {
    super.initState();
    // Focus alone shows the recent places, so the list has to redraw on it.
    _queryFocus.addListener(() => setState(() {}));
    final e = widget.editing;
    if (e != null) _loadExisting(e);
  }

  /// Starts the edit from what is stored: the boundary already closed (drag a
  /// dot, or reset and redraw) and every field filled in.
  void _loadExisting(ParcelModel e) {
    step = widget.section == ParcelEditSection.boundary ? 1 : 2;
    placeName = e.name;
    _placeLocation = null;
    if (e.coordinates.length >= 3) {
      points.addAll(e.coordinates);
      connectOrder.addAll(List.generate(points.length, (i) => i));
      phase = _DrawPhase.connect;
      closed = true;
    }
    name.text = e.name;
    location.text = e.location ?? '';
    if (e.phLevel != null) ph.text = _number(e.phLevel!);
    if (e.nitrogen != null && e.phosphorus != null && e.potassium != null) {
      npk.text = [e.nitrogen!, e.phosphorus!, e.potassium!].map(_number).join('-');
    }
    soil = ParcelModel.soilCodes.entries.where((c) => c.value == e.soilType).firstOrNull?.key;
    irrigation =
        ParcelModel.irrigationCodes.entries.where((c) => c.value == e.irrigation).firstOrNull?.key;
  }

  /// 7.0 -> "7", 7.25 -> "7.25": what a person would have typed.
  static String _number(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _queryFocus.dispose();
    placeQuery.dispose();
    name.dispose();
    location.dispose();
    ph.dispose();
    npk.dispose();
    super.dispose();
  }

  List<LatLng> get _orderedPoints =>
      connectOrder.where((i) => i < points.length).map((i) => points[i]).toList();

  double get area => _serverArea ?? (closed ? polygonAcres(_orderedPoints) : 0);

  bool get canConnect => points.length >= 3 && phase == _DrawPhase.place;

  String get mapHint => closed
      ? 'Boundary complete — drag a dot to adjust, or reset to redo.'
      : phase == _DrawPhase.connect
          ? 'Tap dots in order to join them. Tap the first dot again to close the boundary.'
          : 'Tap the satellite map to drop boundary points around the field.';

  String get phaseBadge => closed
      ? 'Closed'
      : phase == _DrawPhase.connect
          ? 'Step 2 — connect'
          : 'Step 1 — place';

  // ---- Place search / location ----

  /// How close to zoom on a place with no extent to fit.
  static double _zoomFor(String kind) => switch (kind) {
        'region' => 10,
        'city' => 13,
        'village' => 15,
        'road' => 16,
        _ => 17, // a landmark, or a pasted coordinate
      };

  void _pickPlace(PlaceResult place) {
    _searchDebounce?.cancel();
    _searchSeq++; // anything still in flight is now an answer to an old question
    FocusScope.of(context).unfocus();
    if (place.kind != 'point') context.read<AppState>().rememberPlace(place);
    setState(() {
      placeName = place.subtitle.isEmpty || place.kind == 'point'
          ? place.name
          : '${place.name}, ${place.subtitle.split(',').first.trim()}';
      _placeLocation = place.kind == 'point' ? null : place.locationLabel;
      placeQuery.clear();
      _searchResults = const [];
      _searchError = null;
      _searching = false;
      // A new parcel starts again at the new place. Correcting one, the search
      // only moves the map: the stored boundary stays until Reset.
      if (!_editing) {
        points.clear();
        connectOrder.clear();
        phase = _DrawPhase.place;
        closed = false;
      }
    });

    // A district fills the view; a mosque or a farmhouse is zoomed in on. A tiny
    // extent is still capped, so the imagery stays sharp enough to draw on.
    final b = place.bbox;
    final hasArea = b != null && (b.north - b.south).abs() > 1e-4 && (b.east - b.west).abs() > 1e-4;
    if (hasArea) {
      _map.fitCamera(CameraFit.bounds(
        bounds: LatLngBounds(LatLng(b.south, b.west), LatLng(b.north, b.east)),
        padding: const EdgeInsets.all(28),
        maxZoom: 17,
      ));
    } else {
      _map.move(place.point, _zoomFor(place.kind));
    }
  }

  /// Type-ahead: waits for a pause in typing, then asks for places near what the
  /// map is showing — so "Alipur" means the one in view, as in Google Maps.
  void _onQueryChanged(String value) {
    _searchDebounce?.cancel();
    final q = value.trim();
    setState(() {
      _searchError = null;
      if (q.length < 2) {
        _searchResults = const [];
        _searching = false;
      }
    });
    if (q.length < 2 || PlaceResult.parseCoordinates(q) != null) return;
    _searchDebounce = Timer(const Duration(milliseconds: 350), () => _searchPlaces(q));
  }

  Future<void> _searchPlaces(String q) async {
    final seq = ++_searchSeq;
    setState(() => _searching = true);
    try {
      final found = await context.read<AppState>().searchPlaces(q, near: _map.camera.center);
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _searchResults = found;
        _searchError = found.isEmpty ? 'No places found for "$q"' : null;
      });
    } on AppException catch (e) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _searchResults = const [];
        _searchError = e.isNetwork
            ? 'Place search is offline — showing saved places only'
            : e.message;
      });
    } finally {
      if (mounted && seq == _searchSeq) setState(() => _searching = false);
    }
  }

  /// Enter picks the top suggestion, as it does in Google Maps.
  void _submitQuery(List<PlaceResult> suggestions) {
    if (suggestions.isNotEmpty) {
      _pickPlace(suggestions.first);
    } else if (placeQuery.text.trim().length >= 2) {
      _searchDebounce?.cancel();
      _searchPlaces(placeQuery.text.trim());
    }
  }

  /// What the list under the search box shows.
  ///  * nothing typed, box focused → recent places, then the quick picks;
  ///  * coordinates or a Google Maps link → "go to" that point first;
  ///  * otherwise → search results, or saved places matching by name when
  ///    search found nothing or is offline.
  List<PlaceResult> _suggestions(AppState app) {
    final q = placeQuery.text.trim();
    if (q.isEmpty) {
      if (!_queryFocus.hasFocus) return const [];
      final recent = app.recentPlaces;
      return [
        ...recent,
        ..._quickPicks.where((p) => !recent.any((r) => r.name == p.name)),
      ];
    }
    final point = PlaceResult.parseCoordinates(q);
    if (point != null) return [point];
    if (_searchResults.isNotEmpty) return _searchResults;
    if (_searching) return const [];
    final lower = q.toLowerCase();
    return [
      ...app.recentPlaces,
      ..._quickPicks,
    ].where((p) => p.name.toLowerCase().contains(lower)).toList();
  }

  Future<void> _goToMyLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) showToast(context, 'Turn on location services to use your position');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        if (mounted) showToast(context, 'Location permission is needed to find you');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      if (!mounted) return;
      final here = LatLng(pos.latitude, pos.longitude);
      setState(() {
        placeName = 'My location';
        _placeLocation = null;
      });
      _map.move(here, 17);
      unawaited(_nameMyLocation(here));
    } catch (_) {
      if (mounted) showToast(context, 'Could not get your location');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// "Near Alipur, Islamabad" instead of "My location", once the server has
  /// named the spot. Without a connection it simply stays "My location".
  Future<void> _nameMyLocation(LatLng here) async {
    try {
      final place = await context.read<AppState>().reversePlace(here);
      if (!mounted || place == null || placeName != 'My location') return;
      setState(() {
        placeName = 'Near ${place.area ?? place.name}';
        _placeLocation = place.locationLabel;
      });
    } on AppException {
      // Naming is a nicety; the map is already where it should be.
    }
  }

  // ---- Drawing ----

  void _tapMap(LatLng at) {
    // The first tap with the search list open only closes it — dropping a point
    // under a list the user was dismissing would be a surprise to undo.
    if (_queryFocus.hasFocus) {
      _queryFocus.unfocus();
      return;
    }
    if (closed || phase != _DrawPhase.place || _dragging != null) return;
    setState(() => points.add(at));
  }

  void _tapDot(int i) {
    if (closed || phase != _DrawPhase.connect) return;
    if (connectOrder.isNotEmpty && i == connectOrder.first && connectOrder.length >= 3) {
      setState(() => closed = true);
      showToast(context, 'Boundary closed — ready to save');
      return;
    }
    if (connectOrder.contains(i)) return;
    setState(() => connectOrder.add(i));
  }

  /// Moves a dot by a screen-space delta. Screen and projected pixels differ
  /// only by a translation, so the delta applies directly.
  void _dragDot(int i, Offset delta) {
    final cam = _map.camera;
    final p = cam.project(points[i]);
    setState(() => points[i] = cam.unproject(math.Point(p.x + delta.dx, p.y + delta.dy)));
  }

  void _startConnect() => setState(() {
        phase = _DrawPhase.connect;
        connectOrder.clear();
      });

  void _joinInOrder() {
    setState(() {
      connectOrder
        ..clear()
        ..addAll(List.generate(points.length, (i) => i));
      closed = true;
    });
    showToast(context, 'Boundary closed — ready to save');
  }

  void _undo() => setState(() {
        if (phase == _DrawPhase.connect) {
          if (closed) {
            closed = false;
          } else if (connectOrder.isNotEmpty) {
            connectOrder.removeLast();
          } else {
            phase = _DrawPhase.place;
          }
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

  // ---- Flow ----

  bool _validateDetails() {
    final n = name.text.trim();
    final phText = ph.text.trim();
    final phValue = double.tryParse(phText);
    setState(() {
      _nameError = n.isEmpty
          ? 'Give the parcel a name'
          : n.length > 100
              ? 'Keep the name under 100 characters'
              : null;
      _phError = phText.isNotEmpty && (phValue == null || phValue < 0 || phValue > 14)
          ? 'pH must be between 0 and 14'
          : null;
      _npkError = npk.text.trim().isNotEmpty && parseNpk(npk.text) == null
          ? 'Use N-P-K, e.g. 120-60-60'
          : null;
    });
    return _nameError == null && _phError == null && _npkError == null;
  }

  void _next() {
    if (_editing) {
      if (step == 1 ? _boundaryOk() : _validateDetails()) _saveEdit();
      return;
    }
    if (step == 1) {
      if (!_boundaryOk()) return;
      // The searched place and its district — what crop plans and weather read.
      if (location.text.trim().isEmpty && _placeLocation != null) location.text = _placeLocation!;
      setState(() => step = 2);
    } else if (step == 2) {
      if (!_validateDetails()) return;
      FocusScope.of(context).unfocus();
      setState(() => step = 3);
    } else {
      _save();
    }
  }

  bool _boundaryOk() {
    if (!closed) {
      showToast(context, 'Close the boundary before continuing');
      return false;
    }
    if (area < 0.1) {
      showToast(context, 'The boundary is too small — zoom in and mark the whole field');
      return false;
    }
    if (area > 10000) {
      showToast(context, 'The boundary is over 10,000 acres — check the points');
      return false;
    }
    return true;
  }

  /// Saves a correction: the boundary alone, or the details alone, so one
  /// section's edit cannot overwrite the other with what this screen loaded.
  Future<void> _saveEdit() async {
    if (_saving) return;
    final state = context.read<AppState>();
    final id = widget.editing!.id;
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      final ParcelModel saved;
      if (step == 1) {
        saved = await state.updateParcel(id, coordinates: _orderedPoints);
      } else {
        saved = await state.updateParcel(
          id,
          name: name.text.trim(),
          location: location.text,
          soilType: ParcelModel.soilCodes[soil],
          irrigation: ParcelModel.irrigationCodes[irrigation],
          soil: (ph: double.tryParse(ph.text.trim()), npk: parseNpk(npk.text)),
        );
      }
      if (!mounted) return;
      final acres = saved.areaAcres;
      showToast(
          context,
          step == 1 && acres != null
              ? 'Boundary saved — measured at ${acres.toStringAsFixed(acres < 10 ? 2 : 1)} acres'
              : 'Parcel details saved');
      Navigator.of(context).pop(saved);
    } on AppException catch (e) {
      if (!mounted) return;
      final fieldMessage = e.errorFor('coordinates')
          ?? e.fieldErrors?.map((f) => f['message']).whereType<String>().firstOrNull;
      showToast(context, fieldMessage ?? e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final state = context.read<AppState>();
    final nutrients = parseNpk(npk.text);
    setState(() => _saving = true);
    try {
      final saved = await state.registerParcel(
        name: name.text.trim(),
        location: location.text.trim(),
        areaAcres: area,
        soilType: ParcelModel.soilCodes[soil],
        phLevel: double.tryParse(ph.text.trim()),
        nitrogen: nutrients?.n,
        phosphorus: nutrients?.p,
        potassium: nutrients?.k,
        irrigation: ParcelModel.irrigationCodes[irrigation],
        coordinates: _orderedPoints,
      );
      if (!mounted) return;
      // The area the backend measured wins over the one drawn here.
      if (saved.areaAcres != null) setState(() => _serverArea = saved.areaAcres);
      showToast(context,
          'Parcel registered and activated — ${area.toStringAsFixed(area < 10 ? 2 : 1)} acres');
      Navigator.of(context).pop();
    } on AppException catch (e) {
      if (!mounted) return;
      if (e.isPlanLimit) {
        await showPlanLimit(context, e);
        return;
      }
      // A rejected boundary comes back as a 422 on `coordinates`; show that
      // message first, because it is the one the user can act on.
      final fieldMessage = e.errorFor('coordinates')
          ?? e.fieldErrors?.map((f) => f['message']).whereType<String>().firstOrNull;
      showToast(context, fieldMessage ?? e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _back() {
    if (_saving) return;
    if (step > 1 && !_editing) {
      setState(() => step--);
    } else {
      Navigator.of(context).maybePop();
    }
  }

  static const _stepNames = ['Boundary', 'Details', 'Review'];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MColors.page,
      // The map step keeps its size when the search keyboard opens.
      resizeToAvoidBottomInset: step != 1,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(MShape.gutter, 8, MShape.gutter, 8),
              child: Row(
                children: [
                  MIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onTap: _back),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_editing ? widget.editing!.name : 'Step $step of 3 · ${_stepNames[step - 1]}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MText.secondary(color: MColors.brassDeep, weight: FontWeight.w600)),
                        Text(
                            !_editing
                                ? 'Register parcel'
                                : step == 1
                                    ? 'Edit boundary'
                                    : 'Edit details',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MText.pageTitle()),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  const MIconBadge(Icons.landscape_rounded, size: 40),
                ],
              ),
            ),
            if (!_editing) _stepper(),
            Expanded(
              child: step == 1
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(MShape.gutter, 12, MShape.gutter, 12),
                      child: _step1(),
                    )
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(MShape.gutter, 12, MShape.gutter, 24),
                      children: [
                        if (step == 2) ..._step2(),
                        if (step == 3) ..._step3(),
                      ],
                    ),
            ),
            MPinnedBar(
              child: MPrimaryButton(
                label: _editing
                    ? (step == 1 ? 'Save boundary' : 'Save changes')
                    : step == 3
                        ? 'Save and activate'
                        : 'Continue',
                icon: _editing || step == 3 ? Icons.check_rounded : Icons.arrow_forward_rounded,
                loading: _saving,
                onTap: _saving ? null : _next,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Boundary · Details · Review: numbered dots joined by a line. A finished
  /// step shows a tick and can be tapped to go back to it.
  Widget _stepper() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(MShape.gutter, 2, MShape.gutter, 4),
      child: MCard(
        radius: MShape.tile,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0)
                Expanded(
                  child: Container(
                    height: 3,
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: step > i ? MColors.forest : MColors.track,
                      borderRadius: MShape.r(2),
                    ),
                  ),
                ),
              _stepDot(i + 1),
            ],
          ],
        ),
      ),
    );
  }

  Widget _stepDot(int n) {
    final done = step > n;
    final current = step == n;
    return InkWell(
      borderRadius: MShape.r(MShape.field),
      onTap: done && !_saving ? () => setState(() => step = n) : null,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: done || current ? MColors.forest : MColors.card,
                border: Border.all(color: done || current ? MColors.forest : MColors.line, width: 1.5),
              ),
              child: done
                  ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
                  : Text('$n',
                      style: MText.pill(color: current ? Colors.white : MColors.muted, weight: FontWeight.w600)),
            ),
            // Only the current step is named, so the bar fits a small phone.
            if (current) ...[
              const SizedBox(width: 6),
              Text(_stepNames[n - 1], style: MText.pill(color: MColors.forest, weight: FontWeight.w700)),
            ],
          ],
        ),
      ),
    );
  }

  // ---- Step 1: locate and draw ----

  Widget _step1() {
    final q = placeQuery.text.trim();
    final suggestions = _suggestions(context.watch<AppState>());
    final focused = _queryFocus.hasFocus;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The search bar: a white pill with a green search icon, as on the
        // other pages, outlined in green while it is being typed in.
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          height: 52,
          padding: const EdgeInsets.only(left: 6, right: 4),
          decoration: BoxDecoration(
            color: MColors.card,
            borderRadius: MShape.r(MShape.button),
            border: Border.all(color: focused ? MColors.forest : MColors.cardBorder, width: focused ? 1.6 : 1),
            boxShadow: MShape.iconButtonShadow,
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: MColors.leafWash, borderRadius: MShape.r(12)),
                child: const Icon(Icons.search_rounded, size: 20, color: MColors.forest),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: placeQuery,
                  focusNode: _queryFocus,
                  textInputAction: TextInputAction.search,
                  onChanged: _onQueryChanged,
                  onSubmitted: (_) => _submitQuery(suggestions),
                  style: MText.body(),
                  cursorColor: MColors.forest,
                  decoration: InputDecoration(
                    isDense: true,
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintText: 'Search village, district or coordinates',
                    hintMaxLines: 1,
                    hintStyle: MText.body(color: MColors.muted).copyWith(overflow: TextOverflow.ellipsis),
                  ),
                ),
              ),
              if (_searching)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest),
                  ),
                )
              else if (q.isNotEmpty)
                IconButton(
                  onPressed: () {
                    _searchDebounce?.cancel();
                    _searchSeq++;
                    placeQuery.clear();
                    setState(() {
                      _searchResults = const [];
                      _searchError = null;
                    });
                  },
                  tooltip: 'Clear',
                  icon: const Icon(Icons.cancel_rounded, size: 20, color: MColors.muted),
                )
              else
                IconButton(
                  onPressed: _goToMyLocation,
                  tooltip: 'My location',
                  icon: const Icon(Icons.my_location_rounded, size: 20, color: MColors.forest),
                ),
            ],
          ),
        ),
        if (_searchError != null && q.isNotEmpty) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(_searchError!, style: MText.secondary()),
          ),
        ],
        const SizedBox(height: 10),
        // What to do next, in one short line.
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: closed ? MColors.leafWash : MColors.brassWash,
            borderRadius: MShape.r(MShape.field),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(closed ? Icons.check_circle_rounded : Icons.touch_app_rounded,
                  size: 18, color: closed ? MColors.forest : MColors.brassDeep),
              const SizedBox(width: 8),
              Expanded(
                child: Text(mapHint,
                    style: MText.secondary(color: closed ? MColors.forest : MColors.brassDeep, weight: FontWeight.w500)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: const Color(0xFF3A5140),
              borderRadius: MShape.r(MShape.card),
              boxShadow: MShape.navShadow,
            ),
            child: Stack(
              children: [
                _satelliteMap(),
                Positioned(
                  top: 10,
                  left: 10,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 190),
                    child: _mapChip(Icons.satellite_alt_rounded, placeName),
                  ),
                ),
                Positioned(top: 10, right: 10, child: _phaseChip(phaseBadge)),
                Positioned(bottom: 10, left: 10, child: _mapChip(Icons.place_rounded, '${points.length} points')),
                Positioned(
                  bottom: 6,
                  right: 60,
                  child: Text('Imagery © Esri',
                      style: MText.pill(color: const Color(0xCCFFFFFF), weight: FontWeight.w400).copyWith(fontSize: 9)),
                ),
                Positioned(bottom: 10, right: 10, child: _locateButton()),
                if (suggestions.isNotEmpty)
                  Positioned(top: 0, left: 0, right: 0, child: _suggestionList(suggestions)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            if (canConnect)
              Expanded(child: _toolBtn('Connect dots', Icons.timeline_rounded, _startConnect, accent: true))
            else if (phase == _DrawPhase.connect && !closed && points.length >= 3)
              Expanded(child: _toolBtn('Join in order', Icons.polyline_rounded, _joinInOrder, accent: true))
            else
              Expanded(child: _areaCard()),
            const SizedBox(width: 8),
            _iconTool('Undo', Icons.undo_rounded, _undo),
            const SizedBox(width: 8),
            _iconTool('Reset', Icons.refresh_rounded, _reset),
          ],
        ),
        if (canConnect || (phase == _DrawPhase.connect && !closed && points.length >= 3)) ...[
          const SizedBox(height: 8),
          _areaCard(),
        ],
      ],
    );
  }

  /// The measured area, with a tick once the boundary is closed.
  Widget _areaCard() {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: closed ? MColors.leafWash : MColors.card,
        borderRadius: MShape.r(MShape.button),
        border: Border.all(color: closed ? MColors.forest.withOpacity(.35) : MColors.cardBorder),
      ),
      child: Row(
        children: [
          Icon(closed ? Icons.check_circle_rounded : Icons.straighten_rounded,
              size: 20, color: closed ? MColors.forest : MColors.muted),
          const SizedBox(width: 8),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(TextSpan(children: [
                TextSpan(
                    text: area.toStringAsFixed(area < 10 ? 2 : 1),
                    style: MText.figure(size: 20, color: MColors.forest)),
                TextSpan(text: ' acres', style: MText.secondary()),
              ])),
            ),
          ),
        ],
      ),
    );
  }

  Widget _satelliteMap() {
    final ordered = _orderedPoints;
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: _quickPicks.first.point,
        initialZoom: 13,
        // Correcting a boundary opens on it, not on Multan.
        initialCameraFit: _editing && points.length >= 3
            ? CameraFit.coordinates(
                coordinates: List.of(points), padding: const EdgeInsets.all(36), maxZoom: 18)
            : null,
        minZoom: 4,
        maxZoom: 19,
        interactionOptions: InteractionOptions(
          flags: _dragging != null ? InteractiveFlag.none : InteractiveFlag.all & ~InteractiveFlag.rotate,
        ),
        onTap: (_, at) => _tapMap(at),
      ),
      children: [
        TileLayer(
          urlTemplate: _imageryUrl,
          userAgentPackageName: _userAgentPackage,
          maxNativeZoom: 17,
          maxZoom: 19,
        ),
        TileLayer(
          urlTemplate: _labelsUrl,
          userAgentPackageName: _userAgentPackage,
          maxNativeZoom: 17,
          maxZoom: 19,
        ),
        if (closed && ordered.length >= 3)
          PolygonLayer(polygons: [
            Polygon(
              points: ordered,
              color: const Color(0xFF7DDC9C).withOpacity(.30),
              borderColor: Colors.white,
              borderStrokeWidth: 2.2,
            ),
          ])
        else if (ordered.length >= 2)
          PolylineLayer(polylines: [
            Polyline(
              points: ordered,
              color: Colors.white,
              strokeWidth: 2,
              // flutter_map 7 asserts on segments.length, so this cannot be const.
              pattern: StrokePattern.dashed(segments: const [5, 4]),
            ),
          ]),
        MarkerLayer(
          markers: [
            for (var i = 0; i < points.length; i++)
              Marker(
                point: points[i],
                width: 36,
                height: 36,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _tapDot(i),
                  onPanStart: (_) => setState(() => _dragging = i),
                  onPanUpdate: (d) => _dragDot(i, d.delta),
                  onPanEnd: (_) => setState(() => _dragging = null),
                  onPanCancel: () => setState(() => _dragging = null),
                  child: Center(child: _dot(i)),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _dot(int i) {
    final isHead = connectOrder.isNotEmpty && connectOrder.first == i;
    final fill = isHead && !closed
        ? MColors.brass
        : connectOrder.contains(i)
            ? const Color(0xFF7DDC9C)
            : Colors.white;
    final size = (isHead && phase == _DrawPhase.connect && !closed) || _dragging == i ? 18.0 : 14.0;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: fill,
        shape: BoxShape.circle,
        border: Border.all(color: MColors.forest, width: 2),
        boxShadow: const [BoxShadow(color: Color(0x55000000), blurRadius: 4, offset: Offset(0, 1))],
      ),
    );
  }

  static IconData _iconFor(String kind) => switch (kind) {
        'city' => Icons.location_city_rounded,
        'village' => Icons.holiday_village_rounded,
        'region' => Icons.map_rounded,
        'road' => Icons.add_road,
        'point' => Icons.gps_fixed,
        _ => Icons.place_rounded,
      };

  /// Google-Maps-style rows: an icon for the kind of place, the name, and where
  /// it is underneath. Recently picked places carry a clock instead.
  Widget _suggestionList(List<PlaceResult> suggestions) {
    final recent = context.read<AppState>().recentPlaces;
    final showingRecent = placeQuery.text.trim().isEmpty;
    return Container(
      margin: const EdgeInsets.all(8),
      clipBehavior: Clip.antiAlias,
      constraints: const BoxConstraints(maxHeight: 260),
      decoration: BoxDecoration(
        borderRadius: MShape.r(MShape.tile),
        color: MColors.card,
        boxShadow: MShape.navShadow,
      ),
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(vertical: 6),
        shrinkWrap: true,
        itemCount: suggestions.length,
        separatorBuilder: (_, __) => const Divider(height: 1, indent: 60, color: MColors.skeleton),
        itemBuilder: (_, i) {
          final p = suggestions[i];
          final isRecent = showingRecent && recent.contains(p);
          return InkWell(
            onTap: () => _pickPlace(p),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  MIconBadge(isRecent ? Icons.history_rounded : _iconFor(p.kind),
                      size: 36, tone: isRecent ? MTone.neutral : MTone.leaf),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.kind == 'point' ? 'Go to ${p.name}' : p.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14)),
                        if (p.subtitle.isNotEmpty)
                          Text(p.subtitle,
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                      ],
                    ),
                  ),
                  const Icon(Icons.north_west_rounded, size: 16, color: MColors.muted),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _locateButton() {
    return DecoratedBox(
      decoration: const BoxDecoration(shape: BoxShape.circle, boxShadow: MShape.iconButtonShadow),
      child: Material(
        color: MColors.card,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: _goToMyLocation,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Center(
              child: _locating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest),
                    )
                  : const Icon(Icons.my_location_rounded, size: 20, color: MColors.forest),
            ),
          ),
        ),
      ),
    );
  }

  /// A dark glass pill over the map: an icon and a short label.
  Widget _mapChip(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(color: const Color(0xB314241A), borderRadius: MShape.r(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white),
          const SizedBox(width: 5),
          Flexible(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MText.pill(color: Colors.white, weight: FontWeight.w500)),
          ),
        ],
      ),
    );
  }

  /// The drawing phase, in a white pill in the map's top-right corner.
  Widget _phaseChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: closed ? MColors.forest : Colors.white,
        borderRadius: MShape.r(999),
      ),
      child: Text(text,
          style: MText.pill(color: closed ? Colors.white : MColors.forest, weight: FontWeight.w600)),
    );
  }

  /// The accent button is filled forest and stretches; Undo and Reset are
  /// white with a green icon.
  Widget _toolBtn(String label, IconData icon, VoidCallback onTap, {bool accent = false}) {
    final fg = accent ? Colors.white : MColors.forest;
    return Material(
      color: accent ? MColors.forest : MColors.card,
      borderRadius: MShape.r(MShape.button),
      child: InkWell(
        borderRadius: MShape.r(MShape.button),
        onTap: onTap,
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: MShape.r(MShape.button),
            border: accent ? null : Border.all(color: MColors.cardBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MText.body(color: fg, weight: FontWeight.w600).copyWith(fontSize: 14)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Undo and Reset: a 48 px white square with a green icon and its name as
  /// the tooltip.
  Widget _iconTool(String label, IconData icon, VoidCallback onTap) {
    return Tooltip(
      message: label,
      child: Material(
        color: MColors.card,
        shape: RoundedRectangleBorder(
          borderRadius: MShape.r(MShape.button),
          side: const BorderSide(color: MColors.cardBorder),
        ),
        child: InkWell(
          borderRadius: MShape.r(MShape.button),
          onTap: onTap,
          child: SizedBox(width: 48, height: 48, child: Icon(icon, size: 22, color: MColors.forest)),
        ),
      ),
    );
  }

  // ---- Step 2: details ----

  List<Widget> _step2() {
    return [
      MFormSection(
        number: 1,
        title: 'Name and place',
        children: [
          MTextField(
            label: 'Parcel name',
            hint: 'e.g. Chak 45 South',
            controller: name,
            error: _nameError,
            onChanged: (_) {
              if (_nameError != null) setState(() => _nameError = null);
            },
          ),
          MTextField(label: 'Location / village', hint: 'e.g. Chak 45, Multan', controller: location),
        ],
      ),
      mGap,
      MFormSection(
        number: 2,
        title: 'Soil',
        children: [
          _chips(_soilChoices, soil, (v) => setState(() => soil = v), Icons.grass_rounded),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                  child: MTextField(
                      label: 'Soil pH',
                      hint: '7.2',
                      controller: ph,
                      error: _phError,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true))),
              const SizedBox(width: 12),
              Expanded(
                  child: MTextField(label: 'NPK kg/ac', hint: '120-60-60', controller: npk, error: _npkError)),
            ],
          ),
          Text('pH and NPK are optional — add them from a soil test for better crop advice.',
              style: MText.secondary()),
        ],
      ),
      mGap,
      MFormSection(
        number: 3,
        title: 'Irrigation source',
        children: [
          _chips(_irrigationChoices, irrigation, (v) => setState(() => irrigation = v), Icons.water_drop_rounded),
        ],
      ),
      if (_editing) ...[
        mGap,
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: MColors.brassWash, borderRadius: MShape.r(MShape.field)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.info_outline_rounded, size: 18, color: MColors.brassDeep),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    'Leave pH or NPK empty to clear a value entered by mistake. An accepted crop '
                    'plan keeps the figures it was made with — change the crop plan for one that '
                    'reads the corrected soil.',
                    style: MText.secondary(color: MColors.brassDeep)),
              ),
            ],
          ),
        ),
      ],
    ];
  }

  Widget _chips(List<String> options, String? value, ValueChanged<String> onPick, IconData icon) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final o in options)
          MChoiceChip(label: o, selected: o == value, icon: icon, onTap: () => onPick(o)),
      ],
    );
  }

  // ---- Step 3: confirm ----

  List<Widget> _step3() {
    String orDash(String s) => s.trim().isEmpty ? '—' : s.trim();
    void goTo(int s) => setState(() => step = s);
    return [
      MCard(
        color: MColors.hero,
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: MShape.r(MShape.tile)),
              child: const Icon(Icons.eco_rounded, size: 30, color: Colors.white),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Ready to activate', style: MText.cardTitle(color: Colors.white)),
                  const SizedBox(height: 2),
                  Text.rich(TextSpan(children: [
                    TextSpan(
                        text: area.toStringAsFixed(area < 10 ? 2 : 1),
                        style: MText.figure(size: 26, color: Colors.white)),
                    TextSpan(text: ' acres', style: MText.secondary(color: MColors.heroText)),
                  ])),
                  Text('Check the details, tap any row to change it.',
                      style: MText.secondary(color: MColors.heroText)),
                ],
              ),
            ),
          ],
        ),
      ),
      mGap,
      const MSectionLabel('Parcel', strong: true),
      const SizedBox(height: 8),
      MCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(
          children: [
            _reviewRow(Icons.badge_rounded, 'Name', orDash(name.text), () => goTo(2)),
            _reviewRow(Icons.place_rounded, 'Location', orDash(location.text), () => goTo(2)),
            _reviewRow(Icons.crop_free_rounded, 'Area', '${area.toStringAsFixed(2)} acres', () => goTo(1)),
            _reviewRow(Icons.polyline_rounded, 'Boundary', '${_orderedPoints.length} GPS points', () => goTo(1),
                last: true),
          ],
        ),
      ),
      mGap,
      const MSectionLabel('Soil and water', strong: true),
      const SizedBox(height: 8),
      MCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(
          children: [
            _reviewRow(Icons.grass_rounded, 'Soil', soil ?? '—', () => goTo(2)),
            _reviewRow(Icons.science_rounded, 'Soil pH', orDash(ph.text), () => goTo(2)),
            _reviewRow(Icons.spa_rounded, 'NPK kg/ac', orDash(npk.text), () => goTo(2)),
            _reviewRow(Icons.water_drop_rounded, 'Irrigation', irrigation ?? '—', () => goTo(2), last: true),
          ],
        ),
      ),
    ];
  }

  Widget _reviewRow(IconData icon, String label, String value, VoidCallback onEdit, {bool last = false}) {
    return InkWell(
      onTap: _saving ? null : onEdit,
      borderRadius: MShape.r(MShape.field),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: last ? null : const Border(bottom: BorderSide(color: MColors.skeleton)),
        ),
        child: Row(
          children: [
            MIconBadge(icon, size: 34),
            const SizedBox(width: 12),
            Text(label, style: MText.secondary()),
            const SizedBox(width: 12),
            Expanded(
              child: Text(value,
                  textAlign: TextAlign.right,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MText.body(weight: FontWeight.w600)),
            ),
            const SizedBox(width: 6),
            const Icon(Icons.edit_rounded, size: 16, color: MColors.forest),
          ],
        ),
      ),
    );
  }
}
