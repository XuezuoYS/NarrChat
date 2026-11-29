import 'package:flutter_test/flutter_test.dart';
import 'package:narrchat/models/branch.dart';
import 'package:narrchat/models/bookmark.dart';

import 'helpers/fakes.dart';

/// 书签存储 / 仓储 / 代路径激活：真库（临时目录）验证。
void main() {
  late TestStack stack;
  late String bookUuid;

  setUp(() async {
    stack = await TestStack.create(prefix: 'bookmark_repo_');
    bookUuid = await stack.seedBook(uuid: 'book-1', title: '测试书');
  });

  tearDown(() async {
    await stack.dispose();
  });

  test('新增写创建时间；重复保存只改描述，创建时间保留', () async {
    final firstTime = DateTime.utc(2026, 1, 1, 8);
    final inserted = await stack.repos.bookmark.save(
      bookUuid: bookUuid,
      generationUuid: 'g1',
      description: '  第一段  ',
      createdAt: firstTime,
    );
    expect(inserted, isTrue);

    var rows = await stack.repos.bookmark.list(bookUuid);
    expect(rows.single.uuid, 'g1');
    expect(rows.single.description, '第一段', reason: '首尾空白会去掉');
    expect(rows.single.createdAt, firstTime);

    final updated = await stack.repos.bookmark.save(
      bookUuid: bookUuid,
      generationUuid: 'g1',
      description: '改过的描述',
      createdAt: DateTime.utc(2026, 5, 5),
    );
    expect(updated, isFalse, reason: '同一代只有一条书签');

    rows = await stack.repos.bookmark.list(bookUuid);
    expect(rows.single.description, '改过的描述');
    expect(rows.single.createdAt, firstTime, reason: '编辑描述不改创建时间');
  });

  test('详细列表：按轮次升序、连接分支名、缺行排最后', () async {
    // 分支行（默认分支不记表；这里造一条 IF 线用于验证分支名连接）。
    final db = await stack.repos.bookPool.open(bookUuid);
    await db.branches.upsert(
      Branch(
        branchUuid: 'br1',
        branchName: '如果',
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1),
      ),
    );

    await stack.seedRound(
      bookUuid,
      roundIndex: 1,
      uuid: 'g1',
      aiNarrative: '第一轮正文',
    );
    await stack.seedRound(
      bookUuid,
      roundIndex: 2,
      uuid: 'g2',
      aiNarrative: '第二轮正文',
    );
    await stack.seedRound(
      bookUuid,
      roundIndex: 3,
      uuid: 'g3',
      branchUuid: 'br1',
      aiNarrative: '分支正文',
    );

    // 故意乱序写入，验证列表自己排序。
    await stack.seedBookmark(
      bookUuid,
      generationUuid: 'g2',
      description: '第二轮的书签',
    );
    await stack.seedBookmark(
      bookUuid,
      generationUuid: 'gone',
      description: '行已经不在了',
    );
    await stack.seedBookmark(
      bookUuid,
      generationUuid: 'g1',
      description: '第一轮的书签',
    );
    await stack.seedBookmark(
      bookUuid,
      generationUuid: 'g3',
      description: '分支上的书签',
    );

    final entries = await stack.repos.bookmark.listEntries(bookUuid);
    expect(entries.map((e) => e.uuid), ['g1', 'g2', 'g3', 'gone']);

    expect(entries[0].roundIndex, 1);
    expect(entries[0].roundSerialNum, 1);
    expect(entries[0].branchLabel, Branch.defaultBranchName);
    expect(entries[0].aiNarrative, '第一轮正文');
    expect(entries[0].description, '第一轮的书签');

    expect(entries[2].branchUuid, 'br1');
    expect(entries[2].branchLabel, '如果');
    expect(entries[2].aiNarrative, '分支正文');

    expect(entries[3].exists, isFalse);
    expect(entries[3].roundIndex, isNull);
    expect(entries[3].aiNarrative, isEmpty);
    expect(entries[3].description, '行已经不在了');
  });

  test('删除书签', () async {
    await stack.seedBookmark(bookUuid, generationUuid: 'g1');
    expect(await stack.repos.bookmark.list(bookUuid), hasLength(1));

    await stack.repos.bookmark.delete(bookUuid: bookUuid, generationUuid: 'g1');
    expect(await stack.repos.bookmark.list(bookUuid), isEmpty);
  });

  test('增、改、删都刷新 book_meta.updated_at', () async {
    final db = await stack.repos.bookPool.open(bookUuid);

    await db.meta.setUpdatedAt(DateTime.utc(2020, 1, 1));
    await stack.seedBookmark(bookUuid, generationUuid: 'g1', description: 'a');
    expect(
      (await db.meta.read()).updatedAt.isAfter(DateTime.utc(2020, 1, 1)),
      isTrue,
      reason: '加书签算内容变更',
    );

    await db.meta.setUpdatedAt(DateTime.utc(2020, 1, 1));
    await stack.seedBookmark(bookUuid, generationUuid: 'g1', description: 'b');
    expect(
      (await db.meta.read()).updatedAt.isAfter(DateTime.utc(2020, 1, 1)),
      isTrue,
      reason: '改描述算内容变更',
    );

    await db.meta.setUpdatedAt(DateTime.utc(2020, 1, 1));
    await stack.repos.bookmark.delete(bookUuid: bookUuid, generationUuid: 'g1');
    expect(
      (await db.meta.read()).updatedAt.isAfter(DateTime.utc(2020, 1, 1)),
      isTrue,
      reason: '删书签算内容变更',
    );
  });

  test('描述超长截断并补省略号', () async {
    await stack.seedBookmark(
      bookUuid,
      generationUuid: 'g1',
      description: 'a' * (Bookmark.maxDescriptionLength + 50),
    );
    final rows = await stack.repos.bookmark.list(bookUuid);
    expect(rows.single.description.length, Bookmark.maxDescriptionLength);
    expect(rows.single.description.endsWith('…'), isTrue);
  });

  test('激活祖先路径：目标代回到活动链，兄弟代清选中，不动 updated_at', () async {
    // 第 1 轮两代（g1a 选中 / g1b 闲置）。
    await stack.seedRound(
      bookUuid,
      roundIndex: 1,
      uuid: 'g1a',
      aiNarrative: '第一代正文',
    );
    await stack.seedRound(
      bookUuid,
      roundIndex: 1,
      uuid: 'g1b',
      aiNarrative: '第二代正文',
      isUsing: false,
    );
    // 第 2 轮挂在 g1b 下，组内两代（g2b 选中 / g2c 闲置）。
    await stack.seedRound(
      bookUuid,
      roundIndex: 2,
      uuid: 'g2b',
      fatherUuid: 'g1b',
      aiNarrative: '分支一',
    );
    await stack.seedRound(
      bookUuid,
      roundIndex: 2,
      uuid: 'g2c',
      fatherUuid: 'g1b',
      aiNarrative: '分支二',
      isUsing: false,
    );

    final db = await stack.repos.bookPool.open(bookUuid);
    final before = (await db.meta.read()).updatedAt;

    await stack.repos.rounds.activateGenerationPath(
      bookUuid: bookUuid,
      branchUuid: Branch.defaultBranchUuid,
      path: const ['g1b', 'g2c'],
    );

    final chain = await stack.repos.rounds.loadChain(bookUuid);
    expect(chain.rounds.map((r) => r.uuid), ['g1b', 'g2c']);
    expect(chain.workingBranch, Branch.defaultBranchUuid);
    expect((await db.meta.read()).updatedAt, before, reason: '激活是看哪一代，不算内容变更');

    // 幂等：再激活一次结果不变。
    await stack.repos.rounds.activateGenerationPath(
      bookUuid: bookUuid,
      branchUuid: Branch.defaultBranchUuid,
      path: const ['g1b', 'g2c'],
    );
    final again = await stack.repos.rounds.loadChain(bookUuid);
    expect(again.rounds.map((r) => r.uuid), ['g1b', 'g2c']);
  });

  test('激活时可同时切到目标分支', () async {
    final db = await stack.repos.bookPool.open(bookUuid);
    await db.branches.upsert(
      Branch(
        branchUuid: 'br1',
        branchName: '如果',
        createdAt: DateTime.utc(2026, 1, 1),
        updatedAt: DateTime.utc(2026, 1, 1),
      ),
    );
    await stack.seedRound(
      bookUuid,
      roundIndex: 1,
      uuid: 'g1',
      aiNarrative: '主线',
    );
    await stack.seedRound(
      bookUuid,
      roundIndex: 2,
      uuid: 'g2',
      branchUuid: 'br1',
      aiNarrative: '如果线',
    );

    await stack.repos.rounds.activateGenerationPath(
      bookUuid: bookUuid,
      branchUuid: 'br1',
      path: const ['g2'],
    );
    final chain = await stack.repos.rounds.loadChain(bookUuid);
    expect(chain.workingBranch, 'br1');
    expect(chain.rounds.single.uuid, 'g2');
  });

  test('删轮后书签保留为悬空行', () async {
    await stack.seedRound(
      bookUuid,
      roundIndex: 1,
      uuid: 'g1',
      aiNarrative: '正文',
    );
    await stack.seedBookmark(
      bookUuid,
      generationUuid: 'g1',
      description: '这一段',
    );

    final db = await stack.repos.bookPool.open(bookUuid);
    await db.rounds.delete(const ['g1']);

    final entries = await stack.repos.bookmark.listEntries(bookUuid);
    expect(entries.single.exists, isFalse);
    expect(entries.single.description, '这一段');
  });
}
