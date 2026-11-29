import '../models/branch.dart';
import '../models/round_generation.dart';
import 'branch_rules.dart';
import 'round_tree.dart';

/// 书签跳转前的状态检查结果。
enum BookmarkJumpKind {
  /// 书签对应的代就在当前活动链上：直接定位即可。
  active,

  /// 代还在库里，但不在当前活动链上：可以激活后再定位。
  inactive,

  /// 库里找不到这一代（轮次 / 代 / 分支被删）：只能删书签。
  missing,

  /// 代还在，但祖先路径断了（父代被删 / 父代跨分支 / 成环）：
  /// 激活也无法让它回到活动链。
  unreachable,
}

/// 激活会改动的一轮：当前选中的代 vs 书签对应的代。
class BookmarkRoundChange {
  const BookmarkRoundChange({
    required this.roundIndex,
    required this.currentSerial,
    required this.targetSerial,
  });

  final int roundIndex;

  /// 本轮当前选中的代序号。
  final int currentSerial;

  /// 书签所在路径上的代序号。
  final int targetSerial;
}

/// 一次书签跳转的完整检查结果（纯数据，便于单测与对话框直接渲染）。
class BookmarkJumpCheck {
  const BookmarkJumpCheck({
    required this.kind,
    this.roundIndex,
    this.targetSerial,
    this.targetBranchUuid = '',
    this.targetBranchName = '',
    this.currentBranchUuid = '',
    this.currentBranchName = '',
    this.changes = const [],
    this.activationPath = const [],
  });

  final BookmarkJumpKind kind;

  /// 书签对应代的轮号；`missing` 时可能为 null。
  final int? roundIndex;

  /// 书签对应代的组内序号。
  final int? targetSerial;

  final String targetBranchUuid;
  final String targetBranchName;

  final String currentBranchUuid;
  final String currentBranchName;

  /// 激活会真正改选中的轮（按轮号升序）；已经选中的轮不在内。
  final List<BookmarkRoundChange> changes;

  /// 需要设为选中的整条祖先路径（旧 → 新，含目标代）。
  final List<String> activationPath;

  /// 是否要切换分支才能看到这一代。
  bool get branchWillSwitch => targetBranchUuid != currentBranchUuid;

  bool get hasChanges => changes.isNotEmpty;
}

/// 书签跳转的**纯函数**规则：输入全书元信息 + 分支表，输出该怎么跳。
///
/// 不碰 I/O，便于单测；也不改任何数据，只给出 [BookmarkJumpCheck.activationPath]
/// 供调用方落库。
class BookmarkJumpPlanner {
  BookmarkJumpPlanner._();

  /// 检查把 [targetUuid] 这一代“跳转并激活”需要做什么。
  static BookmarkJumpCheck check({
    required List<RoundMeta> all,
    required List<Branch> branches,
    required String workingBranch,
    required String targetUuid,
  }) {
    final byUuid = <String, RoundMeta>{for (final meta in all) meta.uuid: meta};
    final target = targetUuid.isEmpty ? null : byUuid[targetUuid];

    final branchNames = <String, String>{
      for (final branch in branches)
        branch.branchUuid: branch.branchName.trim().isEmpty
            ? '未命名分支'
            : branch.branchName.trim(),
    };
    String branchLabel(String uuid) => uuid.isEmpty
        ? Branch.defaultBranchName
        : (branchNames[uuid] ?? '未命名分支');

    final currentBranchName = branchLabel(workingBranch);

    if (target == null) {
      return const BookmarkJumpCheck(kind: BookmarkJumpKind.missing);
    }
    final targetBranchName = branchLabel(target.branchUuid);
    // 分支行没了但代还在（脏数据 / 同步残留）：切不过去，也激活不了。
    if (target.branchUuid.isNotEmpty &&
        !branchNames.containsKey(target.branchUuid)) {
      return BookmarkJumpCheck(
        kind: BookmarkJumpKind.unreachable,
        roundIndex: target.roundIndex,
        targetSerial: target.roundSerialNum,
        targetBranchUuid: target.branchUuid,
        targetBranchName: targetBranchName,
        currentBranchUuid: workingBranch,
        currentBranchName: currentBranchName,
      );
    }

    // 顺着 father_uuid 一路向上，得到「链首 → 目标代」的路径。
    // 父代缺失 / 父代跨分支 / 成环都说明这一代已不可达。
    final walked = <RoundMeta>[target];
    final visited = <String>{target.uuid};
    var cursor = target;
    while (true) {
      final father = cursor.fatherUuid;
      if (father == null || father.isEmpty) break;
      final parent = byUuid[father];
      final sameBranch =
          parent != null && parent.branchUuid == target.branchUuid;
      if (parent == null || !sameBranch || !visited.add(parent.uuid)) {
        return BookmarkJumpCheck(
          kind: BookmarkJumpKind.unreachable,
          roundIndex: target.roundIndex,
          targetSerial: target.roundSerialNum,
          targetBranchUuid: target.branchUuid,
          targetBranchName: targetBranchName,
          currentBranchUuid: workingBranch,
          currentBranchName: currentBranchName,
        );
      }
      walked.add(parent);
      cursor = parent;
    }
    final path = walked.reversed.toList(growable: false);

    // 已经在当前分支的活动链上：什么都不用改。
    final activeChain = RoundTree.planChain(all, workingBranch);
    if (activeChain.any((meta) => meta.uuid == target.uuid)) {
      return BookmarkJumpCheck(
        kind: BookmarkJumpKind.active,
        roundIndex: target.roundIndex,
        targetSerial: target.roundSerialNum,
        targetBranchUuid: target.branchUuid,
        targetBranchName: targetBranchName,
        currentBranchUuid: workingBranch,
        currentBranchName: currentBranchName,
      );
    }

    // 路径上每一轮：组内当前胜出者不是这一代，就算“会被改动”的轮。
    // 全置 1 后目标代一定重新可达；已在选中状态的轮重复置 1 也是幂等的。
    final changes = <BookmarkRoundChange>[];
    for (final meta in path) {
      final winner = RoundTree.pickWinner(BranchRules.groupOf(all, meta));
      if (winner == null || winner.uuid == meta.uuid) continue;
      changes.add(
        BookmarkRoundChange(
          roundIndex: meta.roundIndex,
          currentSerial: winner.roundSerialNum,
          targetSerial: meta.roundSerialNum,
        ),
      );
    }
    changes.sort((a, b) => a.roundIndex.compareTo(b.roundIndex));

    return BookmarkJumpCheck(
      kind: BookmarkJumpKind.inactive,
      roundIndex: target.roundIndex,
      targetSerial: target.roundSerialNum,
      targetBranchUuid: target.branchUuid,
      targetBranchName: targetBranchName,
      currentBranchUuid: workingBranch,
      currentBranchName: currentBranchName,
      changes: List.unmodifiable(changes),
      activationPath: List.unmodifiable([for (final meta in path) meta.uuid]),
    );
  }
}
