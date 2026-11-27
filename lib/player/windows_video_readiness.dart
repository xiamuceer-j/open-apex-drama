import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// media_kit_video 2.0.1 reports its Windows placeholder (1x1) as a first
/// frame. Wait for a real sized texture instead, with bounded/cancellable wait.
Future<bool> waitForVideoTexture(
  ValueListenable<Rect?> rect,
  ValueListenable<int?> id, {
  Future<void>? cancelled,
}) async {
  final result = Completer<bool>();
  void finish(bool ready) {
    if (!result.isCompleted) result.complete(ready);
  }

  void check() {
    final size = rect.value;
    if (id.value != null && size != null && size.width > 1 && size.height > 1) {
      finish(true);
    }
  }

  rect.addListener(check);
  id.addListener(check);
  final timer = Timer(const Duration(seconds: 15), () => finish(false));
  unawaited(cancelled?.then((_) => finish(false)));
  check();
  try {
    return await result.future;
  } finally {
    timer.cancel();
    rect.removeListener(check);
    id.removeListener(check);
  }
}
