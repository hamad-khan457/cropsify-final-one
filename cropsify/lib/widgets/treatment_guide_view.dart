import 'package:flutter/material.dart';

import '../data/ml/treatment_guide.dart';
import '../manager_theme.dart';
import 'manager_ui.dart';

/// The bundled treatment guide for one diagnosis, step by step: diagnosis
/// checks, the safety card wherever a pesticide is named, the numbered steps
/// and their source. Shared by the scan result and a past scan's detail, so a
/// landowner reading the record sees exactly what the manager was shown.
///
/// [crop] is the crop the scan was weighed against, used only to say when the
/// guidance was written for another crop.
class TreatmentGuideView extends StatelessWidget {
  final Treatment treatment;
  final String? crop;
  const TreatmentGuideView({super.key, required this.treatment, this.crop});

  @override
  Widget build(BuildContext context) {
    final t = treatment;
    final steps = t.steps;
    final hosts = t.sourceHosts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          const MIconBadge(Icons.healing_rounded, size: 36),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Treatment — step by step', style: MText.pill(color: MColors.muted, weight: FontWeight.w400)),
              Text(t.standardName, style: MText.cardTitle()),
            ]),
          ),
        ]),
        if (!t.cropSpecific) ...[
          const SizedBox(height: 12),
          GuideNotice(
            'General guidance for this disease group, taken from the '
            '${t.sourceCrop} entry — there is no entry written for '
            '${crop == null ? 'this crop' : _title(crop!)}. Check product '
            'labels cover your crop before spraying.',
            MColors.amber,
            MColors.amberWash,
          ),
        ],
        if (t.mappingNote != null || t.dataNote != null) ...[
          const SizedBox(height: 10),
          Text([t.mappingNote, t.dataNote].whereType<String>().join(' '), style: MText.secondary()),
        ],
        if (t.hasDiagnosis) ...[
          const SizedBox(height: 14),
          _diagnosis(t),
        ],
        if (t.hasSafety) ...[
          const SizedBox(height: 12),
          _safetyCard(t),
        ],
        const SizedBox(height: 14),
        for (var i = 0; i < steps.length; i++) _stepRow(i + 1, steps[i]),
        if (hosts.isNotEmpty) ...[
          const SizedBox(height: 2),
          Text('Source: ${hosts.join(' · ')} (record ${t.recordId}).',
              style: MText.pill(color: MColors.muted, weight: FontWeight.w400).copyWith(fontSize: 11)),
        ],
      ],
    );
  }

  /// FE-2: where it shows, how it travels, what weather favours it — the things
  /// that let a farmer check the model's answer against the field.
  Widget _diagnosis(Treatment t) {
    final rows = <(IconData, String, String)>[
      if (t.affectedParts != null) (Icons.search_rounded, 'Look at', t.affectedParts!),
      if (t.spread != null) (Icons.air_rounded, 'Spreads by', t.spread!),
      if (t.favourableConditions != null) (Icons.wb_cloudy_outlined, 'Favoured by', t.favourableConditions!),
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: MColors.field, borderRadius: MShape.r(MShape.field)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Diagnosis', style: MText.body(weight: FontWeight.w600)),
          const SizedBox(height: 6),
          for (final (icon, label, text) in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2, right: 8),
                    child: Icon(icon, size: 16, color: MColors.forest),
                  ),
                  SizedBox(width: 84, child: Text(label, style: MText.secondary(weight: FontWeight.w600))),
                  Expanded(child: Text(text, style: MText.secondary(color: MColors.body))),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// FE-4: protective equipment, re-entry and pre-harvest interval. The two
  /// intervals are label figures, so without a sourced one the card says to read
  /// the label rather than print a number nobody can trace.
  Widget _safetyCard(Treatment t) {
    final style = MText.secondary(color: MColors.clay, weight: FontWeight.w500);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: MColors.clayWash, borderRadius: MShape.r(MShape.field)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.health_and_safety_outlined, size: 18, color: MColors.clay),
            const SizedBox(width: 6),
            Text('Safety before you spray', style: MText.body(color: MColors.clay, weight: FontWeight.w700)),
          ]),
          const SizedBox(height: 6),
          if (t.ppe != null) Text('Wear: ${t.ppe}.', style: style),
          const SizedBox(height: 4),
          Text(
            t.reentryHours == null
                ? 'Re-entry: keep people out of the sprayed area for the time on the product label.'
                : 'Re-entry: keep people out for ${t.reentryHours} hours after spraying.',
            style: style,
          ),
          const SizedBox(height: 4),
          Text(
            t.phiDays == null
                ? 'Harvest: wait the pre-harvest interval (PHI) printed on the label before picking or grazing.'
                : 'Harvest: wait ${t.phiDays} days after the last spray (pre-harvest interval).',
            style: style,
          ),
        ],
      ),
    );
  }

  Widget _stepRow(int n, TreatmentStep step) {
    final bodyStyle = MText.secondary(color: MColors.body);
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: MColors.forest, shape: BoxShape.circle),
            child: Text('$n', style: MText.pill(color: Colors.white, weight: FontWeight.w700)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 3),
                Text(step.title, style: MText.body(weight: FontWeight.w600).copyWith(fontSize: 14.5)),
                if (step.body != null) ...[
                  const SizedBox(height: 4),
                  Text(step.body!, style: bodyStyle),
                ],
                for (final p in step.points)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 3, right: 8),
                          child: Icon(Icons.check_rounded, size: 14, color: MColors.forest),
                        ),
                        Expanded(child: Text(p, style: bodyStyle)),
                      ],
                    ),
                  ),
                if (step.warning != null) ...[
                  const SizedBox(height: 6),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 1, right: 6),
                      child: Icon(Icons.warning_amber_rounded, size: 16, color: MColors.clay),
                    ),
                    Expanded(
                      child: Text(step.warning!, style: MText.secondary(color: MColors.clay, weight: FontWeight.w600)),
                    ),
                  ]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _title(String raw) => raw.isEmpty ? raw : raw[0].toUpperCase() + raw.substring(1);
}

/// The plain statement shown when the table has no entry for a disease: the
/// honest alternative to a made-up chemical name.
class NoTreatmentGuidance extends StatelessWidget {
  const NoTreatmentGuidance({super.key});

  @override
  Widget build(BuildContext context) {
    return const MBanner(
      'Cropsify does not yet carry treatment guidance for this disease, so it will not suggest a chemical or a '
      'dose. Open a task and have whoever treats the field record what they applied.',
      icon: Icons.info_outline_rounded,
    );
  }
}

/// A tinted sentence: a warning or a note that must not be missed.
class GuideNotice extends StatelessWidget {
  final String text;
  final Color ink;
  final Color wash;
  const GuideNotice(this.text, this.ink, this.wash, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: wash, borderRadius: MShape.r(MShape.field)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(Icons.info_outline_rounded, size: 18, color: ink),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: MText.secondary(color: ink, weight: FontWeight.w500))),
      ]),
    );
  }
}
