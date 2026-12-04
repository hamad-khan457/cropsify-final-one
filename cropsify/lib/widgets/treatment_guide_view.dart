import 'package:flutter/material.dart';

import '../data/ml/treatment_guide.dart';
import '../theme.dart';
import 'common.dart';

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
    return Container(
      padding: const EdgeInsets.only(top: 18),
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.ink))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Kicker('Treatment — step by step'),
          const SizedBox(height: 8),
          Text(t.standardName, style: AppText.serif(size: 22, height: 1.15)),
          if (!t.cropSpecific) ...[
            const SizedBox(height: 12),
            GuideNotice(
              'General guidance for this disease group, taken from the '
              '${t.sourceCrop} entry — there is no entry written for '
              '${crop == null ? 'this crop' : _title(crop!)}. Check product '
              'labels cover your crop before spraying.',
              AppColors.amber,
              AppColors.amberWash,
            ),
          ],
          if (t.mappingNote != null || t.dataNote != null) ...[
            const SizedBox(height: 10),
            Text(
              [t.mappingNote, t.dataNote].whereType<String>().join(' '),
              style: AppText.sans(
                  size: 11.5, color: AppColors.muted, weight: FontWeight.w400, height: 1.55),
            ),
          ],
          if (t.hasDiagnosis) ...[
            const SizedBox(height: 18),
            _diagnosis(t),
          ],
          if (t.hasSafety) ...[
            const SizedBox(height: 14),
            _safetyCard(context, t),
          ],
          const SizedBox(height: 16),
          for (var i = 0; i < steps.length; i++) _stepRow(i + 1, steps[i]),
          if (hosts.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Source: ${hosts.join(' · ')} (record ${t.recordId}).',
              style: AppText.sans(
                  size: 10.5, color: AppColors.faint, weight: FontWeight.w400, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }

  /// FE-2: where it shows, how it travels, what weather favours it — the things
  /// that let a farmer check the model's answer against the field.
  Widget _diagnosis(Treatment t) {
    final rows = <(String, String)>[
      if (t.affectedParts != null) ('Look at', t.affectedParts!),
      if (t.spread != null) ('Spreads by', t.spread!),
      if (t.favourableConditions != null) ('Favoured by', t.favourableConditions!),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Kicker('Diagnosis'),
        const SizedBox(height: 8),
        for (final (label, text) in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 86,
                  child: Text(label,
                      style: AppText.sans(size: 11.5, color: AppColors.muted, weight: FontWeight.w600, height: 1.5)),
                ),
                Expanded(
                  child: Text(text,
                      style: AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.5)),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// FE-4: protective equipment, re-entry and pre-harvest interval. The two
  /// intervals are label figures, so without a sourced one the card says to read
  /// the label rather than print a number nobody can trace.
  Widget _safetyCard(BuildContext context, Treatment t) {
    final style = AppText.sans(size: 12, color: AppColors.clay, weight: FontWeight.w500, height: 1.55);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.clayWash,
        border: Border.all(color: AppColors.clay.withOpacity(.35)),
        borderRadius: context.corners.br,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Kicker('Safety before you spray', color: AppColors.clay),
          const SizedBox(height: 8),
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
    final bodyStyle =
        AppText.sans(size: 12.5, color: AppColors.body, weight: FontWeight.w400, height: 1.55);
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.brass),
              borderRadius: BorderRadius.circular(13),
            ),
            child: Text('$n',
                style: AppText.sans(size: 12, color: AppColors.brassDeep, weight: FontWeight.w700)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 3),
                Text(step.title,
                    style: AppText.sans(size: 13.5, color: AppColors.ink, weight: FontWeight.w600)),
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
                        Text('•  ', style: bodyStyle),
                        Expanded(child: Text(p, style: bodyStyle)),
                      ],
                    ),
                  ),
                if (step.warning != null) ...[
                  const SizedBox(height: 6),
                  Text(step.warning!,
                      style: AppText.sans(
                          size: 11.5, color: AppColors.clay, weight: FontWeight.w600, height: 1.5)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _title(String raw) =>
      raw.isEmpty ? raw : raw[0].toUpperCase() + raw.substring(1);
}

/// The plain statement shown when the table has no entry for a disease: the
/// honest alternative to a made-up chemical name.
class NoTreatmentGuidance extends StatelessWidget {
  const NoTreatmentGuidance({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: const BoxDecoration(
        border: Border(
          top: BorderSide(color: AppColors.line),
          bottom: BorderSide(color: AppColors.line),
        ),
      ),
      child: Text(
        'Cropsify does not yet carry treatment guidance for this disease, so '
        'it will not suggest a chemical or a dose. Open a task and have '
        'whoever treats the field record what they applied.',
        style: AppText.sans(size: 13, color: AppColors.moss, weight: FontWeight.w400, height: 1.62),
      ),
    );
  }
}

/// A tinted, bordered sentence: a warning or a note that must not be missed.
class GuideNotice extends StatelessWidget {
  final String text;
  final Color ink;
  final Color wash;
  const GuideNotice(this.text, this.ink, this.wash, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: wash,
        border: Border.all(color: ink.withOpacity(.35)),
        borderRadius: context.corners.br,
      ),
      child: Text(text, style: AppText.sans(size: 12, color: ink, weight: FontWeight.w500, height: 1.55)),
    );
  }
}
