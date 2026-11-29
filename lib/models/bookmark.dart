import '../utils/timestamp_format.dart';
import 'branch.dart';

/// 一条书签（`bookmarks` 表的一行）。
///
/// 书签挂在**代**上：`uuid` 就是 `round_stack.uuid`，从它才能查到轮次、
/// 代次与正文。书签按书写，所以表里没有 `book_uuid` 列。
///
/// 不建外键：删轮 / 删代 / 删分支后书签行保留，界面提示“行不存在”让用户删，
/// 这样误删之后也有据可查（不会悄悄消失）。
class Bookmark {
  const Bookmark({
    required this.uuid,
    required this.createdAt,
    this.description = '',
  });

  /// 书签描述的长度上限（对话框的输入上限与仓储的兜底截断共用）。
  static const int maxDescriptionLength = 500;

  /// 被标记的 `round_stack.uuid`。
  final String uuid;

  /// 书签创建时间（UTC）；编辑描述不改变它。
  final DateTime createdAt;

  /// 用户写的备注；空串 = 没有备注。
  final String description;

  factory Bookmark.fromRow(Map<String, Object?> row) {
    return Bookmark(
      uuid: (row['uuid'] as String?) ?? '',
      createdAt: parseTimestampOr(row['created_at'], DateTime.now().toUtc()),
      description: (row['description'] as String?) ?? '',
    );
  }

  Map<String, Object?> toRow() {
    return {
      'uuid': uuid,
      'created_at': formatTimestamp(createdAt),
      'description': description,
    };
  }

  Bookmark copyWith({String? description, DateTime? createdAt}) {
    return Bookmark(
      uuid: uuid,
      createdAt: createdAt ?? this.createdAt,
      description: description ?? this.description,
    );
  }
}

/// 书签 + 它连接的轮次信息（书签页展示用）。
///
/// 对应行可能已经不存在（删轮 / 删代 / 删分支之后）：此时轮次字段为 null，
/// [exists] 为 false，但书签本身与描述仍然保留。
class BookmarkEntry {
  const BookmarkEntry({
    required this.bookmark,
    this.roundIndex,
    this.roundSerialNum,
    this.branchUuid = '',
    this.branchName = '',
    this.aiNarrative = '',
  });

  final Bookmark bookmark;

  /// 轮号；`null` = 对应行不存在。
  final int? roundIndex;

  /// 组内第几代；`null` = 对应行不存在。
  final int? roundSerialNum;

  /// 所属分支；`''` = 默认分支。
  final String branchUuid;

  /// 分支名（`branches.branch_name`；默认分支没有行，为空串）。
  final String branchName;

  /// 书签对应的 AI 正文；行不存在时为空串。
  final String aiNarrative;

  bool get exists => roundIndex != null;

  String get uuid => bookmark.uuid;

  String get description => bookmark.description;

  /// 分支展示名：默认分支固定「主线」，有行但没名字的脏数据给个兜底。
  String get branchLabel {
    if (branchUuid.isEmpty) return Branch.defaultBranchName;
    final name = branchName.trim();
    return name.isEmpty ? '未命名分支' : name;
  }

  /// 从 `bookmarks LEFT JOIN round_stack LEFT JOIN branches` 的一行解析。
  factory BookmarkEntry.fromJoinedRow(Map<String, Object?> row) {
    final branchUuid = (row['branch_uuid'] as String?) ?? '';
    return BookmarkEntry(
      bookmark: Bookmark(
        uuid: (row['bookmark_uuid'] as String?) ?? '',
        createdAt: parseTimestampOr(
          row['bookmark_created_at'],
          DateTime.now().toUtc(),
        ),
        description: (row['bookmark_description'] as String?) ?? '',
      ),
      roundIndex: row['round_index'] as int?,
      roundSerialNum: row['round_serial_num'] as int?,
      branchUuid: branchUuid,
      branchName: (row['branch_name'] as String?) ?? '',
      aiNarrative: (row['ai_narrative'] as String?) ?? '',
    );
  }
}
