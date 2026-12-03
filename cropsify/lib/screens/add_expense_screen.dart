import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../models.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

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
      if (mounted) setState(() => _error = 'Could not open the camera. $e');
    }
  }

  Future<void> _pickFromGallery() async {
    try {
      final file = await _picker.pickImage(
          source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
      if (file == null || !mounted) return;
      setState(() { receiptPath = file.path; _error = null; });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not open the gallery. $e');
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

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final choices = app.parcelChoices;
    final vendors = app.vendors ?? const [];

    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            const SubScreenHeader(title: 'Record expense'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 14, 22, 20),
                children: [
                  if (_editing)
                    _notice(
                        'A submitted claim cannot be edited. If it was wrong, the '
                        'landowner rejects it with a reason and you submit a '
                        'corrected one — that trail is the point of the approval '
                        'flow.',
                        AppColors.amber,
                        AppColors.amberWash),
                  if (_editing) const SizedBox(height: 20),

                  const FieldLabel('Category'),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: cats
                        .map((c) => _chip(c.$2, cat == c.$1, () => setState(() => cat = c.$1)))
                        .toList(),
                  ),

                  const SizedBox(height: 22),
                  const FieldLabel('Parcel'),
                  const SizedBox(height: 10),
                  if (choices.isEmpty)
                    Text('No parcels available to you yet.',
                        style: AppText.sans(
                            size: 12, color: AppColors.faint, weight: FontWeight.w400))
                  else
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: choices
                          .map((c) => _chip(c.name, parcelId == c.id,
                              () => setState(() => parcelId = c.id)))
                          .toList(),
                    ),

                  if (vendors.isNotEmpty) ...[
                    const SizedBox(height: 22),
                    const FieldLabel('Vendor (optional)'),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _chip('None', vendorId == null,
                            () => setState(() { vendorId = null; deliveredOnTime = null; })),
                        ...vendors.map((v) => _chip(v.name, vendorId == v.id,
                            () => setState(() => vendorId = v.id))),
                      ],
                    ),
                    if (vendorId != null) ...[
                      const SizedBox(height: 16),
                      const FieldLabel('Delivered on time? (optional)'),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          _chip('Yes', deliveredOnTime == true, () => setState(() => deliveredOnTime = true)),
                          _chip('No', deliveredOnTime == false, () => setState(() => deliveredOnTime = false)),
                          _chip('Skip', deliveredOnTime == null, () => setState(() => deliveredOnTime = null)),
                        ],
                      ),
                    ],
                  ],

                  const SizedBox(height: 22),
                  UnderlineField(
                      label: 'Description',
                      hint: 'e.g. Five bags of urea for the east block',
                      controller: title),
                  const SizedBox(height: 6),
                  Text('At least 20 characters — this is what the landowner reads '
                      'when approving.',
                      style: AppText.sans(
                          size: 11, color: AppColors.faint, weight: FontWeight.w400)),
                  const SizedBox(height: 22),
                  UnderlineField(
                    label: 'Amount (PKR)',
                    hint: '42000',
                    controller: amount,
                    keyboardType: TextInputType.number,
                  ),

                  if (app.role == 'manager') ...[
                    const SizedBox(height: 22),
                    const FieldLabel('Who paid?'),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      children: [
                        _chip('Farm money', !paidBySelf, () => setState(() => paidBySelf = false)),
                        _chip('I paid myself', paidBySelf, () => setState(() => paidBySelf = true)),
                      ],
                    ),
                    if (paidBySelf) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Once the landowner approves it, this amount is owed back to you. '
                        'It shows in My pay and is repaid with your salary.',
                        style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.5),
                      ),
                    ],
                  ],
                  const SizedBox(height: 22),
                  const FieldLabel('Receipt (required)'),
                  const SizedBox(height: 6),
                  Text(
                    'Photograph the actual receipt. The landowner approves against '
                    'this, and the server checks it for duplicates.',
                    style: AppText.sans(
                        size: 11.5, color: AppColors.muted,
                        weight: FontWeight.w400, height: 1.5),
                  ),
                  const SizedBox(height: 10),
                  InkWell(
                    onTap: _pickReceipt,
                    child: Container(
                      height: 140,
                      clipBehavior: Clip.hardEdge,
                      decoration: BoxDecoration(
                        color: receiptPath != null ? AppColors.brassWash : AppColors.card,
                        border: Border.all(
                            color: receiptPath != null ? AppColors.brass : AppColors.line),
                      ),
                      child: receiptPath == null
                          ? Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(Icons.add_a_photo_outlined,
                                    size: 26, color: AppColors.brass),
                                const SizedBox(height: 8),
                                Text('Photograph the receipt',
                                    style: AppText.sans(
                                        size: 11.5,
                                        color: AppColors.faint,
                                        weight: FontWeight.w500)),
                              ],
                            )
                          : Image.file(File(receiptPath!),
                              fit: BoxFit.cover, width: double.infinity,
                              errorBuilder: (_, __, ___) => const Center(
                                  child: Icon(Icons.broken_image_outlined,
                                      size: 26, color: AppColors.brass))),
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlineActionButton(
                    label: receiptPath == null ? 'Choose from gallery' : 'Replace receipt',
                    height: 46,
                    fontSize: 9.5,
                    color: AppColors.forest,
                    borderColor: AppColors.hair,
                    onTap: _pickFromGallery,
                  ),

                  if (_error != null) ...[
                    const SizedBox(height: 20),
                    _notice(_error!, AppColors.clay, AppColors.clayWash),
                  ],

                  const SizedBox(height: 28),
                  PrimaryButton(
                    label: 'Submit for approval',
                    height: 56,
                    loading: _saving,
                    onTap: _saving || _editing ? null : _save,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _notice(String text, Color ink, Color wash) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: wash,
        border: Border.all(color: ink.withOpacity(.35)),
        borderRadius: context.corners.br,
      ),
      child: Text(text,
          style: AppText.sans(size: 12, color: ink, weight: FontWeight.w500, height: 1.55)),
    );
  }

  Widget _chip(String label, bool on, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: on ? AppColors.brassWash : Colors.transparent,
          border: Border.all(color: on ? AppColors.brass : AppColors.line2),
          borderRadius: context.corners.br,
        ),
        child: Text(label,
            style: AppText.sans(
                size: 12,
                color: on ? AppColors.brassDeep : AppColors.muted,
                weight: FontWeight.w600)),
      ),
    );
  }
}
