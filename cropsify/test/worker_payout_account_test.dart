import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:cropsify/data/api/app_exception.dart';
import 'package:cropsify/data/models/payout_model.dart';
import 'package:cropsify/data/models/wage_model.dart';
import 'package:cropsify/data/repositories/payout_repository.dart';
import 'package:cropsify/data/repositories/wage_repository.dart';
import 'package:cropsify/l10n/l10n.dart';
import 'package:cropsify/screens/worker_payout_account_screen.dart';
import 'package:cropsify/state/app_state.dart';
import 'package:cropsify/theme.dart';

/// A worker adds the account their wages go to: the form, then the code the
/// server texts to their own phone. With no SMS service (as in development)
/// the server hands back a test code, and the screen shows it as one.

const _jazz = PayoutAccount(
  id: 'pa1', method: 'jazzcash', methodLabel: 'JazzCash', accountTitle: 'Maaz Ahmed',
  last4: '4567', masked: '•••• 4567',
);

class _Wages extends WageRepository {
  PayoutAccount? account;
  _Wages({this.account});
  @override
  Future<MyWagePayments> mine() async => MyWagePayments(account: account);
}

class _Payouts extends PayoutRepository {
  final _Wages wages;
  final started = <Map<String, String>>[];
  final verified = <String>[];
  _Payouts(this.wages);

  @override
  Future<PendingPayoutCode> startWorkerAccount({
    required String method,
    required String accountTitle,
    required String accountNumber,
  }) async {
    started.add({'method': method, 'title': accountTitle, 'number': accountNumber});
    return PendingPayoutCode(
      id: '11111111-1111-4111-8111-111111111111',
      methodLabel: method == 'bank' ? 'Bank account' : 'JazzCash',
      masked: '•••• ${accountNumber.substring(accountNumber.length - 4)}',
      sentTo: '•••• 9876',
      sandboxCode: '123456',
    );
  }

  @override
  Future<PayoutAccount?> verifyAccount({required String requestId, required String code}) async {
    verified.add(code);
    if (code != '123456') {
      throw const AppException('Validation failed', statusCode: 422, fieldErrors: [
        {'field': 'code', 'message': 'That code is not right — check the SMS and try again'},
      ]);
    }
    wages.account = _jazz;
    return _jazz;
  }
}

Future<void> _pump(WidgetTester tester, AppState app, Widget home, {String lang = 'en'}) async {
  tester.view.physicalSize = const Size(390, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ChangeNotifierProvider.value(
      value: app,
      child: MaterialApp(
        theme: buildAppTheme(),
        locale: Locale(lang),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the wallet card offers to add an account, then shows the saved one', (tester) async {
    final wages = _Wages();
    final payouts = _Payouts(wages);
    final app = AppState(wages: wages, payouts: payouts);
    await _pump(tester, app, const Scaffold(body: WorkerPayoutCard()));

    expect(find.text('Receive your wages'), findsOneWidget);
    expect(find.text('Add account'), findsOneWidget);

    await tester.tap(find.byType(WorkerPayoutCard));
    await tester.pumpAndSettle();
    expect(find.text('Where should your wages go?'), findsOneWidget);

    // Step 1: the form, checked before anything is sent.
    await tester.tap(find.text('Send code to my phone'));
    await tester.pumpAndSettle();
    expect(find.text('Enter the name on the account'), findsOneWidget);
    expect(payouts.started, isEmpty);

    await tester.enterText(find.byType(TextField).at(0), 'Maaz Ahmed');
    await tester.enterText(find.byType(TextField).at(1), '0300 1234567');
    await tester.tap(find.text('Send code to my phone'));
    await tester.pumpAndSettle();
    expect(payouts.started.single, {'method': 'jazzcash', 'title': 'Maaz Ahmed', 'number': '03001234567'});

    // Step 2: the code. No SMS service, so the test code is on screen.
    expect(find.text('Enter the 6-digit code sent to your phone •••• 9876'), findsOneWidget);
    expect(find.text('Test code (no SMS service yet): 123456'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '000000');
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(find.text('That code is not right — check the SMS and try again'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '123456');
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(payouts.verified, ['000000', '123456']);

    // Back on the wallet, the card shows where wages now go.
    expect(find.text('JazzCash •••• 4567'), findsOneWidget);
    expect(find.text('Change'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4)); // let the toast go
  });

  testWidgets('a bank account asks for the IBAN', (tester) async {
    final wages = _Wages();
    final app = AppState(wages: wages, payouts: _Payouts(wages));
    await _pump(tester, app, const WorkerPayoutAccountScreen());
    await tester.tap(find.text('Bank account'));
    await tester.pumpAndSettle();
    expect(find.text('IBAN'), findsOneWidget);
  });

  testWidgets('the whole flow reads in Urdu', (tester) async {
    final wages = _Wages(account: _jazz);
    final app = AppState(wages: wages, payouts: _Payouts(wages));
    await _pump(tester, app, const WorkerPayoutAccountScreen(), lang: 'ur');
    expect(find.text('اجرت کا اکاؤنٹ'), findsOneWidget);
    expect(find.text('موجودہ اکاؤنٹ'), findsOneWidget);
    expect(find.text('میرے فون پر کوڈ بھیجیں'), findsOneWidget);
  });
}
