import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/providers/bookmark_provider.dart';

import 'helpers/fakes.dart';

/// 书签 Provider：状态切换、增删改后的刷新、云同步触发。
void main() {
  late TestStack stack;
  late String bookA;
  late String bookB;

  setUp(() async {
    stack = await TestStack.create(prefix: 'bookmark_provider_');
    bookA = await stack.seedBook(uuid: 'b1', title: '书A');
    bookB = await stack.seedBook(uuid: 'b2', title: '书B');
    await stack.seedRound(
      bookA,
      roundIndex: 1,
      uuid: 'g1',
      aiNarrative: '第一轮正文',
    );
    await stack.seedRound(
      bookA,
      roundIndex: 2,
      uuid: 'g2',
      aiNarrative: '第二轮正文',
    );
  });

  tearDown(() async {
    await stack.dispose();
  });

  test('加载 / 换书：旧书的状态必须清干净', () async {
    await stack.seedBookmark(bookA, generationUuid: 'g1', description: 'a');
    final provider = BookmarkProvider(repository: stack.repos.bookmark);

    await provider.load(bookA);
    expect(provider.bookUuid, bookA);
    expect(provider.isBookmarked('g1'), isTrue);
    expect(provider.isBookmarked('g2'), isFalse);
    expect(provider.bookmarkOf('g1')!.description, 'a');

    await provider.load(bookB);
    expect(provider.bookUuid, bookB);
    expect(provider.bookmarks, isEmpty);
    expect(provider.isBookmarked('g1'), isFalse);
  });

  test('保存 / 删除：状态同步刷新，并各触发一次云同步', () async {
    final cloud = FakeCloudSyncProvider();
    final provider = BookmarkProvider(
      repository: stack.repos.bookmark,
      cloudSyncProvider: cloud,
    );
    await provider.load(bookA);

    final first = await provider.save(
      bookUuid: bookA,
      generationUuid: 'g1',
      description: '第一段',
    );
    expect(first.ok, isTrue);
    expect(first.inserted, isTrue);
    expect(provider.isBookmarked('g1'), isTrue);
    expect(provider.bookmarkOf('g1')!.description, '第一段');
    expect(cloud.triggers, 1);

    final second = await provider.save(
      bookUuid: bookA,
      generationUuid: 'g1',
      description: '改过',
    );
    expect(second.inserted, isFalse);
    expect(provider.bookmarkOf('g1')!.description, '改过');
    expect(cloud.triggers, 2);

    final removed = await provider.remove(
      bookUuid: bookA,
      generationUuid: 'g1',
    );
    expect(removed, isTrue);
    expect(provider.isBookmarked('g1'), isFalse);
    expect(cloud.triggers, 3);
  });

  test('页面打开过详细列表：写完后详细列表一起刷新且保持轮次顺序', () async {
    final provider = BookmarkProvider(repository: stack.repos.bookmark);
    await provider.loadEntries(bookA);
    expect(provider.entries, isEmpty);

    await provider.save(
      bookUuid: bookA,
      generationUuid: 'g2',
      description: '第二轮',
    );
    await provider.save(
      bookUuid: bookA,
      generationUuid: 'g1',
      description: '第一轮',
    );

    expect(provider.entries.map((e) => e.uuid), ['g1', 'g2']);
    expect(provider.entries[0].roundIndex, 1);
    expect(provider.entries[1].roundIndex, 2);
  });

  test('保存失败：返回错误且不改内存状态', () async {
    final provider = BookmarkProvider(repository: stack.repos.bookmark);
    await provider.load(bookA);

    final result = await provider.save(
      bookUuid: bookA,
      generationUuid: '',
      description: 'x',
    );
    expect(result.ok, isFalse);
    expect(result.error, isNotNull);
    expect(provider.bookmarks, isEmpty);
    expect(provider.error, isNotNull);
  });

  test('reloadCurrent：重新读当前书的书签', () async {
    final provider = BookmarkProvider(repository: stack.repos.bookmark);
    await provider.load(bookA);
    expect(provider.bookmarks, isEmpty);

    // 模拟云同步在外部写入了一条书签。
    await stack.seedBookmark(bookA, generationUuid: 'g1');
    await provider.reloadCurrent();
    expect(provider.isBookmarked('g1'), isTrue);
  });
}
