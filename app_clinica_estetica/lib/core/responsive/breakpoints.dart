enum Breakpoint { mobileSmall, mobile, tablet, desktop }

class Breakpoints {
  static const double mobileSmall = 360;
  static const double mobile = 600;
  static const double tablet = 1024;
}

Breakpoint breakpointOf(double width) {
  if (width < Breakpoints.mobileSmall) return Breakpoint.mobileSmall;
  if (width < Breakpoints.mobile) return Breakpoint.mobile;
  if (width < Breakpoints.tablet) return Breakpoint.tablet;
  return Breakpoint.desktop;
}
