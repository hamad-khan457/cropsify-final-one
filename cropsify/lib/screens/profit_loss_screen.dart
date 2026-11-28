import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/finance_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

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
      backgroundColor: AppColors.paper,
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
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Profit & loss', subtitle: 'Per crop cycle'),
            Expanded(
              child: RefreshIndicator(
                color: AppColors.brass,
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (_loading && r == null)
                      const Padding(
                        padding: EdgeInsets.only(top: 40),
                        child: Center(child: SizedBox(width: 26, height: 26,
                            child: CircularProgressIndicator(strokeWidth: 1.8, color: AppColors.brass))),
                      ),
                    if (_error != null)
                      Text(_error!, style: AppText.sans(size: 12, color: AppColors.clay)),
                    if (r != null && r.cycles.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Text('No crop plans yet. Accept a crop recommendation to start a cycle.',
                            style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w400)),
                      ),
                    if (r != null) ...[
                      for (final c in r.cycles) _cycleCard(c),
                      if (r.comparison.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        const SectionHeaderRow(title: 'Cost per acre by parcel', titleSize: 20),
                        const SizedBox(height: 6),
                        Text('Approved spending in the last 12 months, over each parcel\'s measured area.',
                            style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                        const SizedBox(height: 8),
                        for (final p in r.comparison) _comparisonRow(p),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _cycleCard(CropCycle c) {
    final profit = c.profitPkr;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      decoration: BoxDecoration(
        color: AppColors.card,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('${c.cropName} · ${c.parcelName}', style: AppText.serif(size: 18))),
              Kicker(c.status, size: 8),
            ],
          ),
          const SizedBox(height: 4),
          Text('Sown ${c.sowingDate} · harvest ${c.harvestDate}',
              style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
          const SizedBox(height: 12),
          _line('Revenue', c.revenue.amountPkr == null ? '—' : money(c.revenue.amountPkr!),
              badge: c.revenue.isActual ? 'ACTUAL' : c.revenue.isProjected ? 'PROJECTED' : null),
          _line('Costs', money(c.costPkr)),
          const Divider(height: 18, color: AppColors.line),
          _line('Profit', profit == null ? '—' : money(profit), strong: true,
              color: profit == null ? AppColors.ink : (profit >= 0 ? AppColors.moss : AppColors.clay)),
          if (c.profitPerAcrePkr != null)
            Text('${money(c.profitPerAcrePkr!)} per acre',
                style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
          const SizedBox(height: 6),
          Text('Costs counted ${c.costFrom} to ${c.costTo}'
              '${c.costByCategory.isEmpty ? '' : ': ${c.costByCategory.map((x) => '${x.category} ${money(x.amountPkr)}').join(', ')}'}',
              style: AppText.sans(size: 10.5, color: AppColors.faint, weight: FontWeight.w400, height: 1.45)),
          for (final s in c.sales)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text('Sold ${s.soldOn}: ${s.quantity40kg.toStringAsFixed(0)} × 40 kg at '
                        '${money(s.pricePkrPer40kg.round())}${s.buyer == null ? '' : ' to ${s.buyer}'}',
                        style: AppText.sans(size: 11.5, weight: FontWeight.w400)),
                  ),
                  IconButton(
                    tooltip: 'Remove this sale',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _removeSale(s),
                    icon: const Icon(Icons.close, size: 16, color: AppColors.faint),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          OutlineActionButton(
            label: 'Record sale',
            icon: Icons.sell_outlined,
            height: 40,
            fontSize: 9.5,
            color: AppColors.forest,
            onTap: () => _recordSale(c),
          ),
        ],
      ),
    );
  }

  Widget _line(String label, String value, {String? badge, bool strong = false, Color color = AppColors.ink}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text(label, style: AppText.sans(size: 12.5, weight: strong ? FontWeight.w600 : FontWeight.w400)),
          if (badge != null) ...[
            const SizedBox(width: 8),
            Kicker(badge, size: 7.5, color: badge == 'ACTUAL' ? AppColors.moss : AppColors.amber),
          ],
          const Spacer(),
          Text(value, style: strong ? AppText.serif(size: 18, color: color) : AppText.sans(size: 13, color: color)),
        ],
      ),
    );
  }

  Widget _comparisonRow(ParcelCostPerAcre p) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          children: [
            Expanded(child: Text(p.parcelName, style: AppText.sans(size: 12.5, weight: FontWeight.w500))),
            Text(p.costPerAcrePkr == null ? 'no area' : '${money(p.costPerAcrePkr!)} / acre',
                style: AppText.sans(size: 12, color: AppColors.moss)),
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

  Widget _input(TextEditingController c, String hint, {bool number = true}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: c,
          keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(labelText: hint, border: const OutlineInputBorder()),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final q = double.tryParse(_quantity.text.trim());
    final p = double.tryParse(_price.text.trim());
    return Padding(
      padding: EdgeInsets.fromLTRB(22, 20, 22, 22 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Record a sale', style: AppText.serif(size: 22)),
          const SizedBox(height: 4),
          Text('${widget.cycle.cropName} from ${widget.cycle.parcelName}',
              style: AppText.sans(size: 12, color: AppColors.muted, weight: FontWeight.w400)),
          const SizedBox(height: 16),
          _input(_quantity, 'Quantity (40 kg units)'),
          _input(_price, 'Price per 40 kg (PKR)'),
          _input(_buyer, 'Buyer (optional)', number: false),
          Row(
            children: [
              Text('Sold on $_date', style: AppText.sans(size: 13)),
              const Spacer(),
              TextButton(
                onPressed: () async {
                  final d = await showDatePicker(context: context, initialDate: _soldOn,
                      firstDate: DateTime(2020), lastDate: DateTime.now());
                  if (d != null) setState(() => _soldOn = d);
                },
                child: const Text('Change'),
              ),
            ],
          ),
          if (q != null && p != null && q > 0 && p > 0)
            Text('About ${money((q * p).round())}',
                style: AppText.sans(size: 12, color: AppColors.moss, weight: FontWeight.w500)),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: AppText.sans(size: 11.5, color: AppColors.clay)),
            ),
          const SizedBox(height: 14),
          PrimaryButton(label: _saving ? 'Saving…' : 'Save sale', height: 50, onTap: _saving ? null : _save),
        ],
      ),
    );
  }
}
