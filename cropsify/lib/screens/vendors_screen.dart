import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/finance_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';

/// The landowner's suppliers (FR7.5): who they buy from, on what terms, and
/// what has actually been bought. Totals are the server's, from approved
/// expenses only — a pending claim is not yet a purchase.
///
/// Removing a vendor hides it from new expenses; claims already filed against
/// it keep its name, because the server only deactivates the row.
class VendorsScreen extends StatefulWidget {
  const VendorsScreen({super.key});

  @override
  State<VendorsScreen> createState() => _VendorsScreenState();
}

class _VendorsScreenState extends State<VendorsScreen> {
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      await context.read<AppState>().loadVendors();
      if (mounted) setState(() => _error = null);
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  Future<void> _add() async {
    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _AddVendorSheet(),
    );
    if (added == true && mounted) showToast(context, 'Vendor added');
  }

  Future<void> _remove(VendorModel v) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${v.name}?'),
        content: const Text(
            'It will no longer be offered when recording an expense. Expenses '
            'already filed against it keep its name.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Remove')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await context.read<AppState>().removeVendor(v.id);
      if (mounted) showToast(context, '${v.name} removed');
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vendors = context.watch<AppState>().vendors;

    return MPage(
      title: 'Vendors',
      onRefresh: _load,
      actions: [MIconButton(icon: Icons.add_rounded, tooltip: 'Add vendor', tone: MTone.leaf, onTap: _add)],
      children: [
        Text('The shops and suppliers you buy from, and what you paid them.', style: MText.secondary()),
        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
        if (vendors == null && _error == null)
          const Padding(
            padding: EdgeInsets.all(30),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2.2, color: MColors.forest)),
          )
        else if (vendors != null && vendors.isEmpty)
          MEmptyState(
            icon: Icons.storefront_outlined,
            message: 'No vendors yet. Add the shops you buy from, so expenses can name them '
                'and you can compare prices over time.',
            actions: [MPrimaryButton(label: 'Add vendor', icon: Icons.add, compact: true, onTap: _add)],
          ),
        for (final v in vendors ?? const <VendorModel>[])
          _VendorRow(
            vendor: v,
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => VendorDetailScreen(vendor: v))),
            onRemove: () => _remove(v),
          ),
      ],
    );
  }
}

class _VendorRow extends StatelessWidget {
  final VendorModel vendor;
  final VoidCallback onTap;
  final VoidCallback onRemove;
  const _VendorRow({required this.vendor, required this.onTap, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return MCard(
      radius: MShape.tile,
      padding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
      onTap: onTap,
      child: Row(
        children: [
          const MIconBadge(Icons.storefront_rounded, tone: MTone.brass),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(vendor.name, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16)),
                if (vendor.phone != null || vendor.paymentTerms != null) ...[
                  const SizedBox(height: 4),
                  Wrap(spacing: 12, runSpacing: 4, children: [
                    if (vendor.phone != null) MMeta(Icons.phone_outlined, vendor.phone!),
                    if (vendor.paymentTerms != null) MMeta(Icons.handshake_outlined, vendor.paymentTerms!),
                  ]),
                ],
                const SizedBox(height: 6),
                MPill(
                  vendor.purchaseCount == 0
                      ? 'No approved purchases'
                      : '${vendor.purchaseCount} purchase${vendor.purchaseCount == 1 ? '' : 's'}'
                          ' · ${money(vendor.totalSpent.round())}',
                  tone: vendor.purchaseCount == 0 ? MTone.neutral : MTone.leaf,
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove ${vendor.name}',
            icon: const Icon(Icons.delete_outline_rounded, size: 20, color: MColors.clay),
            onPressed: onRemove,
          ),
          const Icon(Icons.chevron_right_rounded, size: 22, color: MColors.forest),
        ],
      ),
    );
  }
}

class _AddVendorSheet extends StatefulWidget {
  const _AddVendorSheet();

  @override
  State<_AddVendorSheet> createState() => _AddVendorSheetState();
}

class _AddVendorSheetState extends State<_AddVendorSheet> {
  final name = TextEditingController();
  final phone = TextEditingController();
  final terms = TextEditingController();
  final notes = TextEditingController();
  bool _saving = false;
  String? _error;
  Map<String, String> _fieldErrors = const {};

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    terms.dispose();
    notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (name.text.trim().isEmpty) {
      setState(() => _fieldErrors = {'name': 'A vendor name is required'});
      return;
    }
    setState(() { _saving = true; _error = null; _fieldErrors = const {}; });
    try {
      await context.read<AppState>().addVendor(
            name: name.text,
            phone: phone.text,
            paymentTerms: terms.text,
            notes: notes.text,
          );
      if (mounted) Navigator.of(context).pop(true);
    } on AppException catch (e) {
      if (!mounted) return;
      final fields = <String, String>{
        for (final f in ['name', 'phone', 'paymentTerms', 'notes'])
          if (e.errorFor(f) != null) f: e.errorFor(f)!,
      };
      setState(() { _fieldErrors = fields; _error = fields.isEmpty ? e.message : null; });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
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
                  const MIconBadge(Icons.storefront_rounded, size: 40, tone: MTone.brass),
                  const SizedBox(width: 12),
                  Text('Add vendor', style: MText.pageTitle()),
                ]),
                mGap,
                MCard(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    MTextField(label: 'Name', hint: 'Khan Agri Store', controller: name, error: _fieldErrors['name']),
                    const SizedBox(height: 14),
                    MTextField(
                        label: 'Phone (optional)',
                        hint: '03001234567',
                        controller: phone,
                        keyboardType: TextInputType.phone,
                        error: _fieldErrors['phone']),
                    const SizedBox(height: 14),
                    MTextField(
                        label: 'Payment terms (optional)',
                        hint: '30 days credit',
                        controller: terms,
                        error: _fieldErrors['paymentTerms']),
                    const SizedBox(height: 14),
                    MTextField(
                        label: 'Notes (optional)',
                        hint: 'Delivers to the farm gate',
                        controller: notes,
                        error: _fieldErrors['notes']),
                  ]),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  MBanner(_error!, kind: MBannerKind.error),
                ],
                mGap,
                MPrimaryButton(
                    label: 'Save vendor', icon: Icons.check_rounded, loading: _saving, onTap: _saving ? null : _save),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// One vendor's pricing history (FR7.5): per category, what was paid on
/// average and at the extremes, then every approved purchase.
class VendorDetailScreen extends StatefulWidget {
  final VendorModel vendor;
  const VendorDetailScreen({super.key, required this.vendor});

  @override
  State<VendorDetailScreen> createState() => _VendorDetailScreenState();
}

class _VendorDetailScreenState extends State<VendorDetailScreen> {
  late Future<VendorHistory> _history = context.read<AppState>().vendorHistory(widget.vendor.id);

  @override
  Widget build(BuildContext context) {
    final v = widget.vendor;
    return Scaffold(
      backgroundColor: MColors.page,
      body: SafeArea(
        child: Column(
          children: [
            MTopBar(title: v.name),
            Expanded(
              child: FutureBuilder<VendorHistory>(
                future: _history,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator(strokeWidth: 2.2, color: MColors.forest));
                  }
                  if (snap.hasError) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(MShape.gutter),
                        child: MEmptyState(
                          icon: Icons.cloud_off_rounded,
                          tone: MTone.clay,
                          message: '${snap.error}',
                          actions: [
                            MPrimaryButton(
                              label: 'Try again',
                              icon: Icons.refresh_rounded,
                              compact: true,
                              onTap: () => setState(() {
                                _history = context.read<AppState>().vendorHistory(v.id);
                              }),
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  final h = snap.data!;
                  return ListView(
                    padding: mPagePadding,
                    children: [
                      MCard(
                        color: MColors.leafWash,
                        child: Row(children: [
                          const MIconBadge(Icons.storefront_rounded, tone: MTone(MColors.card, MColors.brassDeep)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(v.name, style: MText.cardTitle()),
                              if (v.paymentTerms != null) MMeta(Icons.handshake_outlined, v.paymentTerms!),
                              if (h.vendor.phone != null) MMeta(Icons.phone_outlined, h.vendor.phone!),
                              if (h.vendor.notes != null) MMeta(Icons.notes_rounded, h.vendor.notes!),
                            ]),
                          ),
                        ]),
                      ),
                      // M7 FE-5: delivery and record quality, from the managers' answers and reviews.
                      if (h.performance.expenses > 0) ...[
                        mGap,
                        const MSectionLabel('Performance', strong: true),
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _perf(Icons.local_shipping_outlined, 'On time',
                                h.performance.onTimePct == null ? '—' : '${h.performance.onTimePct}%',
                                h.performance.deliveryAnswered == 0
                                    ? 'no answers yet'
                                    : 'of ${h.performance.deliveryAnswered} answered'),
                            const SizedBox(width: 8),
                            _perf(Icons.block_rounded, 'Rejected', '${h.performance.rejectedPct ?? 0}%',
                                'of ${h.performance.expenses} bills'),
                            const SizedBox(width: 8),
                            _perf(Icons.content_copy_rounded, 'Duplicates', '${h.performance.duplicatePct ?? 0}%',
                                'flagged'),
                          ],
                        ),
                      ],
                      mGap,
                      const MSectionLabel('Prices by category', strong: true),
                      const SizedBox(height: 8),
                      if (h.byCategory.isEmpty)
                        const MEmptyState(
                            icon: Icons.sell_outlined, compact: true, message: 'Nothing approved from this vendor yet.'),
                      for (final c in h.byCategory) ...[
                        MCard(
                          radius: MShape.tile,
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                MPill(c.label, tone: MTone.brass, icon: Icons.sell_outlined),
                                const Spacer(),
                                Text(money(c.totalPkr.round()), style: MText.body(weight: FontWeight.w700)),
                              ]),
                              const SizedBox(height: 8),
                              Text(
                                  '${c.count} purchase${c.count == 1 ? '' : 's'} — average '
                                  '${money(c.avgPkr.round())}, from ${money(c.minPkr.round())} '
                                  'to ${money(c.maxPkr.round())}',
                                  style: MText.secondary()),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      mGap,
                      MSectionLabel('Purchases · ${h.purchases.length}', strong: true),
                      const SizedBox(height: 8),
                      if (h.purchases.isNotEmpty)
                        MCard(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                          child: Column(children: [
                            for (var i = 0; i < h.purchases.length; i++)
                              Container(
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                decoration: BoxDecoration(
                                  border: i == h.purchases.length - 1
                                      ? null
                                      : const Border(bottom: BorderSide(color: MColors.skeleton)),
                                ),
                                child: Row(
                                  children: [
                                    const MIconBadge(Icons.receipt_long_outlined, size: 34),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(h.purchases[i].description,
                                              style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14)),
                                          Text('${h.purchases[i].parcelName ?? ''} — ${h.purchases[i].date}',
                                              style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(money(h.purchases[i].amountPkr.round()),
                                        style: MText.body(weight: FontWeight.w700).copyWith(fontSize: 14)),
                                  ],
                                ),
                              ),
                          ]),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _perf(IconData icon, String label, String value, String note) => Expanded(
        child: MCard(
          radius: MShape.tile,
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MIconBadge(icon, size: 30),
              const SizedBox(height: 8),
              Text(value, style: MText.figure(size: 20)),
              Text(label, style: MText.pill(weight: FontWeight.w600)),
              Text(note,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MText.pill(color: MColors.muted, weight: FontWeight.w400).copyWith(fontSize: 11)),
            ],
          ),
        ),
      );
}
