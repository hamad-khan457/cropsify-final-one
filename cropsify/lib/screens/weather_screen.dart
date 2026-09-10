import 'package:flutter/material.dart';
import '../data/sample_data.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'health_map_screen.dart' show SectionHeaderRowLite;

class WeatherScreen extends StatelessWidget {
  const WeatherScreen({super.key});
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
                Text('Weather & advisory', style: AppText.serif(size: 22)),
              ]),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(22, 8, 22, 26),
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
                    // `radial-gradient(circle at 84% 12%, rgba(169,140,75,.26),
                    // transparent 54%)` at .5 opacity over the forest ground.
                    decoration: BoxDecoration(
                      color: AppColors.forest,
                      gradient: RadialGradient(
                        center: const Alignment(.68, -.76),
                        radius: .9,
                        colors: [AppColors.brass.withOpacity(.26 * .5), AppColors.forest],
                        stops: const [0, 1],
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('MULTAN', style: AppText.kicker(color: AppColors.brass, size: 9, letterSpacing: .2)),
                                const SizedBox(height: 6),
                                Text('34°', style: AppText.serif(size: 56, color: AppColors.cream, height: 1)),
                                const SizedBox(height: 4),
                                Text('Clear and dry', style: AppText.sans(size: 13, color: const Color(0xFFC7CFC3), weight: FontWeight.w400)),
                              ],
                            ),
                            const Icon(Icons.wb_sunny_outlined, size: 42, color: AppColors.brass),
                          ],
                        ),
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            _stat('Humidity 41%'),
                            const SizedBox(width: 22),
                            _stat('Wind 12 km/h'),
                            const SizedBox(width: 22),
                            _stat('UV 8'),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(14),
                    margin: const EdgeInsets.only(top: 16),
                    decoration: BoxDecoration(color: const Color(0xFFF6E9E4), border: Border.all(color: const Color(0xFFE4CFC8))),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.warning_amber_outlined, size: 16, color: AppColors.clay),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('EXTREME WEATHER ALERT',
                                  style: AppText.kicker(color: AppColors.clay, size: 9.5, letterSpacing: .16)),
                              const SizedBox(height: 5),
                              Text('Heavy rain (≈24mm) forecast for Muzaffargarh in 48h. Delay spraying and secure equipment.',
                                  style: AppText.sans(size: 12, color: const Color(0xFF7A4A40), weight: FontWeight.w400, height: 1.55)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  const SectionHeaderRowLite(title: 'Seven days'),
                  const SizedBox(height: 4),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Row(
                      children: SampleData.forecast.map((f) {
                        final color = f.rain ? AppColors.slate : AppColors.ink;
                        return Container(
                          width: 58,
                          margin: const EdgeInsets.only(right: 6),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          decoration: BoxDecoration(border: Border.all(color: AppColors.line)),
                          child: Column(
                            children: [
                              Text(f.d.toUpperCase(), style: AppText.kicker(size: 9, letterSpacing: .1)),
                              const SizedBox(height: 9),
                              Container(
                                width: 5,
                                height: 5,
                                decoration: BoxDecoration(shape: BoxShape.circle, color: f.rain ? AppColors.slate : Colors.transparent),
                              ),
                              const SizedBox(height: 9),
                              Text('${f.t}°', style: AppText.serif(size: 18, color: color)),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
                    margin: const EdgeInsets.only(top: 14),
                    decoration: const BoxDecoration(color: AppColors.forest),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('AI ADVISORY — WHEAT, TILLERING',
                            style: AppText.kicker(color: AppColors.brass, size: 8.5, letterSpacing: .2)),
                        const SizedBox(height: 10),
                        Text(
                          'The ideal spray window is Saturday morning — low wind, no rain. Skip Thursday and Friday. Apply nitrogen top-dressing once the rain clears the topsoil.',
                          style: AppText.serif(size: 17, height: 1.5, color: AppColors.cream, style: FontStyle.italic),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String text) {
    return Text(text, style: AppText.sans(size: 11, color: const Color(0xFFC7CFC3), weight: FontWeight.w400));
  }
}
