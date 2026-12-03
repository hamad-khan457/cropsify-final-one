import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/price_model.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// The price every crop is costed at in a recommendation (FR2.10), and how far
/// to trust it.
///
/// Punjab only. Prices come from AMIS.pk, the Punjab Agriculture Marketing
/// Information Service: the median fair-quality auction price across the
/// province's mandis, imported four times a day. Sindh, Khyber Pakhtunkhwa and
/// Balochistan publish no daily mandi feed, so there is nothing real to show for
/// them — the screen does not offer them rather than fill them with placeholders.
///
/// Crops AMIS does not quote are listed after the live ones, under their own
/// heading, with the status saying so rather than a number passed off as a
/// market price.
class MarketPricesScreen extends StatefulWidget {
  const MarketPricesScreen({super.key});

  @override
  State<MarketPricesScreen> createState() => _MarketPricesScreenState();
}

/// The only province with a real price feed (AMIS.pk).
const _province = 'Punjab';

class _MarketPricesScreenState extends State<MarketPricesScreen> {
  PriceBoard? board;
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final b = await context.read<AppState>().priceBoard(province: _province);
      if (mounted) setState(() => board = b);
    } on AppException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  /// Priced from AMIS quotes — today's or an older one — rather than a fallback.
  static bool _fromMarket(CropPrice p) =>
      p.status == PriceStatus.live || p.status == PriceStatus.stale;

  Widget _row(CropPrice p) => _PriceRow(
        price: p,
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => MarketPriceDetailScreen(price: p))),
      );

  @override
  Widget build(BuildContext context) {
    final b = board;
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: 'Mandi prices',
              subtitle: 'RS PER 40 KG · PUNJAB MANDIS · AMIS.PK',
              onBack: () => Navigator.of(context).maybePop(),
              trailing: loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.forest),
                    )
                  : null,
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                color: AppColors.forest,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 26),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    if (error != null) _note(error!, error: true),
                    _note('Median fair-quality auction price across Punjab mandis, from '
                        'AMIS.pk. Today\'s price, not a forecast of harvest-time prices.'),
                    const SizedBox(height: 14),
                    if (b != null) ...[
                      for (final p in b.prices.where(_fromMarket)) _row(p),
                      if (b.prices.any((p) => !_fromMarket(p))) ...[
                        const SizedBox(height: 26),
                        const Kicker('Not quoted by AMIS', track: .2),
                        const SizedBox(height: 4),
                        for (final p in b.prices.where((p) => !_fromMarket(p))) _row(p),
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
}

/// Rs 4,700 — thousands grouped, no decimals: a maund is never priced to the paisa.
String rupees(double v) {
  final digits = v.round().toString();
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }
  return 'Rs $out';
}

/// The badge text and colours for a price's status. Shared with the detail screen.
(String, Color, Color) statusStyle(CropPrice p) => switch (p.status) {
      PriceStatus.live => (
          p.ageDays == 0 ? 'LIVE · TODAY' : 'LIVE · ${p.ageDays}D AGO',
          AppColors.moss,
          AppColors.linen,
        ),
      PriceStatus.stale => ('OLD · ${p.ageDays} DAYS', AppColors.amber, AppColors.amberWash),
      PriceStatus.manual => ('SET BY ADMIN', AppColors.slate, AppColors.slateWash),
      PriceStatus.placeholder => ('NOT A REAL PRICE', AppColors.clay, AppColors.clayWash),
      PriceStatus.missing => ('NO PRICE', AppColors.clay, AppColors.clayWash),
    };

class _PriceRow extends StatelessWidget {
  final CropPrice price;
  final VoidCallback onTap;
  const _PriceRow({required this.price, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = price;
    final (label, fg, bg) = statusStyle(p);
    final m = p.latestMarket;
    final detail = p.status == PriceStatus.placeholder || p.status == PriceStatus.missing
        ? (p.amisCoverage ?? 'No market price yet — profit figures for this crop are indicative only.')
        : m != null
            ? '${m.markets} mandi${m.markets == 1 ? '' : 's'} · ${rupees(m.low)}–${rupees(m.high)}'
                '${m.markets == 1 ? ' · one quote only' : ''}'
            : (p.amisCoverage ?? p.source ?? '');
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(p.cropName,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.sans(size: 14, weight: FontWeight.w600)),
                    ),
                    if (p.nameUr != null) ...[
                      const SizedBox(width: 8),
                      Text(p.nameUr!, style: AppText.urdu(size: 12, color: AppColors.muted, height: 1.4)),
                    ],
                  ]),
                  const SizedBox(height: 4),
                  Text(detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.4)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(p.pricePer40kg == null ? '—' : rupees(p.pricePer40kg!),
                    style: AppText.serif(
                        size: 20,
                        color: p.status == PriceStatus.placeholder ? AppColors.faint : AppColors.ink)),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(color: bg, borderRadius: context.corners.brSmall),
                  child: Text(label, style: AppText.kicker(color: fg, size: 8.5, letterSpacing: .1)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One crop: the price in force, where it came from, the last three months of
/// daily mandi prices, and each mandi's quote on the latest day.
class MarketPriceDetailScreen extends StatefulWidget {
  final CropPrice price;
  const MarketPriceDetailScreen({super.key, required this.price});

  @override
  State<MarketPriceDetailScreen> createState() => _MarketPriceDetailScreenState();
}

class _MarketPriceDetailScreenState extends State<MarketPriceDetailScreen> {
  PriceHistory? history;
  MandiQuotes? quotes;
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      error = null;
    });
    final app = context.read<AppState>();
    try {
      final results = await Future.wait([
        app.priceHistory(widget.price.cropId),
        app.mandiQuotes(widget.price.cropId),
      ]);
      if (!mounted) return;
      setState(() {
        history = results[0] as PriceHistory;
        quotes = results[1] as MandiQuotes;
      });
    } on AppException catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.price;
    final (label, fg, bg) = statusStyle(p);
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            SubScreenHeader(
              title: p.cropName,
              subtitle: 'MANDI PRICE · RS PER 40 KG',
              onBack: () => Navigator.of(context).maybePop(),
            ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                color: AppColors.forest,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(p.pricePer40kg == null ? '—' : rupees(p.pricePer40kg!),
                              style: AppText.serif(size: 40)),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                        decoration: BoxDecoration(color: bg, borderRadius: context.corners.brSmall),
                        child: Text(label, style: AppText.kicker(color: fg, size: 9, letterSpacing: .1)),
                      ),
                    ]),
                    const SizedBox(height: 10),
                    _fact('Source', p.source ?? '—'),
                    if (p.effectiveFrom != null) _fact('In force from', _day(p.effectiveFrom!)),
                    if (p.inputCostPerAcre != null)
                      _fact('Input cost used', '${rupees(p.inputCostPerAcre!)} per acre'),
                    if (p.notes != null) _fact('How it was worked out', p.notes!),
                    if (p.amisCoverage != null) _fact('Why AMIS has no price', p.amisCoverage!),
                    if (error != null) _note(error!, error: true),
                    if (history != null && history!.daily.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      const SectionHeaderRow(title: 'Last 90 days', titleSize: 20),
                      const SizedBox(height: 12),
                      _trend(history!.daily),
                    ],
                    if (quotes != null && quotes!.quotes.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      SectionHeaderRow(
                        title: 'By mandi',
                        titleSize: 20,
                        trailing: quotes!.priceDate == null
                            ? null
                            : Text(_day(quotes!.priceDate!).toUpperCase(),
                                style: AppText.kicker(color: AppColors.brass, size: 9)),
                      ),
                      for (final q in quotes!.quotes) _quoteRow(q),
                      _note('Fair-quality price (FQP) as reported by each market committee to '
                          'AMIS.pk, converted from Rs per 100 kg.'),
                    ],
                    if (!loading && quotes != null && quotes!.quotes.isEmpty && p.amisCoverage == null)
                      _note('AMIS has no mandi quotes on record for this crop yet.'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Daily median as a bar per day, with the low–high spread behind it.
  Widget _trend(List<DailyMarketPrice> days) {
    final top = days.map((d) => d.high).reduce((a, b) => a > b ? a : b);
    final first = days.first;
    final last = days.last;
    final change = first.median == 0 ? 0 : (last.median - first.median) / first.median * 100;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        height: 110,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final d in days)
              Expanded(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: days.length > 40 ? 0.5 : 1.5),
                  child: Stack(alignment: Alignment.bottomCenter, children: [
                    FractionallySizedBox(
                      heightFactor: top == 0 ? 0 : d.high / top,
                      child: Container(color: AppColors.line),
                    ),
                    FractionallySizedBox(
                      heightFactor: top == 0 ? 0 : d.median / top,
                      child: Container(color: AppColors.moss),
                    ),
                  ]),
                ),
              ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      Text(
        days.length == 1
            ? 'One day on record so far (${_day(first.date)}). The trend fills in as prices are imported.'
            : '${_day(first.date)} → ${_day(last.date)}: ${rupees(first.median)} → ${rupees(last.median)} '
                '(${change >= 0 ? '+' : ''}${change.toStringAsFixed(0)}%). Dark bar: median; light: highest mandi.',
        style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.45),
      ),
    ]);
  }

  Widget _quoteRow(MandiQuote q) => Container(
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: AppColors.line))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(q.marketName, style: AppText.sans(size: 13, weight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(
                  q.min != null && q.max != null
                      ? '${q.commodityName} · ${rupees(q.min!)}–${rupees(q.max!)}'
                      : q.commodityName,
                  style: AppText.sans(size: 11, color: AppColors.muted, weight: FontWeight.w400)),
            ]),
          ),
          Text(rupees(q.fqp), style: AppText.serif(size: 18)),
        ]),
      );

  Widget _fact(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label.toUpperCase(), style: AppText.kicker(size: 8.5)),
          const SizedBox(height: 3),
          Text(value, style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.45)),
        ]),
      );
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _day(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

// A Builder because the corner radius comes from the theme.
Widget _note(String text, {bool error = false}) => Builder(
      builder: (context) => Container(
        padding: const EdgeInsets.all(14),
        margin: const EdgeInsets.only(top: 12),
        decoration: BoxDecoration(
            border: Border.all(color: error ? const Color(0xFFE4CFC8) : AppColors.line),
            borderRadius: context.corners.br),
        child: Text(text,
            style: AppText.sans(
                size: 12, color: error ? AppColors.clay : AppColors.moss, weight: FontWeight.w400, height: 1.5)),
      ),
    );
