import 'package:apexduanju/providers/data_providers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('同一榜单使用相同 provider 缓存键', () {
    final first = (contentId: 'content', boardId: 'board');
    final second = (contentId: first.contentId, boardId: first.boardId);
    expect(rankPageProvider(first), rankPageProvider(second));
  });
}
