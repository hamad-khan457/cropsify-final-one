import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../data/api/app_exception.dart';
import '../../state/app_state.dart';
import '../../models.dart';
import '../../manager_theme.dart';
import '../../widgets/common.dart';
import '../../widgets/landowner_ui.dart';
import '../../widgets/manager_ui.dart';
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

    void openAdd() => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AddParcelScreen()));

    return ListView(
      padding: mTabPadding(context),
      children: [
        MScreenHeading(
          kicker: 'Holdings',
          title: 'Land portfolio',
          trailing: MPrimaryButton(label: 'Register', icon: Icons.add, compact: true, onTap: openAdd),
        ),
        mGap,
        MSearchField(
          hint: 'Search parcels or districts',
          onChanged: (v) => setState(() => query = v),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final f in filters) ...[
                MChoiceChip(
                  label: f == 'All' ? 'All · ${state.parcels.length}' : f,
                  selected: f == filter,
                  onTap: () => setState(() => filter = f),
                ),
                if (f != filters.last) const SizedBox(width: 8),
              ],
            ],
          ),
        ),
        mGap,
        if (loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 44),
            child: Center(
              child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.2, color: MColors.forest)),
            ),
          )
        else ...[
          for (final p in parcels) ...[
            _ParcelCard(parcel: p),
            const SizedBox(height: MShape.gap),
          ],
          if (parcels.isEmpty)
            MEmptyState(
              icon: Icons.layers_outlined,
              message: state.myParcels?.isEmpty ?? false ? 'No parcels registered yet.' : 'No parcels match.',
            ),
        ],
        const SizedBox(height: 10),
        MSecondaryButton(label: 'Register a parcel', icon: Icons.add, color: MColors.forest, onTap: openAdd),
      ],
    );
  }
}

class _ParcelCard extends StatelessWidget {
  final Parcel parcel;
  const _ParcelCard({required this.parcel});
  @override
  Widget build(BuildContext context) {
    final tone = parcel.status.tone;
    return MCard(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ParcelDetailScreen(parcel: parcel))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const MIconBadge(Icons.layers_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(parcel.name, style: MText.cardTitle()),
                    const SizedBox(height: 2),
                    Text('${parcel.loc} · ${parcel.crop}', style: MText.secondary()),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              MPill(parcel.status.label, tone: tone),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('${parcel.acres}', style: MText.figure(size: 26)),
              const SizedBox(width: 6),
              Padding(padding: const EdgeInsets.only(bottom: 4), child: Text('acres', style: MText.secondary())),
              const Spacer(),
              Text(parcel.ndvi.toStringAsFixed(2), style: MText.body(color: tone.fg, weight: FontWeight.w600)),
              const SizedBox(width: 6),
              Padding(padding: const EdgeInsets.only(bottom: 1), child: Text('NDVI', style: MText.pill(color: MColors.muted))),
            ],
          ),
          const SizedBox(height: 10),
          MProgressBar(parcel.ndvi),
        ],
      ),
    );
  }
}
