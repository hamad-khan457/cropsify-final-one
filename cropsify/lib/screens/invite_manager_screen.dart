import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';

class InviteManagerScreen extends StatefulWidget {
  final ManagerProfile manager;
  const InviteManagerScreen({super.key, required this.manager});
  @override
  State<InviteManagerScreen> createState() => _InviteManagerScreenState();
}

class _InviteManagerScreenState extends State<InviteManagerScreen> {
  String? parcel;
  final note = TextEditingController();

  @override
  void dispose() {
    note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.manager;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(title: 'Invite manager', subtitle: '${m.name} — ${m.exp}'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Row(
                    children: [
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                        child: Center(child: Text(m.initials, style: AppText.serif(size: 17))),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(m.name, style: AppText.serif(size: 21)),
                            const SizedBox(height: 3),
                            Kicker('${m.loc} — rating ${m.rating}', size: 10),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 26),
                  FieldLabel('Assign to parcel'),
                  const SizedBox(height: 10),
                  ...SampleData.parcels.map((p) {
                    final on = parcel == p.id;
                    return InkWell(
                      onTap: () => setState(() => parcel = p.id),
                      child: Container(
                        decoration: BoxDecoration(border: const Border(bottom: BorderSide(color: AppColors.line2)), color: on ? AppColors.brassWash : Colors.transparent),
                        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(p.name, style: AppText.sans(size: 13.5, weight: FontWeight.w600)),
                                  const SizedBox(height: 2),
                                  Text('${p.acres} ac — ${p.crop}', style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
                                ],
                              ),
                            ),
                            Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? AppColors.brass : const Color(0xFFCFC7B6))),
                              child: on ? Center(child: Container(width: 7, height: 7, decoration: const BoxDecoration(shape: BoxShape.circle, color: AppColors.brass))) : null,
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                  const SizedBox(height: 22),
                  UnderlineField(label: 'Note (optional)', hint: 'Add a message for this invite…', controller: note),
                  const SizedBox(height: 30),
                  PrimaryButton(
                    label: 'Send invite',
                    height: 56,
                    onTap: () {
                      showToast(context, 'Invite sent to ${m.name}');
                      Navigator.of(context).maybePop();
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
