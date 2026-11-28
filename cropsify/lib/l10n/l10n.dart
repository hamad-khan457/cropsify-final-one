import 'package:flutter/widgets.dart';

import '../models.dart';
import 'app_localizations.dart';

export 'app_localizations.dart';

/// The app's language as a [Locale]. Only workers get Urdu (FR1.34): the
/// landowner and manager screens are English, so their locale stays `en`
/// whatever the switch says. RTL follows from the locale — `ur` lays the
/// worker screens out right to left without each screen setting it.
Locale appLocale({required String role, required String lang}) =>
    Locale(role == 'worker' && lang == 'ur' ? 'ur' : 'en');

/// The status chip on a worker's job, in the worker's language.
String taskStatusLabel(AppLocalizations l, TaskStatus s) => switch (s) {
      TaskStatus.assigned => l.statusAssigned,
      TaskStatus.pendingReview => l.statusPendingReview,
      TaskStatus.inProgress => l.statusInProgress,
      TaskStatus.submitted => l.statusSubmitted,
      TaskStatus.done => l.statusDone,
      TaskStatus.approved => l.statusApproved,
      TaskStatus.rejected => l.statusRejected,
    };

extension AppLocalizationsX on AppLocalizations {
  bool get isUrdu => localeName == 'ur';

  /// Data that already carries both languages (a sample job's title).
  String pick({required String en, required String ur}) => isUrdu ? ur : en;

  /// Separate lines read aloud as sentences, with the script's full stop.
  String sentences(Iterable<String> parts) {
    final stop = isUrdu ? '۔' : '.';
    final cleaned = parts
        .map((p) => p.trim().replaceAll(RegExp(r'[.۔!?:]+$'), ''))
        .where((p) => p.isNotEmpty);
    return cleaned.isEmpty ? '' : '${cleaned.join('$stop ')}$stop';
  }
}

/// Shorthand for the generated lookup.
extension L10nContext on BuildContext {
  AppLocalizations get l => AppLocalizations.of(this);
}
