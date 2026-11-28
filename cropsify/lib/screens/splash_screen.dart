import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../theme.dart';
import '../widgets/marks.dart';
import 'app_shell.dart';
import 'onboarding_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2100))..forward();
    _boot();
  }

  /// Restores a stored session while the logo animation plays, so a returning
  /// user goes straight to their shell instead of flashing the login screen.
  /// The animation still runs its full length -- whichever finishes last wins.
  Future<void> _boot() async {
    final app = context.read<AppState>();
    final results = await Future.wait([
      app.restoreSession().then((_) => null),
      Future<void>.delayed(const Duration(milliseconds: 2400)).then((_) => null),
    ]).then((_) => app.isAuthenticated);

    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => results ? const AppShell() : const OnboardingScreen(),
      ),
    );
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.forest,
      // expand: without it the Stack shrinks to its widest child (the tagline) and
      // the Scaffold pins that narrow box to the left edge of the screen.
      body: Stack(
        fit: StackFit.expand,
        alignment: Alignment.center,
        children: [
          const RulePattern(),
          FadeTransition(
            opacity: CurvedAnimation(parent: _c, curve: const Interval(0, .48)),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const CropsifyMark.splash(),
                const SizedBox(height: 26),
                Text('Cropsify', style: AppText.serif(size: 40, color: AppColors.cream, letterSpacing: 2.4)),
                const SizedBox(height: 16),
                Container(width: 34, height: 1, color: AppColors.brass),
                const SizedBox(height: 14),
                Text(
                  'INTELLIGENT FARM MANAGEMENT SYSTEM',
                  textAlign: TextAlign.center,
                  style: AppText.kicker(color: AppColors.brass, size: 9.5, letterSpacing: .26),
                ),
              ],
            ),
          ),
          Positioned(
            bottom: 64,
            child: SizedBox(
              width: 120,
              height: 1,
              child: Container(
                color: const Color(0xFFE9E1CD).withOpacity(.2),
                alignment: Alignment.centerLeft,
                child: AnimatedBuilder(
                  animation: _c,
                  builder: (context, _) => FractionallySizedBox(
                    widthFactor: Curves.easeInOut.transform(_c.value),
                    child: Container(height: 1, color: AppColors.brass),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
