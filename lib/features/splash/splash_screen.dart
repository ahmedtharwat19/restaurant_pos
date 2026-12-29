// lib/features/splash/splash_screen.dart
import 'package:easy_localization/easy_localization.dart'
    show StringTranslateExtension;
import 'package:material_ui/material_ui.dart';

/// Curtain + layered-logo splash:
/// two brand-colored curtains part to reveal the gradient, while the logo
/// (background / cup / wave / steam layers) expands into its hero position,
/// the cup pulses gently, the wave sways, steam rises, and the wordmark
/// rises into place. A soft ambient glow keeps it alive.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  late final AnimationController _intro;
  late final AnimationController _loop;

  late final Animation<double> _curtain;
  late final Animation<double> _hero;
  late final Animation<double> _wordmark;
  late final Animation<double> _glow;

  @override
  void initState() {
    super.initState();
    _intro = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1900),
    );
    _loop = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    )..repeat(reverse: true);

    _curtain = CurvedAnimation(
      parent: _intro,
      curve: const Interval(0.0, 0.48, curve: Curves.easeInOutCubic),
    );
    _hero = CurvedAnimation(
      parent: _intro,
      curve: const Interval(0.20, 0.82, curve: Curves.easeOutCubic),
    );
    _wordmark = CurvedAnimation(
      parent: _intro,
      curve: const Interval(0.52, 1.0, curve: Curves.easeOutCubic),
    );
    _glow = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.28, end: 0.55), weight: 1),
      TweenSequenceItem(tween: Tween(begin: 0.55, end: 0.38), weight: 1),
    ]).animate(
      CurvedAnimation(
        parent: _intro,
        curve: const Interval(0.55, 1.0, curve: Curves.easeInOut),
      ),
    );

    _intro.forward();
  }

  @override
  void dispose() {
    _intro.dispose();
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // ignore: avoid_print
    print('[SPLASH] build');
    return Directionality(
      textDirection: Directionality.of(context),
      child: Scaffold(
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Background revealed as the curtains open.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xFF163247),
                    Color(0xFF1F4E5F),
                    Color(0xFF2E8B8B),
                  ],
                ),
              ),
            ),
            SafeArea(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Layered logo hero: expands from a small tile into place.
                    FadeTransition(
                      opacity: _hero,
                      child: AnimatedBuilder(
                        animation: Listenable.merge([_hero, _glow, _loop]),
                        builder: (context, child) {
                          final s = 0.62 + (_hero.value * 0.38);
                          final lift = (1 - _hero.value) * 36;
                          final glow = 0.28 + (_glow.value * 0.22);
                          final t = Curves.easeInOut.transform(_loop.value);
                          return Transform.translate(
                            offset: Offset(0, lift),
                            child: Transform.scale(
                              scale: s,
                              child: Container(
                                width: 140,
                                height: 140,
                                clipBehavior: Clip.antiAlias,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(36),
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0xFF2E8B8B)
                                          .withValues(alpha: glow),
                                      blurRadius: 34 + (_glow.value * 16),
                                      spreadRadius: 2 + (_glow.value * 4),
                                      offset: const Offset(0, 10),
                                    ),
                                  ],
                                ),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    // 1) Teal background (static)
                                    Image.asset(
                                      'assets/logo/logo_layer_bg.png',
                                    ),
                                    // 2) Cup + PS letters (gentle pulse)
                                    Transform.scale(
                                      scale: 1 + (t * 0.02),
                                      child: Image.asset(
                                        'assets/logo/logo_layer_cup.png',
                                      ),
                                    ),
                                    // 3) Wave (sways side to side)
                                    Transform.translate(
                                      offset: Offset((t - 0.5) * 6, 0),
                                      child: Image.asset(
                                        'assets/logo/logo_layer_wave.png',
                                      ),
                                    ),
                                    // 4) Steam (rises and fades)
                                    Transform.translate(
                                      offset: Offset(0, -t * 8),
                                      child: Opacity(
                                        opacity: 0.55 + (t * 0.45),
                                        child: Image.asset(
                                          'assets/logo/logo_layer_steam.png',
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 28),
                    // Wordmark rises smoothly after the hero lands.
                    FadeTransition(
                      opacity: _wordmark,
                      child: AnimatedBuilder(
                        animation: _wordmark,
                        builder: (context, child) => Transform.translate(
                          offset: Offset(0, (1 - _wordmark.value) * 18),
                          child: child,
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'PureSip',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 40,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 2.5,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'brand.product'.tr(),
                              style: const TextStyle(
                                color: Color(0xFFD7ECEC),
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 1.5,
                              ),
                            ),
                            const SizedBox(height: 28),
                            Text(
                              'brand.tagline'.tr(),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // Curtain panels part vertically to reveal the hero.
            AnimatedBuilder(
              animation: _curtain,
              builder: (context, _) {
                final shift = _curtain.value;
                return IgnorePointer(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Align(
                        alignment: Alignment.topCenter,
                        child: FractionalTranslation(
                          translation: Offset(0, -shift),
                          child: const SizedBox.expand(
                            child: ColoredBox(color: Color(0xFF0F2638)),
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: FractionalTranslation(
                          translation: Offset(0, shift),
                          child: const SizedBox.expand(
                            child: ColoredBox(color: Color(0xFF0F2638)),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
