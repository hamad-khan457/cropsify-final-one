import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
import '../widgets/common.dart' show showToast;
import '../widgets/manager_ui.dart';

/// Records a field expense (FR7.1–FR7.3).
///
/// Three things were pretend here:
///
/// * **Submitting.** `_save()` called `addMgrExpense`, an in-memory insert. The
///   claim looked submitted, reached no server, and was gone on restart — while
///   the landowner's approval queue, duplicate detection and budget thresholds
///   all sat behind `POST /finance/expenses`, waiting.
/// * **The receipt.** "Upload receipt photo" was a box that set a bool. The
///   backend requires a real `receiptAttachmentId`; a claim with no evidence is
///   the thing the approval flow exists to prevent.
/// * **The parcel.** The default came from `SampleData.managerParcels`, so the
///   claim was filed against a parcel name that does not exist on the server.
///
/// Editing is not wired: the API has no expense-update endpoint. A submitted
/// claim is rejected with a reason and resubmitted, which is the audit trail the
/// module is built around — so that path is disabled rather than faked.
class AddExpenseScreen extends StatefulWidget {
  final ExpenseItem? expense;
  const AddExpenseScreen({super.key, this.expense});

  @override
  State<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends State<AddExpenseScreen> {
  /// The categories `finance.validators.js` accepts, in its own spelling. The
  /// screen used to offer "Fertilizer", "Fuel" and "Repairs" — none of which the
  /// server recognises.
  static const cats = [
    ('fertiliser', 'Fertiliser'),
    ('pesticide', 'Pesticide'),
    ('seed', 'Seed'),
    ('labour', 'Labour'),
    ('irrigation', 'Irrigation'),
    ('machinery', 'Machinery'),
    ('transport', 'Transport'),
    ('other', 'Other'),
  ];

  final _picker = ImagePicker();

  late final title = TextEditingController(text: widget.expense?.title ?? '');
  late final amount = TextEditingController(
      text: widget.expense == null ? '' : '${widget.expense!.amount}');

  late String cat = _matchCategory(widget.expense?.cat);
  String? parcelId;

  /// Who it was bought from, if they are on the landowner's vendor list (FR7.5).
  String? vendorId;

  /// M7 FE-5: was the vendor's delivery on time? Null is "not answered".
  bool? deliveredOnTime;

  /// A manager paid this from their own pocket: once approved it is owed back
  /// to them, and the landowner repays it with their salary through Cropsify.
  bool paidBySelf = false;

  /// The receipt photo on this device, not yet uploaded. `submitExpense` uploads
  /// it and attaches the id in one step.
  String? receiptPath;

  bool _saving = false;
  String? _error;

  bool get _editing => widget.expense != null;

  static String _matchCategory(String? raw) {
    if (raw == null) return cats.first.$1;
    final lower = raw.toLowerCase();
    for (final c in cats) {
      if (c.$1 == lower || c.$2.toLowerCase() == lower) return c.$1;
    }
    return 'other';
  }

  @override
  void initState() {
    super.initState();
    final choices = context.read<AppState>().parcelChoices;
    if (widget.expense != null) {
      parcelId = choices
          .where((c) => c.name == widget.expense!.parcel)
          .map((c) => c.id)
          .firstOrNull;
    }
    parcelId ??= choices.length == 1 ? choices.first.id : null;
    // The picker is optional, so a failed load just leaves it empty.
    context.read<AppState>().loadVendors().catchError((_) {});
  }

  @override
  void dispose() {
    title.dispose();
    amount.dispose();
    super.dispose();
  }

  Future<void> _pickReceipt() async {
    try {
      final file = await _picker.pickImage(
          source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
      if (file == null || !mounted) return;
      setState(() { receiptPath = file.path; _error = null; });
    } catch (e) {
      debugPrint('Receipt camera failed: $e');
      if (mounted) {
        setState(() => _error = 'Could not open the camera. Allow Cropsify to use it in your phone settings.');
      }
    }
  }

  Future<void> _pickFromGallery() async {
    try {
      final file = await _picker.pickImage(
          source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
      if (file == null || !mounted) return;
      setState(() { receiptPath = file.path; _error = null; });
    } catch (e) {
      debugPrint('Receipt gallery failed: $e');
      if (mounted) {
        setState(() => _error = 'Could not open the gallery. Allow Cropsify to use photos in your phone settings.');
      }
    }
  }

  Future<void> _save() async {
    final app = context.read<AppState>();

    final description = title.text.trim();
    // FR7.11: the server requires 20 characters, so "Urea" is rejected however
    // reasonable it looks. Checked here to save a round trip on a slow link.
    if (description.length < 20) {
      setState(() => _error = description.isEmpty
          ? 'Add a description'
          : 'Describe what this was for in a bit more detail '
              '(${description.length} of 20 characters).');
      return;
    }
    final value = double.tryParse(amount.text.trim().replaceAll(',', ''));
    if (value == null || value <= 0) {
      setState(() => _error = 'Enter the amount in rupees');
      return;
    }
    if (parcelId == null) {
      setState(() => _error = 'Pick the parcel this was spent on');
      return;
    }
    if (receiptPath == null) {
      setState(() => _error = 'A photo of the receipt is required');
      return;
    }

    setState(() { _saving = true; _error = null; });
    try {
      final outcome = await app.submitExpense(
        parcelId: parcelId!,
        category: cat,
        amountPkr: value,
        description: description,
        receiptPath: receiptPath!,
        vendorId: vendorId,
        deliveredOnTime: vendorId == null ? null : deliveredOnTime,
        paidBySubmitter: app.role == 'manager' && paidBySelf,
      );
      if (!mounted) return;
      showToast(context, switch (outcome) {
        ExpenseOutcome.queued =>
          'No signal — expense and receipt saved, they will be sent when you are back online',
        ExpenseOutcome.flaggedDuplicate =>
          'Submitted — it looks like a recent claim, so the landowner will check it',
        ExpenseOutcome.submitted => 'Expense submitted for approval',
      });
      Navigator.of(context).maybePop();
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _error = e.errorFor('description')
            ?? e.errorFor('amountPkr')
            ?? e.errorFor('category')
            ?? e.errorFor('receiptAttachmentId')
            ?? e.errorFor('vendorId')
            ?? e.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// An icon per server category, for the category grid.
  static const _catIcons = {
    'fertiliser': Icons.eco_outlined,
    'pesticide': Icons.science_outlined,
    'seed': Icons.grain,
    'labour': Icons.groups_outlined,
    'irrigation': Icons.water_drop_outlined,
    'machinery': Icons.agriculture_outlined,
    'transport': Icons.local_shipping_outlined,
    'other': Icons.more_horiz,
  };

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final choices = app.parcelChoices;
    final vendors = app.vendors ?? const [];
    final chars = title.text.trim().length;

    return MPage(
      title: 'Record expense',
      bottom: MPrimaryButton(
        label: 'Submit for approval',
        icon: Icons.send_outlined,
        loading: _saving,
        onTap: _saving || _editing ? null : _save,
      ),
      children: [
        if (_editing)
          const MBanner(
            'A submitted claim cannot be edited. If it was wrong, the landowner rejects it with a reason '
            'and you submit a corrected one.',
            kind: MBannerKind.warning,
          ),

        // The amount is the hero of the form.
        MCard(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
          child: Column(
            children: [
              Text('Amount', style: MText.secondary()),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text('PKR', style: MText.figure(size: 22, color: MColors.muted).copyWith(fontWeight: FontWeight.w500)),
                  const SizedBox(width: 8),
                  IntrinsicWidth(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 120),
                      child: TextField(
                        controller: amount,
                        keyboardType: TextInputType.number,
                        style: MText.figure(size: 44),
                        cursorColor: MColors.forest,
                        onChanged: (_) {
                          if (_error != null) setState(() => _error = null);
                        },
                        decoration: InputDecoration(
                          isDense: true,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                          hintText: '0',
                          hintStyle: MText.figure(size: 44, color: MColors.line),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text('Rupees, no decimals', style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
            ],
          ),
        ),

        _receiptCard(),

        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const MFieldLabel('Category'),
              const SizedBox(height: 2),
              GridView.count(
                crossAxisCount: 4,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: .82,
                children: [for (final c in cats) _categoryTile(c.$1, c.$2)],
              ),
            ],
          ),
        ),

        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const MFieldLabel('Parcel'),
              if (choices.isEmpty)
                Text('No parcels available to you yet.', style: MText.secondary())
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final c in choices)
                      MChoiceChip(
                          label: c.name, selected: parcelId == c.id, onTap: () => setState(() => parcelId = c.id)),
                  ],
                ),
              const SizedBox(height: 16),
              const MFieldLabel('Description'),
              TextField(
                controller: title,
                minLines: 3,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                style: MText.body(),
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(hintText: 'e.g. Five bags of urea for the east block'),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                      child: Text('The landowner reads this',
                          style: MText.pill(color: MColors.muted, weight: FontWeight.w400))),
                  // FR7.11: the server wants at least 20 characters.
                  Text(chars >= 20 ? '$chars / 20 min ✓' : '$chars / 20 min',
                      style: MText.pill(color: chars >= 20 ? MColors.forest : MColors.muted)),
                ],
              ),
              if (vendors.isNotEmpty) ...[
                const SizedBox(height: 16),
                const MFieldLabel('Vendor (optional)'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    MChoiceChip(
                      label: 'None',
                      selected: vendorId == null,
                      onTap: () => setState(() {
                        vendorId = null;
                        deliveredOnTime = null;
                      }),
                    ),
                    for (final v in vendors)
                      MChoiceChip(label: v.name, selected: vendorId == v.id, onTap: () => setState(() => vendorId = v.id)),
                  ],
                ),
                if (vendorId != null) ...[
                  const SizedBox(height: 16),
                  const MFieldLabel('Delivered on time? (optional)'),
                  MSegmented<bool?>(
                    options: const [true, false, null],
                    value: deliveredOnTime,
                    label: (v) => v == null ? 'Skip' : (v ? 'Yes' : 'No'),
                    onChanged: (v) => setState(() => deliveredOnTime = v),
                  ),
                ],
              ],
            ],
          ),
        ),

        if (app.role == 'manager')
          MCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const MFieldLabel('Who paid?'),
                MSegmented<bool>(
                  options: const [false, true],
                  value: paidBySelf,
                  label: (self) => self ? 'I paid myself' : 'Farm money',
                  onChanged: (v) => setState(() => paidBySelf = v),
                ),
                if (paidBySelf) ...[
                  const SizedBox(height: 8),
                  Text('Once approved, this is owed back to you and repaid with your salary (My pay).',
                      style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                ],
              ],
            ),
          ),

        if (_error != null) MBanner(_error!, kind: MBannerKind.error),
      ],
    );
  }

  Widget _categoryTile(String key, String label) {
    final on = cat == key;
    return Material(
      color: on ? const Color(0xFFF2F8F3) : MColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: MShape.r(18),
        side: BorderSide(color: on ? MColors.forest : const Color(0xFFE1EAE1), width: on ? 2 : 1),
      ),
      child: InkWell(
        borderRadius: MShape.r(18),
        onTap: () => setState(() => cat = key),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: on ? MColors.forest : const Color(0xFFF1F5F0),
                borderRadius: MShape.r(12),
              ),
              child: Icon(_catIcons[key] ?? Icons.more_horiz, size: 20, color: on ? Colors.white : MColors.body),
            ),
            const SizedBox(height: 6),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MText.pill(color: MColors.ink, weight: FontWeight.w500).copyWith(fontSize: 12.5)),
          ],
        ),
      ),
    );
  }

  /// The receipt: a dashed call to action, then the photo with replace options.
  Widget _receiptCard() {
    if (receiptPath == null) {
      return Material(
        color: const Color(0xFFF7FBF7),
        shape: RoundedRectangleBorder(
          borderRadius: MShape.r(MShape.card),
          side: const BorderSide(color: Color(0xFF9CC3A8), width: 2),
        ),
        child: InkWell(
          borderRadius: MShape.r(MShape.card),
          onTap: _pickReceipt,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(color: MColors.forest, borderRadius: MShape.r(16)),
                  child: const Icon(Icons.photo_camera_outlined, size: 26, color: Colors.white),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Add receipt photo', style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16)),
                      Text('Required — the landowner checks it', style: MText.secondary()),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Choose from gallery',
                  onPressed: _pickFromGallery,
                  icon: const Icon(Icons.photo_library_outlined, color: MColors.forest),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return MCard(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          ClipRRect(
            borderRadius: MShape.r(16),
            child: Image.file(File(receiptPath!),
                height: 160,
                width: double.infinity,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox(
                    height: 160, child: Center(child: Icon(Icons.broken_image_outlined, color: MColors.muted)))),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const MPill('Receipt added', tone: MTone.leaf, icon: Icons.check),
              const Spacer(),
              TextButton(onPressed: _pickReceipt, child: const Text('Retake')),
              TextButton(onPressed: _pickFromGallery, child: const Text('Gallery')),
            ],
          ),
        ],
      ),
    );
  }
}
