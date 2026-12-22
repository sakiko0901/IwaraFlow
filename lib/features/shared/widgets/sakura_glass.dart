import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

class SakuraAmbientBackground extends StatelessWidget {
  const SakuraAmbientBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (context.findAncestorWidgetOfExactType<SakuraAmbientBackground>() !=
        null) {
      return child;
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: dark ? const Color(0xFF130F17) : const Color(0xFFFFF7FA),
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: dark
                ? const [
                    Color(0x302D1936),
                    Color(0x00130F17),
                    Color(0x253D1C37),
                  ]
                : const [
                    Color(0x8AFFFFFF),
                    Color(0xEBFFFFFF),
                    Color(0x46FAECFF),
                  ],
            stops: const [0, 0.52, 1],
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment.topRight,
              radius: 1.2,
              colors: [
                dark ? const Color(0x485A2042) : const Color(0x7EFFD6E6),
                dark ? const Color(0x005A2042) : const Color(0x00FFD6E6),
              ],
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment.bottomLeft,
                radius: 1.35,
                colors: dark
                    ? const [Color(0x4D2C1938), Color(0x002C1938)]
                    : const [
                        Color(0x8AF3E8FF),
                        Color(0x54FFE8F2),
                        Color(0x00FFE8F2),
                      ],
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class SakuraSheetHandle extends StatelessWidget {
  const SakuraSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 10),
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: Theme.of(
            context,
          ).colorScheme.onSurfaceVariant.withValues(alpha: 0.32),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// 仅用于弹层、抽屉等独立浮层；固定顶栏/底栏请优先使用 [SakuraGradientBlurBar]。
class SakuraGlassSurface extends StatelessWidget {
  const SakuraGlassSurface({
    super.key,
    required this.child,
    this.blur = 16,
    this.seamless = false,
    this.borderRadius = BorderRadius.zero,
  });

  final Widget child;
  final double blur;
  final bool seamless;
  final BorderRadius borderRadius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final solid = MediaQuery.highContrastOf(context);
    final rim = dark ? const Color(0x2EFFB3CE) : const Color(0xCCFFFFFF);
    final material = Material(
      color: solid
          ? theme.colorScheme.surface
          : seamless
          ? (dark ? const Color(0xA319121F) : const Color(0xA0FFFBFD))
          : dark
          ? const Color(0xB0221829)
          : const Color(0xB8FFF8FB),
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          border: seamless ? null : Border.all(color: rim),
        ),
        child: child,
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: seamless
            ? null
            : const [
                BoxShadow(
                  blurStyle: BlurStyle.outer,
                  color: Color(0x16BF517A),
                  blurRadius: 18,
                  offset: Offset(0, 5),
                ),
                BoxShadow(
                  blurStyle: BlurStyle.outer,
                  color: Color(0x40FB7299),
                  blurRadius: 1,
                  offset: Offset(0, 1),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: solid
            ? material
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                child: material,
              ),
      ),
    );
  }
}

/// 顶部/底部渐变模糊条：模糊度与雾面樱粉透明度从边缘向内容区平滑衰减，避免硬切块状感。
class SakuraGradientBlurBar extends StatelessWidget {
  const SakuraGradientBlurBar.top({
    super.key,
    required this.child,
    this.maxBlur = 18,
    this.fadeTail = 22,
  }) : isTop = true;

  const SakuraGradientBlurBar.bottom({
    super.key,
    required this.child,
    this.maxBlur = 18,
    this.fadeTail = 20,
  }) : isTop = false;

  final Widget child;
  final bool isTop;
  final double maxBlur;
  final double fadeTail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final begin = isTop ? Alignment.topCenter : Alignment.bottomCenter;
    final end = isTop ? Alignment.bottomCenter : Alignment.topCenter;

    final mistColors = highContrast
        ? <Color>[
            theme.colorScheme.surface,
            theme.colorScheme.surface,
            theme.colorScheme.surface.withValues(alpha: 0.72),
            theme.colorScheme.surface.withValues(alpha: 0.0),
          ]
        : dark
        ? const <Color>[
            Color(0xE016101B),
            Color(0xB816101B),
            Color(0x5C16101B),
            Color(0x0016101B),
          ]
        : const <Color>[
            Color(0xE3FFF7FA),
            Color(0xBCFFF7FA),
            Color(0x5EFFF7FA),
            Color(0x00FFF7FA),
          ];

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned(
          top: isTop ? 0 : -fadeTail,
          bottom: isTop ? -fadeTail : 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  if (!highContrast) ...<Widget>[
                    _FeatheredBlurLayer(
                      sigma: maxBlur,
                      begin: begin,
                      end: end,
                      stops: const <double>[0.0, 0.34, 0.64],
                      alphas: const <double>[1.0, 0.92, 0.0],
                    ),
                    _FeatheredBlurLayer(
                      sigma: maxBlur * 0.48,
                      begin: begin,
                      end: end,
                      stops: const <double>[0.0, 0.54, 0.84],
                      alphas: const <double>[1.0, 0.85, 0.0],
                    ),
                    _FeatheredBlurLayer(
                      sigma: maxBlur * 0.16,
                      begin: begin,
                      end: end,
                      stops: const <double>[0.0, 0.72, 1.0],
                      alphas: const <double>[1.0, 0.65, 0.0],
                    ),
                  ],
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: begin,
                        end: end,
                        stops: const <double>[0.0, 0.48, 0.78, 1.0],
                        colors: mistColors,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _FeatheredBlurLayer extends StatelessWidget {
  const _FeatheredBlurLayer({
    required this.sigma,
    required this.begin,
    required this.end,
    required this.stops,
    required this.alphas,
  });

  final double sigma;
  final Alignment begin;
  final Alignment end;
  final List<double> stops;
  final List<double> alphas;

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => LinearGradient(
        begin: begin,
        end: end,
        stops: stops,
        colors: alphas
            .map((a) => Colors.white.withValues(alpha: a))
            .toList(growable: false),
      ).createShader(bounds),
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: const ColoredBox(color: Colors.transparent),
        ),
      ),
    );
  }
}

class SakuraGlassCard extends StatelessWidget {
  const SakuraGlassCard({
    super.key,
    required this.child,
    this.borderRadius = 12,
  });
  final Widget child;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(borderRadius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: const [
          BoxShadow(
            blurStyle: BlurStyle.outer,
            color: Color(0x0DAD5578),
            blurRadius: 9,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        clipBehavior: Clip.antiAlias,
        color: MediaQuery.highContrastOf(context)
            ? theme.colorScheme.surface
            : dark
            ? const Color(0x9D281D31)
            : const Color(0xA6FFFFFF),
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: dark ? const Color(0x1BFFB3CE) : const Color(0xBFFFFFFF),
          ),
        ),
        child: child,
      ),
    );
  }
}

/// 把滚动内容延伸到顶栏和底栏下方，首尾留白与实际栏高一致。
class SakuraPage extends StatelessWidget {
  const SakuraPage({
    super.key,
    required this.header,
    required this.body,
    this.panel,
    this.suggestions,
  });

  final List<({double height, Widget child})> header;
  final Widget Function(EdgeInsets insets) body;
  final Widget? panel;
  final Widget? suggestions;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    final top = header.fold(safe.top, (total, row) => total + row.height);
    final insets = EdgeInsets.only(top: top, bottom: safe.bottom);
    final hasAncestorScaffold = Scaffold.maybeOf(context) != null;
    final content = Stack(
      fit: StackFit.expand,
      children: [
        body(insets),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SakuraGradientBlurBar.top(
            fadeTail: 22,
            child: SafeArea(
              bottom: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final row in header)
                    SizedBox(height: row.height, child: row.child),
                ],
              ),
            ),
          ),
        ),
        IgnorePointer(
          ignoring: panel == null,
          child: Padding(
            padding: insets,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, -0.04),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              ),
              child:
                  panel ??
                  const SizedBox.shrink(
                    key: ValueKey<String>('sakura_panel_empty'),
                  ),
            ),
          ),
        ),
        if (suggestions != null)
          Positioned(
            top: safe.top + header.first.height,
            left: 0,
            right: 0,
            child: suggestions!,
          ),
      ],
    );
    return SakuraAmbientBackground(
      child: hasAncestorScaffold
          ? Material(color: Colors.transparent, child: content)
          : Scaffold(backgroundColor: Colors.transparent, body: content),
    );
  }
}
