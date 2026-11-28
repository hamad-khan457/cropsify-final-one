import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/finance_model.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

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
      backgroundColor: AppColors.paper,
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

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: 'Vendors',
              trailing: IconButton(
                tooltip: 'Add vendor',
                icon: const Icon(Icons.add, color: AppColors.forest),
                onPressed: _add,
              ),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  children: [
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Text(_error!,
                            style: AppText.sans(
                                size: 12, color: AppColors.clay, weight: FontWeight.w500)),
                      ),
                    if (vendors == null && _error == null)
                      const Padding(
                        padding: EdgeInsets.all(40),
                        child: Center(child: CircularProgressIndicator(strokeWidth: 1.6)),
                      )
                    else if (vendors != null && vendors.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Column(
                          children: [
                            Text('No vendors yet', style: AppText.serif(size: 20, color: AppColors.muted)),
                            const SizedBox(height: 6),
                            Text(
                                'Add the shops and suppliers you buy from, so expenses can '
                                'name them and you can compare prices over time.',
                                textAlign: TextAlign.center,
                                style: AppText.sans(
                                    size: 11.5, color: AppColors.faint,
                                    weight: FontWeight.w400, height: 1.5)),
                            const SizedBox(height: 18),
                            OutlineActionButton(
                              label: 'Add vendor', height: 46, fontSize: 9.5,
                              color: AppColors.forest, icon: Icons.add, onTap: _add,
                            ),
                          ],
                        ),
                      ),
                    ...?vendors?.map((v) => _VendorRow(
                          vendor: v,
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => VendorDetailScreen(vendor: v))),
                          onRemove: () => _remove(v),
                        )),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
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
    final meta = [
      if (vendor.phone != null) vendor.phone!,
      if (vendor.paymentTerms != null) vendor.paymentTerms!,
    ].join(' — ');
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 2),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(vendor.name, style: AppText.serif(size: 19, height: 1.25)),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(meta,
                        style: AppText.sans(
                            size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                  ],
                  const SizedBox(height: 6),
                  Text(
                      vendor.purchaseCount == 0
                          ? 'NO APPROVED PURCHASES'
                          : '${vendor.purchaseCount} PURCHASE${vendor.purchaseCount == 1 ? '' : 'S'}'
                              ' — ${money(vendor.totalSpent.round())}',
                      style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .14)),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Remove ${vendor.name}',
              icon: const Icon(Icons.delete_outline, size: 18, color: AppColors.faint),
              onPressed: onRemove,
            ),
            const Icon(Icons.chevron_right, size: 13, color: Color(0xFFC3CBC4)),
          ],
        ),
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
      padding: EdgeInsets.fromLTRB(22, 22, 22, 22 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Add vendor', style: AppText.serif(size: 22)),
            const SizedBox(height: 18),
            UnderlineField(label: 'Name', hint: 'Khan Agri Store', controller: name,
                error: _fieldErrors['name']),
            const SizedBox(height: 18),
            UnderlineField(label: 'Phone (optional)', hint: '03001234567', controller: phone,
                keyboardType: TextInputType.phone, error: _fieldErrors['phone']),
            const SizedBox(height: 18),
            UnderlineField(label: 'Payment terms (optional)', hint: '30 days credit',
                controller: terms, error: _fieldErrors['paymentTerms']),
            const SizedBox(height: 18),
            UnderlineField(label: 'Notes (optional)', hint: 'Delivers to the farm gate',
                controller: notes, error: _fieldErrors['notes']),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Text(_error!,
                  style: AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500)),
            ],
            const SizedBox(height: 24),
            PrimaryButton(label: 'Save vendor', loading: _saving, onTap: _saving ? null : _save),
          ],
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
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: v.name, subtitle: v.paymentTerms),
            Expanded(
              child: FutureBuilder<VendorHistory>(
                future: _history,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator(strokeWidth: 1.6));
                  }
                  if (snap.hasError) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(22),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('${snap.error}',
                                textAlign: TextAlign.center,
                                style: AppText.sans(size: 12, color: AppColors.clay,
                                    weight: FontWeight.w500)),
                            const SizedBox(height: 14),
                            OutlineActionButton(
                              label: 'Try again', height: 44, fontSize: 9.5,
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
                    padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                    children: [
                      if (h.vendor.phone != null || h.vendor.notes != null) ...[
                        Text(
                            [h.vendor.phone, h.vendor.notes].whereType<String>().join(' — '),
                            style: AppText.sans(size: 12, color: AppColors.muted,
                                weight: FontWeight.w400, height: 1.5)),
                        const SizedBox(height: 18),
                      ],
                      // M7 FE-5: delivery and record quality, from the managers' answers and reviews.
                      if (h.performance.expenses > 0) ...[
                        const SectionHeaderRow(title: 'Performance'),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            _perf('On time', h.performance.onTimePct == null ? '—' : '${h.performance.onTimePct}%',
                                h.performance.deliveryAnswered == 0
                                    ? 'no answers yet' : 'of ${h.performance.deliveryAnswered} answered'),
                            _perf('Rejected', '${h.performance.rejectedPct ?? 0}%', 'of ${h.performance.expenses} bills'),
                            _perf('Duplicates', '${h.performance.duplicatePct ?? 0}%', 'flagged'),
                          ],
                        ),
                        const SizedBox(height: 22),
                      ],
                      const SectionHeaderRow(title: 'Prices by category'),
                      if (h.byCategory.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 22),
                          child: Text('Nothing approved from this vendor yet.',
                              style: AppText.sans(size: 12, color: AppColors.muted,
                                  weight: FontWeight.w400)),
                        ),
                      ...h.byCategory.map((c) => Container(
                            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
                            decoration: const BoxDecoration(
                                border: Border(bottom: BorderSide(color: AppColors.line))),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(c.label.toUpperCase(),
                                        style: AppText.kicker(color: AppColors.brass, size: 9,
                                            letterSpacing: .16)),
                                    Text(money(c.totalPkr.round()),
                                        style: AppText.serif(size: 17)),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                    '${c.count} purchase${c.count == 1 ? '' : 's'} — average '
                                    '${money(c.avgPkr.round())}, from ${money(c.minPkr.round())} '
                                    'to ${money(c.maxPkr.round())}',
                                    style: AppText.sans(size: 11, color: AppColors.muted,
                                        weight: FontWeight.w400)),
                              ],
                            ),
                          )),
                      const SizedBox(height: 26),
                      const SectionHeaderRow(title: 'Purchases'),
                      ...h.purchases.map((p) => Container(
                            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
                            decoration: const BoxDecoration(
                                border: Border(bottom: BorderSide(color: AppColors.line))),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(p.description,
                                          style: AppText.serif(size: 16, height: 1.25)),
                                      const SizedBox(height: 4),
                                      Text('${p.parcelName ?? ''} — ${p.date}',
                                          style: AppText.sans(size: 11, color: AppColors.faint,
                                              weight: FontWeight.w400)),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(money(p.amountPkr.round()), style: AppText.serif(size: 16)),
                              ],
                            ),
                          )),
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

  Widget _perf(String label, String value, String note) => Expanded(
        child: Container(
          margin: const EdgeInsets.only(right: 8),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: AppColors.card,
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Kicker(label, size: 8),
              const SizedBox(height: 6),
              Text(value, style: AppText.serif(size: 20)),
              const SizedBox(height: 2),
              Text(note, style: AppText.sans(size: 10, color: AppColors.muted, weight: FontWeight.w400)),
            ],
          ),
        ),
      );
}
