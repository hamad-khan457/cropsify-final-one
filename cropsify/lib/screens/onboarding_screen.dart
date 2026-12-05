import 'package:flutter/material.dart';
import '../manager_theme.dart';
import '../widgets/manager_ui.dart';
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
      backgroundColor: MColors.page,
      body: Container(
        // A soft wash of green from the top, fading into the mint page.
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFDCEEDF), MColors.page],
            stops: [0, .55],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 12, 0),
                child: Row(
                  children: [
                    const CropsifyMark.compact(size: 32),
                    const SizedBox(width: 8),
                    Text('Cropsify', style: MText.body(color: MColors.forest, weight: FontWeight.w700).copyWith(fontSize: 18)),
                    const Spacer(),
                    TextButton(
                      onPressed: _goLogin,
                      child: Text('Skip', style: MText.secondary(color: MColors.forest, weight: FontWeight.w700)),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(builder: (context, constraints) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 24),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: constraints.maxHeight),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // The picture in a soft white circle.
                          Center(
                            child: Container(
                              width: 236,
                              height: 236,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: MColors.card,
                                boxShadow: const [
                                  BoxShadow(color: Color(0x261E6B3F), blurRadius: 30, offset: Offset(0, 12)),
                                ],
                                border: Border.all(color: MColors.leafWash, width: 8),
                              ),
                              child: const OnboardingMark(),
                            ),
                          ),
                          const SizedBox(height: 34),
                          Row(
                            children: [
                              MPill(s.index, tone: const MTone(MColors.forest, Colors.white)),
                              const SizedBox(width: 8),
                              Text('of 03', style: MText.secondary()),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(s.title, style: MText.screenTitle().copyWith(fontSize: 26, height: 1.2)),
                          const SizedBox(height: 10),
                          Text(s.body, style: MText.body(color: MColors.body).copyWith(fontSize: 15, height: 1.55)),
                        ],
                      ),
                    ),
                  );
                }),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(_slides.length, (i) {
                        final on = i == index;
                        return Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 300),
                            height: 8,
                            width: on ? 28 : 8,
                            decoration: BoxDecoration(
                              color: on ? MColors.forest : const Color(0xFFB9D6C1),
                              borderRadius: MShape.r(4),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 22),
                    MPrimaryButton(
                      label: index < _slides.length - 1 ? 'Continue' : 'Enter Cropsify',
                      icon: index < _slides.length - 1 ? Icons.arrow_forward_rounded : Icons.login_rounded,
                      onTap: _next,
                    ),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: TextButton(
                        onPressed: _goLogin,
                        child: Text('I already have an account',
                            style: MText.secondary(color: MColors.forest, weight: FontWeight.w600)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
