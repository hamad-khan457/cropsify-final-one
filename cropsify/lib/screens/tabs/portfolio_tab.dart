import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/api/app_exception.dart';
import '../../state/app_state.dart';
import '../../models.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../add_parcel_screen.dart';
import '../parcel_detail_screen.dart';

class PortfolioTab extends StatefulWidget {
  const PortfolioTab({super.key});
  @override
  State<PortfolioTab> createState() => _PortfolioTabState();
}

class _PortfolioTabState extends State<PortfolioTab> {
  String filter = 'All';
  String query = '';
  static const filters = ['All', 'Wheat', 'Cotton', 'Stressed'];

  @override
  void initState() {
    super.initState();
    // Signed-in landowners see their saved parcels; sample data otherwise.
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    if (!state.isAuthenticated || state.myParcels != null) return;
    try {
      await state.loadParcels();
    } on AppException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final loading = state.parcelsLoading && state.myParcels == null;
    final parcels = state.parcels.where((p) {
      final matchesFilter = filter == 'All' || p.crop == filter || (filter == 'Stressed' && p.status == ParcelStatus.stressed);
      final matchesQuery = query.isEmpty || p.name.toLowerCase().contains(query.toLowerCase()) || p.loc.toLowerCase().contains(query.toLowerCase());
      return matchesFilter && matchesQuery;
    }).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 26),
      children: [
        const Kicker('Holdings', track: .24),
        const SizedBox(height: 9),
        Text('Land portfolio', style: AppText.serif(size: 31, height: 1.16)),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFFCFC7B6)))),
          child: Row(
            children: [
              const Icon(Icons.search, size: 16, color: Color(0xFFA7ADA2)),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  onChanged: (v) => setState(() => query = v),
                  style: AppText.sans(size: 14, weight: FontWeight.w400),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: 'Search parcels or districts',
                    hintStyle: AppText.sans(size: 14, color: AppColors.faint, weight: FontWeight.w400),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: filters.map((f) {
              final on = f == filter;
              // `gap:24px` — spacing sits between chips, not after the last.
              return Padding(
                padding: EdgeInsets.only(right: f == filters.last ? 0 : 24),
                child: InkWell(
                  onTap: () => setState(() => filter = f),
                  child: Container(
                    padding: const EdgeInsets.only(bottom: 7),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? AppColors.ink : Colors.transparent, width: 1.5))),
                    child: Text(f.toUpperCase(), style: AppText.kicker(color: on ? AppColors.ink : AppColors.faint, size: 9.5, letterSpacing: .18)),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        if (loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 44),
            child: Center(
              child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 1.6, color: AppColors.brass)),
            ),
          )
        else ...[
          ...parcels.map((p) => _ParcelCard(parcel: p)),
          if (parcels.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 44),
              child: Center(
                child: Text(state.myParcels?.isEmpty ?? false ? 'No parcels registered yet.' : 'No parcels match.',
                    style: AppText.sans(size: 12.5, color: AppColors.faint)),
              ),
            ),
        ],
        const SizedBox(height: 24),
        OutlineActionButton(
          label: 'Register a parcel',
          icon: Icons.add,
          color: AppColors.forest,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddParcelScreen())),
        ),
      ],
    );
  }
}

class _ParcelCard extends StatelessWidget {
  final Parcel parcel;
  const _ParcelCard({required this.parcel});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ParcelDetailScreen(parcel: parcel))),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 2),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(parcel.name, style: AppText.serif(size: 23, height: 1.2)),
                      const SizedBox(height: 6),
                      Text('${parcel.loc.toUpperCase()} — ${parcel.crop.toUpperCase()}',
                          style: AppText.kicker(size: 10.5, letterSpacing: .14)),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('${parcel.acres}', style: AppText.serif(size: 24, color: AppColors.forest, height: 1)),
                    const SizedBox(height: 4),
                    Text('ACRES', style: AppText.kicker(color: const Color(0xFFA7ADA2), size: 8, letterSpacing: .16)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Text(parcel.status.label.toUpperCase(), style: AppText.kicker(color: parcel.status.color, size: 8.5, letterSpacing: .18)),
                const SizedBox(width: 12),
                Expanded(child: ProgressLine(pct: parcel.ndvi, color: parcel.status.color, track: const Color(0xFFE7E1D3), thickness: 1)),
                const SizedBox(width: 12),
                Text(parcel.ndvi.toStringAsFixed(2), style: AppText.serif(size: 15, color: parcel.status.color)),
                const SizedBox(width: 12),
                Text('NDVI', style: AppText.kicker(color: const Color(0xFFA7ADA2), size: 7.5, letterSpacing: .14)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
