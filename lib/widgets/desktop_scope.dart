import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

bool get isWindowsDesktop => defaultTargetPlatform == TargetPlatform.windows;

enum DesktopSettingsSection { appearance, playback, webDav, profile, about }

/// One search field belongs to the desktop shell; the result route consumes it.
class DesktopSearchSession extends ChangeNotifier {
  final controller = TextEditingController();
  final focusNode = FocusNode();
  String committedQuery = '';

  void submit(String query) {
    committedQuery = query.trim();
    if (controller.text != committedQuery) controller.text = committedQuery;
    notifyListeners();
  }

  @override
  void dispose() {
    controller.dispose();
    focusNode.dispose();
    super.dispose();
  }
}

/// Marker for pages inside the desktop navigator; local MediaQuery describes
/// the content area, rather than the whole window including navigation.
class DesktopScope extends InheritedWidget {
  const DesktopScope({
    super.key,
    required this.openPrimary,
    this.openContinueWatching,
    this.playbackChanged,
    this.openSettings,
    this.settingsSection,
    this.toggleNavigation,
    this.openSearch,
    required super.child,
  });
  final ValueChanged<int> openPrimary;
  final VoidCallback? openContinueWatching;
  final void Function(bool open, bool sleepTimer)? playbackChanged;
  final ValueChanged<DesktopSettingsSection>? openSettings;
  final ValueNotifier<DesktopSettingsSection>? settingsSection;
  final VoidCallback? toggleNavigation;
  final VoidCallback? openSearch;
  static DesktopScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DesktopScope>();
  @override
  bool updateShouldNotify(DesktopScope oldWidget) => false;
}
