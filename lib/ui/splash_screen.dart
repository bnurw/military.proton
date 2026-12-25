/// Animated splash (Nur): wolf logo entry like a first-logo
/// moment, pastel rings, brief. Reduced motion: still logo.
library;

import 'package:flutter/material.dart';

import '../foundation/custom_icons.dart';
import '../foundation/dot_widgets.dart';
import '../foundation/tokens.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else if (!_controller.isAnimating && _controller.value == 0) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool reduced = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Semantics(
        label: 'Military Proton. Block the scroll. Keep the app.',
        child: AnimatedBuilder(
          animation: _controller,
          builder: (BuildContext context, Widget? child) {
            final double t = reduced ? 1 : _controller.value;
            final double ease = Curves.easeOutCubic.transform(t);
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  SizedBox(
                    width: 220,
                    height: 220,
                    child: Stack(
                      alignment: Alignment.center,
                      children: <Widget>[
                        DotLogoMark(progress: t, size: 220),
                        Transform.scale(
                          scale: 0.7 + 0.3 * ease,
                          child: Opacity(
                            opacity: ((t - 0.55) / 0.45).clamp(0, 1),
                            child: ClipOval(
                              child: Image.asset(
                                'assets/app_logo.png',
                                width: 84,
                                height: 84,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stack) =>
                                    Container(
                                      width: 84,
                                      height: 84,
                                      color: AppColors.pastelLavender,
                                      alignment: Alignment.center,
                                      child: const CustomIcon(
                                        CustomIconName.shieldPlain,
                                        size: 64,
                                      ),
                                    ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Opacity(
                    opacity: ((t - 0.35) / 0.65).clamp(0, 1),
                    child: Transform.translate(
                      offset: Offset(0, 14 * (1 - ease)),
                      child: const Column(
                        children: <Widget>[
                          Text(
                            'Military Proton',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Block the scroll. Keep the app.',
                            style: AppType.bodySecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
