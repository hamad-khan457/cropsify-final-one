import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/finance_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';

/// Profit and loss per crop cycle (M7 FE-4), and cost per acre across parcels.
///
/// Every figure is the server's. Revenue is the harvest sales recorded here; until
/// one is, it is the projection the plan was accepted on, and says "projected" -
/// a forecast is never shown as money earned.
class ProfitLossScreen extends StatefulWidget {
  const ProfitLossScreen({super.key});

  @override
  State<ProfitLossScreen> createState() => _ProfitLossScreenState();
}

class _ProfitLossScreenState extends State<ProfitLossScreen> {
  CropCycleReport? _report;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final r = await context.read<AppState>().cropCycles();
      if (mounted) setState(() => _report = r);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _recordSale(CropCycle c) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _SaleSheet(cycle: c),
    );
    if (saved == true && mounted) _load();
  }

  Future<void> _removeSale(HarvestSale s) async {
    try {
      await context.read<AppState>().deleteHarvestSale(s.id);
      if (mounted) _load();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    return MPage(
      title: 'Profit & loss',
      onRefresh: _load,
      children: [
        Text('What each crop cycle earned against what it cost.', style: MText.secondary()),
        if (_loading && r == null)
          const Padding(
            padding: EdgeInsets.only(top: 30),
            child: Center(
              child: SizedBox(
                  width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.2, color: MColors.forest)),
            ),
          ),
        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
        if (r != null && r.cycles.isEmpty)
          const MEmptyState(
            icon: Icons.eco_outlined,
            compact: true,
            message: 'No crop plans yet. Accept a crop recommendation to start a cycle.',
          ),
        if (r != null)
          for (final c in r.cycles) _cycleCard(c),
        if (r != null && r.comparison.isNotEmpty)
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const MSectionLabel('Cost per acre by parcel', strong: true),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text("Approved spending in the last 12 months, over each parcel's measured area.",
                  style: MText.secondary()),
            ),
            const SizedBox(height: 8),
            MCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Column(children: [
                for (var i = 0; i < r.comparison.length; i++)
                  _comparisonRow(r.comparison[i], last: i == r.comparison.length - 1),
              ]),
            ),
          ]),
      ],
    );
  }

  Widget _cycleCard(CropCycle c) {
    final profit = c.profitPkr;
    final gain = profit != null && profit >= 0;
    return MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const MIconBadge(Icons.eco_rounded, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${c.cropName} · ${c.parcelName}', style: MText.cardTitle()),
                  Text('Sown ${c.sowingDate} · harvest ${c.harvestDate}', style: MText.pill(color: MColors.muted)),
                ]),
              ),
              const SizedBox(width: 8),
              MPill(c.status, tone: MTone.slate),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: MColors.field, borderRadius: MShape.r(MShape.field)),
            child: Column(children: [
              _line('Revenue', c.revenue.amountPkr == null ? '—' : money(c.revenue.amountPkr!),
                  badge: c.revenue.isActual ? 'Actual' : c.revenue.isProjected ? 'Projected' : null),
              _line('Costs', money(c.costPkr)),
              const Divider(height: 16, color: MColors.line),
              _line('Profit', profit == null ? '—' : money(profit),
                  strong: true, color: profit == null ? MColors.ink : (gain ? MColors.forest : MColors.clay)),
              if (c.profitPerAcrePkr != null)
                Align(
                  alignment: Alignment.centerRight,
                  child: Text('${money(c.profitPerAcrePkr!)} per acre', style: MText.pill(color: MColors.muted)),
                ),
            ]),
          ),
          const SizedBox(height: 8),
          Text(
              'Costs counted ${c.costFrom} to ${c.costTo}'
              '${c.costByCategory.isEmpty ? '' : ': ${c.costByCategory.map((x) => '${x.category} ${money(x.amountPkr)}').join(', ')}'}',
              style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
          for (final s in c.sales)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.only(left: 12),
              decoration: BoxDecoration(color: MColors.leafWash, borderRadius: MShape.r(MShape.field)),
              child: Row(
                children: [
                  const Icon(Icons.sell_outlined, size: 16, color: MColors.forest),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                        'Sold ${s.soldOn}: ${s.quantity40kg.toStringAsFixed(0)} × 40 kg at '
                        '${money(s.pricePkrPer40kg.round())}${s.buyer == null ? '' : ' to ${s.buyer}'}',
                        style: MText.secondary(color: MColors.ink)),
                  ),
                  IconButton(
                    tooltip: 'Remove this sale',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _removeSale(s),
                    icon: const Icon(Icons.close_rounded, size: 18, color: MColors.clay),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          MSecondaryButton(
            label: 'Record sale',
            icon: Icons.add_rounded,
            color: MColors.forest,
            onTap: () => _recordSale(c),
          ),
        ],
      ),
    );
  }

  Widget _line(String label, String value, {String? badge, bool strong = false, Color color = MColors.ink}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Text(label,
              style: strong ? MText.body(weight: FontWeight.w700) : MText.secondary(color: MColors.body)),
          if (badge != null) ...[
            const SizedBox(width: 8),
            MPill(badge, tone: badge == 'Actual' ? MTone.leaf : MTone.amber),
          ],
          const Spacer(),
          Text(value,
              style: strong
                  ? MText.figure(size: 18, color: color)
                  : MText.body(color: color, weight: FontWeight.w600).copyWith(fontSize: 14)),
        ],
      ),
    );
  }

  Widget _comparisonRow(ParcelCostPerAcre p, {required bool last}) => Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: last ? null : const Border(bottom: BorderSide(color: MColors.skeleton)),
        ),
        child: Row(
          children: [
            const MIconBadge(Icons.layers_rounded, size: 34),
            const SizedBox(width: 12),
            Expanded(child: Text(p.parcelName, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14))),
            Text(p.costPerAcrePkr == null ? 'no area' : '${money(p.costPerAcrePkr!)} / acre',
                style: MText.secondary(color: MColors.forest, weight: FontWeight.w600)),
          ],
        ),
      );
}

/// "Record sale": quantity in 40 kg units, price per 40 kg, buyer, date. The
/// server computes the amount; the phone only shows the product as a preview.
class _SaleSheet extends StatefulWidget {
  final CropCycle cycle;
  const _SaleSheet({required this.cycle});

  @override
  State<_SaleSheet> createState() => _SaleSheetState();
}

class _SaleSheetState extends State<_SaleSheet> {
  final _quantity = TextEditingController();
  final _price = TextEditingController();
  final _buyer = TextEditingController();
  DateTime _soldOn = DateTime.now();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _quantity.dispose();
    _price.dispose();
    _buyer.dispose();
    super.dispose();
  }

  String get _date => '${_soldOn.year}-${_soldOn.month.toString().padLeft(2, '0')}-${_soldOn.day.toString().padLeft(2, '0')}';

  Future<void> _save() async {
    final q = double.tryParse(_quantity.text.trim());
    final p = double.tryParse(_price.text.trim());
    if (q == null || q <= 0 || p == null || p <= 0) {
      setState(() => _error = 'Enter how many 40 kg units were sold and the price per 40 kg');
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      await context.read<AppState>().recordHarvestSale(widget.cycle.planId,
          quantity40kg: q, pricePkrPer40kg: p, soldOn: _date, buyer: _buyer.text);
      if (mounted) Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _error = e.errorFor('soldOn') ?? e.errorFor('quantity40kg')
            ?? e.errorFor('pricePkrPer40kg') ?? e.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = double.tryParse(_quantity.text.trim());
    final p = double.tryParse(_price.text.trim());
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(
          color: MColors.page,
          borderRadius: BorderRadius.vertical(top: Radius.circular(MShape.card)),
        ),
        padding: const EdgeInsets.fromLTRB(MShape.gutter, 12, MShape.gutter, 20),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(color: MColors.line, borderRadius: MShape.r(2)),
                  ),
                ),
                const SizedBox(height: 14),
                Row(children: [
                  const MIconBadge(Icons.sell_rounded, size: 40),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Record a sale', style: MText.pageTitle()),
                      Text('${widget.cycle.cropName} from ${widget.cycle.parcelName}', style: MText.secondary()),
                    ]),
                  ),
                ]),
                mGap,
                MCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    MTextField(
                      controller: _quantity,
                      label: 'Quantity (40 kg units)',
                      hint: '120',
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 14),
                    MTextField(
                      controller: _price,
                      label: 'Price per 40 kg (PKR)',
                      hint: '3900',
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 14),
                    MTextField(controller: _buyer, label: 'Buyer (optional)', hint: 'Mandi trader'),
                    const SizedBox(height: 14),
                    const MFieldLabel('Sold on'),
                    MSecondaryButton(
                      label: _date,
                      icon: Icons.event_outlined,
                      color: MColors.forest,
                      onTap: () async {
                        final d = await showDatePicker(
                            context: context, initialDate: _soldOn, firstDate: DateTime(2020), lastDate: DateTime.now());
                        if (d != null) setState(() => _soldOn = d);
                      },
                    ),
                  ]),
                ),
                if (q != null && p != null && q > 0 && p > 0) ...[
                  const SizedBox(height: 10),
                  MBanner('About ${money((q * p).round())}', kind: MBannerKind.success, icon: Icons.payments_outlined),
                ],
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  MBanner(_error!, kind: MBannerKind.error),
                ],
                mGap,
                MPrimaryButton(
                  label: 'Save sale',
                  icon: Icons.check_rounded,
                  loading: _saving,
                  onTap: _saving ? null : _save,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
