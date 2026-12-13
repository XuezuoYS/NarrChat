import 'dart:async';
import 'dart:io' show File, Platform;
import 'dart:math' as math;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart'
    show RenderParagraph, ScrollCacheExtent, ScrollDirection;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../chat/branch_panel.dart';
import '../chat/chat_geometry.dart';
import '../chat/chat_height_bucket.dart';
import '../chat/chat_item.dart';
import '../chat/chat_locator.dart';
import '../chat/chat_rail.dart';
import '../chat/chat_rail_handle.dart';
import '../chat/chat_row.dart';
import '../chat/chat_viewport.dart';
import '../chat/chat_window.dart';
import '../database/cache_store.dart';
import '../models/agent_event.dart';
import '../models/agent_mode_level.dart';
import '../models/app_notice.dart';
import '../models/book.dart';
import '../models/branch.dart';
import '../models/raw_exchange.dart';
import '../models/round.dart';
import '../models/round_send_intent.dart';
import '../providers/ai_settings_provider.dart';
import '../providers/book_provider.dart';
import '../providers/bookmark_provider.dart';
import '../providers/cloud_sync_provider.dart';
import '../providers/experimental_settings_provider.dart';
import '../providers/round_provider.dart';
import '../providers/sidebar_provider.dart';
import '../providers/ui_settings_provider.dart';
import '../providers/world_book_provider.dart';
import '../services/agent/agent_sub_model.dart';
import '../services/ai_response_parser.dart';
import '../services/app_repositories.dart';
import '../services/branch_rules.dart';
import '../services/clipboard_paste_service.dart';
import '../services/html_search_service.dart';
import '../services/image_import_service.dart';
import '../services/image_store.dart';
import '../services/sync/image_revival.dart';
import '../theme/app_theme.dart';
import '../utils/focus_utils.dart';
import '../utils/text_insert_utils.dart';
import '../utils/thinking_window.dart';
import '../widgets/ai_bubble_actions.dart';
import '../widgets/anchored_popup.dart';
import '../widgets/app_menu.dart';
import '../widgets/app_notice_overlay.dart';
import '../widgets/brand_logo.dart';
import '../widgets/bookmark_count_icon.dart';
import '../widgets/bookmark_dialogs.dart';
import '../widgets/branch_entry_button.dart';
import '../widgets/chat_bubble.dart';
import '../widgets/composer_input_mode.dart';
import '../widgets/copy_chain_dialog.dart';

import '../widgets/git_branch_icon.dart';
import '../widgets/image_preview.dart';
import '../widgets/island_bar.dart';
import '../widgets/markdown_editing_controller.dart';
import '../widgets/markdown_preview.dart';
import '../widgets/model_selector.dart';
import '../widgets/model_status_caption.dart';
import '../widgets/narr_chat_app_bar.dart';
import '../widgets/raw_dialog.dart';
import '../widgets/reading_anchor.dart';
import '../widgets/responsive_builder.dart';
import '../widgets/round_action_dialogs.dart';
import '../widgets/round_version_stepper.dart';
import '../widgets/sidebar_panel.dart';
import '../widgets/sidebar_resize_divider.dart';
import '../widgets/streaming_markdown.dart';
import '../widgets/text_field_context_menu.dart';
import 'book_settings_screen.dart';
import 'bookmarks_page.dart';
import 'settings_screen.dart';

/// 宽屏（桌面端）断点：宽度 ≥ 此值时使用左右双栏布局。
const double _kWideBreakpoint = 900;

/// 宽屏右侧栏最大宽度占窗口宽度的比例（拖动夹取上限）；
/// 窗口很窄时（比例上限低于默认宽度）以默认宽度为下限兜底。
const double _kSidebarMaxWidthRatio = 0.4;

/// 顶栏分支入口在「书名行」里最多占的比例：书名至少保留 1/2。
///
/// 分支入口原先挂在顶栏 `actions` 里、宽度不设限，窄屏下长分支名会把书名
/// 挤成 0；现在与书名同处一行，并按此比例封顶。上限之内若仍放不下分支名
/// 的前两个字，入口会收成方形图标按钮（见 [BranchEntryButton]）。
const double _kBranchEntryMaxWidthRatio = 1 / 2;

/// 消息与输入框的最大内容宽度。
const double _kContentMaxWidth = 760;

/// 输入卡内「文本区 ↔ 底部控件行」的间隙（px）。
/// 该间隙从输入框自身的起步行数里让出，不叠加到控件默认高度上。
const double _kComposerTextGap = 8;

/// 流式自动跟随滚动：距底部小于该距离视为「位于底部」。
const double _kAutoScrollThreshold = 80;

/// 判定「已到底部」的残余误差（px）。
///
/// 消息列 `reverse: true`：底部即 [ScrollPosition.minScrollExtent]（恒为 0），
/// 是**精确**边界（不像旧实现要拿懒加载估算的 `maxScrollExtent` 逼近）。
const double _kScrollToBottomEpsilon = 1.0;

/// 切换版本后「视图停在控件」的帧级校准上限（懒加载列表逐帧收敛，开销极小）。
const int _kAnchorRefineMax = 8;

/// 代次切换补偿的残余误差（px）：小于它就不动，避免无意义的位移。
const double _kAnchorShiftEpsilon = 0.5;

/// 交接期间临时放宽的构建缓存上限（px）。
///
/// 只为让「刚换成正式气泡的那一行」排出布局，上限按「一屏 + 一段超长正文」留量；
/// 再长就直接放弃精修（宁可不动，也不要为了量一次把整窗内容全建出来）。
const double _kHandoffBuildCacheMax = 12000;

/// 右侧栏开合动画时长。
const Duration _kSidebarAnimDuration = Duration(milliseconds: 300);

/// 移动端抽屉动画时长。
const Duration _kDrawerAnimDuration = Duration(milliseconds: 260);

/// 侧栏开合进度阈值（进度大于该值视为展开）。
const double _kSidebarOpenThreshold = 0.5;

/// 滑动手势触发速度阈值（px/s）：横向快速甩动超过该值视为一次有效滑动。
const double _kSwipeVelocityThreshold = 200;

/// 滑动手势触发距离阈值（px）：慢速长距离横向拖动超过该值同样视为有效滑动。
const double _kSwipeMinDistance = 80;

/// 对话页外壳订阅的 [RoundProvider] **低频信号**。
///
/// 流式字段（正文 / 思考事件 / 正文边界 / 常驻警告 / 重试进度）**刻意不在
/// 此列**：它们由生成中的气泡插槽（[_StreamingSlot]）自行订阅，使每个流式增量
/// 只重建那一小块，而不是整页（顶栏 / 侧栏 / 输入面板 / 整个消息列）——
/// 后者是移动端生成期间卡顿的主因（整页重建含侧栏面板与全部可见气泡）。
///
/// 记录类型按字段值比较：下列取值都只在「轮次增删 / 生成起止 / 换书 / 警告
/// 变化」时改变，因此流式期间外壳不再重建。**勿加入每次访问都新建实例的
/// getter**（如返回 `List.unmodifiable` / 新建 List 的那些），否则比较恒不相等，
/// 隔离失效。
typedef _ChatShellSignals = ({
  /// 已加载轮次（不可变视图，仅在轮次增删 / 换书时变化）。
  List<Round> rounds,
  /// 当前书是否正在生成。
  bool isSending,
  /// 是否处于块时间线展示模式（流式传输 / 非流式回放）。
  bool showTimeline,
  /// 生成中尚未落库的用户输入。
  String pendingInput,
  /// 链尾 +1（新建轮的落点；只在没有生成时作为兜底）。
  int nextRoundIndex,
  /// 生成中气泡的落点轮号（null = 没有生成）：普通新一轮 = 链尾 +1，
  /// 刷新 / 修改轮 = **被重写的轮号**（见 `RoundProvider.pendingRoundIndex`）。
  int? pendingRoundIndex,
  /// 常驻警告版本号（列表项高度缓存失效依据）。
  int warningsVersion,
  /// 版本树 / 投影变更计数（代次控件显隐会改变条目高度，同为缓存失效依据）。
  int versionsRevision,
});

/// 一次「流式正文 → 落库正文」交接的位置快照。
///
/// 流式气泡和落库气泡是两个完全不同的渲染来源：`ReadingAnchor` 在来源更换时
/// 会重新对基，因此**最后一次**高度差不会被它补偿。这里在流式正文卸载前记下
/// 正文顶边的全局 y，等落库气泡挂载后按同一位置校准滚动偏移。
class _NarrativeHandoffAnchor {
  const _NarrativeHandoffAnchor({
    required this.roundIndex,
    required this.bookUuid,
    required this.branchUuid,
    required this.beforeTop,
    required this.previousLastUuid,
  });

  /// 正文所属轮号。
  final int roundIndex;

  /// 捕获时活动链最后一轮的 uuid（用于识别最终是否真的新增了轮次）。
  final String? previousLastUuid;

  /// 捕获时的书 / 分支身份：不一致即说明用户已经离开这轮阅读。
  final String bookUuid;
  final String branchUuid;

  /// 流式正文容器的全局 y（只量正文，不含思考 / 工具 / 维护 / footer）。
  final double beforeTop;
}

/// 生成收尾时读者正在读流式气泡的哪一段。
///
/// 流式气泡落库后会换成另一个气泡：思考框整块消失、正文重排、正文之后的区块
/// （推荐行动 / 当前时间 / 世界状态 / 角色状态 / 记忆总结）被解析走不再显示。
/// 三种读法各给一个**确定**的落点，而不是让「内容缩水 + 列表边界夹取」把人甩走：
/// - [thinking]：落到本轮开头，读者从正文起点重读；
/// - [body]：把读者正在读的那段正文留在原处（见 [_NarrativeHandoffAnchor]）；
/// - [status]：落到最底部，直接看最新落库的内容。
enum _StreamingReadingRegion {
  thinking,
  body,
  status,
}

/// 一次「生成结束落点」意图（读者当时读的那一段 + 定位所属轮次的身份）。
class _FinishLanding {
  const _FinishLanding({
    required this.region,
    required this.roundIndex,
    required this.bookUuid,
    required this.branchUuid,
    required this.previousLastUuid,
  });

  final _StreamingReadingRegion region;

  /// 生成落点轮号。
  final int roundIndex;

  /// 捕获时的书 / 分支身份：不一致即说明读者已经离开这次生成。
  final String bookUuid;
  final String branchUuid;

  /// 捕获时活动链最后一轮的 uuid（用于识别最终是否真的新增了轮次）。
  final String? previousLastUuid;
}

/// 一次代次切换（或删代）的滚动锚点快照。
///
/// **为什么按书坐标记**：切换会改写整条活动链——从「链尾那代」切回「有后续轮的
/// 代」时，后面的轮次整段回来，它们插在 `reverse` 列表**偏移 0 那一端**。贴底时
/// `pixels` 保持 0，视图于是落到新链的最底部，代次控件被顶出几屏；而那一刻控件
/// 往往已经在 `cacheExtent` 之外（不再构建），`localToGlobal` 量不到它——只按
/// 控件实位补偿的旧做法到这里就断了。书坐标（[ChatGeometry] 偏移 + 窗口基准）
/// 不依赖控件挂在树上，先按它把视图放回原处，帧末再用实测的控件位置精修。
class _VersionSwitchAnchor {
  _VersionSwitchAnchor({
    required this.roundIndex,
    required this.roundUuidBefore,
    required this.stepperKey,
    required this.beforeTop,
    required this.beforeOffset,
    required this.beforeBase,
    required this.beforePixels,
  });

  /// 被切换的那一轮。
  final int roundIndex;

  /// 切换前该轮当前代的 uuid：它变了 = 新的活动链已经落地。
  final String roundUuidBefore;

  /// 代次控件的稳定 Key（帧末精修用）。
  final GlobalKey stepperKey;

  /// 切换前控件的全局 y；控件没挂上时为 `null`（只靠几何兜底）。
  final double? beforeTop;

  /// 切换前「该轮 AI 行底边距书底」的偏移；`null` = 拿不到几何锚点（只靠控件）。
  final double? beforeOffset;

  /// 切换前的窗口基准（窗口不含末轮时会变，见 [ChatWindowHost.windowBookOffsetBase]）。
  final double beforeBase;

  /// 切换前的滚动偏移（几何兜底算目标位置要用）。
  final double beforePixels;

  bool get hasGeometryAnchor => beforeOffset != null;
}

/// 对话界面（独立页面，由书籍列表点击进入）。
///
/// - 自带顶栏：返回按钮 + 书名 + 书籍设置 / 全局设置入口；
/// - 桌面端（宽屏）：左右两栏布局，左侧主对话区，右侧侧边栏；
/// - 移动端（窄屏）：主对话区全屏，侧边栏为从右向左滑出的抽屉，
///   通过输入面板右上方形按钮或「聊天区左滑」呼出，抽屉内右滑或点遮罩关闭；
/// - 系统返回键：右侧抽屉打开时先关抽屉，否则返回书籍列表。
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen>
    with TickerProviderStateMixin
    implements ChatWindowHost {
  /// 主输入框控制器：支持 Markdown 语法高亮（继承 TextEditingController）。
  final MarkdownEditingController _inputController = MarkdownEditingController();

  /// 主输入框焦点：双击「推荐下一步」选项写入后把焦点交回输入框
  /// （双击「自定义行动」则只聚焦、不写入）。
  final FocusNode _inputFocus = FocusNode();

  final ScrollController _scrollController = ScrollController();

  /// 当前轮号读的是**真实渲染行**：每行挂载时登记、卸载时注销。
  final ChatRowRegistry _chatRowRegistry = ChatRowRegistry();

  /// 消息列表本体（取视口顶边的全局坐标，供可见轮号查询）。
  final GlobalKey _chatListKey = GlobalKey();

  /// 帧末算出的视口顶部真实轮号；null = 还没完成第一轮布局。
  ///
  /// 坐标变换只能在布局结束后读，轨道又可能在 build / layout 里要页码，
  /// 所以这里缓存一次，变化时才通知轨道重绘。
  int? _visibleRoundIndex;

  /// 本帧是否已经安排过可见轮号刷新。
  bool _visibleRoundSyncScheduled = false;

  /// 阅读锚点：离底阅读期间「视口下方条目长高」的实高测量去向
  /// （见 [ReadingAnchor] 的说明与 [ReadingAnchorScrollPhysics]）。
  final ReadingAnchor _readingAnchor = ReadingAnchor();

  /// 用户气泡展开 / 收起时「锁住气泡顶边」的待补偿偏移（见 [ScrollLockAnchor]）。
  final ScrollLockAnchor _scrollLockAnchor = ScrollLockAnchor();

  /// 消息列的滚动物理：在平台默认物理之上叠加阅读位置补偿与展开 / 收起锁顶边。
  /// 实例在 State 生命周期内保持稳定（物理按约定不可变，测量值放在两个锚点里）。
  late final ReadingAnchorScrollPhysics _chatScrollPhysics =
      ReadingAnchorScrollPhysics(
    anchor: _readingAnchor,
    lock: _scrollLockAnchor,
  );

  /// 当前待发送的用户消息附件（图片，相对路径 `img/<hash>.<ext>`）。
  final List<String> _pendingImages = [];

  /// 输入框当前的「临时用途」（顶部灰条）；null = 普通发送新一轮。
  ///
  /// 用途由 [ComposerInputMode] 描述（文案 + 提交动作），按发送键时取代
  /// 普通发送（见 [_send]）；退出（恢复普通发送）见 [_exitInputMode]。
  ComposerInputMode? _inputMode;

  /// 已发送、正在生成中的用户消息附件（图片相对路径）。
  ///
  /// 发送瞬间把 [_pendingImages] 转入本列表：输入框待发送条立即清空，
  /// 而生成中的用户气泡仍能带上这些图片（与文字同帧上屏）。
  List<String> _sendingImages = [];

  /// 是否正在导入图片（展示进度条 UI）。
  bool _isImportingImages = false;

  /// 是否正在构建「预览请求体」（期间禁用预览按钮，防重复触发）。
  bool _isPreviewing = false;

  /// 导入进度（已处理 / 总数），用于进度条。
  int _importDone = 0;
  int _importTotal = 0;

  /// 是否正拖拽图片到输入区（Windows 桌面拖拽提示浮层）。
  bool _dragTargeted = false;

  bool _drawerOpen = false;

  /// 当前横向拖动累计位移（用于慢速长距离滑动也能触发抽屉开合）。
  double _swipeDistance = 0;

  /// 当前指针是否为触屏（滑动开合抽屉仅对触屏生效，避免干扰桌面鼠标操作）。
  bool _swipePointerIsTouch = false;

  /// 自动跟随滚动是否已在本帧注册 postFrame 回调（防止同帧多次 rebuild 重复 jumpTo）。
  bool _autoFollowPending = false;

  /// 切换版本后跳过下一帧自动贴底（「视图停在父」）。
  bool _skipAutoFollowOnce = false;

  /// 各轮代次控件的稳定 Key（切换前后按控件位置补偿滚动）。
  final Map<int, GlobalKey> _stepperKeys = {};

  /// 一次还没落地的切换锚点（新的活动链生效后由 [_applyVersionAnchor] 消费）。
  _VersionSwitchAnchor? _pendingVersionAnchor;

  /// 「流式正文 → 落库正文」交接用的正文锚点 Key。
  ///
  /// 同一实例先挂在流式正文容器上，落库后再挂到同一轮正式气泡的正文容器上；
  /// pending 行与正式行不会同时存在，因此可以复用同一个 [GlobalKey]。
  final GlobalKey _narrativeAnchorKey =
      GlobalKey(debugLabel: 'chat-narrative-anchor');

  /// 已捕获、等待落库气泡出现的交接锚点。
  _NarrativeHandoffAnchor? _pendingNarrativeAnchor;

  /// 已捕获、等待落库气泡出现的「生成结束落点」（读者读的是思考框 / 正文之后）。
  _FinishLanding? _pendingFinishLanding;

  /// 当前挂着 [_narrativeAnchorKey] 的落库轮次 uuid（null = 不在正式气泡上）。
  String? _narrativeAnchorTargetUuid;

  /// 已进入落库阶段的交接请求。
  ///
  /// 与 [_pendingNarrativeAnchor] 分开：后者在等落库行出现，本字段在等正文
  /// 锚点的滚动校准完成。滚动开始**不会**清掉它，只会在帧末 / 滚动结束后
  /// 再次尝试，避免跳转被用户正在进行的滚动吞掉。
  _NarrativeHandoffAnchor? _narrativeJumpAnchor;

  /// 帧末校准是否已经排队（同帧多次滚动通知只排一次）。
  bool _narrativeJumpStepScheduled = false;

  /// 连续无位移的校准次数（到达滚动边界时用于止损）。
  int _narrativeJumpStalledFrames = 0;

  /// 连续稳定帧数（确认落点没有因懒加载 / 手势继续漂移）。
  int _narrativeJumpStableFrames = 0;

  /// 目标正文行连续没有挂上树的帧数。
  int _narrativeJumpMissingFrames = 0;

  /// 本次校准见过的最小「正文顶边偏差」（px）与连续无进步帧数。
  ///
  /// 见 [_stepNarrativeHandoff] 的「进展守卫」：偏差不再变小，说明这段正文已经
  /// 回不到原处（内容缩水 / 落点被列表边界夹住 / 与定位层的跳转复核互相拉扯），
  /// 继续补只会让视图在两端来回跳。
  double _narrativeJumpBestDelta = double.infinity;
  int _narrativeJumpNoProgressFrames = 0;

  /// 交接期间临时放宽的**构建缓存**（px；0 = 用列表默认值）。
  ///
  /// 落库那一帧整行会缩水（思考框 / 正文之后的区块被拿掉），懒加载列表的均值估算
  /// 随之失真：刚换成正式气泡的那一行可能被判定在构建范围之外 → 正文锚点量不到
  /// （交接没法精修），读者那一屏还可能露白。交接期间把缓存放宽到能覆盖整行，
  /// 量到 / 放弃后立刻收回，正常滚动不吃这份额外构建开销。
  double _handoffBuildCache = 0;

  /// 取消凭据：每次取消自增，让已经排队的帧末回调自行失效。
  int _narrativeHandoffToken = 0;

  /// 上一帧的外壳展示模式（用于识别 `showTimeline` 的下降沿）。
  bool _lastShellShowTimeline = false;

  /// 本轮生成开始时的活动链末轮 uuid。
  ///
  /// 收尾时 `loadRounds` 可能与 `showTimeline=false` 落在同一帧，捕获阶段看到
  /// 的「末轮」已经是新落库轮；用它区分「真的新增了轮次」和「写库失败链未变」。
  String? _generationStartLastUuid;

  /// 代次切换在途：忽略重复点击（两次会互相覆盖锚点，第二次还会误报切换失败）。
  bool _versionSwitchInFlight = false;

  /// 用户是否已手动上翻离开底部（期间暂停自动跟随，回到底部附近后自动恢复）。
  bool _userScrolledAway = false;

  /// 已注册「贴底跟随」监听的轮次 provider（换实例时迁移监听，见
  /// [_onRoundTick]）。流式增量不再重建外壳，跟随判定改由该监听驱动。
  RoundProvider? _tickProvider;

  /// 用于汇报「本页可见性」的轮次 provider（dispose 时不能再用 context 取）。
  RoundProvider? _roundProvider;

  /// 本页最近一次汇报给 [RoundProvider.setVisibleChatBook] 的书 uuid
  /// （null = 本页当前不可见）。dispose 时按其归属决定是否清空。
  String? _reportedBookUuid;

  /// 打开书籍后「加载轮次 → 跳转到底部」的初始化标记（同一本书只执行一次）。
  /// 防止首帧建造时当前书尚未就绪（异步加载 / 冷启动）而错过跳底。
  String? _initialScrollBookUuid;

  /// 「本轮生成结束」红点：生成结束后若用户未停留在底部则提示
  /// 「有新内容可滚动查看」，滚动回底部后消失。
  ///
  /// 独立于 [_userScrolledAway]（自动跟随暂停标志）：生成中/调整窗口/修改选项
  /// 触发的滚动通知不会误置该红点。
  bool _newContentDot = false;

  /// 是否已安排帧末重建（滚动通知可能在布局/手势分发期间触发，不宜直接 setState）。
  bool _dotRebuildScheduled = false;

  /// 悬浮输入面板测量 key / 高度：消息列表底部留白据此动态适配，
  /// 避免固定大留白在默认输入框大小下造成大面积空白。
  final GlobalKey _composerKey = GlobalKey();
  double _composerHeight = 0;

  /// 聊天纵向几何：全书条目的高度前缀和。
  ///
  /// 轨道的拇指与跳转落点读它，**不读** `ScrollPosition.maxScrollExtent`
  /// （那个值随懒加载与范围估算漂移，是「滚动条跳舞」的根因）。
  final ChatGeometry _chatGeometry = ChatGeometry();

  /// 持久化的实测高度（按列宽档 + 字号档隔离，见 [ChatHeightBucket]）。
  Map<ChatItemKey, double> _persistedHeights = const {};

  /// 本页量到过的高度（跨几何重建保留，不落库）。
  ///
  /// 代次切换会让后续轮整段移出 / 移回活动链：[ChatGeometry.rebuild] 只带
  /// [ChatGeometry.dumpMeasuredHeights] 时，移出那一趟的实测高度就丢了，切回来
  /// 只剩默认估算（ai 320 / user 96，与真实高度差得远）——按书坐标算滚动补偿
  /// 会偏出几屏。这里把量过的高度留在页面上，重建时一并带回去。
  final Map<ChatItemKey, double> _heightMemo = {};

  /// 当前生效的档位（变了就重新读一遍缓存）。
  int _heightWidthBucket = -1;
  int _heightTypeScaleBucket = -1;

  /// 待落库的高度（防抖：滚动 / 生成过程中不每帧写库）。
  final Map<String, double> _pendingHeights = {};
  Timer? _heightFlushTimer;

  /// 高度缓存对应的书（dispose 时不能再读 context）。
  String _bookUuidForHeights = '';

  /// 几何模型的条目顺序：**整条活动链**（分支头 + 每轮 user/ai + 待定气泡 + 占位）。
  ///
  /// 窗口只决定"哪些行真的渲染"（见 [_chatRows]）；几何必须覆盖全书，否则
  /// 进度 / 拇指只是"这一窗的进度"。待定气泡也进几何：它们的高度不记账的话，
  /// 生成期间列表本地坐标与全书坐标会多出一段未知量（跳转落点跟着偏）。
  List<ChatItem> _chatItems = const [];

  /// 当前窗口对应的渲染行（build 时算一次，定位层读缓存）。
  List<ChatItem> _chatRows = const [];

  /// 渲染行最新一端距书底的距离（把列表本地 `pixels` 换算成全书偏移）。
  ///
  /// 几何兜底值；布局完成且 [_windowBaseFromHead] 为真时改用真实列表边界反推。
  double _windowBase = 0;

  /// 窗口基准是否以**最早渲染行**为锚（显式轮次跳转后启用）。
  ///
  /// 默认以「窗口最新行」为锚，适合贴尾浏览 / 顶部底部跳转；显式轮次跳转让目标
  /// 成为窗口首行后，以首行为锚可以把目标之前的估算行压到零，落点只取决于
  /// 当前列表的真实可滚动边界。
  bool _windowBaseFromHead = false;

  /// 链上轮次按 uuid 索引（渲染行 → 正文）。
  Map<String, Round> _chatRoundsByUuid = const {};

  /// 待定气泡（生成中的用户消息 / 流式插槽）的保留身份。
  static const String _kPendingRoundUuid = 'pending';

  /// 顶部收尾留白的保留身份。
  static const String _kTopSpacerUuid = 'spacer-top';

  /// 内容窗口：只有窗口内的轮次进列表（长书不再一次铺满全书）。
  final ChatWindowController _chatWindow = ChatWindowController();

  /// 当前构建里：链首有没有分支头卡片（非默认分支时才有）。
  bool _chatHasBranchHeader = false;

  /// 顶部收尾留白（顶替旧的 `padding.top`）。
  static const double _kTrailingSpacerHeight = 24;

  /// 底部占位高度 = 输入面板高 + 8（顶替旧的 `padding.bottom`）。
  double get _leadingSpacerHeight => _composerHeight + 8;

  /// 定位门面：轨道 / 侧栏跳转 / 回底按钮都只依赖它。
  late final ChatViewportController _chatLocator = ChatViewportController(
    viewport: ScrollViewport(_scrollController),
    geometry: _chatGeometry,
    window: this,
    // 滑块推到行程尽头时是最快档（轨道默认 motion 的上限 = 6.5 视口/秒，
    // 这里留一点余量做安全夹取）。
    maxVelocity: 7.5,
    postFrame: (callback) => WidgetsBinding.instance.addPostFrameCallback(
      (_) => callback(),
    ),
    vsync: this,
  );

  /// 轨道展开 / 收起的外部开关（点消息区任意处、按 Esc 收起）。
  final ChatRailHandle _railHandle = ChatRailHandle();

  /// 失效依据：轮次来源（引用+长度）/ 警告 / 代次控件 / 列宽变化时重建几何。
  ///
  /// 注意用「聊天区实际宽度」而非窗口宽度：拖拽调整右侧栏时窗口宽度不变，
  /// 但消息行高会随列宽变化，旧的实测高度应失效。
  List<Round> _lastRoundsSource = const [];
  String _lastBranchUuid = '';
  int _lastRoundsCount = 0;
  double _lastChatLayoutWidth = 0;

  /// 当前几何 / 窗口对应的「书 + 分支」身份。
  ///
  /// 换书或换分支时窗口必须整体重置：旧链的轮号范围对新链没有意义，直接沿用会
  /// 得到「窗口里一层轮次都没有」的空白页（链变短时的负 delta 就是历史根因）。
  String _indexBookUuid = '';
  String _indexBranchUuid = '';

  /// 首屏窗口「补足两屏」是否已经做过（每本书一次；换书 / 换分支重置）。
  bool _initialWindowGrown = false;

  /// 已见过的「常驻警告变更计数」（警告框增删会改变条目高度，需重测）。
  int _lastWarningsVersion = 0;

  /// 已见过的「版本树变更计数」（代次控件显隐会改变条目高度，需重测）。
  int _lastVersionsRevision = 0;

  /// 已见过的「生成中气泡」状态（待定气泡进几何，出现与消失都要重建）。
  bool _lastShowPending = false;
  bool _lastShowPendingUser = false;

  /// 已见过的生成落点轮号（刷新 / 修改轮会把它从「链尾 +1」改成目标轮号，
  /// 落点变化同样要重建几何，否则待定气泡还挂在旧位置）。
  int? _lastPendingRoundIndex;
  /// 宽屏右侧栏拖拽中的实时宽度（null = 未拖拽）。
  ///
  /// 拖动期间只对本页 setState（不触发全局 UI 设置通知），
  /// 松手时经 [UiSettingsProvider.setChatSidebarWidth] 一次落库。
  double? _dragSidebarWidth;

  /// 宽屏右侧栏开合动画控制器（0=收起，1=展开；初始 0，首帧后滑入入场）。
  late final AnimationController _sidebarController;
  late final Animation<double> _sidebarAnim;

  /// 右侧栏是否展开（以动画进度阈值 [_kSidebarOpenThreshold] 为界）。
  bool get _sidebarOpen => _sidebarController.value > _kSidebarOpenThreshold;

  @override
  void initState() {
    super.initState();
    _sidebarController = AnimationController(
      vsync: this,
      duration: _kSidebarAnimDuration,
      value: 1, // 默认展开（不依赖入场动画，避免初始隐藏导致“空白”观感）。
    );
    _sidebarAnim = CurvedAnimation(
      parent: _sidebarController,
      curve: Curves.easeOutCubic,
    );
    // 首帧后测量悬浮输入面板高度，驱动消息列表底部留白。
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _measureComposerHeight());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 打开书籍后跳转到底部，直接查看最新剧情 / 状态：
      // 书已就绪（列表点击进入）时立即执行；书晚于首帧就绪（冷启动 /
      // 异步加载）时由 build 兜底补执行（见 _ensureInitialScroll）。
      _ensureInitialScroll();
      // 加载当前书籍的世界书条目（供关键词扫描注入 System Prompt）。
      final book = context.read<BookProvider>().currentBook;
      if (book == null) return;
      context.read<WorldBookProvider>().loadEntries(book.uuid);
      // 书签轻量列表：右键菜单判重 + 顶栏角标。
      context.read<BookmarkProvider>().load(book.uuid);
      // 全自动同步节点之一：进入书籍时拉取/推送变更（非自动模式内部忽略）。
      context.read<CloudSyncProvider>().triggerSync();
    });
  }

  /// 展开 / 收起右侧栏（带动画）。
  void _setSidebarOpen(bool open) {
    if (open && _sidebarController.value < 1) {
      _sidebarController.forward();
    } else if (!open && _sidebarController.value > 0) {
      _sidebarController.reverse();
    } else {
      return; // 目标状态已是当前状态，无需刷新。
    }
    // 刷新「打开侧栏」按钮等随状态变化的 UI。
    setState(() {});
  }

  /// 打开移动端右侧状态抽屉（带动画）。
  void _openDrawer() {
    if (_drawerOpen) return;
    setState(() => _drawerOpen = true);
  }

  /// 关闭移动端右侧状态抽屉。
  void _closeDrawer() {
    if (!_drawerOpen) return;
    setState(() => _drawerOpen = false);
  }

  /// 包裹横向滑动手势识别（用于移动端抽屉开合）：
  /// - [leftward] 为 true 时左滑（从右向左）触发 [onSwipe]，false 时右滑触发；
  /// - 仅触屏指针生效；快速甩动（速度超阈值）或慢速长距离拖动（距离超阈值）均触发。
  ///
  /// ⚠️ [supportedDevices] 必须是**触屏**（与上面这条一一对应）：鼠标 / 触控笔
  /// 的横向拖动若也被本识别器抢占，就会「什么都不做」地吃掉手势——放在对话区，
  /// 那正是「鼠标拖动选中正文」的天然手势（选中区域同样监听横向拖动）。
  Widget _wrapSwipeGesture({
    required Widget child,
    required bool leftward,
    required VoidCallback onSwipe,
  }) {
    return Listener(
      onPointerDown: (event) =>
          _swipePointerIsTouch = event.kind == PointerDeviceKind.touch,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        supportedDevices: const <PointerDeviceKind>{PointerDeviceKind.touch},
        onHorizontalDragStart: (_) => _swipeDistance = 0,
        onHorizontalDragUpdate: (details) => _swipeDistance += details.delta.dx,
        onHorizontalDragEnd: (details) {
          if (!_swipePointerIsTouch) return;
          final velocity = details.primaryVelocity ?? 0;
          final distance = _swipeDistance;
          final triggered = leftward
              ? velocity < -_kSwipeVelocityThreshold ||
                    distance < -_kSwipeMinDistance
              : velocity > _kSwipeVelocityThreshold ||
                    distance > _kSwipeMinDistance;
          if (triggered) onSwipe();
        },
        child: child,
      ),
    );
  }

  /// 订阅轮次 provider 的通知（用于生成期间的贴底跟随，见 [_onRoundTick]）。
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 订阅「provider 通知」而非「重建」：流式增量不重建外壳，但必须继续驱动
    // 贴底跟随（见 [_onRoundTick] / [_autoFollowIfNeeded]）。
    final rp = context.read<RoundProvider>();
    if (!identical(rp, _tickProvider)) {
      _tickProvider?.removeListener(_onRoundTick);
      _tickProvider = rp..addListener(_onRoundTick);
    }
    _reportVisibleBook();
  }

  /// 汇报「本页（当前可见的对话页）所属书籍」，供跨书生成提示排除。
  ///
  /// 判据是**路由是否当前可见**（`ModalRoute.isCurrent`，挂在 `ModalRoute` 的
  /// 继承依赖上，被其它页面覆盖 / 返回时会重新触发本方法）：
  /// - 停留在本页 → 汇报本书 uuid：不提示「这本书正在生成」；
  /// - 进入设置 / 回首页 / 切到别的书 → 释放本页占用的书籍（带归属校验）：提示出现；
  /// - 返回本页 → 再次汇报本书 uuid：提示消失（与改动前的内嵌横幅一致）。
  ///
  /// 汇报会通知监听者（驻场岛等），因此值变化时**帧后**下发，
  /// 避免在 build 期间（本方法由依赖变化触发）markNeedsBuild。
  ///
  /// 清空（汇报 null）走 [RoundProvider.clearVisibleChatBook] 的**归属校验**：
  /// 本方法帧后下发，而路由切换（如通知跳转的 `pushReplacement`）时被替换页面的
  /// `isCurrent` 变 false 可能晚于新页面的汇报，裸清空会把新页面刚汇报的书籍一起
  /// 抹掉——表现为「经驻场岛进入正在生成的书后，岛仍提示该书正在生成」。
  /// 本页只释放自己占用的那本书，晚到的清空对已接管的新页面无副作用。
  void _reportVisibleBook() {
    final bookUuid = context.read<BookProvider>().currentBook?.uuid;
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final wanted = isCurrent ? bookUuid : null;
    if (wanted == _reportedBookUuid) return;
    // 本页此前占用（汇报为可见）的那本书：清空时的归属校验依据。
    final owned = _reportedBookUuid;
    _reportedBookUuid = wanted;
    _roundProvider ??= context.read<RoundProvider>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final round = _roundProvider;
      if (round == null) return;
      if (wanted != null) {
        round.setVisibleChatBook(wanted);
      } else if (owned != null) {
        round.clearVisibleChatBook(owned);
      }
    });
  }

  @override
  void dispose() {
    _heightFlushTimer?.cancel();
    unawaited(_flushHeights());
    _tickProvider?.removeListener(_onRoundTick);
    // 路由被*弹出*时不会先收到 isCurrent=false（与「被覆盖」不同），因此这里补一次
    // 清空；必须帧后执行：dispose 期间整棵树锁定，直接通知会触发
    // 「setState() or markNeedsBuild() called when widget tree was locked」。
    final reported = _reportedBookUuid;
    final round = _roundProvider;
    if (reported != null && round != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        round.clearVisibleChatBook(reported);
      });
    }
    _sidebarController.dispose();
    _railHandle.dispose();
    // 定位层在 ScrollController 之前销毁：它会从视口解绑监听。
    _chatLocator.dispose();
    _inputController.dispose();
    _inputFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// 打开书籍的「加载轮次 → 跳转到底部」初始化（同一本书幂等）。
  ///
  /// initState 帧末与 build 兜底两处调用：列表点击进入时 currentBook 已就绪，
  /// 首帧即执行；书籍异步加载晚于首帧就绪时，由 build 在 currentBook 变化后
  /// 补执行。跳底用瞬时模式（[_scrollToBottom] 的 animated = false），
  /// 并依赖帧末收敛循环保证懒加载列表真正到达底部。
  void _ensureInitialScroll() {
    final book = context.read<BookProvider>().currentBook;
    if (book == null || _initialScrollBookUuid == book.uuid) return;
    _initialScrollBookUuid = book.uuid;
    Future<void>.microtask(() async {
      if (!mounted) return;
      await context.read<RoundProvider>().loadRounds(book.uuid);
      if (!mounted) return;
      _scrollToBottom(animated: false);
    });
  }

  /// 滚动到底部（默认带动画；打开书籍等场景用 [animated] = false 瞬时跳转）。
  ///
  /// 消息列 `reverse: true`（**offset 0 即底部**，见 [_buildChatArea] 的说明），
  /// 目标恒为 [ScrollPosition.minScrollExtent]：它是精确边界，一次到位。
  /// 瞬时路径走定位层（窗口不在末端时先补窗口，再回 0），这样"底部"永远是
  /// **全书底部**，而不是"当前这一窗的底部"。
  void _scrollToBottom({bool animated = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (animated && _scrollController.hasClients) {
        final pos = _scrollController.position;
        final target = pos.minScrollExtent;
        if ((pos.pixels - target).abs() <= _kScrollToBottomEpsilon) return;
        pos.animateTo(
          target,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
        return;
      }
      unawaited(_chatLocator.jumpToBottom());
    });
  }

  /// 监听用户主动滚动：上翻阅读历史时暂停自动跟随，回到底部附近后恢复；
  /// 同时维护「生成结束」红点——滚动回底部即清除。
  ///
  /// 「底部」判据随 `reverse: true` 变为 `pixels <= minScrollExtent + 阈值`
  /// （见 [_isNearBottom]）。
  bool _onChatScrollNotification(ScrollNotification notification) {
    // 滚动会改变视口顶压着哪一行：帧末再读真实位置，避免布局阶段读坐标。
    _scheduleVisibleRoundSync();
    if (notification is ScrollStartNotification &&
        notification.dragDetails != null) {
      // 用户按下并开始拖动：立刻放弃进行中的定点跳转复核。
      _chatLocator.cancelPendingJump();
      // 交接锚点**不因滚动取消**：用户可能恰好在生成结束时滚动。
      // 跳转会在帧末继续执行；jumpTo 会结束当前拖动活动，不会被它吞掉。
      _scheduleNarrativeHandoffStep();
    }
    // 窗口预取：视口逼近窗口任一端时扩一页（列表只渲染窗口内轮次）。
    if (notification is ScrollUpdateNotification ||
        notification is ScrollEndNotification) {
      _maybeExpandWindow();
    }
    if (notification is ScrollEndNotification) {
      // 一次滚动结束（松手 / 惯性停止）：若交接校准还没稳定，立刻补做。
      // 「目标行缺失」的计数清零即可，**不重新武装跳到目标轮的兜底**——读者
      // 已经滚走时再跳一次目标轮，就是「生成结束后被甩到本轮头部」的另一半。
      _narrativeJumpMissingFrames = 0;
      _scheduleNarrativeHandoffStep();
    }
    if (notification is UserScrollNotification) {
      if (notification.direction != ScrollDirection.idle) {
        // 用户滚动开始（上翻阅读历史 / 向下回滚，方向随 offset 变化）：
        // 已离开底部，暂停自动跟随与补滚；回到底部附近后由 idle 分支恢复。
        // （仅靠 reverse 判断会漏掉「offset 减小时方向为 forward」的真实语义。）
        _userScrolledAway = true;
        _chatLocator.cancelPendingJump();
      } else if (_scrollController.hasClients) {
        // 滚动停止（松手/惯性结束）后若已回到底部附近 → 恢复自动跟随、清除红点。
        final pos = _scrollController.position;
        if (pos.pixels <= pos.minScrollExtent + _kAutoScrollThreshold) {
          _userScrolledAway = false;
          if (_newContentDot) {
            _newContentDot = false;
            _scheduleDotRebuild();
          }
        }
      }
    }
    return false;
  }

  /// 帧末触发重建（滚动通知可能在布局/手势分发期间触发，不宜直接 setState）。
  void _scheduleDotRebuild() {
    if (_dotRebuildScheduled) return;
    _dotRebuildScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dotRebuildScheduled = false;
      if (mounted) setState(() {});
    });
  }

  /// 本轮生成结束（无论成败）的收尾：
  /// - 用户停留在底部 → 自动跟随新内容滚到底（直接查看最新结果）；
  /// - 用户离开底部 → 显示「有新内容可滚动查看」红点，不强制滚动。
  ///
  /// 与 [CompletionNotifier]（未来系统级推送的接口）共用「本轮生成结束」这一事件：
  /// 红点即复用该事件的本地提示，未来后台推送也在此一并接入。
  void _onGenerationFinished() {
    // 帧末再判断，确保最后一块内容已完成布局、滚动范围已更新。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 用户已经主动离开底部：即使中间缩容让他暂时落进 80px 阈值，也不能
      // 把阅读位置拉回底部；正文交接锚点会负责把正在看的内容留在原处。
      if (!_userScrolledAway && _isNearBottom()) {
        _scrollToBottom();
      } else if (!_newContentDot) {
        setState(() => _newContentDot = true);
      }
    });
  }

  /// 是否已滚动到（或接近）底部（误差 [_kAutoScrollThreshold] 内视为底部）。
  ///
  /// 消息列 `reverse: true`：底部 = [ScrollPosition.minScrollExtent]。
  bool _isNearBottom() {
    if (!_scrollController.hasClients) return true;
    final pos = _scrollController.position;
    return pos.pixels <= pos.minScrollExtent + _kAutoScrollThreshold;
  }

  /// 生成期间若用户停在底部附近（未主动上翻阅读历史），帧末把消息列贴到底。
  ///
  /// 由两条路径驱动，覆盖「内容增长」与「布局变化」两类原因：
  /// - [_onRoundTick]：provider 每次通知（含每个流式增量）——外壳已不随增量
  ///   重建，跟随判定因此不能再依赖「重建顺带触发」；
  /// - 外壳重建（[_buildChatArea]）：改窗口宽度 / 侧栏宽度 / 输入面板高度等
  ///   重排场景（此前同样依赖重建触发）。
  ///
  /// `reverse: true` 之后，**贴底（pixels == minScrollExtent）时内容增长本身
  /// 就不再改变 pixels**（框架在坐标起点插入新子项，见 [_buildChatArea]），
  /// 因此这里只剩「用户停在底部 80px 以内但没到底」这一种情况：帧末一次性
  /// 拉回精确底部。仅在帧末执行 `jumpTo`（非动画），不会与用户手动滚动/动画
  /// 滚动冲突；[_autoFollowPending] 保证同一帧内多次触发只注册一次回调。
  void _autoFollowIfNeeded() {
    // 切换版本后的下一帧：视图停在父，不自动贴底（一次性跳过）。
    if (_skipAutoFollowOnce) {
      _skipAutoFollowOnce = false;
      return;
    }
    if (_autoFollowPending || !_scrollController.hasClients) return;
    final rp = context.read<RoundProvider>();
    if (!(rp.isSending || rp.showTimeline)) return;
    final pos = _scrollController.position;
    // 用户正在主动拖拽/惯性滚动，或已手动上翻阅读历史时，不强制拉回底部
    // （避免流式输出期间触屏滑动被 jumpTo 一直拽回底部）。
    if (pos.isScrollingNotifier.value || _userScrolledAway) return;
    if (pos.pixels > pos.minScrollExtent + _kAutoScrollThreshold) return;
    // 已**精确**贴底：reverse 列表的新内容不会移动 pixels，无需跳转、也不必修帧。
    if (pos.pixels <= pos.minScrollExtent + _kScrollToBottomEpsilon) return;
    _autoFollowPending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoFollowPending = false;
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.minScrollExtent);
    });
    // 该回调由「provider 通知」而非「重建」触发：显式请求一帧，避免通知未引起
    // 任何重建时回调被搁置、_autoFollowPending 卡住（与 [_scrollToBottom] 同理）。
    WidgetsBinding.instance.scheduleFrame();
  }

  /// provider 每次通知（含每个流式增量）调用：驱动贴底跟随。
  ///
  /// 流式增量不再重建外壳（见 [_ChatShellSignals]），故跟随判定必须与重建解耦；
  /// 非生成期的通知由 [_autoFollowIfNeeded] 内的开关直接短路。
  void _onRoundTick() {
    if (!mounted) return;
    _autoFollowIfNeeded();
  }

  // ---------------------------------------------------------------------------
  // 生成正文交接锚点：流式插槽 → 落库气泡
  // ---------------------------------------------------------------------------

  /// 流式气泡即将换成「等待落库」的转圈气泡前，记下生成结束后的落点。
  ///
  /// 时机必须是 `showTimeline` 的下降沿：此刻正文还在树上、尚未卸载；
  /// `isSending` 要到落库完成后的 `finally` 才变 false，等它再量就已经晚了。
  void _captureFinishLanding({
    required String bookUuid,
    required String branchUuid,
    required String? previousLastUuid,
  }) {
    // 用真实位置判「读者在不在浏览正文」，不要只看 `_userScrolledAway`：
    // 滚动通知错序 / 惯性结束都可能把这个标志清掉，但视口仍明显离底。
    if (bookUuid.isEmpty || _isNearBottom()) return;
    if (_chatRows.isEmpty) return;
    // 「正在生成的那一轮」以**渲染行**为准：收尾这一帧链已经重载，provider 里的
    // `pendingRoundIndex` 可能已清空、`nextRoundIndex` 也涨到了「链尾 +1」，与树上
    // 那几行的轮号差一；本方法其余坐标都来自同一帧的布局，用渲染行的轮号才对得上。
    final pendingRoundIndex = _chatRows.last.roundIndex;
    final region = _streamingReadingRegion(pendingRoundIndex);
    // 读者看的位置不在「正在生成的那一轮」里：他在读更早的轮次，别动他的视图
    // （那一侧的位置由列表自身的位移关系保住，不需要额外跳转）。
    if (region == null) return;
    if (region == _StreamingReadingRegion.body) {
      final beforeTop = _globalTopOf(_narrativeAnchorKey);
      if (beforeTop == null) return;
      // 落库那一帧整行缩水，正文可能被估算挤到构建范围之外：先放宽缓存，
      // 保证正式气泡这一行一定被排出来，交接才量得到正文（见 [_handoffBuildCache]）。
      _handoffBuildCache = math.max(_viewportDimension * 3, 2000);
      _pendingNarrativeAnchor = _NarrativeHandoffAnchor(
        roundIndex: pendingRoundIndex,
        bookUuid: bookUuid,
        branchUuid: branchUuid,
        beforeTop: beforeTop,
        previousLastUuid: previousLastUuid,
      );
      return;
    }
    _pendingFinishLanding = _FinishLanding(
      region: region,
      roundIndex: pendingRoundIndex,
      bookUuid: bookUuid,
      branchUuid: branchUuid,
      previousLastUuid: previousLastUuid,
    );
  }

  /// 视口**中间那一行**落在流式气泡的哪一段；不在待定轮里返回 null。
  ///
  /// 思考框在上、正文居中、正文之后的区块（推荐行动 / 状态各栏）在最下面，
  /// 三段按位置天然分开，量一次边界就能判：
  /// - 落在正文顶边之上 → 思考框（正文可能还没开始流出来）；
  /// - 落在正文里、且在「正文之后的第一个区块」之上 → 正文；
  /// - 其余（落在正文之后那些区块 / 正文下方）→ 正文之后。
  ///
  /// 取视口中间而不是视口顶：视口顶常常压在上一轮的尾巴或气泡页眉上，
  /// 读者真正在读的是整屏中间那一片。
  _StreamingReadingRegion? _streamingReadingRegion(int pendingRoundIndex) {
    final listTop = _globalTopOf(_chatListKey);
    final viewport = _viewportDimension;
    if (listTop == null || viewport <= 0) return null;
    final readingY = listTop + viewport / 2;
    if (_chatRowRegistry.roundIndexAt(readingY) != pendingRoundIndex) return null;
    final narrative = _globalBoundsOf(_narrativeAnchorKey);
    if (narrative == null || readingY < narrative.top) {
      return _StreamingReadingRegion.thinking;
    }
    final postBodyTop = _streamingPostBodyTop();
    if (postBodyTop != null && readingY >= postBodyTop) {
      return _StreamingReadingRegion.status;
    }
    if (readingY < narrative.bottom) return _StreamingReadingRegion.body;
    return _StreamingReadingRegion.status;
  }

  /// 流式正文里「正文之后的区块」的顶边（屏幕 y）；没有这类区块时返回 null。
  ///
  /// 流式期间整份原始输出都渲染在同一段 [StreamingMarkdown] 里，按空行拆成多个
  /// markdown 块；这里在**渲染树**里自上而下找第一个「正文之后的区块标题」段落
  /// （见 [AiResponseParser.isPostBodySectionHeading]），拿它的顶边当分界线 ——
  /// 不靠字符比例估算（行高与块类型相关，比例会偏）。
  ///
  /// 走渲染树而不是 Element 树：本方法在 build 期调用，`visitChildElements` 在
  /// build 期是禁止的；渲染对象的位置来自上一帧布局，与本文件其它量法
  ///（[_globalTopOf]）同一个来源。
  double? _streamingPostBodyTop() {
    final root = _narrativeAnchorKey.currentContext?.findRenderObject();
    if (root == null) return null;
    double? top;
    void visit(RenderObject node) {
      if (top != null) return;
      if (node is RenderParagraph &&
          AiResponseParser.isPostBodySectionHeading(
            node.text.toPlainText(),
          )) {
        if (node.attached && node.hasSize) {
          top = node.localToGlobal(Offset.zero).dy;
        }
        return;
      }
      node.visitChildren(visit);
    }

    visit(root);
    return top;
  }

  /// 放弃尚未落地的交接，并让已排队的帧末精修失效。
  ///
  /// [clearTarget] 为 true 时连正式气泡上的 Key 一起释放（换书 / 开新一轮）；
  /// 用户只是接手滚动时保留 Key 无妨，下一次布局自然不会再动位置。
  void _cancelNarrativeHandoff({bool clearTarget = false}) {
    _narrativeHandoffToken++;
    _pendingNarrativeAnchor = null;
    _pendingFinishLanding = null;
    // 这里在 build 期调用：直接改字段，本帧的列表就用回默认缓存。
    _handoffBuildCache = 0;
    _narrativeJumpAnchor = null;
    _narrativeJumpStalledFrames = 0;
    _narrativeJumpStableFrames = 0;
    _narrativeJumpMissingFrames = 0;
    _narrativeJumpBestDelta = double.infinity;
    _narrativeJumpNoProgressFrames = 0;
    if (clearTarget) _narrativeAnchorTargetUuid = null;
  }

  /// 落库气泡出现后：按读者收尾时读的那一段给出落点。
  ///
  /// 必须在建列表之前调用：正文交接要给本帧 itemBuilder 挂 Key；「落到本轮开头 /
  /// 最底部」这两条要等持久行建出来，所以排到帧末——`jumpToRound` / `jumpToBottom`
  /// 都会重建窗口并 `setState`，不能在 build 里直接跑。
  void _applyFinishLanding(List<Round> chatRounds) {
    final landing = _pendingFinishLanding;
    if (landing != null) {
      final round = _generatedRound(
        chatRounds,
        roundIndex: landing.roundIndex,
        previousLastUuid: landing.previousLastUuid,
      );
      if (round != null) {
        _pendingFinishLanding = null;
        // 换书 / 换分支说明读者已经离开这次生成：不跨链路跳转。
        final sameChain = landing.bookUuid == _indexBookUuid &&
            landing.branchUuid == _indexBranchUuid;
        if (sameChain) {
          final roundIndex = round.roundIndex;
          switch (landing.region) {
            case _StreamingReadingRegion.thinking:
              // 思考框落库后不存在了：回到本轮开头，读者从正文起点接着看。
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                unawaited(_chatLocator.jumpToRound(roundIndex));
              });
            case _StreamingReadingRegion.status:
              // 读者读的是正文之后那些区块：落库后它们要么被解析走、要么挪到
              // 气泡底部，所以直接落到底部看最新结果。
              _scrollToBottom(animated: false);
            case _StreamingReadingRegion.body:
              break; // 正文位置由 [_applyNarrativeHandoff] 负责。
          }
        }
      }
    }
    _applyNarrativeHandoff(chatRounds);
  }

  /// 「这次生成落地的是哪一轮」。
  ///
  /// 正常按落点轮号精确命中；收尾期间若轮号表已重排（例如投影尾号与实际落库轮号
  /// 相差一），退回「新出现的活动链末轮」——待定气泡本来就画在链尾，落库后同一行
  /// 就是最终正文。捕获时记录了旧末轮 uuid，因此写库失败、链根本没变化时不会误认。
  Round? _generatedRound(
    List<Round> chatRounds, {
    required int roundIndex,
    required String? previousLastUuid,
  }) {
    final exact = chatRounds
        .where((r) => r.roundIndex == roundIndex)
        .firstOrNull;
    if (exact != null && exact.uuid != previousLastUuid) return exact;
    final last = chatRounds.isEmpty ? null : chatRounds.last;
    return last != null && last.uuid != previousLastUuid ? last : null;
  }

  /// 落库气泡出现后，把同一轮正文接上交接 Key 并开始校准。
  ///
  /// 失败代 / 空正文没有可读正文可锚，直接放弃；书 / 分支变了说明用户已经
  /// 离开这次交接，也不做跨链路跳转。
  void _applyNarrativeHandoff(List<Round> chatRounds) {
    final anchor = _pendingNarrativeAnchor;
    if (anchor == null) return;
    final round = _generatedRound(
      chatRounds,
      roundIndex: anchor.roundIndex,
      previousLastUuid: anchor.previousLastUuid,
    );
    if (round == null) return; // 还在落库途中，等下一次 build。
    _pendingNarrativeAnchor = null;
    if (round.isError ||
        round.aiNarrative.isEmpty ||
        anchor.bookUuid != _indexBookUuid ||
        anchor.branchUuid != _indexBranchUuid) {
      _handoffBuildCache = 0; // build 期：本帧的列表就用回默认缓存。
      return;
    }
    // 过渡期读一次**当前**流式正文位置：用户可能在生成收尾的异步落库期间
    // 又滚了一段，沿用下降沿时的旧坐标会把他送回上一个阅读点。
    final liveBounds = _globalBoundsOf(_narrativeAnchorKey);
    if (liveBounds != null && !_inChatViewport(liveBounds)) {
      // 落库期间读者已经离开这段正文（多半是去读了上方的思考框）：交接作废。
      return;
    }
    final liveTop = liveBounds?.top;
    final jumpAnchor = liveTop == null
        ? anchor
        : _NarrativeHandoffAnchor(
            // 用落库行的真实轮号：待定落点偶尔会与最终链尾差一轮。
            roundIndex: round.roundIndex,
            bookUuid: anchor.bookUuid,
            branchUuid: anchor.branchUuid,
            beforeTop: liveTop,
            previousLastUuid: anchor.previousLastUuid,
          );
    _narrativeAnchorTargetUuid = round.uuid;
    _narrativeJumpAnchor = jumpAnchor;
    _narrativeJumpStalledFrames = 0;
    _narrativeJumpStableFrames = 0;
    _narrativeJumpMissingFrames = 0;
    _narrativeJumpBestDelta = double.infinity;
    _narrativeJumpNoProgressFrames = 0;
    _scheduleNarrativeHandoffStep();
  }

  /// 排一次帧末校准。
  ///
  /// 校准**不会**被 ScrollStart 取消：用户正在滚动时，`jumpTo` 会结束当前
  /// 拖动活动；若落点仍被后续布局推动，下一帧或 ScrollEnd 会继续校正。
  void _scheduleNarrativeHandoffStep() {
    if (_narrativeJumpAnchor == null || _narrativeJumpStepScheduled) return;
    _narrativeJumpStepScheduled = true;
    // 凭据：这期间交接被取消（换书 / 新一轮 / 读者滚走）就不必再补。
    final token = _narrativeHandoffToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _narrativeJumpStepScheduled = false;
      if (token != _narrativeHandoffToken) return;
      _stepNarrativeHandoff();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// 帧末按正文顶边的实际位移校准滚动偏移。
  ///
  /// reverse 列表的视觉坐标为 `y = viewportDimension + pixels - offset`：
  /// 滚动偏移增大内容**下移**，故目标为 `pixels - (afterTop - beforeTop)`。
  /// 懒加载列表的实测高度随后几帧还在收敛；如果读者仍在滚动，本次跳转也
  /// 保持有效，等下一次布局 / 滚动结束继续复核，不会因为 ScrollStart 被丢掉。
  void _stepNarrativeHandoff() {
    final anchor = _narrativeJumpAnchor;
    if (!mounted || anchor == null) return;
    if (!_scrollController.hasClients) {
      _scheduleNarrativeHandoffStep();
      return;
    }
    final position = _scrollController.position;
    final afterTop = _globalTopOf(_narrativeAnchorKey);
    if (afterTop == null) {
      _narrativeJumpMissingFrames++;
      // 正文行还没排出来（收尾那一帧整行缩水，均值估算把正式气泡挤到构建范围外）：
      // 逐帧放宽构建缓存把它排出来。这比「先跳到目标轮」温和得多——后者会把读者
      // 从正在读的那一段甩到本轮开头（正是「读正文却被甩回正文顶部」的成因），
      // 还会和随后的顶边精修互相拉扯。
      if (_narrativeJumpMissingFrames >= 2) _widenHandoffBuildCache();
      // 没有滚动通知时也可能因布局收敛补上行；保留一段有限重试。
      if (_narrativeJumpMissingFrames <= _kAnchorRefineMax * 3) {
        _scheduleNarrativeHandoffStep();
      } else {
        // 放宽到上限还量不到（超长正文）：放弃精修，也别一直占着放宽的缓存。
        _narrativeJumpAnchor = null;
        _releaseHandoffBuildCache();
      }
      return;
    }
    _narrativeJumpMissingFrames = 0;
    final delta = afterTop - anchor.beforeTop;
    if (delta.abs() < _kAnchorShiftEpsilon) {
      _narrativeJumpStableFrames++;
      if (_narrativeJumpStableFrames >= 2) {
        _narrativeJumpAnchor = null;
        _releaseHandoffBuildCache();
        return;
      }
      _scheduleNarrativeHandoffStep();
      return;
    }
    _narrativeJumpStableFrames = 0;
    // 进展守卫：偏差不再变小 = 这段正文已经回不到原处（内容缩水、落点被列表
    // 边界夹住，或与定位层的跳转复核互相拉扯）。再补下去只会让视图在两端
    // 反复横跳（「生成结束后上下跳、偶尔跳到第一轮」），确认两帧就止损。
    if (delta.abs() >= _narrativeJumpBestDelta - _kAnchorShiftEpsilon) {
      _narrativeJumpNoProgressFrames++;
      if (_narrativeJumpNoProgressFrames >= 2) {
        _narrativeJumpAnchor = null;
        _releaseHandoffBuildCache();
        return;
      }
    } else {
      _narrativeJumpBestDelta = delta.abs();
      _narrativeJumpNoProgressFrames = 0;
    }
    final target = (position.pixels - delta).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() >= _kAnchorShiftEpsilon) {
      _narrativeJumpStalledFrames = 0;
      // jumpTo 会 goIdle 并结束当前拖动/惯性；这正是「滚动中的跳转不掉」的关键。
      _scrollController.jumpTo(target);
      _scheduleNarrativeHandoffStep();
      return;
    }
    // 已到滚动边界仍对不齐：再给一帧收敛，随后止损，避免无限跳。
    _narrativeJumpStalledFrames++;
    if (_narrativeJumpStalledFrames < 3) {
      _scheduleNarrativeHandoffStep();
    } else {
      _narrativeJumpAnchor = null;
      _releaseHandoffBuildCache();
    }
  }

  /// 交接期间逐帧放宽构建缓存（上限 [_kHandoffBuildCacheMax]）。
  ///
  /// 只在「量不到正文」时加宽，量到并落定后由 [_releaseHandoffBuildCache] 收回，
  /// 所以正常滚动不吃这份构建开销。
  void _widenHandoffBuildCache() {
    final next = _handoffBuildCache <= 0
        ? math.max(_viewportDimension * 3, 2000.0)
        : math.min(_handoffBuildCache * 2, _kHandoffBuildCacheMax);
    if (next <= _handoffBuildCache) return;
    setState(() => _handoffBuildCache = next);
  }

  /// 交接结束 / 放弃：收起临时放宽的构建缓存（需要一次重建才生效）。
  void _releaseHandoffBuildCache() {
    if (_handoffBuildCache <= 0) return;
    if (!mounted) {
      _handoffBuildCache = 0;
      return;
    }
    setState(() => _handoffBuildCache = 0);
  }

  // ---------------------------------------------------------------------------
  // 阅读区几何 / 窗口：条目顺序、实测高度回填、预取扩窗
  // ---------------------------------------------------------------------------

  /// 当前书籍参与气泡展示的轮次（排除第零轮；仓储已按轮号升序）。
  ///
  /// 链还没对齐当前书时返回空：绝不能拿上一本书的轮次去建几何 / 建窗口。
  List<Round> _chatRoundsNow() {
    final provider = context.read<RoundProvider>();
    final bookUuid = context.read<BookProvider>().currentBook?.uuid ?? '';
    if (bookUuid.isEmpty || provider.loadedBookUuid != bookUuid) {
      return const [];
    }
    return provider.rounds.where((r) => r.roundIndex > 0).toList();
  }







  /// 高度缓存的存储（未初始化 / 测试里没有仓储时返回 null）。
  CacheStore? get _cacheStore =>
      AppRepositories.instanceOrNull?.stores.cache;

  /// 高度落库防抖：滚动/生成期间每帧都测，但不能每帧写库。
  void _scheduleHeightFlush() {
    _heightFlushTimer?.cancel();
    _heightFlushTimer = Timer(const Duration(milliseconds: 800), _flushHeights);
  }

  /// 把攒下的实测高度批量写进缓存（书已切换 / 未初始化则丢弃）。
  Future<void> _flushHeights() async {
    final store = _cacheStore;
    final bookUuid = _bookUuidForHeights;
    if (store == null || bookUuid.isEmpty || _pendingHeights.isEmpty) return;
    final pending = Map<String, double>.from(_pendingHeights);
    _pendingHeights.clear();
    try {
      await store.putHeights(
        bookUuid,
        pending,
        widthBucket: _heightWidthBucket,
        typeScaleBucket: _heightTypeScaleBucket,
      );
    } catch (_) {
      // 缓存写失败不影响对话，下次测量还会再攒。
    }
  }

  /// 列宽档 / 字号档 / 书变了就重新读缓存（跨档复用高度会整体错位）。
  ///
  /// 书必须参与判据：上一本书攒下的实测高度按 `轮uuid:类型` 存，同名 key 不会串
  /// 内容，但会在换书后继续沿用「另一个版式」的高度，首屏整体偏移。
  void _syncHeightBuckets(double chatWidth, String bookUuid) {
    final bookChanged = bookUuid != _bookUuidForHeights;
    _bookUuidForHeights = bookUuid;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final widthBucket = ChatHeightBucket.widthOf(chatWidth);
    final typeScaleBucket = ChatHeightBucket.typeScaleOf(scale);
    if (!bookChanged &&
        widthBucket == _heightWidthBucket &&
        typeScaleBucket == _heightTypeScaleBucket) {
      return;
    }
    if (bookChanged) {
      // 上一本书攒下的待落库高度不能再写进新书。
      _pendingHeights.clear();
    }
    _heightWidthBucket = widthBucket;
    _heightTypeScaleBucket = typeScaleBucket;
    _persistedHeights = const {};
    // 换书 / 换档后旧高度一律不可复用（跨档复用会整体错位）。
    _heightMemo.clear();
    unawaited(_loadPersistedHeights(bookUuid));
  }

  /// 读当前档位的持久化高度，读回来重建一次几何（首屏就用真高）。
  Future<void> _loadPersistedHeights(String bookUuid) async {
    final store = _cacheStore;
    if (store == null || bookUuid.isEmpty) return;
    try {
      final raw = await store.heightsOf(
        bookUuid,
        widthBucket: _heightWidthBucket,
        typeScaleBucket: _heightTypeScaleBucket,
      );
      if (!mounted) return;
      final parsed = <ChatItemKey, double>{};
      raw.forEach((key, height) {
        final parsedKey = ChatItemKey.parse(key);
        if (parsedKey != null) parsed[parsedKey] = height;
      });
      setState(() {
        _persistedHeights = parsed;
        _rebuildGeometry(_chatRoundsNow());
      });
    } catch (_) {
      // 读失败就当没有缓存（按估算值走）。
    }
  }

  /// 某一行**实测高度**回填（[ChatRowMeasure] 帧末调用）。
  ///
  /// 只认几何里的条目：几何是纵向位置的唯一权威（轨道拇指 / 进度 / 跳转落点
  /// 全读它），所以每次高度变化都要顺手通知定位层刷新。
  ///
  /// 上报的是**内容高度**（底部避让留白在测量包装之外），几何与高度缓存都只认内容。
  void _onItemMeasured(ChatItemKey key, double height) {
    // 先记一笔「本页量到过的高度」：代次切换把后续轮移出活动链后，几何重建时
    // 只能靠它把实测值找回来（`dumpMeasuredHeights` 会随着重建丢掉已移出的行）。
    // 待定气泡不算：它的身份是「这次生成」，高度不该进账本（同 [_pendingHeights]）。
    if (key.roundUuid != _kPendingRoundUuid) _heightMemo[key] = height;
    if (!_chatGeometry.updateHeight(key, height)) return;
    // 待定气泡不落库：它的身份是「这次生成」，下一轮就有真轮次了。
    if (key.roundUuid != _kPendingRoundUuid) {
      // 攒起来防抖落库（下次打开这本书直接用真高，不再先按估算跳一下）。
      _pendingHeights[key.toString()] = height;
      _scheduleHeightFlush();
    }
    _chatLocator.notifyGeometryChanged();
    // 高度变化可能让某一行跨过视口顶边；本方法本来就在帧末回调里，直接刷新。
    _syncVisibleRound();
  }

  // ---------------------------------------------------------------------------
  // 窗口宿主：定位层只通过这几个成员了解「窗口」怎么变成真实列表
  // ---------------------------------------------------------------------------

  @override
  bool windowContainsRound(int roundIndex) {
    final window = _chatWindow.window;
    return window != null && window.contains(roundIndex);
  }

  @override
  bool get windowIncludesTail => _windowIncludesTail;

  /// 当前窗口是否包含全书最新一轮。
  ///
  /// 还没有任何轮次（新书 / 刚分叉的空分支）时按「包含」处理：待定气泡就在
  /// 末尾，否则第一条流式气泡永远不显示。
  bool get _windowIncludesTail {
    final window = _chatWindow.window;
    if (window == null) return true;
    return window.includesTail(_chatWindow.totalRounds);
  }

  /// 窗口是否包含链首（决定分支头卡片 / 顶部留白是否在列表里）。
  bool get _windowIncludesHead {
    final window = _chatWindow.window;
    if (window == null) return true;
    final first = _chatGeometry.firstRoundIndex;
    return first == null || window.contains(first);
  }

  @override
  double get windowBookOffsetBase {
    // 显式轮次跳转后，以**最早渲染行**为窗口锚点：
    //   最早行顶边（全书坐标） = 基准 - 前导留白 + 最大偏移 + 视口高
    // 反解出基准。最大偏移只是当前列表的本地边界，不代表全书；它和首行一起
    // 把窗口内未构建行的估算误差关在“目标之前”——目标就是首行时误差为零。
    if (_windowBaseFromHead && _chatRows.isNotEmpty &&
        _scrollController.hasClients) {
      final position = _scrollController.position;
      if (position.hasContentDimensions && position.hasViewportDimension) {
        final firstIndex = _chatGeometry.indexOf(_chatRows.first.key);
        if (firstIndex != null) {
          final maxOffset = math.max(
            0.0,
            position.maxScrollExtent - position.minScrollExtent,
          );
          return _chatGeometry.topEdgeOf(firstIndex) +
              windowLeadingInset -
              maxOffset -
              position.viewportDimension;
        }
      }
    }
    return _windowBase;
  }

  @override
  double get windowLeadingInset => _composerHeight + 8;

  @override
  int? get visibleRoundIndex => _visibleRoundIndex;

  /// 帧末从真实渲染行刷新「视口顶部是哪一轮」。
  void _syncVisibleRound() {
    if (!mounted) return;
    final listBox =
        _chatListKey.currentContext?.findRenderObject() as RenderBox?;
    if (listBox == null || !listBox.attached || !listBox.hasSize) return;
    final next = _chatRowRegistry.roundIndexAt(
      listBox.localToGlobal(Offset.zero).dy,
    );
    if (next == _visibleRoundIndex) return;
    _visibleRoundIndex = next;
    // 只通知定位层（轨道 / 胶囊跟随刷新），不重建整页。
    _chatLocator.notifyGeometryChanged();
  }

  void _scheduleVisibleRoundSync() {
    if (_visibleRoundSyncScheduled) return;
    _visibleRoundSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibleRoundSyncScheduled = false;
      _syncVisibleRound();
    });
  }

  @override
  Future<void> rebuildWindowAround(int roundIndex) async {
    // 顶部 / 底部跳转回到默认的「最新行锚点」口径。
    _windowBaseFromHead = false;
    if (_chatWindow.window == null) return;
    if (windowContainsRound(roundIndex)) return;
    _chatWindow.rebuildAround(roundIndex);
    if (!mounted) return;
    setState(() => _rebuildGeometry(_chatRoundsNow()));
    // 等这一帧把新窗口的行建出来（高度回填后再由定位层复核落点）。
    await WidgetsBinding.instance.endOfFrame;
  }

  @override
  Future<void> rebuildWindowForJump(int roundIndex) async {
    if (_chatWindow.window == null) return;
    final isLatest = roundIndex >= (_chatGeometry.maxRoundIndex ?? roundIndex);
    if (isLatest) {
      // 最新轮仍用贴尾窗口：目标顶边只差它自己一轮，且不至于让上方历史消失。
      _windowBaseFromHead = false;
      if (!windowContainsRound(roundIndex) || !_windowIncludesTail) {
        _chatWindow.rebuildAround(roundIndex);
      }
    } else {
      _windowBaseFromHead = true;
      _chatWindow.rebuildForRoundJump(roundIndex);
    }
    if (!mounted) return;
    setState(() => _rebuildGeometry(_chatRoundsNow()));
    // 等这一帧把新窗口的行建出来（高度回填后再由定位层复核落点）。
    await WidgetsBinding.instance.endOfFrame;
  }

  @override
  void ensureWindowExpanded() {
    if (!mounted) return;
    _maybeExpandWindow();
  }

  /// 由整条活动链重建几何模型的条目顺序。
  ///
  /// **几何覆盖全书**（整条活动链 + 分支头 + 待定气泡 + 占位条目），窗口只决定
  /// 「哪些条目真的渲染」。这样进度 / 拇指 / 跳转落点说的都是全书，而不是
  /// "这一窗的进度"；窗口变化不再需要重建几何，只换渲染行。
  ///
  /// [chatRounds] 传的是**未截断**的活动链：生成期间这里会按落点轮号把它截成
  /// 「目标轮之前」的投影（见下方 `visibleRounds`）。
  void _rebuildGeometry(List<Round> chatRounds) {
    final provider = context.read<RoundProvider>();
    final showPending = provider.isSending || provider.showTimeline;
    // 生成中气泡的落点：普通新一轮 = 链尾 +1；刷新 / 修改轮 = 被重写的轮号。
    // `nextRoundIndex` 只作兜底（isSending 但落点尚未写入的极短窗口，正常不会出现）。
    final pendingRoundIndex =
        provider.pendingRoundIndex ?? provider.nextRoundIndex;
    // 生成期间视图先按「本次生成之前」投影：刷新 / 修改轮会取代目标轮及其后续轮
    //（完成后活动链本来就会截到目标轮）。待定气泡因此画在目标轮的位置，不会出现
    // 「第 N+1 轮正在生成」或旧代与新代同号并列的双气泡；普通新一轮的落点 =
    // 链尾 +1，截断天然是空操作。
    final visibleRounds = showPending
        ? [
            for (final round in chatRounds)
              if (round.roundIndex < pendingRoundIndex) round,
          ]
        : chatRounds;
    final total = visibleRounds.isEmpty ? 0 : visibleRounds.last.roundIndex;
    if (total <= 0) {
      _chatWindow.initialize(totalRounds: 0);
    } else if (!_chatWindow.isInitialized) {
      _chatWindow.initialize(
        totalRounds: total,
        heightOfWindow: (window) =>
            _estimatedWindowHeight(window, visibleRounds),
        viewportDimension: _viewportDimension,
      );
    } else {
      _chatWindow.setTotalRounds(total);
    }

    _chatRoundsByUuid = {for (final round in visibleRounds) round.uuid: round};
    final branch = provider.currentBranch;
    _chatHasBranchHeader = branch != null && branch.branchUuid.isNotEmpty;
    final showPendingUser =
        showPending && provider.pendingUserInput.isNotEmpty;
    // 待定气泡直接进几何：否则它们的高度没有账，跳转/进度的坐标会整体偏
    // 「正在生成的那段」，而且列表本地坐标与全书坐标换算就多出一段未知量。
    final pendingUserItem = showPendingUser
        ? ChatItem(
            roundUuid: _kPendingRoundUuid,
            roundIndex: pendingRoundIndex,
            kind: ChatItemKind.user,
          )
        : null;
    final pendingAiItem = showPending
        ? ChatItem(
            roundUuid: _kPendingRoundUuid,
            roundIndex: pendingRoundIndex,
            kind: ChatItemKind.ai,
          )
        : null;

    _chatItems = [
      // 顶部收尾留白（24dp）作为**一等条目**进几何：放在 `ListView.padding` 里的话
      // 它会被算进列表内容高度，跳到第 1 轮时永远差这一截（实测 24px 偏移）。
      if (visibleRounds.isNotEmpty)
        ChatItem(
          roundUuid: _kTopSpacerUuid,
          roundIndex: visibleRounds.first.roundIndex,
          kind: ChatItemKind.trailingSpacer,
          fixedHeight: _kTrailingSpacerHeight,
        ),
      if (_chatHasBranchHeader && branch != null)
        ChatItem(
          roundUuid: branch.branchUuid,
          roundIndex: branch.fatherRowIndex,
          kind: ChatItemKind.branchHeader,
          branchUuid: branch.branchUuid,
        ),
      for (final round in visibleRounds) ...[
        ChatItem(
          roundUuid: round.uuid,
          roundIndex: round.roundIndex,
          kind: ChatItemKind.user,
          hasImages: round.userImages.isNotEmpty,
        ),
        ChatItem(
          roundUuid: round.uuid,
          roundIndex: round.roundIndex,
          kind: round.isError ? ChatItemKind.failed : ChatItemKind.ai,
          hasImages: round.aiImages.isNotEmpty,
        ),
      ],
      ?pendingUserItem,
      ?pendingAiItem,
    ];
    _chatGeometry.rebuild(
      _chatItems,
      // 重建只换条目集合，实测高度必须带过去（否则每帧打回估算值）。
      // [_heightMemo] 专门兜住「这一趟已不在链上、但之前量过」的行（代次切换）。
      cache: {
        ..._persistedHeights,
        ..._heightMemo,
        ..._chatGeometry.dumpMeasuredHeights(),
      },
    );
    // 几何是同一个实例，setter 会因 identical 早退；这里显式通知一次。
    _chatLocator.notifyGeometryChanged();
  }

  /// 当前窗口对应的**渲染行**（几何条目里属于这一窗的那一段，顺序自旧到新）。
  ///
  /// 分支头只在窗口含链首时出现；待定气泡只在窗口含末轮时出现；占位条目同理
  /// （规格 §5.6）。窗口变化只影响这个切片，几何本身不动。
  List<ChatItem> _computeWindowItems() {
    if (_chatItems.isEmpty) return const [];
    final window = _chatWindow.window;
    final includesHead = _windowIncludesHead;
    final includesTail = _windowIncludesTail;
    final rows = <ChatItem>[];
    for (final item in _chatItems) {
      // 待定气泡：只在窗口贴末端时才有意义（否则会插在历史中间）。
      if (item.roundUuid == _kPendingRoundUuid) {
        if (includesTail) rows.add(item);
        continue;
      }
      if (item.kind == ChatItemKind.branchHeader) {
        if (includesHead) rows.add(item);
        continue;
      }
      if (item.isSpacer) {
        final atHead = item.kind == ChatItemKind.trailingSpacer;
        if (atHead ? includesHead : includesTail) rows.add(item);
        continue;
      }
      if (window == null || window.contains(item.roundIndex)) rows.add(item);
    }
    return rows;
  }

  /// build 阶段算一次渲染行与窗口基准（定位层在滚动/手势里只读缓存）。
  void _syncChatRows() {
    _chatRows = _computeWindowItems();
    var base = 0.0;
    if (_chatRows.isNotEmpty) {
      final index = _chatGeometry.indexOf(_chatRows.last.key);
      if (index != null) base = _chatGeometry.offsetOf(index);
    }
    _windowBase = base;
  }

  /// 窗口内的估算总高（`initialize` 判断"不足两屏就继续往前扩"用）。
  double _estimatedWindowHeight(ChatWindow window, List<Round> chatRounds) {
    var sum = 0.0;
    for (final round in chatRounds) {
      if (!window.contains(round.roundIndex)) continue;
      sum += ChatGeometry.defaultEstimates[ChatItemKind.user]!;
      sum += round.isError
          ? ChatGeometry.defaultEstimates[ChatItemKind.failed]!
          : ChatGeometry.defaultEstimates[ChatItemKind.ai]!;
    }
    return sum;
  }

  /// 视口高度（首帧布局完成前为 0）。
  double get _viewportDimension {
    if (!_scrollController.hasClients) return 0;
    final position = _scrollController.position;
    return position.hasViewportDimension ? position.viewportDimension : 0;
  }

  /// 窗口两端距视口的距离（预取判据，全书口径）。
  ({double top, double bottom}) _distanceToWindowEdges() {
    final viewport = _viewportDimension;
    if (viewport <= 0 || _chatRows.isEmpty) {
      return (top: 0, bottom: 0);
    }
    final pixels = _chatLocator.viewport.pixels;
    final base = windowBookOffsetBase - windowLeadingInset;
    final viewportTop = base + pixels + viewport;
    final viewportBottom = base + pixels;
    final firstIndex = _chatGeometry.indexOf(_chatRows.first.key);
    final lastIndex = _chatGeometry.indexOf(_chatRows.last.key);
    final windowTop =
        firstIndex == null ? viewportTop : _chatGeometry.topEdgeOf(firstIndex);
    final windowBottom =
        lastIndex == null ? viewportBottom : _chatGeometry.offsetOf(lastIndex);
    return (
      top: math.max(0, windowTop - viewportTop),
      bottom: math.max(0, viewportBottom - windowBottom),
    );
  }

  /// 滚动时按需扩窗；扩了就重建条目并刷新。
  void _maybeExpandWindow() {
    final viewport = _viewportDimension;
    if (viewport <= 0 || !_chatWindow.isInitialized) return;
    final edges = _distanceToWindowEdges();
    // 定点跳转复核期间目标必须是窗口第一行：此刻向上扩窗会把更早轮次插到目标
    // 前面，刚对齐的落点立刻被推走。向下扩窗不改变目标的“首行”身份，保留。
    final grewUp = _chatLocator.hasPendingJump
        ? false
        : _chatWindow.expandUp(
            distanceToWindowTop: edges.top,
            viewportDimension: viewport,
          );
    final grewDown = _chatWindow.expandDown(
      distanceToWindowBottom: edges.bottom,
      viewportDimension: viewport,
    );
    if (!grewUp && !grewDown) return;
    setState(() {
      _rebuildGeometry(_chatRoundsNow());
    });
  }

  /// 首屏窗口「至少撑满两屏」的补做（每本书一次，规格 §5.2）。
  ///
  /// 首帧列表还没布局，拿不到视口高度，[ChatWindowController.initialize] 只能按
  /// 轮数建窗；等第一帧量出视口后在这里补一次，否则「最近 30 轮不够两屏」的老书
  /// 一进来就会看到大半屏空白。只在窗口仍贴着末端时扩（用户已经跳走就别动）。
  void _satisfyInitialWindow() {
    if (_initialWindowGrown) return;
    final viewport = _viewportDimension;
    if (viewport <= 0 || !_chatWindow.isInitialized) return;
    _initialWindowGrown = true;
    final rounds = _chatRoundsNow();
    final grew = _chatWindow.satisfyMinimumHeight(
      heightOfWindow: (window) => _estimatedWindowHeight(window, rounds),
      viewportDimension: viewport,
    );
    if (!grew || !mounted) return;
    setState(() => _rebuildGeometry(rounds));
  }




  /// 侧栏记忆条目菜单「跳转至对应条目」：把对话区滚动到该轮气泡起点。
  ///
  /// 与轨道共用同一个定位入口（[ChatLocator.jumpToRound]），所以两者的落点口径
  /// 天然一致（规格 §13）：目标轮顶边贴视口顶；目标不在当前窗口时先重建窗口，
  /// 轮号有缺口时由定位层「向下就近取整」。
  ///
  /// - [roundIndex] 为**条目轮次**，合并条目由菜单传区间**起始轮**；
  /// - [entryAt] 是触发菜单的指针全局坐标（菜单回调契约的一部分）；定位只用轮次。
  /// - 窄屏抽屉形态下顺带收起抽屉——否则跳过去了也被抽屉盖住，等于没跳。
  void _jumpToMemoryEntry(int roundIndex, Offset entryAt) {
    _closeDrawer();
    _userScrolledAway = true;
    unawaited(
      _chatLocator.jumpToRound(roundIndex).then((moved) {
        if (moved || !mounted) return;
        context.notices.warning('第 $roundIndex 轮不在对话中，无法跳转');
      }),
    );
  }

  /// 开始一次生成：把本次应携带的图片设为「生成中」用户气泡的内容，
  /// 并复位自动跟随 / 新内容状态、滚动到底部。
  ///
  /// 供 发送 / 修改并重新提问 / 重新生成（含失败条目）等所有生成入口复用，
  /// 确保「生成一开始气泡就带图片」。不触碰待发送附件 [_pendingImages]
  /// （发送方由调用处自行清空，其它场景保留未发送的图片）。
  void _startGeneration({required List<String> images}) {
    setState(() => _sendingImages = List.of(images));
    _userScrolledAway = false;
    _newContentDot = false;
    _scrollToBottom();
  }

  /// 结束一次生成：清空「生成中」气泡图片占位，并对底部滚动 / 红点统一收尾。
  void _endGeneration() {
    if (mounted) setState(() => _sendingImages.clear());
    _onGenerationFinished();
  }

  /// 双击「推荐下一步」选项：把条目内容写入主输入框（**不发送**，仅便于用户
  /// 继续编辑）。
  ///
  /// 落点规则见 [insertTextIntoValue]：空输入直接置入 / 无光标追加到末尾 /
  /// 有光标在光标处插入；写入后聚焦输入框，光标落在插入内容之后。
  void _insertRecommendedAction(String text) {
    if (text.isEmpty) return;
    _inputController.value = insertTextIntoValue(_inputController.value, text);
    _inputFocus.requestFocus();
  }

  /// 发送入口：处于「临时用途」（灰条）时提交该用途，否则发送新一轮。
  ///
  /// 两条路径都先翻译成 [RoundSendIntent]，再交给 `RoundProvider.sendIntent`——
  /// 与「预览请求体」（[_previewRequestBody]）**同一份意图**，预览给出的就是这里
  /// 真正会发出的请求体。
  Future<void> _send() async {
    final mode = _inputMode;
    if (mode != null) {
      await _submitInputMode(mode);
      return;
    }
    final input = _inputController.text.trim();
    if (input.isEmpty) return;
    final book = context.read<BookProvider>().currentBook;
    if (book == null) return;
    final roundProvider = context.read<RoundProvider>();
    // 生成期间防重复提交（输入框 onSubmitted 回车也可能触发 _send）。
    if (roundProvider.isSending) return;

    // 发送：先把待发送图片上屏到「生成中」用户气泡，同时立即清空输入框附件。
    final images = List<String>.from(_pendingImages);
    _startGeneration(images: images);
    setState(() => _pendingImages.clear());
    _inputController.clear();

    final ok = await roundProvider.sendIntent(
      intent: RoundSendIntent.newRound(userInput: input, images: images),
      book: book,
    );

    if (!ok && mounted && roundProvider.error != null) {
      // 请求失败已以「失败条目」气泡落库（用户输入 + 红框），不再弹消息提示；
      // 仅当失败条目落库也失败时才恢复输入并提示错误兜底。
      _inputController.text = input;
      context.notices.error(
        '请求失败：${roundProvider.error ?? '未知错误'}',
        dwell: const Duration(seconds: 4),
      );
    }
    _endGeneration();
  }

  /// 当前状态下按发送键**会提交的发送意图**（与 [_send] / [_submitInputMode] 同源）。
  ///
  /// 预览请求体用它取「此刻若点击发送」的真实意图：灰条用途（修改并重新提问 /
  /// 按意见修改）与普通新一轮各自成立，不会退化成「普通新一轮的镜像」。
  RoundSendIntent _currentSendIntent() {
    final text = _inputController.text.trim();
    final images = List<String>.from(_pendingImages);
    final mode = _inputMode;
    return mode == null
        ? RoundSendIntent.newRound(userInput: text, images: images)
        : mode.buildIntent(text: text, images: images);
  }

  // ---------------------------------------------------------------------------
  // 输入框「临时用途」（灰条）：一次借主输入框输入并提交的会话
  // ---------------------------------------------------------------------------

  /// 进入输入框的一次「临时用途」：把 [text] / [images] 载入主输入框并亮出灰条。
  ///
  /// 载入即替换当前草稿与待发送附件（退出用途时一并清空，不保留旧草稿）。
  /// **后续形态（如「按要求修改」）的接入点**：构造 [ComposerInputMode] 后
  /// 调用本方法即可，其余（提交 / 退出 / 灰条 UI）由本页统一处理。
  void _enterInputMode(
    ComposerInputMode mode, {
    required String text,
    List<String> images = const [],
  }) {
    setState(() {
      _inputMode = mode;
      _pendingImages
        ..clear()
        ..addAll(images);
    });
    _inputController.value = TextEditingValue(
      text: text,
      // 光标落在末尾，便于直接续写。
      selection: TextSelection.collapsed(offset: text.length),
    );
    _inputFocus.requestFocus();
  }

  /// 收起灰条，并把输入框与待发送附件清回空草稿。
  ///
  /// 三处收尾共用，形态因此不会漂移：用户按删除键退出（[_exitInputMode]）、
  /// 用途已失效、用途已提交上屏（[_submitInputMode]）。灰条一旦失去意义就立刻
  /// 消失，输入框口径与普通发送一致（[_send]）。
  void _clearInputMode() {
    setState(() {
      _inputMode = null;
      _pendingImages.clear();
    });
    _inputController.clear();
  }

  /// 退出当前「临时用途」（灰条右侧删除键）：灰条消失，输入框与待发送附件
  /// 一并清空，回到普通发送。
  void _exitInputMode() {
    if (_inputMode == null) return;
    _clearInputMode();
    _inputFocus.requestFocus();
  }

  /// 提交当前「临时用途」：意图交 [RoundProvider.sendIntent] 实发。
  ///
  /// **提交即消费**：气泡上屏的同一帧收起灰条、清空输入框与待发送附件，不等生成
  /// 收尾（与普通发送同一口径，见 [_send]）。
  ///
  /// 未被消费（如尚未选书）时灰条与编辑内容保留；用途已失效（目标轮次 / 失败条目
  /// 已被删除）则收起灰条并提示——与「预览请求体」同一判定，
  /// 见 [ComposerInputMode.guard] 与 [RoundProvider.validateSendIntent]。
  ///
  /// **灰条用途一律直接上屏、不弹二次确认**：用户已用一次「进入用途 + 填写 +
  /// 按发送」表达了明确意图，再拦一道确认只是多一次点击（需要确认的是
  /// 「重新生成」这类不经输入框的破坏性入口，见 `_handleRefreshRound`）。
  Future<void> _submitInputMode(ComposerInputMode mode) async {
    final text = _inputController.text.trim();
    final roundProvider = context.read<RoundProvider>();
    if (text.isEmpty || roundProvider.isSending) return;
    final images = List<String>.from(_pendingImages);
    final intent = mode.buildIntent(text: text, images: images);
    final book = context.read<BookProvider>().currentBook;
    if (book == null) {
      context.notices.warning('尚未选择书籍');
      return;
    }
    // 用途失效（目标轮次 / 失败条目已不在）→ 收起灰条并提示，不发出请求。
    final invalid = _intentInvalidReason(mode, intent, roundProvider);
    if (invalid != null) {
      context.notices.warning(invalid);
      if (!mounted) return;
      _clearInputMode();
      return;
    }
    // 重新生成开始即把本次应携带的图片送入「生成中」用户气泡；用途至此已被消费：
    // **气泡上屏的同一帧**就收起灰条、清空输入与待发送附件——与普通发送同一口径
    //（[_send] 也在发请求前清空）。生成期间输入框一律为空，预览按钮的停用前提
    //（见 `_buildChatArea`）据此成立；顺带避免「生成期间用户新写的草稿」被收尾误清。
    _startGeneration(images: _bubbleImagesFor(intent, roundProvider));
    _clearInputMode();

    final ok = await roundProvider.sendIntent(intent: intent, book: book);
    if (!ok && mounted && roundProvider.error != null) {
      // 与普通发送同一兜底（仅「失败条目落库也失败」时会走到）：把编辑内容还回
      // 输入框并提示，别让用户填的东西凭空消失。灰条不恢复——重写路径此时已删掉
      // 目标轮次，要重来请走失败条目的「修改并重新提问」。
      _inputController.text = text;
      context.notices.error(
        '请求失败：${roundProvider.error ?? '未知错误'}',
        dwell: const Duration(seconds: 4),
      );
    }
    _endGeneration();
  }

  /// 意图当前是否可提交 / 可预览；返回提示文案（null = 可以）。
  ///
  /// **实发与预览共用**：灰条用途在预览时同样按这条判定提示，不会一边说
  /// 「该轮次已不存在」另一边照发。
  String? _intentInvalidReason(
    ComposerInputMode? mode,
    RoundSendIntent intent,
    RoundProvider roundProvider,
  ) =>
      mode?.guard?.call(roundProvider) ??
      roundProvider.validateSendIntent(intent);

  /// 生成期间「生成中」用户气泡应展示的图片。
  ///
  /// 修改轮的新版本沿用**被重写轮的原图**（与落库 / 请求一致），其余用途 =
  /// 本次提交的附件。
  List<String> _bubbleImagesFor(
    RoundSendIntent intent,
    RoundProvider roundProvider,
  ) {
    if (intent.kind != RoundSendKind.rewriteByOpinion) return intent.images;
    final target = roundProvider.rounds
        .where((r) => r.roundIndex == intent.targetRoundIndex)
        .firstOrNull;
    return target?.userImages ?? const [];
  }

  /// 用户气泡「修改并重新提问」：把该轮输入（识图模型含图片）载入输入框、
  /// 灰条亮起；按发送键后删除该轮及后续所有轮次，再以修改后的输入重新生成。
  void _startEditAndReAsk(Round round) {
    final ai = context.read<AiSettingsProvider>();
    _enterInputMode(
      ComposerInputMode(
        label: '修改并重新提问（第 ${round.roundIndex} 轮）',
        buildIntent: ({required text, required images}) =>
            RoundSendIntent.reaskRound(
          targetRoundIndex: round.roundIndex,
          userInput: text,
          images: images,
        ),
        guard: _roundAliveGuard(round),
      ),
      text: round.userInput,
      // 非识图模型不携带图片：与发送路径的能力门控一致。
      images: ai.supportsVision ? round.userImages : const [],
    );
  }

  /// AI 气泡「按意见修改」：灰条亮起、输入框留空（只填意见）；按发送键后
  /// 删除该轮及后续所有轮次，并以该意见重写第 N 轮（新增一代，旧代可切回）。
  ///
  /// 与「重新生成 / 修改并重新提问」共用同一灰条形态与同一「重写」骨架，差别只在
  /// 提交动作把输入框文本当作**修改意见**（不落库）。
  void _startModifyByOpinion(Round round) {
    _enterInputMode(
      ComposerInputMode(
        label: '按意见修改（第 ${round.roundIndex} 轮）',
        buildIntent: ({required text, required images}) =>
            RoundSendIntent.rewriteByOpinion(
          targetRoundIndex: round.roundIndex,
          opinion: text,
          // 意见附带的图片仅进本次请求（不落库）。
          images: images,
        ),
        guard: _roundAliveGuard(round),
      ),
      // 只填意见：原输入已在历史里（该轮自身会作为最后一轮历史提交给 AI）。
      text: '',
    );
  }

  /// 目标轮次是否仍在会话中（含被删除 / 被替换）：失效时给出统一提示。
  ///
  /// 身份是代 uuid：R3 起 `Round.id` 是遗留字段（恒为 null），拿它比较会让守卫
  /// 永远判定「该轮次已不存在」，把「修改并重新提问」「按意见修改」的提交静默拦掉。
  ComposerIntentGuard _roundAliveGuard(Round round) => (roundProvider) =>
      round.uuid.isNotEmpty &&
              roundProvider.rounds.any((r) => r.uuid == round.uuid)
          ? null
          : '该轮次已不存在，已退出修改';


  /// 打开平台文件选择器导入图片（仅识图模型可用）。
  ///
  /// 校验大小上限并去重落盘，成功后加入当前待发送附件；失败/超限给出提示。
  Future<void> _importImages() async {
    final ai = context.read<AiSettingsProvider>();
    if (!ai.supportsVision) return;
    final service = context.read<ImageImportService>();
    setState(() {
      _isImportingImages = true;
      _importDone = 0;
      _importTotal = 0;
    });
    try {
      final result = await service.importImages(
        sizeLimitMb: ai.maxImageSizeMB,
        convertJpgToJpeg: ai.convertJpgToJpeg,
        onProgress: (done, total) {
          if (!mounted) return;
          setState(() {
            _importDone = done;
            _importTotal = total;
          });
        },
      );
      if (!mounted) return;
      if (result.paths.isNotEmpty) {
        setState(() => _pendingImages.addAll(result.paths));
        _reviveImages(result.paths);
      }
      if (result.warnings.isNotEmpty) {
        context.notices.warning(result.warnings.join('\n'), copyable: true);
      }
    } finally {
      if (mounted) {
        setState(() {
          _isImportingImages = false;
          _importDone = 0;
          _importTotal = 0;
        });
      }
    }
  }

  /// 从待发送附件中移除一张图片。
  void _removePendingImage(String relPath) {
    setState(() => _pendingImages.remove(relPath));
  }

  /// 图片"再添加复活"：若 [paths] 命中待推送删除墓碑，取消删除意图。
  ///
  /// 供导入 / 拖拽 / 粘贴保存后调用；复用 [ImageRevivalService] 便于测试注入。
  void _reviveImages(Iterable<String> paths) {
    final revival = context.read<ImageRevivalService>();
    for (final rel in paths) {
      revival.revive(rel);
    }
  }

  /// 从剪贴板粘贴到输入框：文本插入光标处；图片按识图门控加入待发送附件。
  ///
  /// 供 Ctrl+V 与右键菜单「粘贴」复用（见 [textFieldContextMenuBuilder]），
  /// 统一走 [pasteIntoTextInput] 处理文本 / 图片与超限 / 非识图提示。
  Future<void> _pasteFromClipboard() async {
    final service = context.read<ClipboardPasteService>();
    final ai = context.read<AiSettingsProvider>();
    // 先取通知中心，避免异步后使用失效的 context。
    final notices = context.notices;
    await pasteIntoTextInput(
      service: service,
      controller: _inputController,
      acceptImages: ai.supportsVision,
      imageSizeLimitMb: ai.maxImageSizeMB,
      convertJpgToJpeg: ai.convertJpgToJpeg,
      onImageAdded: (rel) {
        if (mounted) setState(() => _pendingImages.add(rel));
        _reviveImages([rel]);
      },
      onNotice: (msg) =>
          notices.info(msg, dwell: const Duration(seconds: 2)),
    );
  }

  // ---------------------------------------------------------------------------
  // Windows 拖拽导入
  // ---------------------------------------------------------------------------
  void _onDragEntered() => setState(() => _dragTargeted = true);

  void _onDragExited() => setState(() => _dragTargeted = false);

  /// 拖拽文件到输入区：按大小上限校验并以哈希去重保存（仅识图模型）。
  Future<void> _onDragDone(DropDoneDetails details) async {
    _onDragExited();
    final ai = context.read<AiSettingsProvider>();
    if (!ai.supportsVision) return;
    final files = details.files;
    if (files.isEmpty) return;
    final maxBytes = ai.maxImageSizeMB * 1024 * 1024;
    setState(() {
      _isImportingImages = true;
      _importDone = 0;
      _importTotal = files.length;
    });
    final saved = <String>[];
    final warnings = <String>[];
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      try {
        final file = File(f.path);
        final size = await file.length();
        if (size > maxBytes) {
          warnings.add(
            '「${f.name}」超过 ${ai.maxImageSizeMB}MB，请压缩后重试。',
          );
        } else {
          final bytes = await file.readAsBytes();
          saved.add(
            await ImageStore.saveBytes(
              bytes,
              filename: f.path,
              convertJpgToJpeg: ai.convertJpgToJpeg,
            ),
          );
        }
      } catch (e) {
        warnings.add('「${f.name}」导入失败：$e');
      }
      if (mounted) {
        setState(() {
          _importDone = i + 1;
          _importTotal = files.length;
        });
      }
    }
    if (!mounted) return;
    _reviveImages(saved);
    setState(() {
      _pendingImages.addAll(saved);
      _isImportingImages = false;
    });
    if (warnings.isNotEmpty) {
      context.notices.warning(warnings.join('\n'), copyable: true);
    }
  }

  /// 桌面端（Windows）把输入卡包进拖拽目标；其它平台原样返回。
  Widget _dropTargetWrap(Widget child) {
    if (!Platform.isWindows) return child;
    return Stack(
      children: [
        DropTarget(
          onDragEntered: (_) => _onDragEntered(),
          onDragExited: (_) => _onDragExited(),
          onDragDone: _onDragDone,
          child: child,
        ),
        if (_dragTargeted)
          Positioned.fill(child: _DragToImportHint()),
      ],
    );
  }

  /// 「重新生成」——气泡底部按钮 / 气泡右键菜单 / 失败条目都走这一处：
  /// 二次确认（[showRefreshRoundConfirmDialog]，文案统一、不喊「丢失后续内容」）→
  /// 以该轮输入在**同轮号**新增一代（旧代留在版本树，代次控件可切回）。
  ///
  /// 生成期间视图按目标轮截断（见 [_rebuildGeometry]），待定气泡画在第 N 轮原本的
  /// 位置；不会再先冒出「第 N+1 轮正在生成」、停止后才并回第 N 轮。
  ///
  /// [round] 只作载体：轮号 / 输入 / 图片是它真正被读的三项（失败条目也把它当载体）。
  Future<void> _handleRefreshRound(Round round) async {
    final ok = await showRefreshRoundConfirmDialog(context, round.roundIndex);
    if (!ok || !mounted) return;
    final book = context.read<BookProvider>().currentBook;
    if (book == null) return;
    // 重新生成开始即把该轮图片送入「生成中」用户气泡。
    _startGeneration(images: round.userImages);
    await context.read<RoundProvider>().refreshRound(round, book: book);
    _endGeneration();
  }


  /// 切换当前轮的版本（`← / →`）：**直接切换，不弹任何提示**。
  ///
  /// 「视图停在控件」：切换可能改写**整条活动链**（切回有后续轮的代，后面的轮次
  /// 会随父代回来），所以这里只登记一次锚点；真正的补偿在下一帧构建期按书坐标
  /// 算好、在布局阶段落地（见 [_applyVersionAnchor]），帧末再用控件实位精修
  /// （见 [_holdVersionAnchor]）；同时跳过一帧自动贴底。
  ///
  /// 切换在途时忽略重复点击：两次切换会互相覆盖锚点，第二次还会因为目标已经
  /// 是「当前代」而误报「切换失败」。
  Future<void> _switchVersion(int roundIndex, {required bool forward}) async {
    if (_versionSwitchInFlight) return;
    final rp = context.read<RoundProvider>();
    final info = rp.versionInfoFor(roundIndex);
    final target = forward ? info?.nextUuid : info?.prevUuid;
    if (target == null) return;
    _pendingVersionAnchor = _captureVersionAnchor(roundIndex);
    _skipAutoFollowOnce = true;
    _versionSwitchInFlight = true;
    try {
      final switched = await rp.switchRoundVersion(
        roundIndex,
        forward: forward,
      );
      if (!mounted) return;
      if (!switched) {
        _pendingVersionAnchor = null;
        context.notices.warning('切换失败，请稍后重试');
      }
    } finally {
      _versionSwitchInFlight = false;
    }
  }

  /// 代次控件的稳定 Key（同一轮复用；供切换前后做位置补偿）。
  GlobalKey _stepperKeyFor(int roundIndex) =>
      _stepperKeys.putIfAbsent(roundIndex, () => GlobalKey());

  double? _globalTopOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return null;
    return box.localToGlobal(Offset.zero).dy;
  }

  /// 某个已挂载部件在屏幕上的上下边（未挂载 / 未布局时为 null）。
  ({double top, double bottom})? _globalBoundsOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    final top = box.localToGlobal(Offset.zero).dy;
    return (top: top, bottom: top + box.size.height);
  }

  /// 这段内容是否与消息列视口相交（= 读者此刻看着的正是它）。
  ///
  /// 交接锚点只该服务「读者看着正文、落库换行把正文推走」这一种情况。内容完全
  /// 在视口之外时不值得交接：此时把正文拽回原处等于一次没有理由的跳转
  /// （典型场景：读者展开思考框、正读上方的思考内容，正文早被顶到屏幕下方）。
  bool _inChatViewport(({double top, double bottom})? bounds) {
    if (bounds == null) return false;
    final listTop = _globalTopOf(_chatListKey);
    final viewport = _viewportDimension;
    if (listTop == null || viewport <= 0) return false;
    return bounds.bottom > listTop && bounds.top < listTop + viewport;
  }

  /// 记下切换 / 删代前的滚动锚点：控件实位 + **书坐标**（几何偏移 / 窗口基准）。
  ///
  /// 书坐标那条在切换后仍然有效（控件可能已被后续轮推出构建范围，量不到了）；
  /// 控件实位那条留给帧末精修。首行锚点口径（显式轮次跳转后，见
  /// [_windowBaseFromHead]）的基准掺了懒加载估算边界，几何算不准，这时只保留
  /// 控件一条路（与改造前行为一致）。
  _VersionSwitchAnchor? _captureVersionAnchor(int roundIndex) {
    final round = context
        .read<RoundProvider>()
        .rounds
        .where((r) => r.roundIndex == roundIndex)
        .firstOrNull;
    if (round == null) return null;
    final stepperKey = _stepperKeyFor(roundIndex);
    return _VersionSwitchAnchor(
      roundIndex: roundIndex,
      roundUuidBefore: round.uuid,
      stepperKey: stepperKey,
      beforeTop: _globalTopOf(stepperKey),
      beforeOffset: _windowBaseFromHead ? null : _anchorRowOffsetAt(roundIndex),
      beforeBase: windowBookOffsetBase,
      beforePixels: _scrollController.hasClients
          ? _scrollController.position.pixels
          : 0,
    );
  }

  /// 该轮 **AI 行底边距书底** 的偏移（几何口径；`null` = 这一轮不在几何里）。
  ///
  /// 代次控件在 AI 气泡 footer 里贴着气泡底边，所以「AI 行底边」就是控件在书中
  /// 位置的稳定代理：正文变长变短它都不动（条目是底部锚定的），只有它**后面**
  /// （更新一侧）的轮次增减 / 长高才会改变它。
  double? _anchorRowOffsetAt(int roundIndex) {
    final index = _chatGeometry.indexOfRound(roundIndex);
    if (index == null) return null;
    // 同一轮的条目固定是「user 行 + ai/failed 行」，见 [_rebuildGeometry]。
    final anchorIndex = index + 1;
    if (anchorIndex >= _chatGeometry.itemCount) return null;
    final row = _chatGeometry.items[anchorIndex];
    if (row.roundIndex != roundIndex) return null;
    if (row.kind != ChatItemKind.ai && row.kind != ChatItemKind.failed) {
      return null;
    }
    return _chatGeometry.offsetOf(anchorIndex);
  }

  /// 新的活动链落地那一帧：把锚点换算成滚动补偿，交给布局阶段落地。
  ///
  /// 为什么在 build 里做：`loadRounds` 的通知刚发出去，新几何要等这一帧的 build
  /// 才建出来。登记完由 [ReadingAnchorScrollPhysics] 在**同一帧布局**里补进
  /// `pixels`，所以不会先闪一帧「新的最底部」。
  void _applyVersionAnchor() {
    final anchor = _pendingVersionAnchor;
    if (anchor == null) return;
    // 新链还没落地（切换还在路上）：等下一帧，别把补偿提前用掉。
    final round = context
        .read<RoundProvider>()
        .rounds
        .where((r) => r.roundIndex == anchor.roundIndex)
        .firstOrNull;
    if (round == null || round.uuid == anchor.roundUuidBefore) return;

    _pendingVersionAnchor = null;
    final beforeOffset = anchor.beforeOffset;
    if (beforeOffset != null && !_windowBaseFromHead) {
      final afterOffset = _anchorRowOffsetAt(anchor.roundIndex);
      if (afterOffset != null) {
        // 行底边偏移的变化 = 该行**更新一侧**内容的增减；窗口基准的变化再补一次，
        // 「窗口没吃到新行」时两者正好抵消（推导见 [_anchorPixelsFor]）。
        final shift = (afterOffset - beforeOffset) +
            (anchor.beforeBase - windowBookOffsetBase);
        final requestId = _scrollLockAnchor.request(
          shift: shift,
          // 同一次内容变化：新链尾部行的长高已经算进 afterOffset，别再让阅读
          // 锚定按「视口下方长高」补第二遍。
          suppressAnchorGrowth: true,
        );
        // 这一帧若没有尺寸变化，请求不会被取走：帧末撤销，别漏到以后的布局里。
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _scrollLockAnchor.discard(requestId);
        });
      }
    }
    _holdVersionAnchor(anchor);
  }

  /// 帧末把代次控件放回切换前的位置。
  ///
  /// 两条路：
  /// - 控件还挂着 → 直接量它的全局 y（最准，不受任何估算影响）；
  /// - 控件量不到（被整段回来的后续轮推出 `cacheExtent`）→ 用**书坐标**反推目标
  ///   偏移：几何随行实测逐帧收敛，能自己纠回来。
  ///
  /// 每帧都按当时的真实位置重算（懒加载列表的高度随后几帧还在收敛），最多
  /// [_kAnchorRefineMax] 帧——与本文件既有的「帧末复查 + 补滚」做法一致。
  /// 补偿受列表边界约束：下方内容不够时钳在端点，控件不会被推得更远。
  void _holdVersionAnchor(_VersionSwitchAnchor anchor) {
    if (anchor.beforeTop == null && !anchor.hasGeometryAnchor) return;
    var attempt = 0;
    void step() {
      if (!mounted || !_scrollController.hasClients) return;
      final position = _scrollController.position;
      final afterTop = _globalTopOf(anchor.stepperKey);
      final beforeTop = anchor.beforeTop;
      double? target;
      if (afterTop != null && beforeTop != null) {
        // reverse: true 下视觉坐标为 `y = viewportDimension + pixels − offset`：
        // 滚动偏移增大内容**下移**，故取 `pixels − delta`。
        final delta = afterTop - beforeTop;
        if (delta.abs() >= _kAnchorShiftEpsilon) {
          target = position.pixels - delta;
        }
      } else {
        target = _anchorPixelsFor(anchor);
      }
      if (target != null) {
        _scrollController.jumpTo(
          target.clamp(position.minScrollExtent, position.maxScrollExtent),
        );
      }
      if (++attempt < _kAnchorRefineMax) {
        WidgetsBinding.instance.addPostFrameCallback((_) => step());
        WidgetsBinding.instance.scheduleFrame();
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => step());
    WidgetsBinding.instance.scheduleFrame();
  }

  /// 按书坐标反推「代次控件切换前所在位置」对应的滚动偏移。
  ///
  /// `reverse` 下视觉纵向位置 = `(窗口基准 − 前导留白) + pixels + 视口高 − 条目
  /// 底边距书底的偏移`；让它保持不变，滚动偏移的变化量正好就是
  /// `该行底边偏移的变化 + 窗口基准的变化`。正文变长变短不影响结果——控件贴的是
  /// AI 行**底边**。
  double? _anchorPixelsFor(_VersionSwitchAnchor anchor) {
    final beforeOffset = anchor.beforeOffset;
    if (beforeOffset == null || _windowBaseFromHead) return null;
    final afterOffset = _anchorRowOffsetAt(anchor.roundIndex);
    if (afterOffset == null) return null;
    return anchor.beforePixels +
        (afterOffset - beforeOffset) +
        (anchor.beforeBase - windowBookOffsetBase);
  }

  /// 本轮 AI 气泡的代次控件（null = 单代 / 无版本信息 → 不显示）。
  Widget? _versionStepperFor(int roundIndex) {
    final rp = context.read<RoundProvider>();
    final info = rp.versionInfoFor(roundIndex);
    if (info == null || !info.switchable) return null;
    return RoundVersionStepper(
      key: _stepperKeyFor(roundIndex),
      current: info.currentSerial,
      latest: info.latestSerial,
      enabled: !rp.isSending,
      tooltip: '第 ${info.currentSerial ?? '临时'} 代 / 最新第 ${info.latestSerial} 代',
      onPrev: info.prevUuid == null
          ? null
          : () => _switchVersion(roundIndex, forward: false),
      onNext: info.nextUuid == null
          ? null
          : () => _switchVersion(roundIndex, forward: true),
    );
  }



  /// 查看指定轮次的 RAW 数据（请求 JSON + AI 返回三块）。
  ///
  /// RAW 是**本机内存**数据（按「代」保存，换书即清理）：能取到就开对话框，
  /// 取不到也**不隐藏入口**，而是明确告知原因（入口消失比没数据更让人困惑）。
  void _showRawDialog(Round round) {
    final exchanges = context.read<RoundProvider>().rawExchangesFor(round.uuid);
    if (exchanges == null) {
      context.notices.info(
        '本轮暂无 RAW 记录：RAW 只保留本次运行捕获的请求 / 返回'
        '（重开应用或换书后不再保留）。',
      );
      return;
    }
    showRawDataDialog(context, exchanges: exchanges);
  }


  /// 预览「此刻若发送将实际发出」的请求体（不发送、无副作用）。
  ///
  /// 按**当前状态下的发送意图**（普通新一轮，或灰条用途）交给
  /// [RoundProvider.previewRequestBody]：与实发共用同一份组装与同一批执行器，
  /// 得到的就是此刻点击发送真正会发出的首帧请求体（灰条、无灰条、输入为空都
  /// 如实反映——不可发送时发送键本身已置灰，这里不再另加提示）。
  ///
  /// 与 RAW 对话框共用以「仅请求体」模式展示（图片 data URL 折叠为占位符），
  /// 并列出后续**可能**发出的帧（仅增量字段）。
  Future<void> _previewRequestBody() async {
    if (_isPreviewing) return;
    final book = context.read<BookProvider>().currentBook;
    if (book == null) {
      context.notices.warning('尚未选择书籍');
      return;
    }
    final roundProvider = context.read<RoundProvider>();
    final intent = _currentSendIntent();
    // 用途已失效（目标轮次 / 失败条目不在）→ 与实发同一句提示。
    final invalid = _intentInvalidReason(_inputMode, intent, roundProvider);
    if (invalid != null) {
      context.notices.warning(invalid);
      return;
    }
    setState(() => _isPreviewing = true);
    try {
      final preview = await roundProvider.previewRequestBody(
        intent: intent,
        book: book,
      );
      if (!mounted) return;
      showRawDataDialog(
        context,
        exchanges: [RawExchange(requestBody: preview.firstFrameJson)],
        previewRequestOnly: true,
        subsequentFrames: preview.subsequentFrames,
      );
    } catch (e) {
      if (!mounted) return;
      context.notices.error('预览失败：$e');
    } finally {
      if (mounted) setState(() => _isPreviewing = false);
    }
  }

  void _onViewSidebar(Round round) {
    final rounds = context.read<RoundProvider>().rounds;
    final latest = rounds.isEmpty ? null : rounds.last;
    context.read<SidebarProvider>().showRound(round, latest);
    if (_isWide) {
      // 宽屏：若右侧栏已收起则带动画打开。
      if (!_sidebarOpen) {
        _setSidebarOpen(true);
      }
    } else if (!_drawerOpen) {
      _openDrawer();
    }
  }

  Future<void> _handleDelete(Round round) async {
    final choice = await showDeleteRoundDialog(context, round);
    if (choice == null || !mounted) return;
    await context.read<RoundProvider>().deleteRound(
      round,
      deleteFollowing: choice == DeleteRoundChoice.all,
    );
  }

  /// 「删除此代」：删掉本轮**当前这一代**（及其分支后代），并自动切换到相邻存活代
  /// （优先前一代；第一代被删则切换后面一代）。序号不重排，「最新第 y 代」取存活
  /// 最大号，左右箭头按有无相邻代置灰——这是删除后的主要 UI 反馈。
  ///
  /// 入口只在 ≥2 存活代时出现（见 [_canDeleteGeneration]）；此处仍做守卫——菜单
  /// 开着的期间版本树可能已变化（或在途生成），此时按「不可操作」给出悬浮提示，
  /// **不做任何删除**（含「特殊手段触发」的路径）。
  Future<void> _handleDeleteGeneration(Round round) async {
    final rp = context.read<RoundProvider>();
    final info = rp.versionInfoFor(round.roundIndex);
    if (info == null || info.currentUuid == null) return;
    if (info.aliveCount < 2) {
      context.notices.warning('唯一代不可删除，请删除此轮。');
      return;
    }
    if (rp.isSending) {
      context.notices.warning('正在生成中，暂不可删除此代。');
      return;
    }
    final confirmed = await showDeleteGenerationConfirmDialog(
      context,
      roundIndex: round.roundIndex,
      currentSerial: info.currentSerial ?? info.latestSerial,
      fallbackSerial: info.prevSerial ?? info.nextSerial ?? info.latestSerial,
      remaining: info.aliveCount - 1,
    );
    if (!confirmed || !mounted) return;
    // 与切换代次同一套锚点：删代同样会让后续轮随父代消失 / 回来，正文与整条链
    // 一起变，控件不能被甩走（补偿在下一帧构建期落地，见 [_applyVersionAnchor]）。
    _pendingVersionAnchor = _captureVersionAnchor(round.roundIndex);
    _skipAutoFollowOnce = true;
    final deleted = await rp.deleteCurrentGeneration(round);
    if (!mounted) return;
    if (!deleted) {
      _pendingVersionAnchor = null;
      context.notices.warning('删除失败，请稍后重试');
      return;
    }
  }

  /// 长按 / 右键气泡触发的上下文菜单。
  void _onBubbleContextMenu(Round round, bool isAi, Offset position) {
    final items = _buildMenuItems(round, isAi);

    showAppMenu<String>(
      context: context,
      position: position,
      items: items,
    ).then((value) {
      if (value == null || !mounted) return;
      switch (value) {
        case 'bookmark':
          _addOrEditBookmark(round);
        case 'edit':
          _showEditTextDialog(
            title: '编辑正文（第 ${round.roundIndex} 轮）',
            initial: round.aiNarrative,
            onSave: (text) =>
                context.read<RoundProvider>().updateNarrative(round.uuid, text),
          );
        case 'editInput':
          _showEditTextDialog(
            title: '编辑输入（第 ${round.roundIndex} 轮）',
            initial: round.userInput,
            onSave: (text) =>
                context.read<RoundProvider>().updateUserInput(round.uuid, text),
          );
        case 'editReask':
          _startEditAndReAsk(round);
        case 'modify':
          _startModifyByOpinion(round);
        case 'copy':
          _copyBubbleText(round, isAi);
        case 'refresh':
          _handleRefreshRound(round);
        case 'fork':
          _forkFromRound(round);
        case 'copyChain':
          _copyChainFromRound(round);
        case 'sidebar':
          _onViewSidebar(round);
        case 'raw':
          _showRawDialog(round);
        case 'deleteGen':
          _handleDeleteGeneration(round);
        case 'delete':
          _handleDelete(round);
      }
    });
  }

  /// 构建气泡上下文菜单项（AI / 用户气泡的入口差异集中于此）。
  ///
  /// RAW 入口**恒在**（AI 气泡）：无数据时点击弹出说明，而不是把入口藏起来
  /// （历史教训：入口曾按数据显隐，代次切换 / 投影重载后整块消失）。
  ///
  /// 「从此新建分支」只给 AI 气泡（分叉点是该轮 AI 代），且失败代 / 生成中
  /// 不出现——与 provider 的拒绝口径一致。
  List<PopupMenuEntry<String>> _buildMenuItems(Round round, bool isAi) {
    final canFork =
        isAi && !round.isError && !context.read<RoundProvider>().isSending;
    // 错误代没有 AI 回复可收藏，不提供书签入口；已加书签时首项变「编辑书签」。
    final canBookmark = isAi && !round.isError;
    final bookmarked = canBookmark &&
        context.read<BookmarkProvider>().isBookmarked(round.uuid);
    return <PopupMenuEntry<String>>[
      if (canBookmark)
        PopupMenuItem(
          value: 'bookmark',
          child: AppMenuAction(
            icon: bookmarked
                ? Icons.bookmark_outline
                : Icons.bookmark_add_outlined,
            label: bookmarked ? '编辑书签' : '添加书签',
          ),
        ),
      if (isAi) ...[
        const PopupMenuItem(
          value: 'edit',
          child: AppMenuAction(icon: Icons.edit_outlined, label: '编辑正文'),
        ),
      ] else ...[
        const PopupMenuItem(
          value: 'editInput',
          child: AppMenuAction(icon: Icons.edit_outlined, label: '编辑输入'),
        ),
        const PopupMenuItem(
          value: 'editReask',
          child: AppMenuAction(icon: Icons.edit_note, label: '修改并重新提问'),
        ),
      ],
      PopupMenuItem(
        value: 'copy',
        child: AppMenuAction(
          icon: Icons.copy_outlined,
          label: isAi ? '复制正文' : '复制内容',
        ),
      ),
      const PopupMenuItem(
        value: 'refresh',
        child: AppMenuAction(icon: Icons.replay, label: '重新生成'),
      ),
      if (isAi) ...[
        const PopupMenuItem(
          value: 'modify',
          child: AppMenuAction(icon: Icons.edit_note, label: '按意见修改'),
        ),
        if (canFork)
          const PopupMenuItem(
            value: 'fork',
            child: AppMenuAction(
              iconWidget: GitBranchIcon(size: 18),
              label: '从此新建分支',
            ),
          ),
        if (canFork)
          const PopupMenuItem(
            value: 'copyChain',
            child: AppMenuAction(
              icon: Icons.copy_all,
              label: '从此代拷贝链至新的分支',
            ),
          ),
        const PopupMenuItem(
          value: 'sidebar',
          child: AppMenuAction(
            icon: Icons.view_sidebar_outlined,
            label: '查看侧边栏',
          ),
        ),
        const PopupMenuItem(
          value: 'raw',
          child: AppMenuAction(icon: Icons.raw_on, label: 'RAW'),
        ),
        if (_canDeleteGeneration(round))
          const PopupMenuItem(
            value: 'deleteGen',
            child: AppMenuAction(
              icon: Icons.layers_clear_outlined,
              label: '删除此代',
              color: Color(0xFFE5484D),
            ),
          ),
        const PopupMenuItem(
          value: 'delete',
          child: AppMenuAction(
            icon: Icons.delete_outline,
            label: '删除本轮',
            color: Color(0xFFE5484D),
          ),
        ),
      ],
    ];
  }

  /// 是否给出「删除此代」入口：本轮**当前代**在库，且还有可回落的相邻存活代。
  ///
  /// 唯一一代不显示（没有可切换目标，语义等同「删除本轮」，用既有入口）；这与
  /// 「入口不按数据显隐」的历史教训不冲突——RAW 那种「有数据就该有入口」的语义
  /// 在这里不成立，单代删除物理上没有落点。
  bool _canDeleteGeneration(Round round) {
    final info = context.read<RoundProvider>().versionInfoFor(round.roundIndex);
    return info != null && info.currentUuid != null && info.aliveCount >= 2;
  }

  /// 复制气泡内容到剪贴板。
  void _copyBubbleText(Round round, bool isAi) {
    final text = isAi ? round.aiNarrative : round.userInput;
    Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      context.notices.success('已复制', dwell: const Duration(seconds: 1));
    }
  }

  /// 右键菜单「添加书签 / 编辑书签」：描述对话框 → 落库 → 同步。
  ///
  /// 已加书签时打开同一个对话框并预填原描述（同一代只有一条书签）。
  Future<void> _addOrEditBookmark(Round round) async {
    final book = context.read<BookProvider>().currentBook;
    if (book == null) return;
    final bookmarks = context.read<BookmarkProvider>();
    final existing = bookmarks.bookmarkOf(round.uuid);
    final description = await showBookmarkDescriptionDialog(
      context,
      title: existing == null
          ? '添加书签（第 ${round.roundIndex} 轮）'
          : '编辑书签（第 ${round.roundIndex} 轮）',
      initial: existing?.description ?? '',
    );
    if (!mounted || description == null) return;
    final result = await bookmarks.save(
      bookUuid: book.uuid,
      generationUuid: round.uuid,
      description: description,
    );
    if (!mounted) return;
    if (!result.ok) {
      context.notices.error('书签保存失败：${result.error}');
      return;
    }
    context.notices.success(result.inserted ? '已添加书签' : '已更新书签');
  }

  /// 打开书签页；用户在页内点了跳转就把对话区定位到那一轮。
  ///
  /// 激活 / 切分支已由书签页完成，这里只需等新链落到界面再定位；拿到落点前
  /// 整页可能有重建，因此 `endOfFrame` 与拷贝链跳转用同一套时序。
  Future<void> _openBookmarks(Book book) async {
    final roundIndex = await BookmarksPage.open(
      context,
      bookUuid: book.uuid,
      bookTitle: book.title,
    );
    if (!mounted || roundIndex == null) return;
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    // 跳到历史位置 = 用户主动离开底部，后续新内容不再自动跟随。
    _userScrolledAway = true;
    final moved = await _chatLocator.jumpToRound(roundIndex);
    if (!mounted) return;
    if (!moved) {
      context.notices.warning('未能定位到第 $roundIndex 轮');
    }
  }

  /// 通用文本编辑对话框。
  Future<void> _showEditTextDialog({
    required String title,
    required String initial,
    required Future<void> Function(String text) onSave,
  }) async {
    final controller = MarkdownEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 560,
          child: TextField(
            controller: controller,
            onTapOutside: unfocusOnTapOutside,
            maxLines: null,
            minLines: 10,
            style: const TextStyle(fontSize: 13, height: 1.5),
            decoration: const InputDecoration(hintText: '内容'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result != null && mounted) {
      await onSave(result);
    }
  }

  /// 是否宽屏（宽屏：右侧栏固定槽位；窄屏：抽屉 + 吞滑手势）。
  bool get _isWide {
    final size = MediaQuery.sizeOf(context);
    return size.width >= _kWideBreakpoint;
  }

  /// 宽屏右侧栏有效宽度：夹取于 [kChatSidebarDefaultWidth]（默认 = 最小）与
  /// `max(默认, 窗口宽 × [_kSidebarMaxWidthRatio])` 之间。
  ///
  /// 窄窗口（比例上限低于默认值）时下限优先，保证侧栏不为 0、聊天区仍可用。
  double _effectiveSidebarWidth(double windowWidth, double stored) {
    final ratioWidth = windowWidth * _kSidebarMaxWidthRatio;
    final upper = ratioWidth > kChatSidebarDefaultWidth
        ? ratioWidth
        : kChatSidebarDefaultWidth;
    return stored < kChatSidebarDefaultWidth
        ? kChatSidebarDefaultWidth
        : (stored > upper ? upper : stored);
  }

  /// 拖动中每帧回调：以当前有效宽度为基准累加位移并夹取，仅本页 setState。
  void _onSidebarDragUpdate(double deltaDx) {
    if (!mounted) return;
    final windowWidth = MediaQuery.sizeOf(context).width;
    final current = _dragSidebarWidth ??
        context.read<UiSettingsProvider>().chatSidebarWidth;
    setState(() {
      _dragSidebarWidth = _effectiveSidebarWidth(
        windowWidth,
        current - deltaDx,
      );
    });
  }

  /// 松手 / 手势取消：清空拖拽态，并把最终宽度一次写入本地配置
  /// （拖动期间不落库，避免逐帧写磁盘）。
  void _onSidebarDragEnd() {
    if (!mounted) return;
    final width = _dragSidebarWidth;
    _dragSidebarWidth = null;
    if (width != null) {
      context.read<UiSettingsProvider>().setChatSidebarWidth(width);
    }
  }

  /// 双击分隔线：恢复默认宽度（默认即最小）。
  void _onSidebarResetWidth() {
    if (!mounted) return;
    _dragSidebarWidth = null;
    context
        .read<UiSettingsProvider>()
        .setChatSidebarWidth(kChatSidebarDefaultWidth);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // 移动端右侧状态抽屉打开时拦截系统返回：优先关闭抽屉而非返回列表。
      canPop: !_drawerOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_drawerOpen) {
          _closeDrawer();
        }
      },
      // 统一顶栏：返回 + 书名（可点击进设置）+ 书籍设置 / 全局设置；
      // 收起态的驻场岛嵌在顶栏中部（窄屏顶栏向下多一行）。
      //
      // Esc：收起定位轨面板（规格 §7.4）。焦点在输入框里也会冒泡到这一层，
      // 因为 [CallbackShortcuts] 是祖先 `Shortcuts`，不抢输入框自己的按键。
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape):
              _railHandle.collapse,
        },
        child: IslandAwareScaffold(
        appBarBuilder: (context, extraRow) => _buildAppBar(context, extraRow),
        body: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= _kWideBreakpoint;
            // 宽屏槽位宽度（收起/展开都占位，聊天区永不因开合重排）；
            // 窄屏槽位为 0，抽屉按屏宽 0.88 占比（不读自定义宽度）。
            final slotWidth = wide
                ? _effectiveSidebarWidth(
                    constraints.maxWidth,
                    _dragSidebarWidth ??
                        context.watch<UiSettingsProvider>().chatSidebarWidth,
                  )
                : 0.0;
            // 聊天区实际宽度：实测高度缓存的失效依据（拖侧栏会改行宽）。
            final chatWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth - slotWidth
                : MediaQuery.sizeOf(context).width;
            final chat = _buildChatArea(
              context,
              chatWidth,
              swipeOpensDrawer: !wide,
            );
            final sidebar = _buildSidebar(
              context,
              onClose: wide ? () => _setSidebarOpen(false) : _closeDrawer,
            );
            // 其他书正在生成 / 同步进度统一由应用级驻场岛展示
            // （见 PinnedNoticeIsland），对话页不再内嵌生成计数横幅。
            return wide
                ? _buildWideLayout(context, chat, sidebar, slotWidth)
                : _buildMobileLayout(context, chat, sidebar);
          },
        ),
        ),
      ),
    );
  }

  /// 链首的分支头卡片：分支名 + 起始点（第几轮第几代，可跳转）+ 父 UUID
  /// + 「回到主线」。
  ///
  /// 「点击跳转」把视图带回分叉点（切到父分支并定位到那一轮）；父代已删除 /
  /// 父分支不存在时只提示原因，不做「跳到别处」的半截跳转。
  ///
  /// **根分支**（非默认分支但 `father_row` 为空，只会由「从此代拷贝链」从
  /// 默认分支第 1 轮拷出来）没有父级可跳：只显示「从第 1 轮开始」并隐藏跳转按钮。
  Widget _buildBranchHeaderCard(RoundProvider provider) {
    final branch = provider.currentBranch;
    if (branch == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final isRoot = branch.fatherRow.isEmpty;
    final fork = provider.forkPointOf(branch);
    final serial = fork?.generationSerial;
    final origin = isRoot
        ? '从第 1 轮开始'
        : serial == null
            ? '起始自第 ${branch.fatherRowIndex} 轮'
            : '起始自第 ${branch.fatherRowIndex} 轮第 $serial 代';
    final fatherLabel =
        isRoot ? '父级：无（根分支）' : '父 UUID：${branch.fatherRow}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        key: const ValueKey('chat-branch-header-card'),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: GitBranchIcon(size: 16, color: scheme.primary),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    branch.branchName.isEmpty ? '分支' : branch.branchName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 2,
                    children: [
                      Text(
                        origin,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (!isRoot)
                        TextButton(
                          key: const ValueKey('chat-branch-father-jump'),
                          onPressed: () => _jumpToBranchFork(branch, fork),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                          ),
                          child: const Text(
                            '点击跳转',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                    ],
                  ),
                  Text(
                    fatherLabel,
                    style: TextStyle(
                      fontSize: 11.5,
                      // 父 UUID 是排查用的次要信息，但必须能看清：
                      // outline 在白底上太浅，改用次级正文色。
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              key: const ValueKey('chat-branch-header-back'),
              onPressed: () async {
                final ok = await provider.switchBranch('');
                if (!mounted || ok) return;
                context.notices.warning(provider.error ?? '回到主线失败');
              },
              child: const Text('回到主线'),
            ),
          ],
        ),
      ),
    );
  }

  /// 跳到当前分支的分叉点：切到父分支，再把对话区定位到父代所在轮。
  ///
  /// - 父代已删除（[fork] 不存在或 `alive` 为 false）→ 只提示，不切分支；
  /// - 父分支本身已被删除（允许：删分支会保留子分支）→ 同样只提示；
  /// - 切分支会整链换血：等新链落到界面（几何 / 窗口重建）后再定位，
  ///   否则跳转落点会按旧链算。
  Future<void> _jumpToBranchFork(Branch branch, BranchForkPoint? fork) async {
    if (fork == null || !fork.alive) {
      context.notices.warning('父代已被删除，无法跳转');
      return;
    }
    final provider = context.read<RoundProvider>();
    if (provider.isSending) {
      context.notices.warning('正在生成中，暂不可跳转');
      return;
    }
    final fatherBranchExists = provider.branches.any(
      (item) => item.branchUuid == branch.fatherBranch,
    );
    if (!fatherBranchExists) {
      context.notices.warning('父分支已被删除，无法跳转');
      return;
    }
    if (branch.fatherBranch != provider.workingBranchUuid) {
      final ok = await provider.switchBranch(branch.fatherBranch);
      if (!mounted) return;
      if (!ok) {
        context.notices.warning(provider.error ?? '切换到父分支失败');
        return;
      }
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    }
    // 跳到历史位置 = 用户主动离开底部，后续新内容不再自动跟随。
    _userScrolledAway = true;
    final moved = await _chatLocator.jumpToRound(fork.roundIndex);
    if (!mounted) return;
    if (!moved) {
      context.notices.warning('第 ${fork.roundIndex} 轮不在对话中，无法跳转');
    }
  }

  /// 「从此新建分支」：以该轮为父代建一条新分支并切过去。
  ///
  /// provider 返回 null 表示被拒（错误代 / 生成中 / 写库失败），把原因报给用户。
  Future<void> _forkFromRound(Round round) async {
    final provider = context.read<RoundProvider>();
    final branchUuid = await provider.forkBranch(round: round);
    if (!mounted) return;
    if (branchUuid == null) {
      context.notices.warning(provider.error ?? '新建分支失败');
    }
  }

  /// 「从此代拷贝链至新的分支」：拷贝目标代及其整棵子代树，完成后由用户选
  /// 「点击跳转 / 留在当前分支」。
  ///
  /// 对话框自己负责「拷贝中 / 完成 / 失败」三态；这里只做 Provider 适配与
  /// 完成后的动作：
  /// - 跳转：切到新分支，等新链落到界面后定位到被拷贝的那一轮；
  /// - 留下：只提示新分支已创建，可从顶栏分支列表切换。
  Future<void> _copyChainFromRound(Round round) async {
    final provider = context.read<RoundProvider>();
    final outcome = await showCopyChainDialog(
      context,
      round: round,
      copy: (onProgress) async {
        final result = await provider.copyChainToNewBranch(
          round: round,
          onProgress: onProgress,
        );
        if (result == null) {
          throw StateError(provider.error ?? '拷贝失败');
        }
        return result;
      },
    );
    if (!mounted || outcome == null) return;
    if (outcome.choice == CopyChainChoice.stay) {
      context.notices.success(
        '已创建分支「${outcome.result.branchName}」，可在顶栏分支列表切换',
      );
      return;
    }
    final switched = await provider.switchBranch(
      outcome.result.branch.branchUuid,
    );
    if (!mounted) return;
    if (!switched) {
      context.notices.warning(provider.error ?? '切换到新分支失败');
      return;
    }
    // 切分支会整链换血：等新链落到界面（几何 / 窗口重建）后再定位。
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    // 跳到历史位置 = 用户主动离开底部，后续新内容不再自动跟随。
    _userScrolledAway = true;
    final moved = await _chatLocator.jumpToRound(round.roundIndex);
    if (!mounted) return;
    if (!moved) {
      context.notices.warning(
        '已切换到新分支，但未能定位到第 ${round.roundIndex} 轮',
      );
    }
  }

  /// 分支显示名（默认分支固定叫「主线」）。
  ///
  /// 刻意**不**在 _buildAppBar 里 context.watch：那会把整个对话页订阅到
  /// RoundProvider，流式每个增量都重建全部气泡（实测破坏重建范围）。
  /// 顶栏只在入口处用 `Selector` 订阅这个字符串——流式增量不重建入口，
  /// 改名 / 切分支时立即更新。
  static String _branchLabelOf(RoundProvider provider) {
    final name = provider.currentBranch?.branchName.trim() ?? '';
    return name.isEmpty ? '主线' : name;
  }

  /// 打开分支列表：贴着顶栏分支入口弹出的小窗（不居中、不暗化背景）。
  ///
  /// 关闭方式统一交给 [showAnchoredPopup]：点窗外任意位置——包括入口按钮
  /// 本身——都会先关闭遮罩，因此不会出现「关了又立刻重开」。
  ///
  /// 面板内容放在 [Consumer] 里：改名后 Provider 会重载分支表，小窗要
  /// 立即换成新名字，而不是等用户关掉再打开才更新。
  Future<void> _openBranchPanel(BuildContext anchorContext) async {
    final panelWidth = math.min(280.0, MediaQuery.sizeOf(context).width - 32);
    await showAnchoredPopup(
      context: context,
      anchorContext: anchorContext,
      barrierLabel: '关闭分支列表',
      builder: (popupContext) => Consumer<RoundProvider>(
        builder: (_, provider, _) => BranchPanel(
          branches: provider.branches,
          workingBranchUuid: provider.workingBranchUuid,
          width: panelWidth,
          onSwitch: (uuid) async {
            final ok = await provider.switchBranch(uuid);
            if (!mounted || !popupContext.mounted) return;
            if (!ok) {
              context.notices.warning(provider.error ?? '切换分支失败');
              return;
            }
            Navigator.of(popupContext).pop();
          },
          onRename: (branch) async {
            final title = await _askBranchTitle(branch.branchName);
            if (title == null) return null;
            final ok = await provider.renameBranch(branch.branchUuid, title);
            if (!ok) {
              if (mounted) {
                context.notices.warning(provider.error ?? '重命名失败');
              }
              return null;
            }
            return title;
          },
          onDelete: (branch) async {
            final ok = await provider.deleteBranch(branch.branchUuid);
            if (!mounted || !popupContext.mounted) return;
            if (!ok) {
              context.notices.warning(provider.error ?? '删除分支失败');
              return;
            }
            Navigator.of(popupContext).pop();
          },
        ),
      ),
    );
  }

  /// 改名对话框：返回 trim 后的新名；取消 / 空名 / 没改都返回 null。
  Future<String?> _askBranchTitle(String current) async {
    final controller = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('重命名分支'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: '分支名'),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    final title = result?.trim() ?? '';
    if (title.isEmpty || title == current) return null;
    return title;
  }

  PreferredSizeWidget _buildAppBar(BuildContext context, double extraRow) {
    final book = context.watch<BookProvider>().currentBook;
    return NarrChatAppBar(
      extraRowHeight: extraRow,
      leadingWidth: kToolbarHeight,
      leading: IconButton(
        icon: const Icon(Icons.arrow_back),
        tooltip: '返回书籍列表',
        onPressed: () => Navigator.of(context).maybePop(),
      ),
      // 书名与分支入口同处标题行：分支入口贴右且最多占 1/2；宽屏岛出现时
      // 只有书名让到岛左侧，分支入口保持原位、不会跟着跳到左边。
      title: book?.title ?? '对话',
      onTitleTap: book == null
          ? null
          : () => BookSettingsScreen.open(context, book: book),
      titleTrailing: _buildBranchEntry(book),
      titleTrailingMaxWidthRatio: _kBranchEntryMaxWidthRatio,
      actions: [
        if (book != null) ...[
          Consumer<BookmarkProvider>(
            builder: (context, bookmarks, _) {
              return IconButton(
                key: const ValueKey('chat-bookmark-entry'),
                icon: BookmarkCountIcon(count: bookmarks.bookmarks.length),
                tooltip: '书签',
                onPressed: () => _openBookmarks(book),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.book_outlined),
            tooltip: '书籍设置',
            onPressed: () => BookSettingsScreen.open(context, book: book),
          ),
        ],
        IconButton(
          icon: const Icon(Icons.settings_outlined),
          tooltip: '设置',
          onPressed: () => SettingsScreen.open(context),
        ),
      ],
    );
  }

  /// 顶栏分支入口：显示当前分支名（默认分支显示「主线」），点开分支列表小窗。
  ///
  /// 作为 `titleTrailing` 贴在标题行右缘；宽度上限由统一顶栏按
  /// [_kBranchEntryMaxWidthRatio] 与「不压到驻场岛」共同计算，标签单行省略。
  /// 窄到连分支名前两个字都放不开时，[BranchEntryButton] 会自己收成方形图标。
  ///
  /// 用 `Selector` 只订阅分支名：RoundProvider 在流式增量时也会 notify，
  /// `Consumer` 包整个入口会让宽度测量跟着每个 token 重跑。Builder 只为拿
  /// 按钮自身的 context：小窗按它的矩形定位在右上角。
  Widget _buildBranchEntry(Book? book) {
    return Selector<RoundProvider, String>(
      selector: (_, provider) => _branchLabelOf(provider),
      builder: (context, label, _) => Builder(
        builder: (entryContext) => BranchEntryButton(
          key: const ValueKey('chat-branch-entry'),
          label: label,
          onPressed: book == null
              ? null
              : () => unawaited(_openBranchPanel(entryContext)),
        ),
      ),
    );
  }

  /// 宽屏布局：聊天区 + 右侧栏固定槽位（带开合动画），槽位宽度可拖拽调整。
  Widget _buildWideLayout(
    BuildContext context,
    Widget chat,
    Widget sidebar,
    double slotWidth,
  ) {
    // 关键设计：聊天区宽度固定（W-槽位宽）永不重排 → 滚动条不乱飞、动画不卡顿；
    // 右侧栏独占固定槽位，用 SlideTransition 从右缘滑入/滑出（不覆盖、不空白）。
    // 用 AnimatedBuilder 逐帧驱动，使「打开侧栏」按钮随动画进度正确显隐。
    return AnimatedBuilder(
      animation: _sidebarController,
      builder: (context, _) {
        final open = _sidebarOpen;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 聊天区：固定宽度，绝不因侧栏开合而重排。
            Expanded(child: chat),
            // 右侧栏固定槽位。
            SizedBox(
              width: slotWidth,
              child: Stack(
                children: [
                  // 收起时：居中显示「打开侧栏」按钮。
                  if (!open) _buildOpenSidebarButton(context),
                  // 侧栏：value=1 时在槽位内原位（可见），value=0 时滑出右侧（裁剪隐藏）。
                  // 固定 key：避免条件按钮增删导致元素重建、丢失动画。
                  ClipRect(
                    key: const Key('sidebar_panel_clip'),
                    child: SlideTransition(
                      key: const Key('sidebar_panel_slide'),
                      position: Tween<Offset>(
                        begin: const Offset(1, 0),
                        end: Offset.zero,
                      ).animate(_sidebarAnim),
                      child: Material(elevation: 12, child: sidebar),
                    ),
                  ),
                  // 展开时：左缘拖拽手柄（盖在侧栏之上，拖动改宽 / 双击复位）。
                  if (open)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      child: SidebarResizeDivider(
                        onDragUpdate: _onSidebarDragUpdate,
                        onDragEnd: _onSidebarDragEnd,
                        onReset: _onSidebarResetWidth,
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// 收起状态下的「打开侧栏」按钮。
  Widget _buildOpenSidebarButton(BuildContext context) {
    return Center(
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _setSidebarOpen(true),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.view_sidebar_outlined,
                  color: context.narrColors.textSecondary,
                  size: 20,
                ),
                const SizedBox(height: 6),
                Text(
                  '打开侧栏',
                  style: TextStyle(
                    fontSize: 11,
                    color: context.narrColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 移动端布局：主对话区全屏 + 右侧抽屉（动画滑入/滑出）+ 悬浮按钮。
  Widget _buildMobileLayout(BuildContext context, Widget chat, Widget sidebar) {
    final drawerWidth = MediaQuery.sizeOf(context).width * 0.88;
    return Stack(
      children: [
        // 聊天区任意位置左滑（从右向左）打开右侧抽屉。
        _wrapSwipeGesture(leftward: true, onSwipe: _openDrawer, child: chat),
        if (_drawerOpen)
          Positioned.fill(
            child: GestureDetector(
              onTap: _closeDrawer,
              child: Container(color: Colors.black26),
            ),
          ),
        AnimatedPositioned(
          // 固定 key：避免遮罩/FAB 条件渲染导致元素索引变化而重建、丢失动画。
          key: const Key('right_sidebar_drawer'),
          duration: _kDrawerAnimDuration,
          curve: Curves.easeOutCubic,
          top: 0,
          bottom: 0,
          right: _drawerOpen ? 0 : -drawerWidth,
          width: drawerWidth,
          // ClipRect 把 Material 的阴影裁剪在抽屉边界内：
          // 收起滑出屏幕后阴影不再投射到屏幕边缘内。
          child: ClipRect(
            child: Material(
              elevation: 12,
              // 抽屉内右滑（从左向右）关闭。
              child: _wrapSwipeGesture(
                leftward: false,
                onSwipe: _closeDrawer,
                child: sidebar,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 对话区
  // ---------------------------------------------------------------------------
  /// [chatWidth]：聊天区实际宽度（宽屏 = 窗口宽 - 侧栏槽位宽；窄屏 = 全宽）。
  /// 实测高度据此失效（拖拽改侧栏宽时聊天区行高会变化）。
  ///
  /// [swipeOpensDrawer]：当前布局是否由「聊天区左滑」打开右侧抽屉（窄屏布局）。
  /// 为真时把该识别器放进消息列**内部**，让它优先于选中区域的横向拖动（见
  /// 下方 `drawerSwipe` 处的说明）。
  Widget _buildChatArea(
    BuildContext context,
    double chatWidth, {
    required bool swipeOpensDrawer,
  }) {
    // 外壳只订阅低频信号（见 [_ChatShellSignals]）：流式增量由 [_StreamingSlot]
    // 自行订阅，因此生成期间整页不再逐增量重建。
    final shell = context.select<RoundProvider, _ChatShellSignals>(
      (p) => (
        rounds: p.rounds,
        isSending: p.isSending,
        showTimeline: p.showTimeline,
        pendingInput: p.pendingUserInput,
        nextRoundIndex: p.nextRoundIndex,
        pendingRoundIndex: p.pendingRoundIndex,
        warningsVersion: p.roundWarningsVersion,
        versionsRevision: p.versionsRevision,
      ),
    );
    // 非订阅读取：历史条目的 RAW / 警告等按需取用（是否展示由上面的信号决定）。
    final roundProvider = context.read<RoundProvider>();
    final bookProvider = context.watch<BookProvider>();
    // 首帧建造时当前书可能尚未就绪（异步加载）：书就绪并触发重建后，
    // 补执行「打开书籍 → 跳转到底部」初始化（幂等，见 _ensureInitialScroll）。
    _ensureInitialScroll();
    final rounds = shell.rounds;
    final bookUuid = bookProvider.currentBook?.uuid ?? '';
    // 链身份：换书 / 换分支时窗口必须整体重来（旧链的轮号范围对新链没有意义）。
    final branchUuid = roundProvider.workingBranchUuid;
    final showTimeline = shell.showTimeline;
    final chainChanged =
        bookUuid != _indexBookUuid || branchUuid != _indexBranchUuid;
    if (chainChanged) {
      _indexBookUuid = bookUuid;
      _indexBranchUuid = branchUuid;
      _initialWindowGrown = false;
      // 跨书 / 跨分支的正文不是同一篇，旧交接不能带过去。
      _cancelNarrativeHandoff(clearTarget: true);
    }
    // 流式正文的下降沿：必须在旧正文仍挂在树上时量位置。等最终落库通知
    // （isSending 变 false）再量，流式插槽早已经被等待气泡替换掉了。
    if (showTimeline != _lastShellShowTimeline) {
      if (showTimeline) {
        // 新一轮 / 重新生成开始：释放上一轮正式气泡上的 Key，交给新流式正文。
        _generationStartLastUuid = rounds.isEmpty ? null : rounds.last.uuid;
        _cancelNarrativeHandoff(clearTarget: true);
      } else if (!chainChanged) {
        _captureFinishLanding(
          bookUuid: bookUuid,
          branchUuid: branchUuid,
          previousLastUuid: _generationStartLastUuid,
        );
      }
      _lastShellShowTimeline = showTimeline;
    }
    // 链是不是**当前这本书**的：换书是异步加载，首帧读到的可能还是上一本书的活动链。
    // 书没对齐时一层轮次都不建，否则窗口会拿旧书的总轮数建窗 → 负 delta → 倒置窗 →
    // 列表全空（主人报的「空白书」就是这条路径）。
    final roundsReady =
        bookUuid.isNotEmpty && roundProvider.loadedBookUuid == bookUuid;
    // 第零轮（初始状态）不参与气泡展示。
    final chatRounds = roundsReady
        ? rounds.where((r) => r.roundIndex > 0).toList()
        : const <Round>[];
    // 失效判据：轮次来源（引用+长度）、常驻警告、**代次控件显隐**
    // （版本树版本号）或聊天区宽度变化时，清空实测数据缓存
    //（警告框 / 代次控件的出现与关闭都会改变条目高度）。
    final warningsVersion = shell.warningsVersion;
    final versionsRevision = shell.versionsRevision;
    // 生成中 / 流式回放：待定气泡（用户消息 + 流式插槽）也算几何条目，
    // 所以它们的出现与消失同样要重建几何（否则高度没有账，坐标会偏）。
    final isSending = shell.isSending;
    final showPending = isSending || showTimeline;
    // 生成期间不隐藏用户刚发送的文本：作为用户气泡展示在流式气泡之前。
    final pendingInput = shell.pendingInput;
    final showPendingUser = showPending && pendingInput.isNotEmpty;
    // 落点轮号变化（例如失败条目刷新时由「链尾 +1」校准为被刷新轮）同样要重建。
    final pendingChanged = showPending != _lastShowPending ||
        showPendingUser != _lastShowPendingUser ||
        shell.pendingRoundIndex != _lastPendingRoundIndex;
    if (chainChanged ||
        !identical(rounds, _lastRoundsSource) ||
        rounds.length != _lastRoundsCount ||
        warningsVersion != _lastWarningsVersion ||
        versionsRevision != _lastVersionsRevision ||
        // 切分支会改「链首有没有分支头卡片」：必须跟着重建。
        roundProvider.workingBranchUuid != _lastBranchUuid ||
        pendingChanged ||
        (chatWidth - _lastChatLayoutWidth).abs() > 0.5) {
      if (chainChanged) {
        _chatWindow.reset();
        _windowBaseFromHead = false;
        _visibleRoundIndex = null;
      }
      _lastRoundsSource = rounds;
      _lastRoundsCount = rounds.length;
      _lastWarningsVersion = warningsVersion;
      _lastVersionsRevision = versionsRevision;
      _lastBranchUuid = roundProvider.workingBranchUuid;
      _lastShowPending = showPending;
      _lastShowPendingUser = showPendingUser;
      _lastPendingRoundIndex = shell.pendingRoundIndex;
      _lastChatLayoutWidth = chatWidth;
      // 条目顺序 / 实测缓存都变了：几何模型跟着重建。
      _rebuildGeometry(chatRounds);
    }
    // 高度缓存按「书 + 列宽档 + 字号档」隔离，换书或换档都要重读。
    _syncHeightBuckets(chatWidth, bookUuid);
    // 首屏补足两屏：首帧量不到视口高度，等这一帧布局完成后再补（每本书一次）。
    if (roundsReady && !_initialWindowGrown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _satisfyInitialWindow();
      });
    }

    // 流式输出期间贴底跟随（增量路径由 provider 监听驱动，见 [_onRoundTick]）。
    _autoFollowIfNeeded();
    // 窗口 / 行集合变化后，帧末重新确认视口顶部的真实轮号。
    _scheduleVisibleRoundSync();

    // 消息列：ListView 铺满整个对话主屏（全屏可滚动、鼠标任意位置可滚），
    // 每条消息在内部居中限宽（视觉上限制在 760 内）；
    // 左右留 20px 边距，避免内容在窄窗口下贴边（滚动条在最右，不计入边距）。
    // 外层监听用户主动滚动：上翻/滑动时暂停自动跟随，避免触屏滑动被拉回底部。
    //
    // **`reverse: true`（底部锚定）**：offset 0 即列表底部，新条目插在坐标起点，
    // 贴底时由框架自动保持（`rendering/sliver_list.dart:173-195`、
    // `widgets/sliver.dart:994-998`），因此「打开书籍自动到底部」「流式贴底跟随」
    // 都不再需要脚本跳转（旧实现要 `jumpTo(懒加载估算的 maxScrollExtent)` 再逐帧
    // 补滚，估算偏大时会先冲过头再回弹：L0 实测 45/80 帧越界、最大 390.7px）。
    //
    // 代价是**视图下标与逻辑序号相反**（视图 0 = 逻辑最后一项 = 视觉底部），
    // 所以：① 条目必须带稳定 Key 并配 [findChildIndexCallback]——末尾追加新条目会
    // 让所有已有条目的视图下标 +1，只有键能让框架把元素（连同 State）搬到新下标
    // （缺回调时实测：6 个可见条目全部重建）；② 涉及「视觉位置」的换算
    // （定位轨跳转、代次切换补偿、自绘滚动条方向）都要按 reverse 取反，见各处注释。
    // 渲染行 = 窗口切片（几何条目，自旧到新）。分支头 / 真实气泡 / 待定气泡 /
    // 占位条目都在同一张表里：渲染位置就是几何位置，不存在"下标换算"。
    _syncChatRows();
    // 落库气泡出现后接上正文交接 Key；必须在建列表之前，本帧 itemBuilder
    // 才知道该给哪一轮的正文挂锚点。落点（思考框 / 正文之后）也在这一处按
    // 读者当时读的那一段交付。
    if (!showPending) _applyFinishLanding(chatRounds);
    // 代次切换的锚点补偿：几何 / 窗口基准都已就绪，登记给本帧布局落地
    // （见 [_applyVersionAnchor]；必须在建列表之前，布局才拿得到请求）。
    _applyVersionAnchor();
    final rows = _chatRows;
    final itemKeys = [for (final row in rows) ValueKey('chat-item-${row.key}')];
    // Key → 逻辑序号：`findChildIndexCallback` 用它把视图下标翻回去（O(1)）。
    final logicalOfKey = {
      for (var i = 0; i < rows.length; i++) itemKeys[i]: i,
    };
    // 正在生长的那一行 = 列表逻辑末尾：生成中这是流式插槽；任何情况下
    // 底部避让留白都挂在这一行上（见 itemBuilder），锚点必须看得见它的变化。
    final growingRow = rows.isEmpty ? -1 : rows.length - 1;
    final chatList = NotificationListener<ScrollNotification>(
      onNotification: _onChatScrollNotification,
      // 全局滚动条（桌面端 `NarrChatScrollBehavior` → `NarrChatScrollbar`）对
      // 对话列表**豁免**（规格 §9）：这里的滚动条就是右侧定位轨，两条同时出现
      // 既重复又会互相抢右缘命中带。其它页面照旧。
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: ListView.builder(
          key: _chatListKey,
          controller: _scrollController,
          reverse: true,
          // 交接期间临时放宽的构建缓存（见 [_handoffBuildCache]）。
          scrollCacheExtent: _handoffBuildCache > 0
              ? ScrollCacheExtent.pixels(_handoffBuildCache)
              : null,
        // 纵向留白全部是**几何条目 / 条目内边距**，不用 padding：
        // - 顶部 24dp 是 `trailingSpacer` 条目（否则跳到第 1 轮永远差这一截）；
        // - 底部避让输入面板那段挂在最后一行上（见 itemBuilder 与 [_onItemMeasured]）。
        padding: const EdgeInsets.symmetric(horizontal: 20),
        itemCount: rows.length,
        findChildIndexCallback: (key) {
          final logicalIndex = logicalOfKey[key];
          return logicalIndex == null ? null : rows.length - 1 - logicalIndex;
        },
        // 离底阅读期间保持阅读位置：视口下方条目长高时把增长量补回滚动偏移
        // （见 [ReadingAnchor]；贴底时不补偿，保留「新内容顶上去」的语义）。
        physics: _chatScrollPhysics,
        itemBuilder: (context, index) {
          // reverse：视图下标 0 在视觉底部（最新条目）→ 逻辑序号需翻转。
          final logicalIndex = rows.length - 1 - index;
          final row = rows[logicalIndex];
          final round = _chatRoundsByUuid[row.roundUuid];
          final isAi = row.kind != ChatItemKind.user;
          final message = round == null
              ? null
              : roundProvider.roundMessageFor(round.roundIndex);
          final warnings = message?.lines ?? const <String>[];
          Widget item;
          if (row.roundUuid == _kPendingRoundUuid) {
            if (isAi) {
              // 生成中的气泡插槽：**自身**订阅流式字段，使每个增量只重建这一块
              // （见 [_StreamingSlot]）。
              item = _StreamingSlot(
                showTimeline: showTimeline,
                // 与几何里的待定条目同源：刷新 / 修改轮 = 被重写的轮号，
                // 普通新一轮 = 链尾 +1（`nextRoundIndex` 只作兜底）。
                roundIndex: shell.pendingRoundIndex ?? shell.nextRoundIndex,
                narrativeKey: _narrativeAnchorKey,
              );
            } else {
              // 生成中的用户气泡（未落库，紧跟历史消息之后）。
              item = Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: ChatBubble(
                  isUser: true,
                  text: pendingInput,
                  images: List.of(_sendingImages),
                ),
              );
            }
          } else if (row.kind == ChatItemKind.branchHeader) {
            item = _buildBranchHeaderCard(roundProvider);
          } else if (row.isSpacer) {
            // 占位条目：底部避开输入面板 / 顶部收尾（顶替旧的 ListView.padding）。
            item = SizedBox(
              height: row.kind == ChatItemKind.trailingSpacer
                  ? _kTrailingSpacerHeight
                  : _leadingSpacerHeight,
            );
          } else if (round == null) {
            item = const SizedBox.shrink();
          } else if (!isAi) {
              item = Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: ChatBubble(
                  isUser: true,
                  text: round.userInput,
                  images: round.userImages,
                  onContextMenu: (pos) =>
                      _onBubbleContextMenu(round, isAi, pos),
                ),
              );
            } else {
              item = Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: ChatBubble(
                  isUser: false,
                  // 错误代没有正文：只显示红条（提示由 footer 里的警告框呈现），
                  // 不要用「未返回正文」的占位掩盖真正的失败原因。
                  text: round.isError
                      ? ''
                      : (round.aiNarrative.isEmpty
                          ? '（AI 未返回剧情正文）'
                          : round.aiNarrative),
                  images: round.aiImages,
                  recommendedAction: round.isError
                      ? ''
                      : round.recommendedAction,
                  onRecommendedActionInsert: _insertRecommendedAction,
                  onRecommendedActionCustomTap: _inputFocus.requestFocus,
                  roundIndex: round.roundIndex,
                  narrativeKey: row.roundUuid == _narrativeAnchorTargetUuid
                      ? _narrativeAnchorKey
                      : null,
                  onContextMenu: (pos) =>
                      _onBubbleContextMenu(round, isAi, pos),
                  footer: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (roundProvider.maintenanceCompletedFor(round.uuid)) ...[
                        _MaintenanceDoneHint(
                          detail: roundProvider.maintenanceDetailFor(
                            round.uuid,
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (warnings.isNotEmpty) ...[
                        _AgentWarningsBox(
                          warnings: warnings,
                          status: _noticeKindOf(message?.status),
                        ),
                        const SizedBox(height: 8),
                      ],
                      AiBubbleActions(
                        round: round,
                        onViewSidebar: () => _onViewSidebar(round),
                        onDelete: () => _handleDelete(round),
                        onRefresh: () => _handleRefreshRound(round),
                        onModifyByOpinion: () => _startModifyByOpinion(round),
                        versionStepper: _versionStepperFor(round.roundIndex),
                        // RAW 入口恒在（无数据时由提示说明原因，不隐藏入口）。
                        onViewRaw: () => _showRawDialog(round),
                      ),
                    ],
                  ),
                ),
              );
          }
          // 每条消息居中限宽（视觉约束），滚动区域仍为全屏。
          //
          // 三层包装各自的职责（顺序不能换）：
          // - `KeyedSubtree`：条目 Key 落在 delegate 的**直接子项**上，reverse 列表
          //   追加条目时框架按它把元素（连同折叠状态、选区）搬回新视图下标；
          // - `ReadingAnchorItem`：阅读位置补偿，要把底部避让留白也算进"这一行"；
          // - `ChatRowMeasure`：只量**内容**高度并帧末上报（留白不算内容，见下）。
          return KeyedSubtree(
            key: itemKeys[logicalIndex],
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _kContentMaxWidth),
                // 视口下方最近的条目 = 列表逻辑末尾（reverse 下即视觉底部）：
                // 流式正文就长在这里，它的长高会推动可视内容（见 [ReadingAnchor]）。
                child: ReadingAnchorItem(
                  anchor: _readingAnchor,
                  active: logicalIndex == growingRow,
                  // 底部避让输入面板的留白挂在**最后一行**上：它在锚点测量的子树
                  // 里，面板长高时锚点能像"流式增长"一样补偿（离底不跳、贴底上顶）。
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: logicalIndex == rows.length - 1
                          ? _composerHeight + 8
                          : 0,
                    ),
                    // 测量包在 Padding 里面：量到的是内容高度，留白不进几何 / 缓存。
                    child: ChatRowMeasure(
                      itemKey: row.key,
                      roundIndex: row.roundIndex,
                      onMeasured: _onItemMeasured,
                      registry: _chatRowRegistry,
                      child: item,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
        ),
      ),
    );

    // 整列共用一个**选中作用域**（区域建在列表外）：框架里两个
    // `SelectableRegion` 互为硬边界（`widgets/selectable_region.dart:189-192`），
    // 每个气泡各自建区域时选区跨不过气泡（改造前：一个 AI 气泡 2 个区域，
    // 跨气泡无法连续选中）。作用域内的 `SelectableTextArea` 自动让位，故气泡 /
    // 思考框 / 推荐行动都无需感知本作用域（见 [SelectableTextScope]）。
    //
    // 窄屏（有抽屉）时把「左滑开抽屉」的识别器放进列表**内部**（即区域之下）：
    // 选中区域为触屏注册的是**横向拖动**识别器（框架刻意这样设计，好让竖向
    // 滚动不受影响，见 `widgets/selectable_region.dart:684-720`），而抽屉左滑
    // 同样是横向拖动；手势竞技场里命中顺序更靠内者先接受，故必须让抽屉识别
    // 器比区域更靠内，否则触屏左滑会被区域吃掉（选区动了、抽屉不开）。
    // 触屏的选中仍由长按路径驱动（[LongPressGestureRecognizer]，不受影响）。
    final list = swipeOpensDrawer
        ? _wrapSwipeGesture(leftward: true, onSwipe: _openDrawer, child: chatList)
        : chatList;
    final messagesList = SelectableTextScope(child: list);
    return Stack(
      children: [
        // 消息区铺满（底部留白避免被悬浮输入面板遮挡）。
        // 固定 key：轨道展开折叠不重建消息区元素。
        Positioned.fill(
          key: const Key('chat_messages_area'),
          child: Listener(
            // 消息区任何一次按下都先收起轨道面板（规格 §7.4）；
            // 用 Listener 而不是 GestureDetector：不能吃掉列表/选区的任何手势。
            onPointerDown: (_) => _railHandle.collapse(),
            child: Container(
              // 与各边栏一致的内容表面背景。
              color: context.narrColors.surface,
              // 刚分叉出来的空分支也要显示列表（否则看不到链首的分支头卡片）。
            child: chatRounds.isEmpty && !showPending && !_chatHasBranchHeader
                  // 链还没对齐当前书：先留白，别把上一本书的空状态/正文闪一下。
                  ? (roundsReady
                      ? _buildEmptyState(context, bookProvider.currentBook)
                      : const SizedBox.shrink())
                  // 原生滚动条（主题已统一为常显细圆角拇指），流式/滚动自动跟随。
                  : messagesList,
            ),
          ),
        ),
        // 伪悬浮输入面板：底部覆盖，同色背景遮挡其后的文本（仅留小空隙）。
        // 固定 key：浮层开合不重建输入面板元素（避免丢失焦点/状态）。
        Positioned(
          key: const Key('chat_composer_area'),
          left: 0,
          right: 0,
          bottom: 0,
          child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              _measureComposerHeight();
              return false;
            },
            child: SizeChangedLayoutNotifier(
              child: _buildComposer(context),
            ),
          ),
        ),
        // 右侧定位轨：贴消息区右缘、纵向铺满。
        // 进度 / 拇指 / 跳转一律走定位层（[_chatLocator]），不读 maxScrollExtent。
        // 数字全部由 ChatRail 自己向 locator 要：父级只在真的重新 build 时才传值，
        // 而滚动/高度回填不会重建外壳（会拿到过期的比例）。
        if (chatRounds.isNotEmpty)
          Positioned(
            key: const Key('chat_rail_area'),
            top: 0,
            // 只占**输入面板以上**的可读区域：面板与滑块都以这段居中，
            // 滑块也不会盖住输入面板右上那排方形按钮（不需要给按钮行让位）。
            bottom: _composerHeight + 8,
            right: 0,
            child: SizedBox(
              // 轨道占用的右侧宽度（滑块贴边 + 滑块 + 间隙 + 最宽的胶囊）：
              // 父级必须给够，否则展开的胶囊会落到父级边界外（实测会报 off-screen）。
              width: ChatRail.reservedWidth,
              child: ChatRail(locator: _chatLocator, handle: _railHandle),
            ),
          ),
      ],
    );
  }

  /// 空状态：DeepSeek 风格问候 + 建议指令卡片。
  /// ChatScreen 直接使用时（如测试）首帧可能尚无当前书籍，故 [book] 可空。
  Widget _buildEmptyState(BuildContext context, Book? book) {
    final suggestions = [
      ('✍️ 写出开篇 - 状态提示词', '''请写一个开篇。
由于此轮为初始轮次，## 角色状态 区块应遵守系统提示词中的 `角色类别描述格式` （如有）而非原样继承第0轮次的格式
开始剧情：
'''),
    ];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const BrandLogo(size: 34, title: 'NarrChat', titleSize: 20),
              const SizedBox(height: 20),
              Text(
                book == null
                    ? '你好，我是 NarrChat，你的专属剧情创作引擎'
                    : '《${book.title}》的创作，从这里开始',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: context.narrColors.textPrimary,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '先在右侧「第 0 轮」侧边栏设定世界状态与角色状态，\n再输入行动或对话指令，开始推进剧情。',
                style: TextStyle(
                  fontSize: 13,
                  color: context.narrColors.textSecondary,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in suggestions)
                    Material(
                      color: context.narrColors.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(color: context.narrColors.divider),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _inputController.text = s.$2,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          child: Text(
                            s.$1,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: context.narrColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 帧末测量悬浮输入面板高度，驱动消息列表底部留白。
  ///
  /// 输入框增行/减行、方形按钮显隐等导致面板高度变化时，
  /// [SizeChangedLayoutNotification] 会触发本方法重新测量。
  void _measureComposerHeight() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box =
          _composerKey.currentContext?.findRenderObject() as RenderBox?;
      final height = box?.size.height ?? 0;
      if (height != _composerHeight && mounted) {
        setState(() => _composerHeight = height);
      }
    });
  }

  /// 伪悬浮输入面板：底部通栏使用与消息区同色的背景，遮挡其后方滚动的文本；
  /// 距底仅留一小点空隙。
  ///
  /// 输入卡上方的方形按钮行**不落入底色面板**——视觉上真悬浮于消息区之上；
  /// 宽屏右侧栏常驻（展开）时隐藏「打开右侧栏」按钮，仅保留滚动到底部按钮；
  /// 按钮行始终右对齐（自动贴右，避免观感奇怪）。
  Widget _buildComposer(BuildContext context) {
    // 只订阅低频信号：流式增量不重建输入面板（生成中/是否有轮次只在起止与
    // 轮次增删时变化）。
    final (isSending, hasRounds) = context.select<RoundProvider, (bool, bool)>(
      (p) => (p.isSending, p.rounds.any((r) => r.roundIndex > 0)),
    );
    // 宽屏侧栏常驻时无需「打开右侧栏」；窄屏/侧栏收起时保留。
    final showSidebarButton = !(_isWide && _sidebarOpen);

    return Container(
      key: _composerKey,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _kContentMaxWidth),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // 输入框外部上方右侧：1:1 方形按钮（从右往左 = 打开侧栏、滚动到底部、
              // 预览请求体）。真悬浮：直接浮于消息区之上，不被底色面板框住。
              // 定位轨只占"输入面板以上"的那段右缘（见 _buildChatArea），所以这一行
              // 可以照常右对齐，不需要为它让位。
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 预览请求体：构建「此刻若发送将发出的请求」JSON（不发送）；
                  // 生成期间输入框与附件已被清空，预览失去意义，故停用。
                  _ComposerSquareButton(
                    icon: Icons.data_object,
                    tooltip: '预览请求体',
                    onPressed: (isSending || _isPreviewing)
                        ? null
                        : _previewRequestBody,
                  ),
                  const SizedBox(width: 8),
                  _ComposerSquareButton(
                    icon: Icons.vertical_align_bottom,
                    tooltip: '滚动到底部',
                    dotVisible: _newContentDot,
                    // 走定位层：窗口不在末端时先补窗口，回的是**全书底部**。
                    onPressed: () => _scrollToBottom(animated: false),
                  ),
                  if (showSidebarButton) ...[
                    const SizedBox(width: 8),
                    _ComposerSquareButton(
                      icon: Icons.view_sidebar_outlined,
                      tooltip: '打开右侧边栏',
                      onPressed: _onToggleSidebar,
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              // 底色面板：仅遮挡输入卡的下方与左右两侧（不含按钮行）。
              Container(
                width: double.infinity,
                color: context.narrColors.surface,
                padding: const EdgeInsets.only(bottom: 12),
                child: _dropTargetWrap(
                  _buildComposerCard(context, isSending),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 打开 / 收起右侧状态栏（宽屏切换固定侧栏，窄屏切换抽屉）。
  void _onToggleSidebar() {
    if (_isWide) {
      _setSidebarOpen(!_sidebarOpen);
    } else {
      if (_drawerOpen) {
        _closeDrawer();
      } else {
        _openDrawer();
      }
    }
  }

  /// 保存每轮选项（思考 / 流式 / 联网搜索）记忆。
  Future<void> _setPerRoundOptions({
    bool? thinking,
    bool? streaming,
    bool? search,
  }) async {
    final aiSettings = context.read<AiSettingsProvider>();
    await aiSettings.setPerRoundOptions(
      thinking: thinking ?? aiSettings.thinking,
      streaming: streaming ?? aiSettings.streaming,
      search: search ?? aiSettings.lastSearch,
    );
  }

  /// 输入卡：多行输入框（2 行起步、最高 8 行，超出内滚，Markdown 高亮自动）
  /// + 文本区与底部控件行之间的小间隙
  /// + 左下角选项下拉 + 右下角发送/停止按钮。
  ///
  /// 默认只容纳 2 行文本：输入到第 3 行起卡片才向上顶高，因此 [_kComposerTextGap]
  /// 是在控件原有高度预算内让出的呼吸空间，不会整体抬高输入卡的默认高度。
  Widget _buildComposerCard(
    BuildContext context,
    bool isSending,
  ) {
    final aiSettings = context.watch<AiSettingsProvider>();
    final experimental = context.watch<ExperimentalSettingsProvider>();
    // Agent 档位驱动左下角徽标与菜单（关 = 传统 Chat 摘要）。
    final agentLevel = experimental.agentModeLevel;
    // 模型菜单顶部的子模型提示：Chat 模式（Agent 关）用不到，不传。
    final subagentHint = agentLevel.isOn
        ? resolveChatSubagentHint(
            platforms: aiSettings.platforms,
            mainPlatformId: aiSettings.selectedPlatformId,
            mainModelId: aiSettings.model,
            mainReasoningEffort: aiSettings.reasoningEffort,
            configuredPlatformId: experimental.subagentPlatformId,
            configuredModelId: experimental.subagentModelId,
            configuredReasoningEffort: experimental.subagentReasoningEffort,
          )
        : null;
    // 模型选择器第二行的思考强度文案：
    // - 模型不支持思考 ⇒ 【无思考】；
    // - 支持思考但本轮关闭（且 Agent 未强制开启）⇒ 【思考off】；
    // - 否则显示当前记住的强度（Agent 期间思考强制开启，按实际发送状态显示）。
    final effectiveThinking =
        aiSettings.supportsThinking && (agentLevel.isOn || aiSettings.thinking);
    final strengthLabel = !aiSettings.supportsThinking
        ? ModelStatusCaption.noThinkingLabel
        : effectiveThinking
            ? aiSettings.reasoningEffort
            : ModelStatusCaption.thinkingOffLabel;
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: context.narrColors.divider),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      // 裁剪：顶部灰条（临时用途）全宽铺满，圆角由卡片提供。
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 临时用途灰条（见 [ComposerInputMode]）：置于卡片最顶部，
          // 与图片条 / 文本区同宽，按发送键即提交该用途而非发出新一轮。
          if (_inputMode != null)
            ComposerInputModeBar(
              label: _inputMode!.label,
              onCancel: _exitInputMode,
            ),
          // 待发送图片缩略条 + 导入进度：置于输入框上方、靠左，
          // 避免图片卡片在输入框下方居中而显得突兀。
          if (_isImportingImages)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _importTotal > 0
                        ? '正在导入图片 $_importDone/$_importTotal…'
                        : '正在导入图片…',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.narrColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  // 用户可感知进度条（总数为 0 时为静态 0，避免不确定动画悬挂）。
                  LinearProgressIndicator(
                    value: _importTotal > 0 ? _importDone / _importTotal : 0,
                  ),
                ],
              ),
            )
          else if (_pendingImages.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: ImagePreviewStrip(
                  key: const Key('composer_image_strip'),
                  images: List.of(_pendingImages),
                  size: 72,
                  onTapImage: (_, i) => showImageViewer(
                    context,
                    List.of(_pendingImages),
                    i,
                    // 查看器删除后同步移除待发送列表项，避免发出时已缺失。
                    onDeleted: (rel) {
                      if (mounted) setState(() => _pendingImages.remove(rel));
                    },
                  ),
                  onRemove: _removePendingImage,
                ),
              ),
            ),
          // 快捷键：Ctrl+V 粘贴（含图片）；Ctrl+Enter 发送。
          CallbackShortcuts(
            bindings: {
              ...textFieldPasteBindings(onPaste: _pasteFromClipboard),
              // Ctrl+Enter：直接发送（多行输入框的回车默认是换行，不触发发送）。
              const SingleActivator(LogicalKeyboardKey.enter, control: true):
                  _send,
            },
            child: TextField(
              controller: _inputController,
              focusNode: _inputFocus,
              onTapOutside: unfocusOnTapOutside,
              minLines: 2,
              maxLines: 8,
              style: TextStyle(
                fontSize: 15,
                height: 1.5,
                color: context.narrColors.textPrimary,
              ),
              decoration: InputDecoration(
                hintText: '输入你的行动或对话…',
                hintStyle: TextStyle(color: context.narrColors.placeholder),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
              ),
              contextMenuBuilder: textFieldContextMenuBuilder(
                onPaste: _pasteFromClipboard,
              ),
              onSubmitted: (_) => _send(),
            ),
          ),
          // 文本区与底部控件行之间的小间隙：仅隔开内容与控件，不随行数变化。
          const SizedBox(height: _kComposerTextGap),
          // 底部行：左下角功能选择栏 + 中间空隙 + 右下角模型选择 + 发送/停止；
          // 右侧模型选择器下方另起一行显示实时字数（竖向两行，右对齐同列）。
          Padding(
            // 下边距 6：控件行本已贴住卡片底部，再留 8 会显得空；上/左/右仍为 8。
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
            child: LayoutBuilder(
              builder: (context, constraints) {
                const sendWidth = 36.0;
                const endGap = 8.0;
                // 留给「左/右两个区域」的可用宽度（去掉发送按钮与其左侧固定间距）。
                // 实时字数与模型选择器同占右侧 1/3（上下两行），不额外占用行宽。
                final available = (constraints.maxWidth - sendWidth - endGap)
                    .clamp(0.0, double.infinity);
                return Row(
                  children: [
                    // 左侧功能选择栏：最长 55%，单行溢出省略，左对齐。
                    ConstrainedBox(
                      constraints:
                          BoxConstraints(maxWidth: available * 0.55),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        widthFactor: 1,
                        heightFactor: 1,
                        child: _ChatModeDropdown(
                          supportsThinking: aiSettings.supportsThinking,
                          supportsStreaming: aiSettings.supportsStreaming,
                          supportsSearch: aiSettings.supportsSearch,
                          supportsVision: aiSettings.supportsVision,
                          agentLevel: agentLevel,
                          thinking: aiSettings.thinking,
                          streaming: aiSettings.streaming,
                          search: aiSettings.lastSearch,
                          onThinkingChanged: (v) =>
                              _setPerRoundOptions(thinking: v),
                          onStreamingChanged: (v) =>
                              _setPerRoundOptions(streaming: v),
                          onSearchChanged: (v) =>
                              _setPerRoundOptions(search: v),
                          onImportImages: _importImages,
                        ),
                      ),
                    ),
                    // 中间空隙：左右都未达到上限时的弹性空间。
                    const Spacer(),
                    // 右侧模型选择器：最长 45%（略高于 1/3，窄屏下模型名不至于被挤成
                    // 省略号）；其触发区第二行为「思考强度 · 实时字数」——同列右对齐、
                    // 贴紧模型名，点它即可展开模型菜单。
                    ConstrainedBox(
                      constraints:
                          BoxConstraints(maxWidth: available * 0.45),
                      child: Align(
                        alignment: Alignment.centerRight,
                        widthFactor: 1,
                        heightFactor: 1,
                        child: ModelSelector(
                          platforms: aiSettings.platforms,
                          selectedPlatformId: aiSettings.selectedPlatformId,
                          selectedModelId: aiSettings.selectedModelId,
                          reasoningEffortFor: aiSettings.reasoningEffortFor,
                          thinkingEnabled: effectiveThinking,
                          onSelect: (platformId, modelId, reasoningEffort) =>
                              aiSettings.setSelectedModel(
                                platformId,
                                modelId,
                                reasoningEffort: reasoningEffort,
                              ),
                          // Agent 模式下在模型菜单顶部提示当前子模型；Chat 模式
                          // 用不到子模型，不显示这一行。
                          menuHeader: subagentHint == null
                              ? null
                              : _SubagentMenuHint(summary: subagentHint.summary),
                          // 思考强度 + 实时字数：常驻显示（空输入为 0 字）。
                          // 字数内部监听控制器，仅本子树随键入重建。
                          caption: ModelStatusCaption(
                            strengthLabel: strengthLabel,
                            controller: _inputController,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: endGap),
                    // 发送/停止按钮：无输入文本（空闲）时禁用，呈浅色（深色主题下为
                    // 深灰），与可点击的品牌蓝态视觉区分；仅随文本变化重建此按钮子树
                    // （整页 build 并不随每次键入重跑）。
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _inputController,
                      builder: (context, value, _) {
                        final hasInput = value.text.trim().isNotEmpty;
                        return SizedBox(
                          width: sendWidth,
                          height: 36,
                          child: IconButton.filled(
                            // 生成中：点击中断（仍显示加载图标）；空闲有输入：发送；
                            // 空闲无输入：禁用（置灰）。
                            onPressed: isSending
                                ? context.read<RoundProvider>().cancelGeneration
                                : hasInput
                                ? _send
                                : null,
                            tooltip: isSending ? '停止生成' : '发送',
                            style: IconButton.styleFrom(
                              backgroundColor: NarrChatTheme.primary,
                              foregroundColor: Colors.white,
                              disabledBackgroundColor: Theme.of(
                                context,
                              ).colorScheme.surfaceContainerHighest,
                              disabledForegroundColor:
                                  context.narrColors.placeholder,
                            ),
                            icon: isSending
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.arrow_upward, size: 18),
                          ),
                        );
                      },
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 侧边栏
  // ---------------------------------------------------------------------------
  Widget _buildSidebar(BuildContext context, {VoidCallback? onClose}) {
    // 仅订阅轮次列表：流式输出时轮次未变化，侧栏不会随每个 chunk 重建。
    final rounds = context.select<RoundProvider, List<Round>>((p) => p.rounds);
    final sidebarProvider = context.watch<SidebarProvider>();
    final latest = rounds.isEmpty ? null : rounds.last;

    final viewedRound = sidebarProvider.isHistoryView
        ? (rounds
                  .where((r) => r.uuid == sidebarProvider.historyRoundUuid)
                  .isNotEmpty
              ? rounds.firstWhere((r) => r.uuid == sidebarProvider.historyRoundUuid)
              : latest)
        : latest;
    // 当前查看轮次在列表中的下标（-1 = 无轮次或该轮次已不在列表中）。
    final viewedIndex = viewedRound == null
        ? -1
        : rounds.indexWhere((r) => r.uuid == viewedRound.uuid);

    return SidebarPanel(
      // 不随轮次更换 key：State（滚动位置 / 折叠状态）跨轮次保留，
      // 轮次内容重置由 SidebarPanel.didUpdateWidget 负责（见其文档）。
      round: viewedRound,
      isHistoryView: sidebarProvider.isHistoryView && viewedRound != null,
      onPreviousRound: viewedIndex > 0
          ? () => _viewSidebarRound(rounds, viewedIndex - 1)
          : null,
      onNextRound: viewedIndex >= 0 && viewedIndex < rounds.length - 1
          ? () => _viewSidebarRound(rounds, viewedIndex + 1)
          : null,
      onBackToCurrent: sidebarProvider.isHistoryView
          ? () => context.read<SidebarProvider>().showCurrent()
          : null,
      onClose: onClose,
      onJumpToRound: _jumpToMemoryEntry,
      onSaveField: (round, field, value) => context
          .read<RoundProvider>()
          .updateRoundField(round.uuid, field, value),
    );
  }

  /// 侧栏顶栏导航：查看 [rounds] 中下标为 [index] 的轮次（越界时忽略）。
  ///
  /// 最新一轮由 [SidebarProvider.showRound] 视为「当前轮次」，其余为历史轮次；
  /// 面板 State 复用，因此跳转后侧栏滚动位置保持不变。
  void _viewSidebarRound(List<Round> rounds, int index) {
    if (index < 0 || index >= rounds.length) return;
    context.read<SidebarProvider>().showRound(rounds[index], rounds.last);
  }
}

/// 拖拽图片进入输入区时显示的「松开以导入」提示浮层。
class _DragToImportHint extends StatelessWidget {
  const _DragToImportHint();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(14),
      ),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.image_outlined, color: scheme.onPrimaryContainer),
          const SizedBox(width: 8),
          Text(
            '松开以导入图片',
            style: TextStyle(
              color: scheme.onPrimaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// 聊天模式选项下拉（复用原每轮选项开关的视觉）。
///
/// - **Agent 关闭**：收起时显示当前启用选项摘要（如「无」「流式 | 思考 | 搜索(BETA)」，
///   搜索段用警告色，不加粗）；流式/思考启用时触发按钮为主题蓝边框+文字；
/// - **Agent 开启（Lv.1）**：触发按钮改为**联网同款警告黄徽标**，
///   文本 = `Agent Lv.1 On (BETA)`；菜单里
///   思考 / 流式 / 搜索显示为用户原配置但**置灰不可切换**（Agent 期间强制开启，
///   只受模型配置页的能力开关限制），并附一行小字说明；
/// - 展开为复选菜单，切换后保持展开可连续操作；
/// - 联网搜索行始终显示 BETA 试验版二级提示（启用=警告色，未启用=灰）；
/// - 模型支持识图时，菜单底部提供「导入图片」入口（Agent 模式下同样保留）。
class _ChatModeDropdown extends StatelessWidget {
  final bool supportsThinking;
  final bool supportsStreaming;
  final bool supportsSearch;
  final bool supportsVision;

  /// 当前 Agent 档位（[AgentModeLevel.off] = 传统 Chat 摘要与可切换菜单）。
  final AgentModeLevel agentLevel;
  final bool thinking;
  final bool streaming;
  final bool search;
  final ValueChanged<bool> onThinkingChanged;
  final ValueChanged<bool> onStreamingChanged;
  final ValueChanged<bool> onSearchChanged;
  final VoidCallback onImportImages;

  const _ChatModeDropdown({
    required this.supportsThinking,
    required this.supportsStreaming,
    required this.supportsSearch,
    required this.supportsVision,
    required this.agentLevel,
    required this.thinking,
    required this.streaming,
    required this.search,
    required this.onThinkingChanged,
    required this.onStreamingChanged,
    required this.onSearchChanged,
    required this.onImportImages,
  });

  /// Agent 强制开启时给每行的说明小字（用户原本配置仍如实显示）。
  static const String _forcedNote = 'Agent 模式已强制开启，此处不可关闭';

  /// 摘要各段（顺序：流式 | 思考 | 搜索(BETA)；Agent 模式改用徽标，不再摘要）。
  List<String> get _activeParts => [
        if (supportsStreaming && streaming) '流式',
        if (supportsThinking && thinking) '思考',
        if (supportsSearch && search) '搜索(BETA)',
      ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 警告色取自主题（浅色=黄棕色、深色=明亮琥珀黄），随深浅模式自动适配。
    final warningColor = context.narrColors.warning;
    final agentOn = agentLevel.isOn;
    final parts = _activeParts;
    // 触发按钮态：Agent 开启 → 警告黄徽标（与联网同款）；
    // 否则：流式/思考任一启用 → 主题蓝；仅搜索启用 → 警告黄；全关 → 灰。
    final blueActive =
        (supportsStreaming && streaming) ||
        (supportsThinking && thinking);
    final searchOnlyActive = !blueActive && supportsSearch && search;
    final triggerActive = agentOn || blueActive || searchOnlyActive;
    final Color triggerColor = agentOn
        ? warningColor
        : blueActive
            ? scheme.primary
            : searchOnlyActive
                ? warningColor
                : scheme.onSurfaceVariant;

    return MenuAnchor(
      // 开启 Material 菜单开合动画（打开 500ms / 关闭 150ms，含高度/透明度/
      // 菜单项错落淡入淡出），与右键/长按菜单、下拉字段的动画观感一致。
      // 菜单圆角/背景继承主题 menuTheme（与设置页下拉菜单一致）。
      animated: true,
      menuChildren: [
        if (agentOn) ...[
          MenuItemButton(
            onPressed: () {},
            closeOnActivate: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check_circle, size: 13, color: warningColor),
                    const SizedBox(width: 4),
                    Text(
                      'AGENT ${agentLevel.label}',
                      style: TextStyle(
                        fontSize: 12,
                        color: warningColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: Text(
                      '实验性功能：设置 → 通用设置 → 会话工作模式（实验性）里选择档位；'
                      '${_agentScopeNote(agentLevel)}；'
                      '思考 / 流式 / 搜索在本模式下强制开启（模型配置页关闭能力'
                      '即可禁用对应功能），兼容性不保证',
                      style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 8),
        ],
        if (supportsThinking)
          _ModeMenuRow(
            label: '思考',
            active: thinking,
            onChanged: agentOn ? null : onThinkingChanged,
            subtitle: agentOn ? _forcedNote : null,
          ),
        if (supportsStreaming)
          _ModeMenuRow(
            label: '流式',
            active: streaming,
            onChanged: agentOn ? null : onStreamingChanged,
            subtitle: agentOn ? _forcedNote : null,
          ),
        if (supportsSearch)
          _ModeMenuRow(
            label: '搜索',
            active: search,
            onChanged: agentOn ? null : onSearchChanged,
            activeLabelColor: warningColor,
            // 二级提示始终显示（启用/禁用一致），且在按钮内可整体点击切换；
            // 未启用时为灰色，启用后为警告色。Agent 模式下额外前置强制开启说明。
            subtitle: agentOn
                ? '$_forcedNote；此功能为试验版，存在大量问题，启动会数倍增加 token 消耗'
                : '此功能为试验版，存在大量问题，启动会数倍增加 token 消耗',
            subtitleColor: search ? warningColor : scheme.onSurfaceVariant,
          ),
        if (supportsVision) ...[
          const Divider(height: 8),
          MenuItemButton(
            closeOnActivate: false,
            leadingIcon: Icon(Icons.image_outlined, size: 18),
            onPressed: onImportImages,
            child: const Text('导入图片'),
          ),
        ],
      ],
      builder: (context, controller, _) {
        return InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            if (controller.isOpen) {
              controller.close();
            } else {
              controller.open();
            }
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              // 启用：主题色淡底 + 主题色边框；全关：浅灰底无边框。
              color: triggerActive
                  ? triggerColor.withValues(alpha: 0.08)
                  : scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
              border: triggerActive
                  ? Border.all(color: triggerColor, width: 1.2)
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.tune, size: 14, color: triggerColor),
                const SizedBox(width: 6),
                // Agent 模式：徽标文本（`Agent Lv.1 On (BETA)`）；
                // 否则：分段渲染摘要，搜索(BETA) 用警告色（不加粗），
                // 无启用项时显示「无」；单行溢出省略（受外层宽度上限约束）。
                Flexible(
                  child: agentOn
                      ? Text(
                          agentLevel.badge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: triggerColor,
                            fontWeight: FontWeight.w500,
                          ),
                        )
                      : Text.rich(
                          TextSpan(
                            children: parts.isEmpty
                                ? const [TextSpan(text: '无')]
                                : [
                                    for (var i = 0; i < parts.length; i++) ...[
                                      if (i > 0) const TextSpan(text: ' | '),
                                      TextSpan(
                                        text: parts[i],
                                        style: TextStyle(
                                          color: parts[i] == '搜索(BETA)'
                                              ? warningColor
                                              : triggerColor,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: triggerColor),
                        ),
                ),
                const SizedBox(width: 6),
                Icon(
                  controller.isOpen
                      ? Icons.arrow_drop_up
                      : Icons.arrow_drop_down,
                  size: 18,
                  color: triggerColor,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 菜单信息块里的一行档位说明（当前只有 Lv.1 一档）。
  static String _agentScopeNote(AgentModeLevel level) => switch (level) {
        AgentModeLevel.off => '',
        AgentModeLevel.lv1 =>
          '启用世界状态 / 历史（记忆总结）工具 + 联网；正文输出 4 个区块'
              '（排除世界状态与记忆总结），两栏由工具读写',
      };
}

/// 下拉菜单复选行（复用原 `_ModeToggleChip` 视觉）。
///
/// 激活态文本/图标用主题色（避免白字在浅色菜单上不可见）；
/// 可带始终显示的二级提示（[subtitle]），整行（含二级文本）均可点击切换。
///
/// [onChanged] 为 null 时**整行禁用**（Agent 模式下思考/流式/搜索由档位强制
/// 开启）：Material 自动置灰、点击无效；行内仍如实显示用户原本配置的开关状态，
/// 由 [subtitle] 的小字说明「为什么点了没反应」。
class _ModeMenuRow extends StatelessWidget {
  final String label;
  final bool active;
  final ValueChanged<bool>? onChanged;

  /// 激活时的文字/图标颜色（默认主题色；搜索行传黄色）。
  final Color? activeLabelColor;

  /// 二级提示文本（如搜索的 BETA 试验版警告），始终显示且可点击。
  final String? subtitle;
  final Color? subtitleColor;

  const _ModeMenuRow({
    required this.label,
    required this.active,
    required this.onChanged,
    this.activeLabelColor,
    this.subtitle,
    this.subtitleColor,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onChanged != null;
    final color = active
        ? (activeLabelColor ?? scheme.primary)
        : scheme.onSurfaceVariant;
    final sub = subtitle;
    return MenuItemButton(
      // 保持菜单展开，便于连续切换多个选项。
      closeOnActivate: false,
      onPressed: enabled ? () => onChanged!(!active) : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                active ? Icons.check_circle : Icons.circle_outlined,
                size: 13,
                color: color,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  color: color,
                  fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ],
          ),
          if (sub != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                sub,
                style: TextStyle(
                  fontSize: 11,
                  color: subtitleColor ?? scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}



/// 输入面板上方的 1:1 方形按钮（40×40）。
///
/// [dotVisible] 为 true 时在右上角显示红点（如滚动到底部按钮在
/// 用户上翻离开底部时）。
class _ComposerSquareButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool dotVisible;

  const _ComposerSquareButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.dotVisible = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: SizedBox(
        width: 40,
        height: 40,
        child: Stack(
          children: [
            Positioned.fill(
              child: Material(
                color: scheme.surfaceContainerLow,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: scheme.outlineVariant),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: onPressed,
                  child: Icon(icon, size: 18, color: scheme.onSurfaceVariant),
                ),
              ),
            ),
            // 红点：右上角。
            if (dotVisible)
              Positioned(
                top: 6,
                right: 6,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Colors.red,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// AI 正在创作中的指示（极简，无气泡）。
///
/// [retryStatus] 非空时，在其下方显示灰字重试提示（错误重连……x/3），
/// 与流式气泡共享 [_RetryStatusText]。
class _TypingBubble extends StatelessWidget {
  /// 当前自动重试进度：(已重试次数, 总次数)；null = 无重试。
  final (int, int)? retryStatus;

  /// 本轮序号（生成中的轮次），页眉显示「第 n 轮 · 正在生成中……」。
  final int roundIndex;

  const _TypingBubble({this.retryStatus, required this.roundIndex});

  @override
  Widget build(BuildContext context) {
    final retry = retryStatus;
    return Align(
      alignment: Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 气泡页眉：头像 + 「第 n 轮 · 正在生成中……」 + 转圈。
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const BrandLogo(size: 30),
              const SizedBox(width: 10),
              Text(
                '第 $roundIndex 轮 · 正在生成中……',
                style: TextStyle(
                  color: context.narrColors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  height: 1,
                ),
              ),
              const SizedBox(width: 6),
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ],
          ),
          if (retry != null) ...[const SizedBox(height: 8), _RetryStatusText(attempt: retry.$1, total: retry.$2)],
        ],
      ),
    );
  }
}

/// 自动重试灰字提示：「错误重连……（x/3）」。
class _RetryStatusText extends StatelessWidget {
  /// 当前已重试次数。
  final int attempt;

  /// 重试总次数。
  final int total;

  const _RetryStatusText({required this.attempt, required this.total});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.refresh, size: 12, color: context.narrColors.textSecondary),
        const SizedBox(width: 5),
        Text(
          '错误重连……（$attempt/$total）',
          style: TextStyle(
            fontSize: 12,
            color: context.narrColors.textSecondary,
          ),
        ),
      ],
    );
  }
}

/// 统一工具块（联网搜索 / 打开页面 / 状态工具）——仅保留这一种工具块，
/// 并继承原各框的优秀体验：
///
/// - **执行中**：自动展开状态明细（约 3~4 行）：进度说明 + 实时流式信息
///   （打开页面的跳转链逐条列出、工具参数摘要）；
/// - **执行成功**：自动收起为一行状态栏（图标 + 名称 + **结果要点** + ✓，
///   与联网搜索框同款形态）：搜索显示「N 条结果」、页面显示「重定向 N 次」、
///   状态工具显示执行结果说明；点击 chevron 展开完整明细
///   （结果列表 / 跳转链 / 结果全文）；
/// - **执行失败**：保持展开完整失败原因（黄色 = 页面拒绝访问 HTTP 4xx/5xx、
///   红色 = 校验失败），错误说明始终可见；
/// - **重定向状态全程继承**：执行中逐条流式展示跳转链，成功后一行状态栏仍
///   带「重定向 N 次」标记，展开可见完整跳转链。
class _ToolEventBox extends StatefulWidget {
  final AgentEventType type;
  final String toolName;
  final String summary;
  final bool searching;
  final bool failed;
  final bool refused;
  final List<SearchResult> results;
  final List<FetchHop> hops;
  final String detail;

  const _ToolEventBox({
    super.key,
    required this.type,
    this.toolName = '',
    this.summary = '',
    required this.searching,
    required this.failed,
    this.refused = false,
    this.results = const [],
    this.hops = const [],
    this.detail = '',
  });

  @override
  State<_ToolEventBox> createState() => _ToolEventBoxState();
}

class _ToolEventBoxState extends State<_ToolEventBox> {
  /// 用户手动展开/收起覆盖（null = 跟随默认：执行中强制展开、结束后
  /// 成功收起为一行 / 失败保持展开）。
  bool? _userOverride;

  @override
  void didUpdateWidget(covariant _ToolEventBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 状态切换（开始 / 结束）后撤销用户覆盖，恢复默认展开策略。
    if (oldWidget.searching != widget.searching) {
      _userOverride = null;
    }
  }

  bool get _isSearch => widget.type == AgentEventType.search;
  bool get _isFetch => widget.type == AgentEventType.fetch;

  IconData get _icon => switch (widget.type) {
        AgentEventType.search => Icons.travel_explore_outlined,
        AgentEventType.fetch => Icons.open_in_new,
        _ => Icons.handyman_outlined,
      };

  /// 标题：工具事件统一为「Tool · 工具名」（联网搜索 / 打开页面 / 状态工具
  /// 只保留一种工具框）；Chat 模式的活动事件无工具名时保留原语义化标题。
  String get _title {
    if (widget.toolName.isNotEmpty) return 'Tool · ${widget.toolName}';
    if (_isSearch) return widget.searching ? '正在搜索' : '联网搜索';
    if (_isFetch) return '打开页面';
    return '工具';
  }

  /// 重定向次数：仅计 HTTP 3xx 与应用级回退跳数
  ///（不含最终成功 / 最终失败收尾跳）。
  int get _redirectCount => widget.hops
      .where(
        (h) =>
            !h.failed &&
            (h.statusCode == null ||
                (h.statusCode! >= 300 && h.statusCode! < 400)),
      )
      .length;

  /// 头部一行摘要（执行结束后即一行状态栏文本，始终携带结果要点）。
  String get _headline {
    if (_isSearch) {
      if (widget.searching) return '「${widget.summary}」搜索中';
      if (widget.failed) {
        return '「${widget.summary}」· ${widget.refused ? '页面拒绝访问' : '搜索失败'}';
      }
      return '「${widget.summary}」· ${widget.results.length} 条结果';
    }
    if (_isFetch) {
      final redirects =
          _redirectCount == 0 ? '' : ' · 重定向 $_redirectCount 次';
      if (widget.failed) return '${widget.summary}$redirects（打开失败）';
      return '${widget.summary}$redirects';
    }
    // 状态工具：完成后展示结果说明（成功说明 / 校验拒绝原因），
    // 执行中展示参数摘要。
    if (!widget.searching && widget.detail.isNotEmpty) return widget.detail;
    return widget.summary;
  }

  /// 是否还有可展开的明细（结束后无明细则无可展开内容）。
  bool get _hasDetail {
    if (_isSearch) {
      return !widget.searching && (widget.results.isNotEmpty || widget.failed);
    }
    if (_isFetch) {
      return !widget.searching && (widget.hops.isNotEmpty || widget.failed);
    }
    return !widget.searching && widget.detail.isNotEmpty;
  }

  /// 展开状态：执行中强制展开；结束后默认（失败展开 / 成功收起），
  /// 用户点击 chevron 可覆盖。
  bool get _expanded {
    if (widget.searching) return true;
    if (_userOverride != null) return _userOverride!;
    return widget.failed;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final searching = widget.searching;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () {
              if (!searching) {
                setState(() => _userOverride = !_expanded);
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  Icon(_icon, size: 15, color: NarrChatTheme.primary),
                  const SizedBox(width: 6),
                  Text(
                    _title,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: NarrChatTheme.primary,
                    ),
                  ),
                  if (_headline.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _headline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: widget.failed && !searching
                              ? context.narrColors.warning
                              : context.narrColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 4),
                  if (searching)
                    const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else if (widget.failed)
                    Icon(
                      Icons.close,
                      size: 14,
                      color: widget.refused
                          ? context.narrColors.warning
                          : const Color(0xFFE5484D),
                    )
                  else
                    const Icon(
                      Icons.check_circle,
                      size: 14,
                      color: NarrChatTheme.primary,
                    ),
                  if (!searching && _hasDetail) ...[
                    const SizedBox(width: 4),
                    Icon(
                      _expanded ? Icons.expand_more : Icons.chevron_right,
                      size: 16,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            Divider(height: 1, color: scheme.outlineVariant),
            _buildBody(context),
          ],
        ],
      ),
    );
  }

  /// 明细区（执行中 = 当前状态明细；展开 = 完整结果）。
  Widget _buildBody(BuildContext context) {
    // 执行中：进度说明 + 实时流式信息（跳转链逐条列出），
    // 配合头部构成 3~4 行状态栏。
    if (widget.searching) {
      if (_isFetch) {
        return _bodyPadding(
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '正在打开页面…',
                style: TextStyle(
                  fontSize: 12,
                  color: context.narrColors.textSecondary,
                ),
              ),
              // 重定向状态全程继承：执行中即逐条流式展示跳转链。
              for (final hop in widget.hops) ...[
                const SizedBox(height: 4),
                _HopLine(hop: hop),
              ],
            ],
          ),
        );
      }
      final text = _isSearch
          ? '正在搜索「${widget.summary}」…，稍后将在此列示结果'
          : '正在执行，稍后将在此展示执行结果…';
      return _bodyPadding(
        Text(
          text,
          style: TextStyle(
            fontSize: 12,
            color: context.narrColors.textSecondary,
          ),
        ),
      );
    }
    // 执行结束 / 用户展开：完整明细。
    if (_isSearch) {
      return _buildSearchResults(context);
    }
    if (_isFetch) {
      if (widget.hops.isEmpty && !widget.failed) {
        return const SizedBox.shrink();
      }
      return _bodyPadding(
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.failed)
              Text(
                widget.refused
                    ? '页面拒绝访问（HTTP 4xx/5xx），未能获取内容'
                    : '打开页面失败',
                style: TextStyle(
                  fontSize: 12,
                  color: widget.refused
                      ? context.narrColors.warning
                      : context.narrColors.textSecondary,
                ),
              ),
            for (var i = 0; i < widget.hops.length; i++) ...[
              if (i > 0 || widget.failed) const SizedBox(height: 4),
              _HopLine(hop: widget.hops[i]),
            ],
          ],
        ),
      );
    }
    // 状态工具：执行结果说明（成功说明 / 校验拒绝原因）。
    if (widget.detail.isEmpty) return const SizedBox.shrink();
    return _bodyPadding(
      Text(
        widget.detail,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          color: widget.failed
              ? context.narrColors.warning
              : context.narrColors.textSecondary,
        ),
      ),
    );
  }

  /// 搜索明细：结果列表（标题 / 链接 / 摘要）。
  Widget _buildSearchResults(BuildContext context) {
    final results = widget.results;
    if (widget.failed) {
      return _bodyPadding(
        Text(
          widget.refused
              ? '页面拒绝访问（HTTP 4xx/5xx），未能获取内容'
              : '搜索失败，未获取到结果',
          style: TextStyle(
            fontSize: 12,
            color: context.narrColors.textSecondary,
          ),
        ),
      );
    }
    if (results.isEmpty) {
      return _bodyPadding(
        Text(
          '未获取到结果',
          style: TextStyle(
            fontSize: 12,
            color: context.narrColors.textSecondary,
          ),
        ),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 150),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < results.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              Text(
                '${i + 1}. ${results[i].title}',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: context.narrColors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                results[i].url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: context.narrColors.textSecondary,
                ),
              ),
              if (results[i].snippet.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  results[i].snippet,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: context.narrColors.textSecondary,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _bodyPadding(Widget child) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
        child: child,
      );
}

/// 第二步「状态维护」的流式框：正文之后单独请求的维护过程。
///
/// 维护文本只在这里展示，绝不进入正文；工具调用仍由时间线的
/// `Tool · narrchat_editHistory` 框承载。
class _MaintenanceStreamBox extends StatelessWidget {
  final String content;
  final bool active;

  const _MaintenanceStreamBox({
    required this.content,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = content.trim();
    return Container(
      key: const ValueKey('agent_maintenance_box'),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.build_circle_outlined,
                size: 15,
                color: NarrChatTheme.primary,
              ),
              const SizedBox(width: 6),
              const Text(
                '状态维护',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: NarrChatTheme.primary,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  active ? '正在整理本轮记忆总结……' : '已完成',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: context.narrColors.textSecondary,
                  ),
                ),
              ),
              if (active)
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                const Icon(
                  Icons.check_circle,
                  size: 14,
                  color: NarrChatTheme.primary,
                ),
            ],
          ),
          if (text.isNotEmpty) ...[
            const SizedBox(height: 6),
            StreamingMarkdown(
              data: content,
              trailing: active ? '▍' : '',
              base: TextStyle(
                fontSize: 12,
                height: 1.5,
                color: context.narrColors.textPrimary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 维护成功后的灰色临时提示：标题 + 本次维护的实际改动。
///
/// 只在内存里活到下一轮 / 关闭 APP。详情由 `RoundProvider` 在落库成功时算好
/// （记忆区间 / 世界行数 / 角色名单）；这里只负责拼接与展示。
class _MaintenanceDoneHint extends StatelessWidget {
  /// 详情后缀（空串 = 只显示标题）。
  final String detail;

  const _MaintenanceDoneHint({this.detail = ''});

  @override
  Widget build(BuildContext context) {
    final suffix = detail.trim();
    return Text(
      suffix.isEmpty ? '状态维护已完成' : '状态维护已完成 · $suffix',
      key: const ValueKey('agent_maintenance_done'),
      style: TextStyle(
        fontSize: 12,
        color: context.narrColors.textSecondary,
      ),
    );
  }
}

/// 提示框（三态）：级别由 `round_stack.message_status` 决定——
/// `warning`（黄，缺省）/ `error`（红）/ `info`（中性，预留给将来）。
///
/// 两种用法同一形态——
/// - 生成中：流式气泡顶部实时提示本轮已跳过的状态修改；
/// - 结束后：挂在对应轮次上的**常驻**提示（随代入库、随代云同步）。
///
/// **没有关闭入口**：提示是「代」的一部分，只在重生成 / 切换 / 删除该轮时
/// 随代一起变化，不能由用户单独抹掉。
class _AgentWarningsBox extends StatelessWidget {
  /// 缺省标题：说明这些提示的含义（状态修改未通过校验）。
  static const String defaultTitle = '部分状态修改未通过校验，已跳过（不影响剧情正文）';

  final List<String> warnings;

  /// 提示级别（`null` = 与 `info` 同款的中性视觉）。
  final NoticeKind? status;

  const _AgentWarningsBox({
    required this.warnings,
    this.status,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = _noticeColor(context, status);
    return Container(
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: accent.withValues(alpha: 0.4)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            defaultTitle,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: accent,
            ),
          ),
          for (final w in warnings)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(
                w,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 提示级别 → [NoticeKind]（`null` / 未知级别按 `info` 的中性视觉处理）。
NoticeKind? _noticeKindOf(String? status) => switch (status) {
      'warning' => NoticeKind.warning,
      'error' => NoticeKind.error,
      'info' => NoticeKind.info,
      _ => null,
    };

/// 提示级别 → 主题配色（`null` / `info` → 中性；`warning` → 黄；`error` → 红）。
Color _noticeColor(BuildContext context, NoticeKind? kind) => switch (kind) {
      NoticeKind.warning => context.narrColors.warning,
      NoticeKind.error => Theme.of(context).colorScheme.error,
      _ => Theme.of(context).colorScheme.onSurfaceVariant,
    };

/// 抓取跳转链的一行：URL + 状态码 / 应用重定向 / 失败终止点。
class _HopLine extends StatelessWidget {
  final FetchHop hop;
  const _HopLine({required this.hop});

  @override
  Widget build(BuildContext context) {
    final colors = context.narrColors;
    final isAppRedirect = hop.statusCode == null;
    final failed = hop.failed;
    return Row(
      children: [
        Icon(
          failed
              ? Icons.arrow_forward
              : (isAppRedirect
                  ? Icons.swap_horiz
                  : Icons.arrow_forward),
          size: 12,
          color: failed
              ? const Color(0xFFE5484D)
              : (isAppRedirect
                  ? colors.warning
                  : NarrChatTheme.primary),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            hop.url,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: colors.textSecondary),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          failed
              ? 'HTTP ${hop.statusCode}'
              : (isAppRedirect ? '应用重定向' : '${hop.statusCode}'),
          style: TextStyle(
            fontSize: 11,
            color: failed
                ? const Color(0xFFE5484D)
                : (isAppRedirect ? colors.warning : colors.textSecondary),
          ),
        ),
        const SizedBox(width: 3),
        failed
            ? const Icon(Icons.close, size: 12, color: Color(0xFFE5484D))
            : const Icon(Icons.check, size: 12, color: NarrChatTheme.primary),
      ],
    );
  }
}

/// 思考框：每个框独立展开/折叠状态（多思考框互不影响）。
///
/// - 折叠：4~5 行固定高度、**恒贴内容末尾**、**不允许手动滚动**——折叠区只是
///   「最新推理」的只读预览，在这么一条窄缝里翻找既费劲又容易停在半行上，
///   要读全文请展开（见下）；**只渲染末尾窗口**（[thinkingTailWindow]）——
///   折叠区仅 4~5 行可见，而全文排版成本随思考链长度线性上升，是「思考链
///   越长越卡」的主因；
/// - 展开：全部内容内联展示（自动跟随交由聊天区全局滚动）；
///   **双击正文任意位置直接收起**——长思考链展开后头部早已滚出视口，
///   只靠点击头部收起得先滚回顶端；
/// - 思考进行中显示转圈，完成后显示 ✓。
///
/// 正文按**纯文本**渲染（[PlainTextPreview]），不走 Markdown：
/// - 性能：思考内容每个流式增量都会重建，全量 Markdown 解析 + widget 构树
///   + 多段落排版在其中占比很高（代码块还会触发逐字符正则着色）；
/// - 观感：Markdown 的「段内单换行折叠为空格」规则会把模型的原始分行合成一堵
///   文字墙，纯文本更忠实。
///
/// ⚠️ 展开态渲染全文（用户显式操作，代价可预期）：生成中展开时每个增量仍会
/// 重排全文，生成结束后内容冻结则不再重排。
class _ThinkingBox extends StatefulWidget {
  final String content;
  final bool done;

  const _ThinkingBox({super.key, required this.content, required this.done});

  @override
  State<_ThinkingBox> createState() => _ThinkingBoxState();
}

class _ThinkingBoxState extends State<_ThinkingBox> {
  bool _expanded = false;

  /// 折叠态展示文案：**恒为末尾窗口**（[thinkingTailWindow]；内容未超上限时
  /// 即全文）。
  ///
  /// 折叠区只露 4~5 行且不允许手动滚动，渲染全文的唯一效果就是每个流式增量
  /// 多付一次整段排版（见 [thinkingTailWindow]）——「贴着末尾的窗口」与全文
  /// 露出来的那几行完全一致，故内容是否冻结都不必放开全文。
  String get _collapsedData =>
      thinkingTailWindow(widget.content) ?? widget.content;

  /// 思考正文样式（13px / 1.5 行高 / 次要文本色，与既有一致）。
  TextStyle _baseStyle(BuildContext context) => TextStyle(
        fontSize: 13,
        height: 1.5,
        color: context.narrColors.textSecondary,
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 头部：思考中 + 状态（转圈 / ✓）+ chevron。
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: Row(
                children: [
                  const Icon(
                    Icons.psychology_outlined,
                    size: 15,
                    color: NarrChatTheme.primary,
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    '思考中',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: NarrChatTheme.primary,
                    ),
                  ),
                  const Spacer(),
                  if (widget.done)
                    const Icon(
                      Icons.check_circle,
                      size: 14,
                      color: NarrChatTheme.primary,
                    )
                  else
                    const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  const SizedBox(width: 4),
                  Icon(
                    _expanded ? Icons.expand_more : Icons.chevron_right,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
          // 折叠：4~5 行固定高度、恒贴末尾、不可手动滚动（只渲染末尾窗口）；
          // 展开：全部内容内联，双击正文即收起。两态均为纯文本渲染（见类文档）。
          if (_expanded)
            GestureDetector(
              // 整块正文（含四周留白）都可双击：长思考链展开后头部远在视口之外，
              // 只能就近双击正文收起。行内双击识别器比外层选中区域的识别器更深，
              // 故「双击选词」让位给「双击收起」（与推荐行动选项行同一约定）；
              // 单击 / 长按 / 拖动仍归选中区域。
              behavior: HitTestBehavior.opaque,
              onDoubleTap: () => setState(() => _expanded = false),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
                child: PlainTextPreview(
                  data: widget.content,
                  base: _baseStyle(context),
                ),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 96),
              child: SingleChildScrollView(
                // 反向：偏移 0 恒等于内容末尾 —— 折叠态不写一行程序滚动代码就永远
                // 贴着最新思考（内容增长、窗口向后滑动都自动跟上）。
                reverse: true,
                // 折叠态不允许手动滚动：这里是只读预览，要读全文请展开。
                physics: const NeverScrollableScrollPhysics(),
                // 不继承 PrimaryScrollController：路由会提供一个（移动端默认继承），
                // 继承等于把这个小框顶成「主滚动」。
                primary: false,
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                child: PlainTextPreview(
                  data: _collapsedData,
                  base: _baseStyle(context),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 生成中的气泡插槽（消息列里的最后一格）。
///
/// **自身**订阅 [RoundProvider] 的流式字段（正文 / 思考事件 / 正文边界 /
/// 常驻警告 / 重试进度），把每个流式增量的重建范围限制在这一小块：
/// 顶栏 / 侧栏 / 输入面板 / 整个消息列（含全部历史气泡）都不再随增量重建——
/// 整页重建是移动端生成期间卡顿的主因。
///
/// [showTimeline] / [roundIndex] 来自外壳的低频信号（见 [_ChatShellSignals]），
/// 使本插槽无需自行判定展示模式。
class _StreamingSlot extends StatefulWidget {
  /// 是否处于块时间线展示模式（流式传输 / 非流式回放）。
  final bool showTimeline;

  /// 本轮序号（生成中的轮次）。
  final int roundIndex;

  /// 流式正文容器的锚点 Key（供流式 → 落库交接量同一段正文的位置）。
  final Key? narrativeKey;

  const _StreamingSlot({
    required this.showTimeline,
    required this.roundIndex,
    this.narrativeKey,
  });

  @override
  State<_StreamingSlot> createState() => _StreamingSlotState();
}

/// 时间线最后一帧的快照。
///
/// 生成收尾时 provider 会先清空 `streamingContent` 并令 `showTimeline=false`，
/// 再异步落库、最后才令 `isSending=false`。若中间立刻换成小转圈气泡，整行高度
/// 会骤减，读者正在看的正文会被甩出构建范围，最后连正文锚点都量不到。这里把
/// 最后一帧保留到 `isSending` 结束，让「流式行 → 落库行」在一次布局里交接。
class _StreamingSnapshot {
  const _StreamingSnapshot({
    required this.content,
    required this.agentEvents,
    required this.contentBoundaryIndex,
    required this.agentWarnings,
    required this.maintenanceActive,
    required this.maintenanceContent,
    required this.retryStatus,
  });

  final String content;
  final List<AgentEvent> agentEvents;
  final int contentBoundaryIndex;
  final List<String> agentWarnings;
  final bool maintenanceActive;
  final String maintenanceContent;
  final (int, int)? retryStatus;
}

class _StreamingSlotState extends State<_StreamingSlot> {
  _StreamingSnapshot? _lastTimeline;

  @override
  Widget build(BuildContext context) {
    final rp = context.watch<RoundProvider>();
    final snapshot = widget.showTimeline
        ? _StreamingSnapshot(
            content: rp.streamingContent,
            agentEvents: List<AgentEvent>.of(rp.agentEvents),
            contentBoundaryIndex: rp.contentBoundaryIndex,
            agentWarnings: List<String>.of(rp.agentWarnings),
            maintenanceActive: rp.agentMaintenanceActive,
            maintenanceContent: rp.agentMaintenanceContent,
            retryStatus: rp.retryStatus,
          )
        : _lastTimeline;
    if (widget.showTimeline && snapshot != null) _lastTimeline = snapshot;
    // 收尾过渡期（showTimeline 已关、isSending 尚未结束）继续展示最后一帧，
    // 避免整行高度先塌一次；最终落库行会在下一次外壳重建时替换它。
    final showCached =
        !widget.showTimeline && rp.isSending && _lastTimeline != null;
    if (!widget.showTimeline && !showCached) {
      return _TypingBubble(
        retryStatus: rp.retryStatus,
        roundIndex: widget.roundIndex,
      );
    }
    final shown = widget.showTimeline ? snapshot! : _lastTimeline!;
    return _StreamingBubble(
      content: shown.content,
      agentEvents: shown.agentEvents,
      contentBoundaryIndex: shown.contentBoundaryIndex,
      agentWarnings: shown.agentWarnings,
      maintenanceActive: shown.maintenanceActive,
      maintenanceContent: shown.maintenanceContent,
      retryStatus: shown.retryStatus,
      roundIndex: widget.roundIndex,
      narrativeKey: widget.narrativeKey,
    );
  }
}

/// AI 流式输出气泡：实时显示剧情正文。
///
/// - 思考：每轮一个独立思考框（折叠 4~5 行自动滚动 / 展开全量内联）；
/// - 联网搜索：Copilot 风格固定高度可展开细节框；
/// - 生成期间气泡最底部持续显示转圈图标。
class _StreamingBubble extends StatefulWidget {
  final String content;
  final List<AgentEvent> agentEvents;

  /// 正文起点边界（-1 = 正文尚未开始）：正文是「块外」的特殊块，
  /// 插入到事件序列的该下标位置（此前的块在正文上方、之后的块在下方）。
  final int contentBoundaryIndex;

  /// AGENT 模式状态钳制警告（维护失败 / 取消 / 缺项）。
  final List<String> agentWarnings;

  /// 第二步「状态维护」是否正在进行。
  final bool maintenanceActive;

  /// 维护回合的流式文本（只进维护框）。
  final String maintenanceContent;

  /// 当前自动重试进度：(已重试次数, 总次数)；null = 无重试。
  final (int, int)? retryStatus;

  /// 本轮序号（生成中的轮次），窄屏头部显示「第 n 轮」标注。
  final int roundIndex;

  /// 正文容器锚点（只包正文，不含思考 / 工具 / 维护框和页眉）。
  final Key? narrativeKey;

  const _StreamingBubble({
    required this.content,
    required this.agentEvents,
    required this.roundIndex,
    this.contentBoundaryIndex = -1,
    this.agentWarnings = const [],
    this.maintenanceActive = false,
    this.maintenanceContent = '',
    this.retryStatus,
    this.narrativeKey,
  });

  @override
  State<_StreamingBubble> createState() => _StreamingBubbleState();
}

class _StreamingBubbleState extends State<_StreamingBubble> {
  @override
  Widget build(BuildContext context) {
    final content = widget.content;
    final events = widget.agentEvents;
    final retry = widget.retryStatus;
    final warnings = widget.agentWarnings;
    final headerText = widget.maintenanceActive
        ? '第 ${widget.roundIndex} 轮 · 状态维护中……'
        : '第 ${widget.roundIndex} 轮 · 正在生成中……';

    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final narrow = isNarrowWidth(available);
        // 正文列（时间线块 + 维护框 + 警告 + 生成提示），三种布局共用。
        final body = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // Agent 时间线：思考 / 搜索 / 打开页 / 状态工具**严格按
            // AI 返回顺序**交错；正文是「块外」特殊块，插入到
            // [contentBoundaryIndex] 处（此前的块在上、之后的块在下）。
            ..._buildOrderedBlocks(context, events, content, retry),
            // 第二步维护：正文之后单独的新请求，文本只进这个流式框。
            if (widget.maintenanceActive ||
                widget.maintenanceContent.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              _MaintenanceStreamBox(
                content: widget.maintenanceContent,
                active: widget.maintenanceActive,
              ),
            ],
            // AGENT 模式钳制警告：维护失败 / 取消 / 缺项。
            if (warnings.isNotEmpty) ...[
              const SizedBox(height: 8),
              _AgentWarningsBox(warnings: warnings),
            ],
          ],
        );

        // 与 ChatBubble 一致：窄屏头像移至正文上方并左对齐（Align 避免被
        // stretch 拉宽后居中）、正文左右对齐；宽屏头像内嵌、正文受阅读列宽上限约束。
        if (narrow) {
          return Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: available,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const BrandLogo(size: 30),
                      const SizedBox(width: 10),
                      // 气泡页眉：窄屏「头像 + 第 n 轮 · 正在生成中…… + 转圈」。
                      Text(
                        headerText,
                        style: TextStyle(
                          // 软件二级描述文本色（次要文本色），随主题切换。
                          color: context.narrColors.textSecondary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          height: 1,
                        ),
                      ),
                      const SizedBox(width: 6),
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  body,
                ],
              ),
            ),
          );
        }
        return Align(
          alignment: Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: chatBubbleMaxWidth(available),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const BrandLogo(size: 30),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 气泡页眉：宽屏「第 n 轮 · 正在生成中…… + 转圈」
                      // 置于正文上方、顶部与头像顶部对齐。
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            headerText,
                            style: TextStyle(
                              // 软件二级描述文本色（次要文本色），随主题切换。
                              color: context.narrColors.textSecondary,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              height: 1,
                            ),
                          ),
                          const SizedBox(width: 6),
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      body,
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 按返回顺序构建时间线子块：正文在 [contentBoundaryIndex] 处插入。
  List<Widget> _buildOrderedBlocks(
    BuildContext context,
    List<AgentEvent> events,
    String content,
    (int, int)? retry,
  ) {
    final blocks = <Widget>[];
    final boundary = widget.contentBoundaryIndex;
    var narrativeRendered = false;
    for (var i = 0; i < events.length; i++) {
      // 正文起点：插在边界下标处（此前块之上、之后块之下的「块外」正文）。
      if (i == boundary && content.isNotEmpty) {
        if (blocks.isNotEmpty) blocks.add(const SizedBox(height: 8));
        blocks.add(_narrativeText(context, content));
        narrativeRendered = true;
      }
      if (i > 0) blocks.add(const SizedBox(height: 8));
      final e = events[i];
      switch (e.type) {
        case AgentEventType.thinking:
          blocks.add(
            // 独立重绘边界：块内容在流式结束后即冻结，正文增长只应重绘正文本身，
            // 不该让已完成的长思考链随每个增量重新记录绘制指令（移动端明显）。
            RepaintBoundary(
              child: _ThinkingBox(
                key: ValueKey('think_$i'),
                content: e.content,
                done: e.done,
              ),
            ),
          );
        case AgentEventType.search:
        case AgentEventType.fetch:
        case AgentEventType.tool:
          // 统一工具块：搜索 / 打开页面 / 状态工具同一形态——执行中
          // 展示当前明细（约 3~4 行状态栏），结束自动收起为一行可展开。
          // 重绘边界同思考块（结果 / 跳转明细可能很长）。
          blocks.add(
            RepaintBoundary(
              child: _ToolEventBox(
                key: ValueKey('tool_$i'),
                type: e.type,
                toolName: e.toolName,
                summary: e.content,
                searching: e.searching,
                failed: e.failed,
                refused: e.refused,
                results: e.results,
                hops: e.hops,
                detail: e.toolDetail,
              ),
            ),
          );
      }
    }
    // 正文尚未就位（边界未命中 / 尚未开始时）：渲染在事件之后（或单独）。
    if (content.isNotEmpty && !narrativeRendered) {
      if (blocks.isNotEmpty) blocks.add(const SizedBox(height: 8));
      if (retry != null) blocks.add(_retryLine(context, retry));
      blocks.add(_narrativeText(context, content));
      narrativeRendered = true;
    } else if (retry != null) {
      // 重试提示紧邻正文之前（正文已就位时）。
      final insertAt = blocks.length;
      blocks.insert(
        insertAt,
        Padding(
          padding: EdgeInsets.only(
            top: blocks.isEmpty ? 0 : 8,
          ),
          child: _RetryStatusText(attempt: retry.$1, total: retry.$2),
        ),
      );
    }
    return blocks;
  }

  /// 生成中的正文：按块增量渲染（见 [StreamingMarkdown]）。
  ///
  /// 流式期间正文每帧都在增长，整段重解析 + 重排的成本随正文长度线性上升
  /// （实测 8000 字时单次增量约 10ms）。已封闭的段落在此被冻结复用，
  /// 每帧只重排尾部残块；末尾光标经 [StreamingMarkdown.trailing] 附着，
  /// 不参与块切分。
  Widget _narrativeText(BuildContext context, String content) {
    return KeyedSubtree(
      key: widget.narrativeKey,
      child: StreamingMarkdown(
        data: content,
        trailing: '▍',
        base: TextStyle(
          fontSize: 15,
          height: 1.65,
          color: context.narrColors.textPrimary,
        ),
      ),
    );
  }

  Widget _retryLine(BuildContext context, (int, int) retry) {
    return _RetryStatusText(attempt: retry.$1, total: retry.$2);
  }
}

/// Chat 页模型菜单顶部的「当前子模型」提示行。
///
/// 只在 Agent 模式下由 [ModelSelector.menuHeader] 插入一级模型列表顶部；
/// 内容由 [resolveChatSubagentHint] 计算（模型名 + 思考强度；与当前模型相同
/// 时明确写出「与当前模型相同」）。纯展示，不拦截菜单的点击与关闭行为。
class _SubagentMenuHint extends StatelessWidget {
  const _SubagentMenuHint({required this.summary});

  final String summary;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('chat_subagent_model_hint'),
      margin: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        children: [
          Icon(Icons.alt_route, size: 14, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Text(
            '子模型',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              summary,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                height: 1.25,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
