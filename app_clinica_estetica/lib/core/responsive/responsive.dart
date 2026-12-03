import 'package:flutter/widgets.dart';

import 'breakpoints.dart';

export 'breakpoints.dart';

extension ResponsiveContext on BuildContext {
  Size get screenSize => MediaQuery.sizeOf(this);
  double get screenW => screenSize.width;
  double get screenH => screenSize.height;

  Breakpoint get bp => breakpointOf(screenW);

  bool get isMobileSmall => bp == Breakpoint.mobileSmall;
  bool get isMobile =>
      bp == Breakpoint.mobileSmall || bp == Breakpoint.mobile;
  bool get isTablet => bp == Breakpoint.tablet;
  bool get isDesktop => bp == Breakpoint.desktop;

  T responsive<T>({
    required T mobile,
    T? mobileSmall,
    T? tablet,
    T? desktop,
  }) {
    switch (bp) {
      case Breakpoint.mobileSmall:
        return mobileSmall ?? mobile;
      case Breakpoint.mobile:
        return mobile;
      case Breakpoint.tablet:
        return tablet ?? mobile;
      case Breakpoint.desktop:
        return desktop ?? tablet ?? mobile;
    }
  }
}
