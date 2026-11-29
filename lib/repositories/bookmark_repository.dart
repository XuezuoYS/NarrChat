import '../database/book_db_pool.dart';
import '../models/bookmark.dart';

/// 书签读写门面。
///
/// 书签按书存（`bookmarks` 在每本书的库里），所以所有方法都以 [bookUuid] 定位；
/// 增删改都会刷新 `book_meta.updated_at`（由 store 保证），属于“内容变更”。
class BookmarkRepository {
  BookmarkRepository({required this.books});

  final BookDbPool books;

  /// 轻量列表（对话页判断是否已加书签）。
  Future<List<Bookmark>> list(String bookUuid) async {
    if (bookUuid.isEmpty) return const [];
    final db = await books.open(bookUuid);
    return db.bookmarks.list();
  }

  /// 详细列表（书签页展示，含轮次 / 分支 / 正文）。
  Future<List<BookmarkEntry>> listEntries(String bookUuid) async {
    if (bookUuid.isEmpty) return const [];
    final db = await books.open(bookUuid);
    return db.bookmarks.listEntries();
  }

  /// 新增或更新描述；返回 `true` = 新增。
  ///
  /// [createdAt] 只给测试 / 导入留口子；正常调用取当前时间。
  Future<bool> save({
    required String bookUuid,
    required String generationUuid,
    required String description,
    DateTime? createdAt,
  }) async {
    if (bookUuid.isEmpty) {
      throw ArgumentError('书签需要书籍 uuid');
    }
    if (generationUuid.isEmpty) {
      throw ArgumentError('书签需要代 uuid');
    }
    final db = await books.open(bookUuid);
    return db.bookmarks.upsert(
      Bookmark(
        uuid: generationUuid,
        createdAt: createdAt ?? DateTime.now().toUtc(),
        description: clampDescription(description),
      ),
    );
  }

  Future<void> delete({
    required String bookUuid,
    required String generationUuid,
  }) async {
    if (bookUuid.isEmpty || generationUuid.isEmpty) return;
    final db = await books.open(bookUuid);
    await db.bookmarks.delete(generationUuid);
  }

  /// 书签跳转的激活：切到目标分支，再把整条祖先路径（旧 → 新，含目标代）
  /// 设为组内选中。
  ///
  /// 两步都只改“看哪一代 / 看哪个分支”的本机状态：不刷新 `updated_at`，
  /// 也不触发云备份（与切版本 / 切分支同口径）。中途失败可原样重试，幂等。
  Future<void> activateGenerationPath({
    required String bookUuid,
    required String branchUuid,
    required List<String> path,
  }) async {
    if (bookUuid.isEmpty || path.isEmpty) return;
    final db = await books.open(bookUuid);
    await db.branches.setWorking(branchUuid);
    await db.rounds.activateChain(path);
  }

  /// 描述规范化：去首尾空白，超长截断并补省略号。
  static String clampDescription(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length <= Bookmark.maxDescriptionLength) return trimmed;
    if (Bookmark.maxDescriptionLength <= 1) {
      return trimmed.substring(0, Bookmark.maxDescriptionLength);
    }
    return '${trimmed.substring(0, Bookmark.maxDescriptionLength - 1)}…';
  }
}
