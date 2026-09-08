import 'package:flutter/material.dart';
import '../theme.dart';
import '../widgets/marks.dart';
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
    Future.delayed(const Duration(milliseconds: 2400), () {
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const OnboardingScreen()),
      );
    });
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
      body: Stack(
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
