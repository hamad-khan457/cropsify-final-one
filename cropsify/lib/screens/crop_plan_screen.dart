import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/api/app_exception.dart';
import '../data/models/crop_recommendation.dart';
import '../data/repositories/recommendation_repository.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';
import 'invite_manager_screen.dart';
import 'managers_screen.dart';
import 'seasonal_calendar_screen.dart';

/// AI crop plan for one parcel.
///
/// A signed-in landowner's own parcel gets a live plan from the recommendation
/// pipeline (`POST /recommendations`). Before sign-in, or for a sample parcel,
/// the design's sample plan is shown so the flow can still be walked through.
///
/// With [recommendationId] it opens a stored recommendation instead of running a
/// new one — the next-crop suggestion made when a season ended (FR2.14), shown
/// with the figures it was made with.
class CropPlanScreen extends StatefulWidget {
  final Parcel? parcel;
  final RecommendationRepository? repository;
  final String? recommendationId;
  const CropPlanScreen({super.key, this.parcel, this.repository, this.recommendationId});
  @override
  State<CropPlanScreen> createState() => _CropPlanScreenState();
}

class _CropPlanScreenState extends State<CropPlanScreen> {
  late final RecommendationRepository _repo = widget.repository ?? RecommendationRepository();

  /// Crop id for a live plan, crop name for the sample plan.
  String? selectedCrop;
  late bool _live;
  late final bool _landowner;
  CropRecommendation? _plan;
  String? _error;
  bool _loading = false;
  bool _accepting = false;

  /// Every feasible crop is fetched; the top [_topCount] are shown until the
  /// landowner asks for the rest.
  static const _fetchLimit = 10;
  static const _topCount = 3;
  bool _showAll = false;

  late Parcel _parcel;

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    _landowner = app.role == 'landowner';

    // Opened without a parcel, fall back to one of the user's own rather than to
    // a parcel named in SampleData. Defaulting to a sample parcel sent a signed-in
    // landowner down the demo path on their own account, with plausible crops and
    // margins for land that is not theirs.
    _parcel = widget.parcel ??
        (app.myParcels?.isNotEmpty == true
            ? app.myParcels!.first.toParcel()
            : SampleData.parcels.first);

    _live = app.isAuthenticated && (app.myParcels?.any((m) => m.id == _parcel.id) ?? false);
    if (_live && _landowner) {
      _loading = true;
      _fetch();
    }
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    await _fetch();
  }

  Future<void> _fetch() async {
    try {
      final stored = widget.recommendationId;
      final plan = stored != null
          ? await _repo.get(stored)
          : await _repo.recommend(parcelId: _parcel.id, limit: _fetchLimit);
      if (!mounted) return;
      // Opened from a notification, the parcel is the suggestion's, not a default.
      final own = context.read<AppState>().myParcels?.where((m) => m.id == plan.parcelId).firstOrNull;
      setState(() {
        if (own != null) {
          _parcel = own.toParcel();
          _live = true;
        }
        _plan = plan;
        selectedCrop = plan.acceptedCropId;
        // A crop chosen earlier from further down the list stays visible.
        _showAll = plan.crops.indexWhere((c) => c.cropId == plan.acceptedCropId) >= _topCount;
      });
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<_PlanView> get _options => _plan != null
      ? _plan!.crops.map(_PlanView.live).toList()
      : SampleData.cropPlan.map(_PlanView.sample).toList();

  Future<void> _accept(_PlanView option) async {
    final plan = _plan;
    if (plan != null) {
      setState(() => _accepting = true);
      CropRecommendation accepted;
      try {
        accepted = await _repo.accept(plan.id, option.key);
        if (!mounted) return;
        // The parcel's active crop changed on the server.
        context.read<AppState>().loadParcels();
      } on AppException catch (e) {
        if (mounted) showToast(context, e.message);
        return;
      } finally {
        if (mounted) setState(() => _accepting = false);
      }
      if (!mounted) return;
      if (accepted.planConflict != null) {
        showToast(context, '${accepted.planConflict}. Close that season before starting another.');
        return;
      }
      // Nobody to run the season yet: it is saved and waits. Opening an empty
      // calendar here would read as a season under way when nothing will happen.
      if (accepted.needsManager) {
        await _askForManager(option.crop);
        return;
      }
      if (accepted.tasksCreated > 0) {
        showToast(context,
            'Season started — ${accepted.tasksCreated} task${accepted.tasksCreated == 1 ? '' : 's'} '
            'for the next two weeks sent to your manager');
      }
    }
    if (!mounted) return;
    Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => SeasonalCalendarScreen(crop: option.crop, parcel: _parcel)));
  }

  /// The pop-up for a season saved with no manager on the parcel.
  Future<void> _askForManager(String crop) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: MColors.card,
        shape: RoundedRectangleBorder(borderRadius: MShape.r(MShape.card)),
        icon: const MIconBadge(Icons.person_add_alt_1_rounded),
        title: Text('Assign a manager', style: MText.pageTitle()),
        content: Text(
            'Your $crop season on ${_parcel.name} is planned. Assign a manager to this parcel '
            'and the plan starts automatically — they get the first two weeks of tasks the '
            'moment they join.',
            style: MText.body(color: MColors.body).copyWith(fontSize: 14)),
        actionsOverflowDirection: VerticalDirection.up,
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop('later'), child: const Text('Later')),
          TextButton(onPressed: () => Navigator.of(ctx).pop('invite'), child: const Text('Invite someone')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop('choose'), child: const Text('Choose a manager')),
        ],
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'choose':
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ManagersScreen()));
      case 'invite':
        await Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => InviteManagerScreen(parcelId: _parcel.id)));
      default:
        showToast(context, 'Saved. The season starts when a manager joins ${_parcel.name}.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _parcel;
    final plan = _plan;
    final options = _options;
    final shown = _showAll ? options : options.take(_topCount).toList();
    final selected = options.where((o) => o.key == selectedCrop).firstOrNull;
    final ready = !_loading && _error == null && (_landowner || !_live);

    return MPage(
      title: 'AI crop plan',
      bottom: ready && options.isNotEmpty
          ? MPrimaryButton(
              label: selected == null ? 'Pick a crop above' : 'Accept ${selected.crop} — build calendar',
              icon: Icons.check_rounded,
              loading: _accepting,
              onTap: () {
                if (selected == null) {
                  showToast(context, 'Choose one of the crop plans above first');
                  return;
                }
                _accept(selected);
              })
          : null,
      children: [
        MCard(
          color: MColors.hero,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // Wraps to two lines on a narrow phone with large text.
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const MPill('AI recommendation',
                    tone: MTone(Color(0x24FFFFFF), Colors.white), icon: Icons.auto_awesome),
                Text('${p.acres} ac · ${p.soil}',
                    style: MText.pill(color: MColors.heroText, weight: FontWeight.w500)),
              ],
            ),
            const SizedBox(height: 10),
            Text(p.name, style: MText.cardTitle(color: Colors.white)),
            const SizedBox(height: 4),
            Text(
                plan == null
                    ? "Three recommendations, ranked by suitability, this season's market prices and projected profit."
                    : 'Ranked for ${plan.place.isEmpty ? 'this parcel' : plan.place}'
                        '${plan.season == null ? '' : ' (${plan.season})'} by zone suitability, '
                        'expected yield, current market prices and projected profit.',
                style: MText.secondary(color: MColors.heroText)),
          ]),
        ),
        if (plan != null && plan.isSeasonEndSuggestion)
          MBanner(
              'Suggested when the last season on ${p.name} ended: ranked with the rotation rules for what '
              'grew here and the market prices on ${_day(plan.createdAt)}. Nothing changes until you accept a crop.',
              kind: MBannerKind.success,
              icon: Icons.autorenew_rounded),
        for (final notice in plan?.notices ?? const <String>[]) MBanner(notice, kind: MBannerKind.warning),
        if (_live && !_landowner)
          const _Notice(message: 'Crop recommendations are available to landowners only.')
        // Said before the cards are read as advice about real land.
        else if (!_live && options.isNotEmpty)
          const MBanner(
              'Example plan. These crops, yields and margins are illustrative — register a parcel and run the '
              'recommendation on it for figures that apply to your land.',
              icon: Icons.info_outline)
        else if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: CircularProgressIndicator(color: MColors.forest, strokeWidth: 2.2)),
          )
        else if (_error != null)
          _Notice(message: _error!, onRetry: _reload)
        else if (options.isEmpty)
          _Notice(
              message: 'No crop fits this parcel for the coming season. '
                  'Check its location, soil and pH, or try again next season.',
              onRetry: _reload),
        if (ready || (!_live && options.isNotEmpty))
          for (final option in shown)
            _PlanCard(
              p: option,
              selected: selectedCrop == option.key,
              onTap: () => setState(() => selectedCrop = option.key),
            ),
        if (ready && options.length > _topCount)
          MSecondaryButton(
              label: _showAll ? 'Show top $_topCount only' : 'Show all ${options.length} crops',
              icon: _showAll ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              color: MColors.forest,
              onTap: () => setState(() {
                    _showAll = !_showAll;
                    // A crop picked from the hidden part is no longer on screen.
                    if (!_showAll && !shown.take(_topCount).any((o) => o.key == selectedCrop)) {
                      selectedCrop = null;
                    }
                  })),
      ],
    );
  }
}

String _day(DateTime? d) {
  if (d == null) return 'the day it was made';
  final l = d.toLocal();
  return '${l.day}/${l.month}/${l.year}';
}

/// What one plan card shows — built from the live pipeline or the sample plan.
class _PlanView {
  final String key;
  final String numeral;
  final String crop;
  final String price;
  final String yld;

  /// Yield × market price — no input cost is taken off.
  final String profit;
  final int match;
  final String? note;

  /// How the yield was worked out, its range and the parcel's harvest.
  final String? yieldNote;

  const _PlanView({
    required this.key,
    required this.numeral,
    required this.crop,
    required this.price,
    required this.yld,
    required this.profit,
    required this.match,
    this.note,
    this.yieldNote,
  });

  factory _PlanView.sample(CropPlanOption p) => _PlanView(
        key: p.crop,
        numeral: p.num,
        crop: p.crop,
        price: p.price,
        yld: p.yld,
        profit: money(p.profit),
        match: p.match,
      );

  factory _PlanView.live(RecommendedCrop c) {
    // Whole-parcel figures when the parcel has an area, otherwise per acre.
    final revenue = c.parcelRevenue ?? c.revenuePerAcre;
    final unit = c.parcelRevenue == null ? ' /ac' : '';
    final maunds = c.maundsPerAcre;
    final low = c.lowMaundsPerAcre;
    final high = c.highMaundsPerAcre;
    final production = c.parcelProduction40kg;
    final yieldNote = [
      if (c.yieldMethodLabel != null) c.yieldMethodLabel!,
      if (low != null && high != null && high > low)
        '${low.toStringAsFixed(0)}–${high.toStringAsFixed(0)} mnd/ac bad to good year',
      if (production != null)
        '≈ ${grouped(production.round())} mnd from ${c.parcelAcres == null ? 'this parcel' : '${_acres(c.parcelAcres!)} ac'}',
      if (c.harvestYear != null) '${c.harvestYear} harvest',
      if (c.priceCaveat != null) c.priceCaveat!,
    ].join(' · ');
    return _PlanView(
      key: c.cropId,
      numeral: c.numeral,
      crop: c.cropName,
      price: c.pricePer40kg == null ? 'No current market price' : '${money(c.pricePer40kg!.round())} / 40kg',
      yld: maunds == null ? '—' : '${maunds.toStringAsFixed(maunds < 100 ? 1 : 0)} mnd/ac',
      profit: revenue == null ? '—' : '${money(revenue)}$unit',
      match: c.matchPercent,
      note: revenue != null
          ? (c.penalties.isNotEmpty ? c.penalties.first : c.reasons.firstOrNull)
          : 'Not costed yet — needs ${c.missing.join(' and ')}',
      yieldNote: yieldNote.isEmpty ? null : yieldNote,
    );
  }

  /// 5.0 -> "5", 2.5 -> "2.5".
  static String _acres(double a) => a == a.roundToDouble() ? a.toStringAsFixed(0) : '$a';
}

class _Notice extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  const _Notice({required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return MEmptyState(
      icon: Icons.eco_outlined,
      message: message,
      actions: [
        if (onRetry != null)
          MPrimaryButton(label: 'Try again', icon: Icons.refresh_rounded, compact: true, onTap: onRetry),
      ],
    );
  }
}

class _PlanCard extends StatelessWidget {
  final _PlanView p;
  final bool selected;
  final VoidCallback onTap;
  const _PlanCard({required this.p, required this.selected, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return MCard(
      onTap: onTap,
      color: selected ? MColors.leafWash : MColors.card,
      highlight: selected ? MColors.forest : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? MColors.forest : MColors.leafWash,
                  borderRadius: MShape.r(12),
                ),
                child: Text(p.numeral,
                    style: MText.body(color: selected ? Colors.white : MColors.forest, weight: FontWeight.w700)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(p.crop, maxLines: 2, overflow: TextOverflow.ellipsis, style: MText.pageTitle()),
                  Text(p.price, style: MText.secondary()),
                ]),
              ),
              const SizedBox(width: 8),
              Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded,
                  color: selected ? MColors.forest : MColors.line, size: 24),
            ],
          ),
          const SizedBox(height: 10),
          MPill('${p.match}% match', tone: MTone.leaf, icon: Icons.verified_outlined),
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _stat(Icons.grain_rounded, 'Yield', p.yld, MColors.ink)),
            const SizedBox(width: 10),
            Expanded(child: _stat(Icons.payments_outlined, 'Revenue', p.profit, MColors.forest)),
          ]),
          if (p.yieldNote != null) ...[
            const SizedBox(height: 10),
            Text(p.yieldNote!, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
          ],
          if (p.note != null) ...[
            const SizedBox(height: 8),
            Text(p.note!, style: MText.secondary(color: MColors.body)),
          ],
        ],
      ),
    );
  }

  Widget _stat(IconData icon, String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: MColors.field, borderRadius: MShape.r(MShape.field)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(icon, size: 16, color: MColors.forest),
            const SizedBox(width: 6),
            Text(label, style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
          ]),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: MText.body(color: color, weight: FontWeight.w700).copyWith(fontSize: 16)),
          ),
        ],
      ),
    );
  }
}
