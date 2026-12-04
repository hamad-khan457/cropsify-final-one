import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/api/app_exception.dart';
import '../data/models/price_model.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
// AppText.urdu: each crop's Urdu name, which Lexend cannot draw.
import '../theme.dart' show AppText;
import '../widgets/manager_ui.dart';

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
    final live = b?.prices.where(_fromMarket).toList() ?? const <CropPrice>[];
    final unquoted = b?.prices.where((p) => !_fromMarket(p)).toList() ?? const <CropPrice>[];
    return MPage(
      title: 'Mandi prices',
      onRefresh: _load,
      actions: [
        if (loading)
          const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: MColors.forest)),
      ],
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text('Today · Rs per 40 kg (maund) · Punjab mandis · AMIS.pk', style: MText.secondary()),
        ),
        if (error != null) MBanner(error!, kind: MBannerKind.error),
        const MBanner('Median fair-quality auction price across Punjab mandis, from AMIS.pk. Today\'s price, not a '
            'forecast of harvest-time prices.'),
        if (live.isNotEmpty) _list(live),
        if (unquoted.isNotEmpty) ...[
          const MSectionLabel('Not quoted by AMIS'),
          _list(unquoted),
        ],
      ],
    );
  }

  Widget _list(List<CropPrice> prices) => MCard(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
        child: Column(
          children: [
            for (var i = 0; i < prices.length; i++)
              Container(
                decoration: i == 0 ? null : const BoxDecoration(border: Border(top: BorderSide(color: MColors.skeleton))),
                child: _row(prices[i]),
              ),
          ],
        ),
      );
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
          MColors.forest,
          MColors.leafWash,
        ),
      PriceStatus.stale => ('OLD · ${p.ageDays} DAYS', MColors.amber, MColors.amberWash),
      PriceStatus.manual => ('SET BY ADMIN', MColors.slate, MColors.slateWash),
      PriceStatus.placeholder => ('NOT A REAL PRICE', MColors.clay, MColors.clayWash),
      PriceStatus.missing => ('NO PRICE', MColors.clay, MColors.clayWash),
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
    final real = p.status != PriceStatus.placeholder && p.status != PriceStatus.missing;
    final detail = !real
        ? (p.amisCoverage ?? 'No market price yet — profit figures for this crop are indicative only.')
        : m != null
            ? '${m.markets} mandi${m.markets == 1 ? '' : 's'} · ${rupees(m.low)}–${rupees(m.high)}'
                '${m.markets == 1 ? ' · one quote only' : ''}'
            : (p.amisCoverage ?? p.source ?? '');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: real ? MColors.brassWash : const Color(0xFFF1F1EE),
                borderRadius: MShape.r(12),
              ),
              child: Text(p.cropName.isEmpty ? '?' : p.cropName[0].toUpperCase(),
                  style: MText.body(color: real ? MColors.brassDeep : MColors.disabledInk, weight: FontWeight.w600)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(p.cropName,
                          overflow: TextOverflow.ellipsis,
                          style: MText.body(color: real ? MColors.ink : MColors.muted, weight: FontWeight.w500)),
                    ),
                    if (p.nameUr != null) ...[
                      const SizedBox(width: 8),
                      Text(p.nameUr!, style: AppText.urdu(size: 12, color: MColors.muted, height: 1.4)),
                    ],
                  ]),
                  Text(detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(p.pricePer40kg == null ? '—' : rupees(p.pricePer40kg!),
                    style: MText.body(color: real ? MColors.ink : MColors.muted, weight: FontWeight.w600)),
                const SizedBox(height: 4),
                MPill(label, tone: MTone(bg, fg)),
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
    return MPage(
      title: p.cropName,
      onRefresh: _load,
      children: [
        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Mandi price · Rs per 40 kg', style: MText.secondary()),
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(p.pricePer40kg == null ? '—' : rupees(p.pricePer40kg!), style: MText.figure(size: 34)),
                  ),
                ),
                const SizedBox(width: 12),
                MPill(label, tone: MTone(bg, fg)),
              ]),
              const SizedBox(height: 6),
              _fact('Source', p.source ?? '—'),
              if (p.effectiveFrom != null) _fact('In force from', _day(p.effectiveFrom!)),
              if (p.inputCostPerAcre != null) _fact('Input cost used', '${rupees(p.inputCostPerAcre!)} per acre'),
              if (p.notes != null) _fact('How it was worked out', p.notes!),
              if (p.amisCoverage != null) _fact('Why AMIS has no price', p.amisCoverage!),
            ],
          ),
        ),
        if (error != null) MBanner(error!, kind: MBannerKind.error),
        if (history != null && history!.daily.isNotEmpty)
          MCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Last 90 days', style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16)),
                const SizedBox(height: 12),
                _trend(history!.daily),
              ],
            ),
          ),
        if (quotes != null && quotes!.quotes.isNotEmpty)
          MCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(child: Text('By market', style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 16))),
                  if (quotes!.priceDate != null) Text(_day(quotes!.priceDate!), style: MText.secondary()),
                ]),
                const SizedBox(height: 4),
                for (var i = 0; i < quotes!.quotes.length; i++) _quoteRow(quotes!.quotes[i], first: i == 0),
                const SizedBox(height: 8),
                Text('Fair-quality price (FQP) as reported by each market committee to AMIS.pk, converted from Rs per '
                    '100 kg.', style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              ],
            ),
          ),
        if (!loading && quotes != null && quotes!.quotes.isEmpty && p.amisCoverage == null)
          const MBanner('AMIS has no mandi quotes on record for this crop yet.'),
      ],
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
                      child: Container(
                          decoration: BoxDecoration(color: const Color(0xFFCFE3D5), borderRadius: MShape.r(3))),
                    ),
                    FractionallySizedBox(
                      heightFactor: top == 0 ? 0 : d.median / top,
                      child: Container(decoration: BoxDecoration(color: MColors.barGood, borderRadius: MShape.r(3))),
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
        style: MText.pill(color: MColors.muted, weight: FontWeight.w400),
      ),
    ]);
  }

  Widget _quoteRow(MandiQuote q, {required bool first}) => Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: first ? null : const BoxDecoration(border: Border(top: BorderSide(color: MColors.skeleton))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(q.marketName, style: MText.body().copyWith(fontSize: 14)),
              Text(
                  q.min != null && q.max != null
                      ? '${q.commodityName} · ${rupees(q.min!)}–${rupees(q.max!)}'
                      : q.commodityName,
                  style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
            ]),
          ),
          Text(rupees(q.fqp), style: MText.body(weight: FontWeight.w600)),
        ]),
      );

  Widget _fact(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: MText.pill(color: MColors.muted)),
          Text(value, style: MText.secondary(color: MColors.body)),
        ]),
      );
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _day(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';
