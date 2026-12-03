import 'package:flutter/widgets.dart';

import 'breakpoints.dart';

class ResponsiveLayout extends StatelessWidget {
  final Widget mobile;
  final Widget? tablet;
  final Widget? desktop;

  const ResponsiveLayout({
    super.key,
    required this.mobile,
    this.tablet,
    this.desktop,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final bp = breakpointOf(constraints.maxWidth);
        if (bp == Breakpoint.desktop) return desktop ?? tablet ?? mobile;
        if (bp == Breakpoint.tablet) return tablet ?? mobile;
        return mobile;
      },
    );
  }
}
