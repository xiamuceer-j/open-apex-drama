import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

bool get isWindowsDesktop => defaultTargetPlatform == TargetPlatform.windows;

/// Marker for pages inside the desktop navigator; local MediaQuery describes
/// the content area, rather than the whole window including navigation.
class DesktopScope extends InheritedWidget {
  const DesktopScope({
    super.key,
    required this.openPrimary,
    this.playbackChanged,
    required super.child,
  });
  final ValueChanged<int> openPrimary;
  final void Function(bool open, bool sleepTimer)? playbackChanged;
  static DesktopScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DesktopScope>();
  @override
  bool updateShouldNotify(DesktopScope oldWidget) => false;
}
