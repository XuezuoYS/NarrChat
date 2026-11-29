import 'package:flutter/foundation.dart';

import '../models/bookmark.dart';
import '../repositories/bookmark_repository.dart';
import '../services/app_repositories.dart';
import 'cloud_sync_provider.dart';

/// 一次书签保存的结果。
class BookmarkSaveResult {
  const BookmarkSaveResult({this.inserted = false, this.error});

  /// `true` = 新建；`false` = 原已有书签，只更新了描述。
  final bool inserted;

  /// 失败原因；非 null 时 [inserted] 无意义。
  final String? error;

  bool get ok => error == null;
}

/// 书签状态管理：加载当前书的书签，负责增删改与云同步触发。
///
/// 两套列表：
/// - [bookmarks] 轻量（只有书签自身），对话页右键菜单判重用，随进书加载；
/// - [entries] 详细（连接轮次 / 分支 / 正文），书签页展示用，只在打开页面时读。
///
/// 全局 Provider 一次只对应一本书（与 `WorldBookProvider` 同口径）；换书时先
/// 清空再读，避免顶栏角标短时间显示上一本书的数量。
class BookmarkProvider extends ChangeNotifier {
  BookmarkProvider({
    BookmarkRepository? repository,
    CloudSyncProvider? cloudSyncProvider,
  }) : _repo = repository ?? AppRepositories.instance.bookmark,
       // ignore: prefer_initializing_formals
       _cloudSyncProvider = cloudSyncProvider;

  final BookmarkRepository _repo;

  /// 云同步 Provider：书签增删改后触发全自动同步（null = 未接入，如测试）。
  final CloudSyncProvider? _cloudSyncProvider;

  String _bookUuid = '';
  List<Bookmark> _bookmarks = const [];
  List<BookmarkEntry> _entries = const [];
  bool _entriesLoaded = false;
  bool _entriesLoading = false;
  String? _error;

  /// 轻量 / 详细列表各自的加载序号：快速连点「保存」时，先发起、后返回的
  /// 旧查询不能盖掉新结果。
  int _bookmarksSerial = 0;
  int _entriesSerial = 0;

  String get bookUuid => _bookUuid;

  /// 轻量书签列表（顺序无业务含义，判重请用 [bookmarkOf]）。
  List<Bookmark> get bookmarks => _bookmarks;

  /// 详细书签列表（书签页用，已按轮次升序，行不存在的排最后）。
  List<BookmarkEntry> get entries => _entries;

  bool get entriesLoaded => _entriesLoaded;

  bool get entriesLoading => _entriesLoading;

  String? get error => _error;

  Bookmark? bookmarkOf(String generationUuid) {
    if (generationUuid.isEmpty) return null;
    for (final bookmark in _bookmarks) {
      if (bookmark.uuid == generationUuid) return bookmark;
    }
    return null;
  }

  bool isBookmarked(String generationUuid) =>
      bookmarkOf(generationUuid) != null;

  /// 轻量加载（对话页进入书籍时调用）。
  Future<void> load(String bookUuid) async {
    final serial = ++_bookmarksSerial;
    if (bookUuid.isEmpty) {
      _bookUuid = '';
      _bookmarks = const [];
      _entries = const [];
      _entriesLoaded = false;
      _entriesLoading = false;
      _error = null;
      notifyListeners();
      return;
    }
    final switched = bookUuid != _bookUuid;
    _bookUuid = bookUuid;
    _error = null;
    if (switched) {
      // 换书先清空：角标 / 菜单判重不能带着上一本书的结果。
      _bookmarks = const [];
      _entries = const [];
      _entriesLoaded = false;
      _entriesLoading = false;
      notifyListeners();
    }
    try {
      final bookmarks = await _repo.list(bookUuid);
      if (serial != _bookmarksSerial || _bookUuid != bookUuid) return;
      _bookmarks = List.unmodifiable(bookmarks);
    } catch (e) {
      if (serial != _bookmarksSerial || _bookUuid != bookUuid) return;
      _error = e.toString();
    }
    notifyListeners();
  }

  /// 详细加载（打开书签页 / 刷新时调用）。
  Future<void> loadEntries(String bookUuid) async {
    if (bookUuid.isEmpty) return;
    final serial = ++_entriesSerial;
    final switched = bookUuid != _bookUuid;
    _bookUuid = bookUuid;
    _error = null;
    if (switched) {
      _bookmarks = const [];
      _entries = const [];
      _entriesLoaded = false;
      _entriesLoading = false;
    }
    // 已有内容时不打转圈（编辑描述 / 删除后的刷新不闪白）。
    final showLoading = switched || _entries.isEmpty;
    if (showLoading) {
      _entriesLoading = true;
      notifyListeners();
    }
    try {
      final entries = await _repo.listEntries(bookUuid);
      if (serial != _entriesSerial || _bookUuid != bookUuid) return;
      _entries = List.unmodifiable(entries);
      _entriesLoaded = true;
      // 详细列表包含全部书签，轻量列表同步成同一批，菜单判重不会落后。
      _bookmarks = List.unmodifiable([
        for (final entry in entries) entry.bookmark,
      ]);
    } catch (e) {
      if (serial != _entriesSerial || _bookUuid != bookUuid) return;
      _error = e.toString();
    } finally {
      if (serial == _entriesSerial && _bookUuid == bookUuid) {
        _entriesLoading = false;
        notifyListeners();
      }
    }
  }

  /// 云同步还原数据后重新加载当前书（main 的 onDataRestored 调用）。
  Future<void> reloadCurrent() async {
    if (_bookUuid.isEmpty) return;
    final bookUuid = _bookUuid;
    final hadEntries = _entriesLoaded;
    await load(bookUuid);
    if (hadEntries && _bookUuid == bookUuid) {
      await loadEntries(bookUuid);
    }
  }

  /// 新增 / 更新描述；成功后刷新自身状态并触发同步。
  Future<BookmarkSaveResult> save({
    required String bookUuid,
    required String generationUuid,
    required String description,
  }) async {
    try {
      final inserted = await _repo.save(
        bookUuid: bookUuid,
        generationUuid: generationUuid,
        description: description,
      );
      await _refreshAfterMutation(bookUuid);
      _cloudSyncProvider?.triggerSync();
      return BookmarkSaveResult(inserted: inserted);
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return BookmarkSaveResult(error: _error);
    }
  }

  /// 删除书签；成功后刷新自身状态并触发同步。
  Future<bool> remove({
    required String bookUuid,
    required String generationUuid,
  }) async {
    try {
      await _repo.delete(bookUuid: bookUuid, generationUuid: generationUuid);
      await _refreshAfterMutation(bookUuid);
      _cloudSyncProvider?.triggerSync();
      return true;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  /// 写库后的统一刷新：轻量列表必刷；详细列表只在页面用过时一并刷新。
  Future<void> _refreshAfterMutation(String bookUuid) async {
    final hadEntries = _entriesLoaded;
    await load(bookUuid);
    if (hadEntries && _bookUuid == bookUuid) {
      await loadEntries(bookUuid);
    }
  }
}
