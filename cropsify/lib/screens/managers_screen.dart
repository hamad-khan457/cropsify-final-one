import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'invite_manager_screen.dart';
import 'manager_performance_screen.dart';

class ManagersScreen extends StatelessWidget {
  const ManagersScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 4, 22, 12),
              child: Row(children: [
                BackSquareButton(onTap: () => Navigator.of(context).maybePop()),
                const SizedBox(width: 14),
                Text('Managers', style: AppText.serif(size: 22)),
              ]),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFCFC7B6)))),
                    child: Row(
                      children: [
                        const Icon(Icons.search, size: 16, color: Color(0xFFA7ADA2)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            style: AppText.sans(size: 14, weight: FontWeight.w400),
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              hintText: 'Search by location or expertise',
                              hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ...SampleData.managers.map((m) => _ManagerCard(m: m)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ManagerCard extends StatelessWidget {
  final ManagerProfile m;
  const _ManagerCard({required this.m});
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 20),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: AppColors.brass)),
                child: Center(child: Text(m.initials, style: AppText.serif(size: 15))),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.name, style: AppText.serif(size: 20, height: 1.1)),
                    const SizedBox(height: 4),
                    Kicker('${m.loc} — ${m.exp}', size: 10.5, track: .12),
                  ],
                ),
              ),
              Text(
                (m.assigned ? '${m.parcels} parcel${m.parcels > 1 ? 's' : ''}' : 'Available').toUpperCase(),
                style: AppText.kicker(
                    color: m.assigned ? AppColors.moss : AppColors.faint, size: 8.5, letterSpacing: .14),
              ),
            ],
          ),
          Container(
            margin: const EdgeInsets.only(top: 15),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.line), bottom: BorderSide(color: AppColors.line))),
            child: Row(
              children: [
                _stat(m.rating.toStringAsFixed(1), 'Rating', AppColors.brass, right: true),
                _stat(m.done, 'Done', AppColors.ink, right: true),
                _stat('${m.overdue}', 'Overdue', AppColors.clay, right: true),
                _stat(m.acc, 'Accuracy', AppColors.moss),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: m.assigned
                ? OutlineActionButton(
                    label: 'View performance',
                    height: 44,
                    fontSize: 9.5,
                    track: .18,
                    color: AppColors.ink,
                    borderColor: AppColors.line2,
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ManagerPerformanceScreen(manager: m))),
                  )
                : PrimaryButton(
                    label: 'Invite manager',
                    height: 44,
                    fontSize: 9.5,
                    track: .18,
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => InviteManagerScreen(manager: m))),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _stat(String value, String label, Color color, {bool right = false}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: right ? const BoxDecoration(border: Border(right: BorderSide(color: AppColors.line))) : null,
        alignment: Alignment.center,
        child: Column(
          children: [
            Text(value, style: AppText.serif(size: 17, color: color)),
            const SizedBox(height: 3),
            Kicker(label, size: 7.5, track: .12, color: const Color(0xFFA7ADA2)),
          ],
        ),
      ),
    );
  }
}
