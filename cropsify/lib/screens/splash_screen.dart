import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../state/app_state.dart';
import '../manager_theme.dart';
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
      backgroundColor: MColors.page,
      // Dark status-bar icons, so they show on the light background.
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark,
        child: Container(
        // Light, like the intro slides: a soft green wash fading into mint.
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFD3EADA), Color(0xFFE6F2E8), MColors.page],
            stops: [0, .45, 1],
          ),
        ),
        // expand: without it the Stack shrinks to its widest child (the tagline)
        // and the Scaffold pins that narrow box to the left edge of the screen.
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Two faint green rings in the corners.
            const Positioned(top: -80, right: -70, child: _Ring(size: 240)),
            const Positioned(bottom: -100, left: -80, child: _Ring(size: 280)),
            // The logo group sits in the upper part of the screen.
            Align(
              alignment: const Alignment(0, -0.38),
              child: FadeTransition(
                opacity: CurvedAnimation(parent: _c, curve: const Interval(0, .48)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // The logo in a white circle with a light green rim, as the
                    // intro slides frame their picture.
                    Container(
                      width: 148,
                      height: 148,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: MColors.card,
                        border: Border.all(color: MColors.leafWash, width: 8),
                        boxShadow: const [
                          BoxShadow(color: Color(0x2E1E6B3F), blurRadius: 32, offset: Offset(0, 14)),
                        ],
                      ),
                      child: const CropsifyMark(
                        size: 92,
                        stem: MColors.forest,
                        ring: MColors.barGood,
                        accent: MColors.barGood,
                        ringWidth: 1.6,
                      ),
                    ),
                    const SizedBox(height: 26),
                    Text('Cropsify',
                        style: MText.figure(size: 38, color: MColors.forest).copyWith(letterSpacing: 1.2)),
                    const SizedBox(height: 10),
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(color: MColors.barGood, borderRadius: MShape.r(2)),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Intelligent farm management',
                      textAlign: TextAlign.center,
                      style: MText.body(color: MColors.body, weight: FontWeight.w500).copyWith(fontSize: 15),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 64 + MediaQuery.paddingOf(context).bottom,
              child: Center(
                child: SizedBox(
                  width: 140,
                  height: 5,
                  child: ClipRRect(
                    borderRadius: MShape.r(3),
                    child: Container(
                      color: const Color(0xFFCFE3D5),
                      alignment: Alignment.centerLeft,
                      child: AnimatedBuilder(
                        animation: _c,
                        builder: (context, _) => FractionallySizedBox(
                          widthFactor: Curves.easeInOut.transform(_c.value),
                          child: Container(height: 5, color: MColors.forest),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

/// A faint green ring for the splash background.
class _Ring extends StatelessWidget {
  final double size;
  const _Ring({required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: const Color(0x1A2E8B57), width: 30),
      ),
    );
  }
}
