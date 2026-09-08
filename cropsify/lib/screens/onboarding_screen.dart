import 'package:flutter/material.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/marks.dart';
import 'login_screen.dart';

class _Slide {
  final String index;
  final String title;
  final String body;
  const _Slide(this.index, this.title, this.body);
}

const _slides = [
  _Slide('01', 'Your estate, observed from anywhere',
      'Satellite crop-health imagery for every parcel, refreshed as the season moves — reviewed from wherever you are.'),
  _Slide('02', 'Delegate without losing the thread',
      'Assign work to managers, examine geo-stamped photo proof, and settle expenses with a single decision.'),
  _Slide('03', 'Counsel, not guesswork',
      'Crop plans, weather advisories and profit projections drawn from your own land and this season\'s prices.'),
];

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key});
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  int index = 0;

  void _goLogin() {
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const LoginScreen()));
  }

  void _next() {
    if (index < _slides.length - 1) {
      setState(() => index++);
    } else {
      _goLogin();
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _slides[index];
    return Scaffold(
      backgroundColor: AppColors.paper,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(34, 12, 22, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Cropsify', style: AppText.serif(size: 19, letterSpacing: .95)),
                  TextButton(
                    onPressed: _goLogin,
                    child: Text('Skip', style: AppText.kicker(color: AppColors.muted, size: 9.5)),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(builder: (context, constraints) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 34),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: constraints.maxHeight),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(s.index, style: AppText.serif(size: 15, color: AppColors.brass)),
                            const SizedBox(width: 14),
                            const Expanded(child: ThinDivider(color: AppColors.line2)),
                            const SizedBox(width: 14),
                            Text('03', style: AppText.kicker(color: AppColors.faint, size: 9.5)),
                          ],
                        ),
                        const SizedBox(height: 26),
                        const SizedBox(
                          height: 196,
                          width: double.infinity,
                          child: Center(child: OnboardingMark()),
                        ),
                        const SizedBox(height: 30),
                        Text(s.title, style: AppText.serif(size: 34, height: 1.12, letterSpacing: -.34)),
                        const SizedBox(height: 14),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 300),
                          child: Text(
                            s.body,
                            style: AppText.sans(size: 14, color: AppColors.body, height: 1.62, weight: FontWeight.w400),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(34, 0, 34, 46),
              child: Column(
                children: [
                  Row(
                    children: List.generate(_slides.length, (i) {
                      final on = i == index;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 400),
                          height: 2,
                          width: on ? 30 : 12,
                          color: on ? AppColors.brass : AppColors.stone,
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 26),
                  PrimaryButton(label: index < _slides.length - 1 ? 'Continue' : 'Enter Cropsify', onTap: _next),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: TextButton(
                      onPressed: _goLogin,
                      child: Text('I already have an account', style: AppText.sans(size: 12.5, color: AppColors.muted, weight: FontWeight.w500)),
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
}
