import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:apexduanju/player/windows_video_readiness.dart';

void main() {
  test('initial 1x1 native texture is not a decoded video frame', () async {
    final rect = _TrackedNotifier<Rect?>(const Rect.fromLTWH(0, 0, 1, 1));
    final id = _TrackedNotifier<int?>(3);
    bool finished = false;
    final pending = waitForVideoTexture(rect, id).then((value) {
      finished = true;
      return value;
    });
    await Future<void>.delayed(Duration.zero);
    expect(finished, isFalse);
    rect.value = const Rect.fromLTWH(0, 0, 1280, 720);
    expect(await pending, isTrue);
    expect(rect.observed, isFalse);
    rect.dispose();
    id.dispose();
  });

  test(
    'cancelled readiness detaches listeners without waiting for output',
    () async {
      final rect = _TrackedNotifier<Rect?>(null);
      final id = _TrackedNotifier<int?>(null);
      final cancel = Completer<void>();
      final pending = waitForVideoTexture(rect, id, cancelled: cancel.future);
      cancel.complete();
      expect(await pending, isFalse);
      expect(rect.observed, isFalse);
      expect(id.observed, isFalse);
      rect.dispose();
      id.dispose();
    },
  );
}

class _TrackedNotifier<T> extends ValueNotifier<T> {
  _TrackedNotifier(super.value);
  bool get observed => hasListeners;
}
