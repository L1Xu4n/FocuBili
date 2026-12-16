import '../learning/learning_add_sheet.dart';
import 'dart:async';
import 'dart:collection';

import 'package:focubili/features/common/app_network_image.dart';
import 'package:flutter/foundation.dart' show listEquals, setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show MatrixUtils, RenderAbstractViewport;
import '../../services/bilibili_course_link.dart';
import '../../services/bilibili_image_url_policy.dart';

import '../../core/layout/adaptive_layout.dart';
import '../../core/layout/adaptive_two_column_list.dart';
import '../../core/layout/app_scroll_behavior.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/v7_palette.dart';
import '../../core/widgets/drag_selection_region.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/user_search.dart';
import '../../models/learning_list_entry.dart';
import '../../models/video_preview.dart';
import '../../models/public_profile.dart';
import '../../models/search_content_filter.dart';
import '../../models/content_blocklist.dart';
import '../../services/content_blocklist_service.dart';
import '../../services/search_content_filter_service.dart';
import '../../services/bilibili_service.dart';
import '../../services/learning_list_service.dart';
import '../../services/multi_category_video_search.dart';
import '../../services/problem_diagnostics_service.dart';
import '../../services/search_history_service.dart';
import '../../services/cache_lifecycle.dart';
import '../common/discovery_batch_selection.dart';
import '../common/video_batch_actions.dart';
import '../profile/user_profile_page.dart';
import '../profile/content_blocklist_page.dart';
import 'content_block_actions.dart';
import 'search_content_filter_controls.dart';
import 'search_filter_sheet.dart';
import 'search_video_row.dart';

/// 标识搜索页当前查找公开视频还是公开用户。
enum _SearchMode { videos, users }

/// 标识视频结果“更多选项”菜单中可以执行的操作。
enum _SearchResultMenuAction {
  toggleLearningList,
  selectParts,
  blockVideo,
  blockCreator,
}

/// 保存搜索筛选面板中的内容分区编号和中文名称。
class _SearchCategory {
  /// 创建一个可以传给 B 站搜索接口的内容分区选项。
  const _SearchCategory(this.id, this.label);

  final int id;
  final String label;
}

typedef _FilterSelection = ({VideoSearchFilter filter, Set<int> categories});

/// 搜索页支持关键词候选、筛选、分页、BV 直达和主动选择的视频结果。
class SearchPage extends StatefulWidget {
  /// 创建搜索页面；测试可以替换网络服务和本机学习清单服务。
  const SearchPage({
    super.key,
    this.service,
    this.userSearchService,
    this.learningListService,
    this.onBackRequested,
  });

  final BilibiliService? service;
  final BilibiliUserSearchService? userSearchService;
  final LearningListService? learningListService;

  /// 可选的首页返回回调；独立打开搜索页时保持原有无返回按钮的布局。
  final VoidCallback? onBackRequested;

  /// 创建搜索页状态，保存输入、分页、筛选、候选词和结果列表。
  @override
  State<SearchPage> createState() => _SearchPageState();
}

/// 管理关键词搜索、BV 查询、增量加载、筛选和进入播放器的页面状态。
class _SearchPageState extends State<SearchPage> {
  static const int _maxEpisodeCountLookupConcurrency = 2;
  static final RegExp _bvidPattern = RegExp(
    r'BV[0-9A-Za-z]{10}',
    caseSensitive: false,
  );
  static const List<_SearchCategory> _categories = <_SearchCategory>[
    _SearchCategory(1, '动画'),
    _SearchCategory(13, '番剧'),
    _SearchCategory(168, '国创'),
    _SearchCategory(3, '音乐'),
    _SearchCategory(129, '舞蹈'),
    _SearchCategory(4, '游戏'),
    _SearchCategory(36, '知识'),
    _SearchCategory(188, '科技'),
    _SearchCategory(234, '运动'),
    _SearchCategory(223, '汽车'),
    _SearchCategory(160, '生活'),
    _SearchCategory(211, '美食'),
    _SearchCategory(217, '动物'),
    _SearchCategory(119, '鬼畜'),
    _SearchCategory(155, '时尚'),
    _SearchCategory(202, '资讯'),
    _SearchCategory(5, '娱乐'),
    _SearchCategory(181, '影视'),
    _SearchCategory(177, '纪录'),
    _SearchCategory(23, '电影'),
    _SearchCategory(11, '电视'),
  ];

  final TextEditingController _controller = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _resultScrollController = ScrollController();
  final SearchHistoryService _historyService = SearchHistoryService();
  final Queue<VideoSearchResult> _episodeCountLookupQueue =
      Queue<VideoSearchResult>();
  final Set<String> _episodeCountLookupAttemptedBvids = <String>{};
  final _episodeRows = <String, (VideoSearchResult, BuildContext, int)>{};
  bool _episodeVisibilityCheckScheduled = false;
  final Map<String, String> _fallbackEpisodeCountTexts = <String, String>{};
  late final BilibiliService _service;
  late final BilibiliUserSearchService _userSearchService;
  late final LearningListService _learningListService;
  late final VideoBatchActions _batchActions;
  final _batchSelection = DiscoveryBatchSelection();
  bool _batchBusy = false;
  late final ProblemDiagnosticsService _problemDiagnosticsService;
  final SearchContentFilterService _contentFilterService =
      const SearchContentFilterService();
  SearchContentFilter _contentFilter = const SearchContentFilter();
  ContentBlocklist _blocklist = const ContentBlocklist();
  final Map<String, int> _knownSearchOwnerMids = {};
  final Map<String, List<String>> _knownSearchTags = {};
  late final Future<void> _contentFilterReady;
  Timer? _suggestionDebounce;
  VideoPreview? _directResult;
  List<VideoSearchResult> _searchResults = const <VideoSearchResult>[];
  List<String> _suggestions = const <String>[];
  String? _errorMessage;
  String? _openingBvid;
  String? _addingBvid;
  String _activeQuery = '';
  bool _loading = false;
  bool _loadingMore = false;
  bool _hasSubmitted = false;
  int _requestGeneration = 0;
  bool _autoLoadFailed = false;
  bool _filterSheetOpen = false;
  int _currentPage = 0;
  int _totalPages = 0;
  int _activeEpisodeCountLookups = 0;
  VideoSearchFilter _filter = const VideoSearchFilter();
  Set<int> _categoryIds = const {};
  final _categorySearchPool = MultiCategorySearchPool();
  MultiCategoryVideoSearch? _categorySearch;
  UserSearchFilter _userFilter = const UserSearchFilter();
  List<UserSearchResult> _userResults = const <UserSearchResult>[];
  _SearchMode _searchMode = _SearchMode.videos;
  List<String> _searchHistory = const <String>[];
  Set<String> _learningTaskIds = <String>{};
  final Map<String, int> _knownSearchInitialPartCids = <String, int>{};

  /// 页面创建后初始化服务、监听、本机搜索历史和学习清单状态。
  @override
  void initState() {
    super.initState();
    _service = widget.service ?? BilibiliVideoInfoService();
    _learningListService = widget.learningListService ?? LearningListService();
    _batchActions = VideoBatchActions(
      learningService: _learningListService,
      videoService: _service,
    );
    _problemDiagnosticsService = ProblemDiagnosticsService();
    _userSearchService =
        widget.userSearchService ??
        (_service is BilibiliUserSearchService
            ? _service as BilibiliUserSearchService
            : BilibiliVideoInfoService());
    CacheLifecycle.account.addListener(_accountChanged);
    _resultScrollController.addListener(_handleResultScroll);
    _searchFocusNode.addListener(_handleSearchFocusChange);
    _loadSearchHistory();
    _contentFilterReady = _loadContentFilter();
    ContentBlocklistService.changes.addListener(_reloadBlocklist);
    unawaited(_loadLearningListMembership());
  }

  /// 释放输入、焦点、滚动和候选词计时器，避免页面销毁后继续请求。
  @override
  void dispose() {
    CacheLifecycle.account.removeListener(_accountChanged);
    ContentBlocklistService.changes.removeListener(_reloadBlocklist);
    _requestGeneration++;
    _categorySearch?.close();
    _suggestionDebounce?.cancel();
    _resultScrollController
      ..removeListener(_handleResultScroll)
      ..dispose();
    _searchFocusNode
      ..removeListener(_handleSearchFocusChange)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  /// 搜索结果接近底部时自动请求下一页，并防止同一页重复加载。
  void _handleResultScroll() {
    _scheduleEpisodeVisibilityCheck();
    if (!_resultScrollController.hasClients ||
        _resultScrollController.position.extentAfter > 160 ||
        _autoLoadFailed) {
      return;
    }
    unawaited(_loadMoreResults());
  }

  /// Continues while the viewport is at the bottom, stopping on errors or exhausted pages.
  void _scheduleFilteredPage() {
    if (_searchMode != _SearchMode.videos ||
        _categorySearch != null ||
        _loading ||
        _loadingMore ||
        _autoLoadFailed ||
        _currentPage <= 0 ||
        _currentPage >= _totalPages) {
      return;
    }
    final generation = _requestGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          generation != _requestGeneration ||
          _loading ||
          _loadingMore ||
          _autoLoadFailed ||
          !_resultScrollController.hasClients ||
          _resultScrollController.position.extentAfter > 160) {
        return;
      }
      unawaited(_loadMoreResults());
    });
  }

  /// 焦点变化时刷新候选词区域，失去焦点后隐藏候选列表。
  void _handleSearchFocusChange() {
    if (mounted) {
      setState(() {});
    }
  }

  /// Restores independent search rules before accepting the first search request.
  Future<void> _loadContentFilter() async {
    final filter = await _contentFilterService.load();
    await _reloadBlocklist();
    if (!mounted) {
      return;
    }
    setState(() {
      _contentFilter = filter;
    });
    _scheduleFilteredPage();
  }

  /// Preserves raw results so changing local rules never loses fetched content.
  List<VideoSearchResult> get _visibleSearchResults => _searchResults
      .where(
        (result) =>
            _contentFilter.includes(result) && _blocklistIncludes(result),
      )
      .toList(growable: false);

  bool _blocklistIncludes(VideoSearchResult result) => _blocklist.includes(
    result,
    knownOwnerMid: _knownSearchOwnerMids[result.bvid],
    knownTags: _knownSearchTags[result.bvid] ?? const [],
  );

  List<UserSearchResult> get _visibleUserResults => _userResults
      .where(
        (result) =>
            !_blocklist.blocksCreator(uid: result.mid, nickname: result.name),
      )
      .toList(growable: false);

  Future<void> _reloadBlocklist() async {
    try {
      final list = await const ContentBlocklistService().load();
      if (!mounted) return;
      setState(() {
        _blocklist = list;
        _batchSelection.reset();
      });
      _scheduleFilteredPage();
    } catch (_) {
      if (mounted) _showTransientMessage('黑名单读取失败，请到黑名单页面重试。');
    }
  }

  Future<void> _openBlocklist() => Navigator.of(
    context,
  ).push<void>(MaterialPageRoute(builder: (_) => const ContentBlocklistPage()));

  Future<void> _blockSearchCreator(VideoSearchResult result) async {
    if (_addingBvid != null) return;
    final generation = _requestGeneration;
    setState(() => _addingBvid = result.bvid);
    try {
      // Missing search metadata is resolved before storing a stable ID.
      final knownMid = _knownSearchOwnerMids[result.bvid];
      // Disagreeing list records must not turn an explicit block action into
      // a write against an arbitrary creator. Resolve only on this user action.
      final resolved =
          knownMid ??
          (result.additionalReportedOwnerMids.isEmpty ? result.ownerMid : 0);
      final video = resolved > 0
          ? null
          : await _service.lookupVideo(result.bvid);
      final mid = video?.ownerMid ?? resolved;
      if (!mounted || generation != _requestGeneration) return;
      if (mid <= 0) {
        _showTransientMessage('暂时无法确定 UP 主 UID，请稍后重试。');
        return;
      }
      setState(() => _knownSearchOwnerMids[result.bvid] = mid);
      await ContentBlockActions.creator(
        context,
        mid: mid,
        name: video?.ownerName ?? result.ownerName,
      );
    } catch (_) {
      if (mounted) _showTransientMessage('无法读取 UP 主资料，请稍后重试。');
    } finally {
      if (mounted) setState(() => _addingBvid = null);
    }
  }

  /// Counts only learning-rule exclusions, not results rejected solely for popularity.
  int get _filteredLearningCount => _contentFilter.learningOnly
      ? _searchResults.where(_contentFilter.isProbablyUnrelated).length
      : 0;

  /// 输入变化后延迟请求候选词，避免每输入一个字符都立即访问网络。
  void _handleSearchInputChanged(String value) {
    _suggestionDebounce?.cancel();
    final String input = value.trim();
    if (_searchMode == _SearchMode.users ||
        input.isEmpty ||
        _bvidPattern.hasMatch(input) ||
        BilibiliCourseLink.fromInput(input) != null) {
      setState(() => _suggestions = const <String>[]);
      return;
    }
    setState(() {});
    final generation = _requestGeneration;
    _suggestionDebounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_loadSuggestions(input, generation));
    });
  }

  /// 请求并显示与当前输入完全对应的候选词，忽略已经过时的异步结果。
  Future<void> _loadSuggestions(String input, int generation) async {
    bool current() =>
        mounted &&
        generation == _requestGeneration &&
        _searchMode == _SearchMode.videos &&
        _controller.text.trim() == input;
    try {
      final List<String> suggestions = await _service.suggestKeywords(input);
      if (!current()) return;
      setState(() => _suggestions = suggestions);
    } catch (_) {
      if (current()) {
        setState(() => _suggestions = const <String>[]);
      }
    }
  }

  bool _isDirectVideoInput(String input) =>
      _bvidPattern.hasMatch(input) ||
      BilibiliCourseLink.fromInput(input) != null;

  VideoSearchFilter get _singleCategoryFilter => _filter.copyWith(
    categoryId: _categoryIds.length == 1 ? _categoryIds.single : null,
    clearCategory: _categoryIds.length != 1,
    categoryLabel: _categoryIds.length == 1
        ? _categories
              .firstWhere((category) => category.id == _categoryIds.single)
              .label
        : '全部',
  );

  /// Record the committed input and invalidate old results before awaiting
  /// local storage. Tab changes can safely reuse it even in a cold start.
  Future<void> _submitSearch({String? query, bool recordHistory = true}) async {
    final generation = ++_requestGeneration;
    final mode = _searchMode;
    final input = query ?? _controller.text.trim();
    final opensDirectly =
        mode == _SearchMode.videos && _isDirectVideoInput(input);
    final filter = _singleCategoryFilter;
    final userFilter = _userFilter;
    final categories =
        mode == _SearchMode.videos &&
            input.isNotEmpty &&
            !opensDirectly &&
            _categoryIds.length > 1
        ? MultiCategoryVideoSearch(
            service: _service,
            pool: _categorySearchPool,
            keyword: input,
            filter: filter,
            categoryIds: _categoryIds,
          )
        : null;
    bool current() =>
        mounted && generation == _requestGeneration && mode == _searchMode;
    _knownSearchTags.clear();
    _searchFocusNode.unfocus();
    _suggestionDebounce?.cancel();
    _categorySearch?.close();
    setState(() {
      _resetSearchResults(query: input, loading: true, submitted: true);
      _categorySearch = categories;
    });
    try {
      await _contentFilterReady;
      if (!current()) return;
      if (input.isEmpty) {
        throw BilibiliLookupException(
          mode == _SearchMode.videos ? '请输入关键词、BV 号或视频链接。' : '请输入要搜索的用户名。',
        );
      }
      final history = recordHistory
          ? await _historyService.addHistory(input)
          : _searchHistory;
      if (!current()) return;
      final VideoPreview? directResult = opensDirectly
          ? await _lookupExplicitSearchVideo(input, generation: generation)
          : null;
      final VideoSearchPage? searchPage =
          opensDirectly || mode == _SearchMode.users || categories != null
          ? null
          : await _service.searchVideos(input, page: 1, filter: filter);
      final UserSearchPage? userPage = mode == _SearchMode.users
          ? await _userSearchService.searchUsers(
              input,
              page: 1,
              filter: userFilter,
            )
          : null;
      if (categories != null) await categories.loadNext();
      if (!current()) return;
      setState(() {
        _searchHistory = history;
        _directResult = directResult;
        _searchResults = categories?.results ?? searchPage?.results ?? const [];
        _userResults = userPage?.results ?? const [];
        _currentPage = searchPage?.page ?? userPage?.page ?? 0;
        _totalPages = searchPage?.totalPages ?? userPage?.totalPages ?? 0;
        _loading = false;
      });
      if (_resultScrollController.hasClients) {
        _resultScrollController.jumpTo(0);
      }
      _scheduleFilteredPage();
    } on BilibiliLookupException catch (error) {
      if (!current()) return;
      if (error.isTransportFailure) {
        // The transport already recorded the specific failure without the query.
        _showLookupError(error.message);
        return;
      }
      _reportSearchError(input, mode, error.message);
    } catch (error) {
      if (!current()) return;
      unawaited(
        _problemDiagnosticsService.recordUnexpectedError(
          operation: mode == _SearchMode.videos
              ? 'search_video'
              : 'search_user',
          errorType: error.runtimeType.toString(),
        ),
      );
      _showLookupError('搜索处理失败，请稍后重试或查看问题诊断。');
    }
  }

  void _reportSearchError(String input, _SearchMode mode, String reason) {
    if (input.isNotEmpty) {
      unawaited(
        _problemDiagnosticsService.recordNetworkFailure(
          operation: mode == _SearchMode.videos
              ? 'search_video'
              : 'search_user',
          message: reason,
        ),
      );
    }
    _showLookupError(reason);
  }

  /// 请求下一页并按 BV 号去重追加，失败时保留已经显示的搜索结果。
  Future<void> _loadMoreResults() async {
    final categories = _categorySearch;
    if (categories != null) {
      if (categories.hasNext) await _loadCategoryPages(categories);
      return;
    }
    if (_loading ||
        _loadingMore ||
        _activeQuery.isEmpty ||
        (_searchMode == _SearchMode.videos &&
            _bvidPattern.hasMatch(_activeQuery)) ||
        _currentPage <= 0 ||
        _currentPage >= _totalPages) {
      return;
    }
    final generation = _requestGeneration;
    final mode = _searchMode;
    setState(() {
      _loadingMore = true;
      _autoLoadFailed = false;
    });
    try {
      if (_searchMode == _SearchMode.users) {
        final UserSearchPage nextPage = await _userSearchService.searchUsers(
          _activeQuery,
          page: _currentPage + 1,
          filter: _userFilter,
        );
        if (!mounted ||
            generation != _requestGeneration ||
            mode != _searchMode) {
          return;
        }
        final Set<int> existingMids = _userResults
            .map((UserSearchResult result) => result.mid)
            .toSet();
        setState(() {
          _userResults = <UserSearchResult>[
            ..._userResults,
            ...nextPage.results.where(
              (UserSearchResult result) => existingMids.add(result.mid),
            ),
          ];
          _currentPage = nextPage.page;
          _totalPages = nextPage.totalPages;
          _loadingMore = false;
        });
        return;
      }
      final VideoSearchPage nextPage = await _service.searchVideos(
        _activeQuery,
        page: _currentPage + 1,
        filter: _singleCategoryFilter,
      );
      if (!mounted || generation != _requestGeneration || mode != _searchMode) {
        return;
      }
      if (nextPage.page <= _currentPage) {
        throw const FormatException('Search page did not advance');
      }
      final Set<String> existingBvids = _searchResults
          .map((VideoSearchResult result) => result.bvid)
          .toSet();
      setState(() {
        _searchResults = <VideoSearchResult>[
          ..._searchResults,
          ...nextPage.results.where(
            (VideoSearchResult result) => existingBvids.add(result.bvid),
          ),
        ];
        _currentPage = nextPage.page;
        _totalPages = nextPage.totalPages;
        _loadingMore = false;
      });
      _scheduleFilteredPage();
    } catch (_) {
      if (mounted && generation == _requestGeneration && mode == _searchMode) {
        setState(() {
          _loadingMore = false;
          _autoLoadFailed = true;
        });
        _showTransientMessage('下一页加载失败，请稍后重试。');
      }
    }
  }

  Future<void> _loadCategoryPages(
    MultiCategoryVideoSearch categories, {
    bool retry = false,
  }) async {
    if (_loading || _loadingMore || !identical(_categorySearch, categories)) {
      return;
    }
    final generation = _requestGeneration;
    setState(() => _loadingMore = true);
    if (retry) {
      await categories.retryFailures();
    } else {
      await categories.loadNext();
    }
    if (!mounted ||
        generation != _requestGeneration ||
        !identical(_categorySearch, categories)) {
      return;
    }
    setState(() {
      _searchResults = categories.results;
      _loadingMore = false;
    });
  }

  /// 从本地存储加载搜索记录，并在页面仍存在时更新记录栏。
  Future<void> _loadSearchHistory() async {
    final List<String> history = await _historyService.loadHistory();
    if (mounted) {
      setState(() => _searchHistory = history);
    }
  }

  /// 读取本机学习清单中的“BV + CID”标识，让同一视频不同 P 的菜单状态互不干扰。
  Future<void> _loadLearningListMembership() async {
    final entries = await _learningListService.loadEntries();
    if (mounted) {
      setState(() {
        _learningTaskIds = entries.map((entry) => entry.stableId).toSet();
      });
    }
  }

  /// 判断当前已知分 P 是否在学习清单中；轻量搜索结果尚未查询 CID 时不会误判同视频其他 P。
  bool _isVideoPartInLearningList(VideoPreview video) {
    return _learningTaskIds.contains('${video.bvid}:${video.initialPart.cid}');
  }

  /// 用服务返回的完整任务列表刷新本机成员标识，避免新增或移除一个 P 影响同视频其他 P。
  void _replaceLearningTaskIds(List<LearningListEntry> entries) {
    _learningTaskIds = entries
        .map((LearningListEntry entry) => entry.stableId)
        .toSet();
  }

  /// 将候选词或搜索记录放入输入框，并立即按当前筛选条件搜索。
  void _selectSuggestedQuery(String value) {
    _controller.text = value;
    _controller.selection = TextSelection.collapsed(offset: value.length);
    unawaited(_submitSearch());
  }

  /// 先询问用户，只有明确确认后才清空设备中的全部搜索记录。
  Future<void> _clearSearchHistory() async {
    final bool confirmed =
        await showDialog<bool>(
          context: context,
          builder: (BuildContext dialogContext) {
            return AlertDialog(
              key: const Key('clear-search-history-dialog'),
              title: const Text('清除搜索记录？'),
              content: const Text('确定清除全部搜索记录吗？此操作无法撤销。'),
              actions: <Widget>[
                TextButton(
                  key: const Key('cancel-clear-search-history'),
                  // 取消按钮函数关闭弹窗，并把“未确认”结果返回给调用方。
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  key: const Key('confirm-clear-search-history'),
                  // 清除按钮函数关闭弹窗，并把“已确认”结果返回给调用方。
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('清除'),
                ),
              ],
            );
          },
        ) ??
        false;
    if (!confirmed) {
      return;
    }
    final List<String> history = await _historyService.clearHistory();
    if (mounted) {
      setState(() => _searchHistory = history);
    }
  }

  /// 在异步搜索失败时安全更新错误状态，并清除本轮空结果。
  void _showLookupError(String message) {
    if (!mounted) {
      return;
    }
    setState(() {
      _loading = false;
      _loadingMore = false;
      _directResult = null;
      _searchResults = const <VideoSearchResult>[];
      _userResults = const <UserSearchResult>[];
      _errorMessage = message;
    });
  }

  void _resetSearchResults({
    required String query,
    required bool loading,
    required bool submitted,
  }) {
    _batchSelection.reset();
    _directResult = null;
    _searchResults = const [];
    _userResults = const [];
    _suggestions = const [];
    _errorMessage = null;
    _loading = loading;
    _loadingMore = false;
    _hasSubmitted = submitted;
    _activeQuery = query;
    _currentPage = 0;
    _totalPages = 0;
    _autoLoadFailed = false;
    _categorySearch = null;
  }

  /// Clearing or changing modes invalidates all previous asynchronous results.
  void _clearInput() {
    _requestGeneration++;
    _suggestionDebounce?.cancel();
    _categorySearch?.close();
    _controller.clear();
    setState(
      () => _resetSearchResults(query: '', loading: false, submitted: false),
    );
  }

  void _accountChanged() {
    // An unsubmitted draft stays in the field; it is never sent for the new
    // account by changing tabs, and a late result cannot repopulate the view.
    if (!mounted) return;
    _requestGeneration++;
    _suggestionDebounce?.cancel();
    _categorySearch?.close();
    _knownSearchTags.clear();
    _knownSearchOwnerMids.clear();
    _knownSearchInitialPartCids.clear();
    _episodeCountLookupQueue.clear();
    _episodeRows.clear();
    _episodeCountLookupAttemptedBvids.clear();
    _fallbackEpisodeCountTexts.clear();
    setState(
      () => _resetSearchResults(query: '', loading: false, submitted: false),
    );
  }

  void _changeSearchMode(Set<_SearchMode> values) {
    if (values.isEmpty || values.first == _searchMode) return;
    final input = _activeQuery;
    final mode = values.first;
    if (input.isNotEmpty &&
        (mode == _SearchMode.videos || !_isDirectVideoInput(input))) {
      setState(() => _searchMode = mode);
      unawaited(_submitSearch(query: input, recordHistory: false));
    } else {
      _requestGeneration++;
      _suggestionDebounce?.cancel();
      _categorySearch?.close();
      setState(() {
        _searchMode = mode;
        _resetSearchResults(query: input, loading: false, submitted: false);
      });
    }
  }

  /// 打开用户搜索结果对应的公开主页。
  void _openUserResult(UserSearchResult result) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        // 用户主页构建函数先显示搜索资料，再由公开接口补全内容。
        builder: (BuildContext context) => UserProfilePage(
          mid: result.mid,
          initialName: result.name,
          initialAvatarUrl: result.avatarUrl,
          initialSign: result.signature,
          initialOfficialDescription: result.certification,
        ),
      ),
    );
  }

  /// 把查询到的完整视频作为参数打开原生播放器页面。
  void _openVideo(VideoPreview video) {
    Navigator.of(context).pushNamed(AppRoutes.player, arguments: video);
  }

  /// Lookup tags only when the user explicitly requests this video, if it
  /// needs checking and none are already available in the list or detail.
  Future<VideoPreview> _lookupExplicitSearchVideo(
    String input, {
    required int generation,
    bool hasKnownTags = false,
    VideoPreview? existing,
  }) async {
    final service = _service;
    final video = existing ?? await service.lookupVideo(input);
    if (!mounted ||
        generation != _requestGeneration ||
        !_blocklist.hasTagRules ||
        hasKnownTags ||
        _knownSearchTags.containsKey(video.bvid) ||
        video.tags.isNotEmpty ||
        video.isCourse ||
        video.fromOfflineCache ||
        !_blocklist.includesPreview(video) ||
        service is! BilibiliVideoTagSource) {
      return video;
    }
    try {
      final tags = await (service as BilibiliVideoTagSource).loadVideoTags(
        video.bvid,
      );
      if (mounted && generation == _requestGeneration) {
        _knownSearchTags[video.bvid] = tags;
      }
      return tags.isEmpty ? video : video.withTags(tags);
    } catch (_) {
      // Missing tag metadata does not block a video by itself.
      return video;
    }
  }

  /// 点击关键词结果后查询完整分P信息，再把可播放视频交给播放器页面。
  Future<void> _openSearchResult(
    VideoSearchResult result, {
    VideoPreview? direct,
  }) async {
    if (_openingBvid != null || _addingBvid != null) {
      return;
    }
    final generation = _requestGeneration;
    setState(() => _openingBvid = result.bvid);
    bool isCurrent() {
      if (!mounted) return false;
      if (generation == _requestGeneration) return true;
      if (_openingBvid == result.bvid) setState(() => _openingBvid = null);
      return false;
    }

    try {
      final VideoPreview video = await _lookupExplicitSearchVideo(
        result.bvid,
        generation: generation,
        existing: direct,
        hasKnownTags:
            result.tags.isNotEmpty ||
            (_knownSearchTags[result.bvid]?.isNotEmpty ?? false),
      );
      if (!isCurrent()) return;
      setState(() {
        _openingBvid = null;
        if (direct != null && _directResult?.bvid == direct.bvid) {
          _directResult = video;
        }
        _knownSearchInitialPartCids[result.bvid] = video.initialPart.cid;
        // Only consume tags from this already requested detail; a tagless
        // search row never starts a new lookup just to check the blacklist.
        if (video.tags.isNotEmpty) _knownSearchTags[result.bvid] = video.tags;
        if (video.ownerMid > 0) {
          _knownSearchOwnerMids[result.bvid] = video.ownerMid;
        }
      });
      if (!_blocklist.includesPreview(video) || !_blocklistIncludes(result)) {
        _showTransientMessage('这条视频命中黑名单规则，未打开。');
        _scheduleFilteredPage();
        return;
      }
      _openVideo(video);
    } on BilibiliLookupException catch (error) {
      if (isCurrent()) _showSearchResultError(error.message);
    } catch (_) {
      if (isCurrent()) _showSearchResultError('无法打开这条搜索结果，请检查网络后重试。');
    }
  }

  /// 保留当前列表并用三秒系统提示展示单条结果的详情查询错误。
  void _showSearchResultError(String message) {
    if (!mounted) {
      return;
    }
    setState(() => _openingBvid = null);
    _showTransientMessage(message);
  }

  /// 显示统一为三秒的临时系统提示。
  void _showTransientMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
      );
  }

  /// 将已查询完成视频的默认分 P 加入本机学习清单，不会覆盖同一视频已经加入的其他 P。
  Future<void> _addVideoToLearningList(VideoPreview video) async {
    if (_addingBvid != null) {
      return;
    }
    setState(() => _addingBvid = video.bvid);
    try {
      setState(() => _addingBvid = null);
      final batchResult = await LearningAddSheet.show(
        context,
        video: video,
        service: _learningListService,
      );
      if (batchResult == null) return;
      final entries = batchResult.entries;
      if (mounted) {
        setState(() => _replaceLearningTaskIds(entries));
        _showTransientMessage('已加入所选分 P，已有进度已保留。');
      }
    } catch (_) {
      if (mounted) {
        _showTransientMessage('加入学习清单失败，请稍后重试。');
      }
    } finally {
      if (mounted) {
        setState(() => _addingBvid = null);
      }
    }
  }

  /// 查询搜索卡片缺少的完整分 P 资料后加入默认 P，避免轻量搜索结果误删同视频其他 P。
  Future<void> _addSearchResultToLearningList(VideoSearchResult result) async {
    if (_addingBvid != null || _openingBvid != null) {
      return;
    }
    setState(() => _addingBvid = result.bvid);
    try {
      final VideoPreview video = await _service.lookupVideo(result.bvid);
      if (!mounted) return;
      setState(() => _addingBvid = null);
      final batchResult = await LearningAddSheet.show(
        context,
        video: video,
        service: _learningListService,
      );
      if (batchResult == null) return;
      final entries = batchResult.entries;
      if (mounted) {
        setState(() {
          _knownSearchInitialPartCids[result.bvid] = video.initialPart.cid;
          _replaceLearningTaskIds(entries);
        });
        _showTransientMessage('已加入所选分 P，已有进度已保留。');
      }
    } on BilibiliLookupException catch (error) {
      if (mounted) {
        _showTransientMessage('无法加入学习清单：${error.message}');
      }
    } catch (_) {
      if (mounted) {
        _showTransientMessage('加入学习清单失败，请检查网络后重试。');
      }
    } finally {
      if (mounted) {
        setState(() => _addingBvid = null);
      }
    }
  }

  /// 再次选择已加入的默认分 P 时先询问用户，再只从清单移除这一条分 P。
  Future<void> _removeVideoFromLearningList(VideoPreview video) async {
    if (_addingBvid != null || _openingBvid != null) {
      return;
    }
    final bool confirmed =
        await showDialog<bool>(
          context: context,
          builder: (BuildContext dialogContext) {
            return AlertDialog(
              title: const Text('取消加入学习清单？'),
              content: Text(
                '这只会移除 P${video.initialPart.pageNumber} 的学习任务，不会删除同视频其他 P、观看记录和笔记。',
              ),
              actions: <Widget>[
                TextButton(
                  // 取消按钮函数关闭询问框并保留当前学习任务。
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('保留'),
                ),
                FilledButton(
                  // 确认按钮函数关闭询问框，并继续执行移除操作。
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('取消加入'),
                ),
              ],
            );
          },
        ) ??
        false;
    if (!confirmed || !mounted) {
      return;
    }
    setState(() => _addingBvid = video.bvid);
    try {
      final List<LearningListEntry> entries = await _learningListService.remove(
        video.bvid,
        partCid: video.initialPart.cid,
      );
      if (mounted) {
        setState(() => _replaceLearningTaskIds(entries));
        _showTransientMessage('已取消加入学习清单。');
      }
    } catch (_) {
      if (mounted) {
        _showTransientMessage('取消加入失败，请稍后重试。');
      }
    } finally {
      if (mounted) {
        setState(() => _addingBvid = null);
      }
    }
  }

  /// 查询轻量搜索结果的默认分 P 后执行精确移除，避免仅凭 BV 号删掉同视频其他任务。
  Future<void> _removeSearchResultFromLearningList(
    VideoSearchResult result,
  ) async {
    if (_addingBvid != null || _openingBvid != null) {
      return;
    }
    setState(() => _openingBvid = result.bvid);
    try {
      final VideoPreview video = await _service.lookupVideo(result.bvid);
      if (!mounted) {
        return;
      }
      setState(() {
        _openingBvid = null;
        _knownSearchInitialPartCids[result.bvid] = video.initialPart.cid;
      });
      await _removeVideoFromLearningList(video);
    } on BilibiliLookupException catch (error) {
      _showSearchResultError(error.message);
    } catch (_) {
      _showSearchResultError('无法读取分 P 信息，请检查网络后重试。');
    }
  }

  /// 处理 BV 直达结果的更多菜单，在加入和取消加入之间切换。
  void _handleDirectResultMenuAction(
    _SearchResultMenuAction action,
    VideoPreview video,
  ) {
    switch (action) {
      case _SearchResultMenuAction.blockVideo:
        unawaited(
          ContentBlockActions.video(
            context,
            bvid: video.bvid,
            title: video.title,
          ),
        );
        return;
      case _SearchResultMenuAction.blockCreator:
        if (video.ownerMid > 0) {
          unawaited(
            ContentBlockActions.creator(
              context,
              mid: video.ownerMid,
              name: video.ownerName,
            ),
          );
        }
        return;
      case _SearchResultMenuAction.selectParts:
        unawaited(_addVideoToLearningList(video));
        break;
      case _SearchResultMenuAction.toggleLearningList:
        if (_isVideoPartInLearningList(video)) {
          unawaited(_removeVideoFromLearningList(video));
          return;
        }
        unawaited(_addVideoToLearningList(video));
        break;
    }
  }

  /// 处理关键词视频结果的更多菜单，缺少详情时仍沿用原来的补查加入流程。
  void _handleSearchResultMenuAction(
    _SearchResultMenuAction action,
    VideoSearchResult result,
  ) {
    switch (action) {
      case _SearchResultMenuAction.blockVideo:
        unawaited(
          ContentBlockActions.video(
            context,
            bvid: result.bvid,
            title: result.title,
          ),
        );
        return;
      case _SearchResultMenuAction.blockCreator:
        unawaited(_blockSearchCreator(result));
        return;
      case _SearchResultMenuAction.selectParts:
        unawaited(_addSearchResultToLearningList(result));
        break;
      case _SearchResultMenuAction.toggleLearningList:
        final int? initialPartCid = _knownSearchInitialPartCids[result.bvid];
        if (initialPartCid != null &&
            _learningTaskIds.contains('${result.bvid}:$initialPartCid')) {
          unawaited(_removeSearchResultFromLearningList(result));
          return;
        }
        unawaited(_addSearchResultToLearningList(result));
        break;
    }
  }

  /// 在布局后只排入与列表视口相交的卡片，并移除已离屏的待发项。
  void _scheduleEpisodeVisibilityCheck() {
    if (_episodeVisibilityCheckScheduled) return;
    _episodeVisibilityCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _episodeVisibilityCheckScheduled = false;
      if (!mounted) return;
      _episodeRows.removeWhere(
        (_, row) => !row.$2.mounted || row.$3 != _requestGeneration,
      );
      _episodeCountLookupQueue.removeWhere(
        (row) => !_isEpisodeRowVisible(row.bvid),
      );
      final queued = _episodeCountLookupQueue.map((row) => row.bvid).toSet();
      for (final row in _episodeRows.values) {
        final result = row.$1;
        if (!_episodeCountLookupAttemptedBvids.contains(result.bvid) &&
            !queued.contains(result.bvid) &&
            _isEpisodeRowVisible(result.bvid)) {
          _episodeCountLookupQueue.addLast(result);
        }
      }
      _pumpEpisodeCountLookups();
    });
  }

  /// 使用实际绘制位置，排除预渲染或仍挂载在缓存区的列表项。
  bool _isEpisodeRowVisible(String bvid) {
    final row = _episodeRows[bvid];
    if (row == null ||
        !row.$2.mounted ||
        row.$3 != _requestGeneration ||
        !_isSearchResultDisplayed(bvid)) {
      return false;
    }
    final render = row.$2.findRenderObject();
    if (render == null || !render.attached) return false;
    final viewport = RenderAbstractViewport.maybeOf(render);
    if (viewport == null || !viewport.attached) return false;
    final bounds = MatrixUtils.transformRect(
      render.getTransformTo(viewport),
      render.paintBounds,
    );
    return viewport.paintBounds.overlaps(bounds);
  }

  /// 判断某个 BV 号是否仍在当前搜索列表中，防止切换关键词后补查旧卡片。
  bool _isSearchResultDisplayed(String bvid) {
    return _searchResults.any(
      (VideoSearchResult result) => result.bvid == bvid,
    );
  }

  /// 在最多两个并发请求的限制内，依次启动已渲染卡片的分集详情补查。
  void _pumpEpisodeCountLookups() {
    while (_activeEpisodeCountLookups < _maxEpisodeCountLookupConcurrency &&
        _episodeCountLookupQueue.isNotEmpty) {
      final VideoSearchResult result = _episodeCountLookupQueue.removeFirst();
      if (!_isEpisodeRowVisible(result.bvid) ||
          !_episodeCountLookupAttemptedBvids.add(result.bvid)) {
        continue;
      }
      _activeEpisodeCountLookups += 1;
      unawaited(_resolveEpisodeCountFallback(result));
    }
  }

  /// 查询视频详情并仅在分P数大于一时写入“共 N P”的补充角标。
  ///
  /// 请求失败会被静默保留在“已尝试”集合中：卡片仍能点击播放，且不会因
  /// 每次滚动重新发起同一条失败请求。
  Future<void> _resolveEpisodeCountFallback(VideoSearchResult result) async {
    final generation = _requestGeneration;
    try {
      final VideoPreview video = await _service.lookupVideo(result.bvid);
      final int partCount = video.parts.length;
      if (mounted &&
          generation == _requestGeneration &&
          partCount > 1 &&
          _isSearchResultDisplayed(result.bvid)) {
        setState(() {
          _fallbackEpisodeCountTexts[result.bvid] = '共 $partCount P';
        });
      }
    } catch (_) {
      // 分集补查失败不影响现有结果的展示或点击播放。
    } finally {
      _activeEpisodeCountLookups -= 1;
      if (mounted) {
        _pumpEpisodeCountLookups();
      }
    }
  }

  /// 返回服务端原始分集文字；仅在它缺失时使用详情补查得到的文字。
  String _episodeCountTextFor(VideoSearchResult result) {
    return result.episodeCountText.isNotEmpty
        ? result.episodeCountText
        : (_fallbackEpisodeCountTexts[result.bvid] ?? '');
  }

  /// 切换排序方式并立即重新请求第一页结果。
  void _changeSearchOrder(VideoSearchOrder order) {
    if (_filter.order == order) {
      return;
    }
    setState(() => _filter = _filter.copyWith(order: order));
    if (_controller.text.trim().isNotEmpty) {
      unawaited(_submitSearch());
    }
  }

  /// 切换用户排序方式，并在输入非空时立即重新请求第一页。
  void _changeUserSearchOrder(UserSearchOrder order) {
    if (_userFilter.order == order) {
      return;
    }
    setState(() => _userFilter = _userFilter.copyWith(order: order));
    if (_controller.text.trim().isNotEmpty) {
      unawaited(_submitSearch());
    }
  }

  /// 打开用户类型筛选面板，支持全部、UP 主、普通用户和认证用户。
  Future<void> _openUserFilterSheet() async {
    final selectedType = await SearchFilterSheet.show<UserSearchType>(
      context,
      builder: (context) => SearchFilterSheet(
        title: '用户分类',
        onClose: () => Navigator.of(context).pop(),
        content: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final type in UserSearchType.values)
              V7PillChip(
                label: _userTypeLabel(type),
                selected: type == _userFilter.type,
                onTap: () => Navigator.of(context).pop(type),
              ),
          ],
        ),
      ),
    );
    if (!mounted || selectedType == null || selectedType == _userFilter.type) {
      return;
    }
    setState(() => _userFilter = _userFilter.copyWith(type: selectedType));
    if (_controller.text.trim().isNotEmpty) {
      unawaited(_submitSearch());
    }
  }

  /// 返回用户排序在搜索栏中显示的短标签。
  String _userOrderLabel(UserSearchOrder order) {
    return switch (order) {
      UserSearchOrder.defaultOrder => '默认排序',
      UserSearchOrder.fansDescending => '粉丝多',
      UserSearchOrder.fansAscending => '粉丝少',
      UserSearchOrder.levelDescending => '等级高',
      UserSearchOrder.levelAscending => '等级低',
    };
  }

  /// 返回用户分类在筛选面板中显示的中文名称。
  String _userTypeLabel(UserSearchType type) {
    return switch (type) {
      UserSearchType.all => '全部用户',
      UserSearchType.uploader => 'UP 主',
      UserSearchType.normal => '普通用户',
      UserSearchType.certified => '认证用户',
    };
  }

  /// 打开高度受限且可随时关闭的筛选面板，只在应用时保存草稿并重新搜索。
  Future<void> _openFilterSheet() async {
    if (_filterSheetOpen) return;
    _filterSheetOpen = true;
    try {
      await _editFilterSheet();
    } finally {
      _filterSheetOpen = false;
    }
  }

  bool _sameLocalFilter(SearchContentFilter a, SearchContentFilter b) =>
      a.learningOnly == b.learningOnly &&
      a.minimumPlayCount == b.minimumPlayCount &&
      listEquals(a.titleKeywords, b.titleKeywords) &&
      listEquals(a.ownerKeywords, b.ownerKeywords);

  /// Loads a fresh draft and commits settings only after applying the sheet.
  Future<void> _editFilterSheet() async {
    await _contentFilterReady;
    if (!mounted) return;
    final SearchContentFilter storedContent;
    try {
      storedContent = await _contentFilterService.loadForEditing();
    } catch (_) {
      if (mounted) _showTransientMessage('筛选设置读取失败，未覆盖原设置。请重试。');
      return;
    }
    if (!mounted || _searchMode != _SearchMode.videos) return;
    if (!_sameLocalFilter(_contentFilter, storedContent)) {
      setState(() {
        _contentFilter = storedContent;
        _batchSelection.reset();
      });
      _scheduleFilteredPage();
    }
    VideoSearchFilter editingFilter = _filter;
    Set<int> editingCategories = {..._categoryIds};
    SearchContentFilter editingContent = storedContent;
    final formKey = GlobalKey<FormState>();
    final selection = await SearchFilterSheet.show<_FilterSelection>(
      context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          // 筛选面板构建函数只修改临时条件，点击应用后才请求网络。
          builder: (BuildContext context, StateSetter setModalState) {
            return Form(
              key: formKey,
              child: SearchFilterSheet(
                // 关闭仅退出弹窗，未应用的临时筛选不写入存储。
                onClose: () => Navigator.of(context).pop(),
                content: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SearchContentFilterControls(
                      value: editingContent,
                      onChanged: (value) =>
                          setModalState(() => editingContent = value),
                    ),
                    TextButton.icon(
                      key: const Key('search-manage-blocklist'),
                      onPressed: _openBlocklist,
                      icon: const Icon(Icons.block_outlined),
                      label: const Text('管理黑名单'),
                    ),
                    const SizedBox(height: 24),
                    _buildFilterSection<VideoPublishedRange>(
                      title: '发布日期',
                      icon: Icons.calendar_today_outlined,
                      values: VideoPublishedRange.values,
                      selectedValue: editingFilter.publishedRange,
                      labelBuilder: _publishedRangeLabel,
                      onSelected: (VideoPublishedRange value) {
                        setModalState(() {
                          editingFilter = editingFilter.copyWith(
                            publishedRange: value,
                          );
                        });
                      },
                    ),
                    const SizedBox(height: 20),
                    _buildFilterSection<VideoDurationRange>(
                      title: '内容时长',
                      icon: Icons.schedule_rounded,
                      values: VideoDurationRange.values,
                      selectedValue: editingFilter.durationRange,
                      labelBuilder: _durationRangeLabel,
                      onSelected: (VideoDurationRange value) {
                        setModalState(() {
                          editingFilter = editingFilter.copyWith(
                            durationRange: value,
                          );
                        });
                      },
                    ),
                    const SizedBox(height: 20),
                    const V7SectionHeader(
                      title: '内容分区',
                      icon: Icons.category_outlined,
                    ),
                    const Text(
                      '可多选，最多 ${MultiCategoryVideoSearch.maxSelectedCategories} 个。'
                      '“全部”不限制分区。',
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        ChoiceChip(
                          key: const Key('search-category-all'),
                          label: const Text('全部'),
                          selected: editingCategories.isEmpty,
                          onSelected: (_) =>
                              setModalState(() => editingCategories = {}),
                        ),
                        for (final category in _categories)
                          FilterChip(
                            key: Key('search-category-${category.id}'),
                            label: Text(category.label),
                            selected: editingCategories.contains(category.id),
                            onSelected:
                                !editingCategories.contains(category.id) &&
                                    editingCategories.length >=
                                        MultiCategoryVideoSearch
                                            .maxSelectedCategories
                                ? null
                                : (selected) => setModalState(() {
                                    if (selected) {
                                      editingCategories.add(category.id);
                                    } else {
                                      editingCategories.remove(category.id);
                                    }
                                  }),
                          ),
                      ],
                    ),
                  ],
                ),
                actions: Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        // 筛选重置函数恢复默认条件但仍等待用户确认。
                        onPressed: () {
                          setModalState(() {
                            // Reset callbacks may emit old controller values;
                            // assign the empty draft after those callbacks.
                            formKey.currentState?.reset();
                            editingFilter = VideoSearchFilter(
                              order: editingFilter.order,
                            );
                            editingCategories = {};
                            editingContent = const SearchContentFilter();
                          });
                        },
                        child: const Text('重置'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: V7PrimaryButton(
                        // 筛选应用函数把临时条件返回搜索页面。
                        onPressed: () {
                          if (formKey.currentState!.validate()) {
                            Navigator.of(context).pop((
                              filter: editingFilter,
                              categories: Set<int>.unmodifiable(
                                editingCategories,
                              ),
                            ));
                          }
                        },
                        child: const Text('应用筛选'),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (!mounted || selection == null) return;
    if (!_sameLocalFilter(storedContent, editingContent)) {
      try {
        await _contentFilterService.save(editingContent);
      } catch (_) {
        if (mounted) _showTransientMessage('筛选设置保存失败，请重试。');
        return;
      }
    }
    if (!mounted || _searchMode != _SearchMode.videos) return;
    final selectedFilter = selection.filter;
    final serverFiltersChanged =
        _filter.order != selectedFilter.order ||
        _filter.publishedRange != selectedFilter.publishedRange ||
        _filter.durationRange != selectedFilter.durationRange ||
        !setEquals(_categoryIds, selection.categories);
    setState(() {
      _filter = selectedFilter;
      _categoryIds = selection.categories;
      if (!_sameLocalFilter(_contentFilter, editingContent)) {
        _batchSelection.reset();
      }
      _contentFilter = editingContent;
    });
    final input = _activeQuery.isNotEmpty
        ? _activeQuery
        : _controller.text.trim();
    if (input.isEmpty) return;
    if (_directResult != null ||
        (!serverFiltersChanged &&
            (_loading || _currentPage > 0 || _categorySearch != null))) {
      // Do not discard fetched rows when changing local rules, even offline
      // or when the search box contains an uncommitted draft.
      _scheduleFilteredPage();
    } else {
      unawaited(
        _submitSearch(query: input, recordHistory: _activeQuery.isEmpty),
      );
    }
  }

  /// 创建筛选面板中一组带标题的单选标签。
  Widget _buildFilterSection<T>({
    required String title,
    required IconData icon,
    required List<T> values,
    required T selectedValue,
    required String Function(T value) labelBuilder,
    required ValueChanged<T> onSelected,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        V7SectionHeader(title: title, icon: icon),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: values
              .map((T value) {
                return V7PillChip(
                  label: labelBuilder(value),
                  selected: value == selectedValue,
                  // 筛选标签函数把选中的枚举值交给调用方更新临时条件。
                  onTap: () => onSelected(value),
                );
              })
              .toList(growable: false),
        ),
      ],
    );
  }

  /// 返回排序枚举在搜索栏中显示的简短中文名称。
  String _orderLabel(VideoSearchOrder order) {
    switch (order) {
      case VideoSearchOrder.relevance:
        return '默认排序';
      case VideoSearchOrder.mostPlayed:
        return '播放多';
      case VideoSearchOrder.newest:
        return '新发布';
      case VideoSearchOrder.mostDanmaku:
        return '弹幕多';
      case VideoSearchOrder.mostFavorited:
        return '收藏多';
    }
  }

  /// 返回发布日期范围在筛选面板中显示的中文名称。
  String _publishedRangeLabel(VideoPublishedRange range) {
    switch (range) {
      case VideoPublishedRange.any:
        return '全部日期';
      case VideoPublishedRange.lastDay:
        return '最近一天';
      case VideoPublishedRange.lastWeek:
        return '最近一周';
      case VideoPublishedRange.lastHalfYear:
        return '最近半年';
    }
  }

  /// 返回视频时长范围在筛选面板中显示的中文名称。
  String _durationRangeLabel(VideoDurationRange range) {
    switch (range) {
      case VideoDurationRange.any:
        return '全部时长';
      case VideoDurationRange.underTenMinutes:
        return '0-10分钟';
      case VideoDurationRange.tenToThirtyMinutes:
        return '10-30分钟';
      case VideoDurationRange.thirtyToSixtyMinutes:
        return '30-60分钟';
      case VideoDurationRange.overSixtyMinutes:
        return '60分钟+';
    }
  }

  /// 返回当前启用的日期、时长和分区筛选数量，供筛选按钮显示徽标。
  int _activeFilterCount() {
    int count =
        (_contentFilter.learningOnly ? 1 : 0) +
        (_contentFilter.minimumPlayCount > 0 ? 1 : 0) +
        (_blocklist.isNotEmpty ? 1 : 0) +
        (_contentFilter.titleKeywords.isNotEmpty ? 1 : 0) +
        (_contentFilter.ownerKeywords.isNotEmpty ? 1 : 0);
    if (_filter.publishedRange != VideoPublishedRange.any) {
      count += 1;
    }
    if (_filter.durationRange != VideoDurationRange.any) {
      count += 1;
    }
    if (_categoryIds.isNotEmpty) {
      count += 1;
    }
    return count;
  }

  /// 把时长转换成封面角标使用的“分:秒”或“时:分:秒”。
  String _formatDuration(Duration duration) {
    if (duration.inHours > 0) {
      final int hours = duration.inHours;
      final int minutes = duration.inMinutes.remainder(60);
      final int seconds = duration.inSeconds.remainder(60);
      return '$hours:${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    }
    final int minutes = duration.inMinutes;
    final int seconds = duration.inSeconds.remainder(60);
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  /// 把发布日期转换为结果列表常见的“几小时前”“月-日”或完整日期。
  String _formatPublishedAt(DateTime? dateTime) {
    if (dateTime == null) {
      return '发布日期未知';
    }
    final DateTime now = DateTime.now();
    final Duration difference = now.difference(dateTime);
    if (!difference.isNegative && difference < const Duration(hours: 1)) {
      final int minutes = difference.inMinutes.clamp(1, 59).toInt();
      return '$minutes分钟前';
    }
    if (!difference.isNegative && difference < const Duration(days: 1)) {
      return '${difference.inHours}小时前';
    }
    if (!difference.isNegative && difference < const Duration(days: 7)) {
      return '${difference.inDays}天前';
    }
    final String month = dateTime.month.toString().padLeft(2, '0');
    final String day = dateTime.day.toString().padLeft(2, '0');
    if (dateTime.year == now.year) {
      return '$month-$day';
    }
    return '${dateTime.year.toString().padLeft(4, '0')}-$month-$day';
  }

  /// 将播放和弹幕数量转换为万、亿单位的紧凑文字。
  String _formatCount(int value) {
    if (value >= 100000000) {
      return '${(value / 100000000).toStringAsFixed(1)}亿';
    }
    if (value >= 10000) {
      return '${(value / 10000).toStringAsFixed(1)}万';
    }
    return value.toString();
  }

  /// 创建视频与用户搜索之间共用的模式选择器。
  Widget _buildModeSelector() {
    final tokens = V7ThemeTokens.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tokens.surfaceSubtle,
        borderRadius: BorderRadius.circular(24),
      ),
      child: SegmentedButton<_SearchMode>(
        key: const Key('search-mode-selector'),
        showSelectedIcon: false,
        style: ButtonStyle(
          side: const WidgetStatePropertyAll(BorderSide.none),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? tokens.accentSoft
                : Colors.transparent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? tokens.accentText
                : tokens.textSecondary,
          ),
        ),
        segments: const <ButtonSegment<_SearchMode>>[
          ButtonSegment<_SearchMode>(
            value: _SearchMode.videos,
            icon: Icon(Icons.ondemand_video_outlined),
            label: Text('视频'),
          ),
          ButtonSegment<_SearchMode>(
            value: _SearchMode.users,
            icon: Icon(Icons.person_search_outlined),
            label: Text('用户', semanticsLabel: '搜索 UP 主和用户'),
          ),
        ],
        selected: <_SearchMode>{_searchMode},
        // 搜索模式函数在视频和用户结果之间切换。
        onSelectionChanged: _changeSearchMode,
      ),
    );
  }

  /// 创建横屏搜索侧栏中的候选词和历史记录。
  Widget _buildWorkspaceSearchSupport() {
    final bool showSuggestions =
        _searchFocusNode.hasFocus && _suggestions.isNotEmpty;
    final bool showHistory = _searchHistory.isNotEmpty;
    return ListView(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 24),
      children: <Widget>[
        if (showSuggestions) _buildSuggestions(),
        if (showSuggestions && showHistory) const SizedBox(height: 18),
        if (showHistory) _buildSearchHistory(),
      ],
    );
  }

  /// 创建横屏平板搜索工作台，把条件和历史固定在左侧、结果放在右侧。
  Widget _buildWorkspaceSearch(bool keyboardVisible) {
    return Padding(
      key: const Key('search-workspace-layout'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SizedBox(
            key: const Key('search-workspace-sidebar'),
            width: AdaptiveLayout.searchSidebarWidth,
            child: Column(
              children: <Widget>[
                _buildSearchHeader(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
                  child: SizedBox(
                    width: double.infinity,
                    child: _buildModeSelector(),
                  ),
                ),
                if (!keyboardVisible)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                    child: _buildSortAndFilterBar(),
                  ),
                Expanded(child: _buildWorkspaceSearchSupport()),
              ],
            ),
          ),
          const SizedBox(width: 25),
          Expanded(
            key: const Key('search-workspace-results'),
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _buildResultArea(),
            ),
          ),
        ],
      ),
    );
  }

  /// 创建顶部一体式搜索栏、搜索类型切换、筛选和结果区域。
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_batchSelection.active,
    onPopInvokedWithResult: (popped, _) {
      if (!popped && !_batchBusy && _batchSelection.active) {
        setState(_batchSelection.close);
      }
    },
    child: _buildSearchScaffold(context),
  );

  /// Chooses the workspace or compact search layout over the V7 page surface.
  Widget _buildSearchScaffold(BuildContext context) {
    final bool keyboardVisible = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Scaffold(
      backgroundColor: V7ThemeTokens.of(context).bg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            if (AdaptiveLayout.usesWorkspace(MediaQuery.sizeOf(context))) {
              return _buildWorkspaceSearch(keyboardVisible);
            }
            final double horizontalPadding =
                AdaptiveLayout.centeredHorizontalPadding(
                  width: constraints.maxWidth,
                  maxContentWidth: AdaptiveLayout.searchContentMaxWidth,
                  compact: 4,
                );
            return Padding(
              padding: EdgeInsets.fromLTRB(
                horizontalPadding,
                0,
                horizontalPadding,
                12,
              ),
              child: SizedBox(
                key: const Key('search-adaptive-content'),
                width: double.infinity,
                child: Column(
                  children: <Widget>[
                    _buildSearchHeader(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 480),
                          child: SizedBox(
                            width: double.infinity,
                            child: _buildModeSelector(),
                          ),
                        ),
                      ),
                    ),
                    if (!keyboardVisible)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                        child: _buildSortAndFilterBar(),
                      ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: _buildResultOverlay(),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// 创建带可选返回按钮的输入、清空和搜索一体栏。
  Widget _buildSearchHeader() {
    final tokens = V7ThemeTokens.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
      child: V7CeramicCard(
        highlight: false,
        padding: const EdgeInsets.only(left: 12, right: 2),
        child: Row(
          children: <Widget>[
            if (widget.onBackRequested != null)
              IconButton(
                key: const Key('search-back-button'),
                // 返回按钮函数把搜索页交还给主框架首页。
                onPressed: _batchSelection.active
                    ? _batchBusy
                          ? null
                          : () => setState(_batchSelection.close)
                    : widget.onBackRequested,
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: '返回首页',
              ),
            Expanded(
              child: TextField(
                key: const Key('search-input-field'),
                controller: _controller,
                focusNode: _searchFocusNode,
                autofocus: false,
                textInputAction: TextInputAction.search,
                // 输入变化函数延迟请求候选词。
                onChanged: _handleSearchInputChanged,
                // 键盘确认函数复用标准搜索流程。
                onSubmitted: (_) => _submitSearch(),
                decoration: InputDecoration(
                  hintText: _searchMode == _SearchMode.videos
                      ? '搜索关键词、BV 号或视频链接'
                      : '搜索用户名',
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            IconButton(
              key: const Key('search-clear-button'),
              // 输入清空函数同时移除旧候选词和搜索结果。
              onPressed: _clearInput,
              icon: const Icon(Icons.close_rounded),
              tooltip: '清空',
            ),
            IconButton(
              key: const Key('search-submit-button'),
              // 搜索按钮函数请求 BV 详情或关键词第一页结果。
              onPressed: _loading ? null : _submitSearch,
              icon: _loading
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.search_rounded),
              tooltip: '搜索',
              style: IconButton.styleFrom(
                foregroundColor: tokens.accentText,
                backgroundColor: tokens.accentSoft,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 在结果上覆盖候选词和搜索历史，输入新关键词时不受旧结果干扰。
  Widget _buildResultOverlay() {
    final bool showSuggestions =
        _searchFocusNode.hasFocus && _suggestions.isNotEmpty;
    final bool showHistory = _searchHistory.isNotEmpty;
    final bool showSearchSupport =
        (showSuggestions || showHistory) &&
        (_searchFocusNode.hasFocus || !_hasSubmitted) &&
        !_batchSelection.active;
    return Stack(
      key: const Key('search-result-overlay'),
      fit: StackFit.expand,
      children: <Widget>[
        _buildResultArea(),
        if (showSearchSupport)
          Positioned.fill(
            child: ColoredBox(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: ListView(
                padding: const EdgeInsets.only(top: 14, bottom: 24),
                children: <Widget>[
                  if (showSuggestions) _buildSuggestions(),
                  if (showSuggestions && showHistory)
                    const SizedBox(height: 18),
                  if (showHistory) _buildSearchHistory(),
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// 创建扁平的纵向候选词列表，并把用户已输入的开头文字标成主题色。
  Widget _buildSuggestions() {
    if (!_searchFocusNode.hasFocus || _suggestions.isEmpty) {
      return const SizedBox.shrink();
    }
    return TextFieldTapRegion(
      child: Column(
        key: const Key('search-suggestions-section'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: List<Widget>.generate(_suggestions.take(10).length, (
          int index,
        ) {
          final String suggestion = _suggestions[index];
          return InkWell(
            key: ValueKey<String>('search-suggestion-$index-$suggestion'),
            // 候选词点击函数立即执行所选关键词搜索。
            onTap: () => _selectSuggestedQuery(suggestion),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: _buildHighlightedSuggestion(suggestion),
            ),
          );
        }, growable: false),
      ),
    );
  }

  /// 把候选词中与输入开头相同的部分标成主题色，剩余文字保持正文颜色。
  Widget _buildHighlightedSuggestion(String suggestion) {
    final String input = _controller.text.trim();
    final bool startsWithInput =
        input.isNotEmpty &&
        suggestion.toLowerCase().startsWith(input.toLowerCase());
    final int highlightedLength = startsWithInput ? input.length : 0;
    final TextStyle baseStyle =
        Theme.of(context).textTheme.titleMedium ?? const TextStyle();
    return Text.rich(
      TextSpan(
        children: <InlineSpan>[
          if (highlightedLength > 0)
            TextSpan(
              text: suggestion.substring(0, highlightedLength),
              style: baseStyle.copyWith(
                color: Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          TextSpan(
            text: suggestion.substring(highlightedLength),
            style: baseStyle,
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  /// 创建可横向滚动的排序标签和带已启用数量的筛选按钮。
  Widget _buildSortAndFilterBar() {
    if (_searchMode == _SearchMode.users) {
      return _buildUserSortAndFilterBar();
    }
    final int filterCount = _activeFilterCount();
    return SizedBox(
      height: 46,
      child: Row(
        children: <Widget>[
          Expanded(
            child: HorizontalMouseScroll(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: VideoSearchOrder.values.length,
                separatorBuilder: (BuildContext context, int index) =>
                    const SizedBox(width: 6),
                itemBuilder: (BuildContext context, int index) {
                  final VideoSearchOrder order = VideoSearchOrder.values[index];
                  return V7PillChip(
                    label: _orderLabel(order),
                    icon: Icons.sort_rounded,
                    compact: true,
                    selected: _filter.order == order,
                    // 排序标签函数立即用新顺序重新搜索第一页。
                    onTap: () => _changeSearchOrder(order),
                  );
                },
              ),
            ),
          ),
          if (!_batchSelection.active && _canStartVideoBatch)
            IconButton(
              tooltip: '多选视频',
              onPressed: _startVideoBatch,
              icon: const Icon(Icons.checklist),
            ),
          const VerticalDivider(indent: 8, endIndent: 8),
          Badge(
            isLabelVisible: filterCount > 0,
            label: Text(filterCount.toString()),
            child: IconButton(
              // 筛选按钮函数打开日期、时长和内容分区面板。
              onPressed: _openFilterSheet,
              icon: const Icon(Icons.filter_list_rounded),
              tooltip: '筛选',
            ),
          ),
        ],
      ),
    );
  }

  /// 创建用户搜索的粉丝数、等级排序标签和用户类型筛选按钮。
  Widget _buildUserSortAndFilterBar() {
    return SizedBox(
      height: 46,
      child: Row(
        children: <Widget>[
          Expanded(
            child: HorizontalMouseScroll(
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: UserSearchOrder.values.length,
                separatorBuilder: (BuildContext context, int index) =>
                    const SizedBox(width: 6),
                itemBuilder: (BuildContext context, int index) {
                  final UserSearchOrder order = UserSearchOrder.values[index];
                  return V7PillChip(
                    label: _userOrderLabel(order),
                    icon: Icons.sort_rounded,
                    compact: true,
                    selected: _userFilter.order == order,
                    // 用户排序标签函数按所选粉丝数或等级顺序重新搜索。
                    onTap: () => _changeUserSearchOrder(order),
                  );
                },
              ),
            ),
          ),
          const VerticalDivider(indent: 8, endIndent: 8),
          Badge(
            isLabelVisible: _userFilter.type != UserSearchType.all,
            child: IconButton(
              // 用户筛选按钮函数打开账号分类选择面板。
              onPressed: _openUserFilterSheet,
              icon: const Icon(Icons.filter_list_rounded),
              tooltip: '用户分类',
            ),
          ),
        ],
      ),
    );
  }

  /// 创建带标题、清空动作和自动换行标签的搜索历史区域。
  Widget _buildSearchHistory() {
    if (_searchHistory.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      key: const Key('search-history-section'),
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                '搜索历史',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              TextButton.icon(
                key: const Key('search-history-clear-button'),
                // 清空记录按钮函数删除设备中的全部搜索记录。
                onPressed: _clearSearchHistory,
                icon: const Icon(Icons.delete_sweep_outlined, size: 19),
                label: const Text('清空'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 10,
            children: _searchHistory
                .map((String value) {
                  return ActionChip(
                    key: ValueKey<String>('search-history-$value'),
                    backgroundColor: Theme.of(
                      context,
                    ).colorScheme.surfaceContainerHighest,
                    side: BorderSide.none,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text(value, overflow: TextOverflow.ellipsis),
                    ),
                    // 历史记录按钮函数把内容放回输入框并重新搜索。
                    onPressed: () => _selectSuggestedQuery(value),
                  );
                })
                .toList(growable: false),
          ),
        ],
      ),
    );
  }

  /// 根据当前状态构建加载、错误、空状态、BV 直达或分页关键词结果。
  Widget _buildResultArea() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_errorMessage != null) {
      return _SearchMessage(
        icon: Icons.error_outline_rounded,
        text: _errorMessage!,
      );
    }
    final categories = _categorySearch;
    final results = _buildLoadedResultArea();
    if (categories == null) return results;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildCategorySummary(categories),
        Expanded(child: results),
      ],
    );
  }

  Widget _buildLoadedResultArea() {
    final VideoPreview? directResult = _directResult;
    if (directResult != null) {
      if (!_blocklist.includesPreview(directResult)) {
        return LayoutBuilder(
          builder: (BuildContext context, BoxConstraints constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: constraints.maxHeight),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        '该视频或 UP 主已被屏蔽。',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: _openBlocklist,
                        child: const Text('管理黑名单'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      }
      final VideoSearchResult directRow = VideoSearchResult(
        bvid: directResult.bvid,
        title: directResult.title,
        ownerName: directResult.ownerName,
        ownerMid: directResult.ownerMid,
        duration: directResult.duration,
        thumbnailUrl: directResult.thumbnailUrl,
        publishedAt: directResult.publishedAt,
        playCount: directResult.stats.viewCount,
        danmakuCount: directResult.stats.danmakuCount,
        episodeCountText: directResult.parts.length > 1
            ? '共 ${directResult.parts.length} P'
            : '',
      );
      return ListView(
        controller: _resultScrollController,
        children: <Widget>[
          _buildSearchResultCard(directRow, directVideo: directResult),
        ],
      );
    }
    if (_userResults.isNotEmpty) {
      final visibleUsers = _visibleUserResults;
      return ListView.separated(
        controller: _resultScrollController,
        itemCount: visibleUsers.length + 1,
        separatorBuilder: (BuildContext context, int index) =>
            const SizedBox(height: 6),
        itemBuilder: (BuildContext context, int index) {
          if (index == visibleUsers.length) {
            return _buildLoadMoreFooter();
          }
          return _buildUserResultCard(visibleUsers[index]);
        },
      );
    }
    if (_searchResults.isNotEmpty ||
        _categorySearch != null ||
        (_searchMode == _SearchMode.videos && _currentPage > 0)) {
      final List<VideoSearchResult> visibleResults = _visibleSearchResults;
      if (visibleResults.isEmpty) {
        return ListView(
          controller: _resultScrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const Icon(Icons.filter_alt_off_rounded, size: 48),
                  const SizedBox(height: 12),
                  Text(
                    _categorySearch?.hasLoadedCategory == false
                        ? '所选分区暂未加载，重试后查看结果。'
                        : _categorySearch != null && _searchResults.isEmpty
                        ? '当前已加载的分区没有视频结果。'
                        : '已加载结果中暂无符合筛选条件的视频。',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
            _buildLoadMoreFooter(),
          ],
        );
      }
      return _buildKeywordVideoList(visibleResults);
    }
    if (_hasSubmitted) {
      return _SearchMessage(
        icon: Icons.search_off_rounded,
        text: _searchMode == _SearchMode.videos
            ? '没有找到相关公开视频，可以调整筛选或更换关键词。'
            : '没有找到相关用户，可以调整分类或更换用户名。',
      );
    }
    return const _SearchEmptyState();
  }

  List<String> _eligibleKeywordIds(Iterable<VideoSearchResult> results) =>
      results
          .map((row) => row.bvid)
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();

  bool get _canStartVideoBatch =>
      _searchMode == _SearchMode.videos &&
      _directResult == null &&
      !_loading &&
      !_batchBusy &&
      _openingBvid == null &&
      _addingBvid == null &&
      _eligibleKeywordIds(_visibleSearchResults).length >= 2;

  void _startVideoBatch([String? bvid]) {
    if (!_canStartVideoBatch) return;
    _searchFocusNode.unfocus();
    setState(() => _batchSelection.start(bvid));
  }

  Future<void> _saveSelectedSearchVideos() async {
    if (_batchBusy || !_batchSelection.active || _batchSelection.ids.isEmpty) {
      return;
    }
    final ids = Set<String>.of(_batchSelection.ids);
    final distinct = <String>{};
    final videos = [
      for (final row in _visibleSearchResults)
        if (ids.contains(row.bvid) && distinct.add(row.bvid))
          CreatorVideo(
            bvid: row.bvid,
            title: row.title,
            coverUrl: row.thumbnailUrl,
            duration: row.duration,
            ownerName: row.ownerName,
          ),
    ];
    if (videos.length != ids.length) return;
    final generation = _requestGeneration;
    final account = CacheLifecycle.account.value;
    final filter = _contentFilter;
    final blocklist = _blocklist;
    bool isCurrent() =>
        mounted &&
        generation == _requestGeneration &&
        account == CacheLifecycle.account.value &&
        identical(filter, _contentFilter) &&
        identical(blocklist, _blocklist) &&
        _searchMode == _SearchMode.videos &&
        _eligibleKeywordIds(_visibleSearchResults).toSet().containsAll(ids);
    setState(() => _batchBusy = true);
    try {
      final saved = await _batchActions.run(
        context,
        videos: videos,
        sourceIsCurrent: isCurrent,
      );
      if (saved && isCurrent()) {
        setState(_batchSelection.close);
        await _loadLearningListMembership();
      }
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Widget _buildKeywordVideoList(List<VideoSearchResult> results) {
    final seen = <String>{};
    final visibleResults = [
      for (final row in results)
        if (row.bvid.isEmpty || seen.add(row.bvid)) row,
    ];
    final eligibleIds = _eligibleKeywordIds(visibleResults);
    final indices = {
      for (var index = 0; index < eligibleIds.length; index++)
        eligibleIds[index]: index,
    };
    _batchSelection.sync(eligibleIds);
    final epoch = _batchSelection.epoch;
    final canStart = !_batchSelection.active && _canStartVideoBatch;
    return Column(
      children: [
        if (_batchSelection.active)
          DiscoveryBatchSelectionBar(
            count: _batchSelection.ids.length,
            onClose: _batchBusy ? null : () => setState(_batchSelection.close),
            onSave: _batchBusy || _batchSelection.ids.isEmpty
                ? null
                : _saveSelectedSearchVideos,
          ),
        Expanded(
          child: DragSelectionRegion(
            key: ValueKey('search-video-drag-$epoch'),
            controller: _resultScrollController,
            itemCount: eligibleIds.length,
            enabled: _batchSelection.active && !_batchBusy,
            checkedAt: (index) =>
                _batchSelection.ids.contains(eligibleIds[index]),
            onDragUpdate: (update) {
              if (epoch == _batchSelection.epoch) {
                setState(() => _batchSelection.range(update, eligibleIds));
              }
            },
            builder: (context, dragging) => AdaptiveTwoColumnList(
              key: const Key('search-results-list'),
              controller: _resultScrollController,
              physics: dragging ? const NeverScrollableScrollPhysics() : null,
              breakpoint: 840,
              crossAxisSpacing: 24,
              mainAxisSpacing: 4,
              itemCount: visibleResults.length,
              footer: _buildLoadMoreFooter(),
              itemBuilder: (context, index) {
                final result = visibleResults[index];
                final selectionIndex = indices[result.bvid];
                if (!_batchSelection.active || selectionIndex == null) {
                  return _buildSearchResultCard(
                    result,
                    canSelect: canStart && selectionIndex != null,
                  );
                }
                return DragSelectionTarget(
                  key: ValueKey('search-selection-${result.bvid}'),
                  index: selectionIndex,
                  builder: (context, handleKey) =>
                      _buildSearchResultCard(result, handleKey: handleKey),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  /// 创建用户头像、等级、粉丝数、投稿数、认证和签名组成的搜索卡片。
  Widget _buildUserResultCard(UserSearchResult result) {
    return Card(
      key: ValueKey<String>('user-search-${result.mid}'),
      margin: EdgeInsets.zero,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        leading: CircleAvatar(
          radius: 28,
          child: result.avatarUrl.isEmpty
              ? const Icon(Icons.person_rounded)
              : ClipOval(
                  child: AppNetworkImage(
                    imageUrl: result.avatarUrl,
                    imageVariant: BilibiliImageVariant.avatar,
                    width: 56,
                    height: 56,
                    fit: BoxFit.cover,
                    errorWidget: (_, _, _) => const Icon(Icons.person_rounded),
                  ),
                ),
        ),
        title: Row(
          children: <Widget>[
            Flexible(
              child: Text(
                result.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(width: 6),
            DecoratedBox(
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                child: Text(
                  'LV${result.level}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ),
            if (result.isCertified) ...<Widget>[
              const SizedBox(width: 5),
              Icon(
                Icons.verified_rounded,
                size: 17,
                color: Theme.of(context).colorScheme.primary,
              ),
            ],
          ],
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const SizedBox(height: 3),
            Text(
              '粉丝 ${_formatCount(result.followerCount)}  ·  视频 ${result.videoCount}',
            ),
            if (result.isCertified)
              Text(
                result.certification,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Theme.of(context).colorScheme.primary),
              )
            else if (result.signature.isNotEmpty)
              Text(
                result.signature,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        // 用户卡片点击函数打开对应 MID 的公开主页。
        onTap: () => _openUserResult(result),
      ),
    );
  }

  /// 将搜索结果交给响应式视频行，保留直达、学习清单和更多菜单行为。
  Widget _buildSearchResultCard(
    VideoSearchResult result, {
    VideoPreview? directVideo,
    Key? handleKey,
    bool canSelect = false,
  }) {
    final bool isDirectResult = directVideo != null;
    final selecting = !isDirectResult && _batchSelection.active;
    final selected = selecting && _batchSelection.ids.contains(result.bvid);
    final bool opening = _openingBvid == result.bvid;
    final bool changingLearningState = _addingBvid == result.bvid;
    final bool menuEnabled =
        !_batchBusy && _openingBvid == null && _addingBvid == null;
    final int? knownPartCid =
        directVideo?.initialPart.cid ??
        _knownSearchInitialPartCids[result.bvid];
    final bool isInLearningList =
        knownPartCid != null &&
        _learningTaskIds.contains('${result.bvid}:$knownPartCid');
    final String episodeCountText = isDirectResult
        ? result.episodeCountText
        : _episodeCountTextFor(result);

    /// Uses the original part lookup and confirmation for both row actions.
    void handleMenuAction(_SearchResultMenuAction action) {
      if (isDirectResult) {
        _handleDirectResultMenuAction(action, directVideo);
      } else {
        _handleSearchResultMenuAction(action, result);
      }
    }

    final row = SearchVideoRow(
      rowKey: ValueKey<String>(
        '${isDirectResult ? 'direct' : 'search'}-${result.bvid}',
      ),
      title: result.title,
      owner: result.ownerName,
      publishedAt: _formatPublishedAt(result.publishedAt),
      playCount: _formatCount(result.playCount),
      danmakuCount: _formatCount(result.danmakuCount),
      opening: opening,
      selected: selected,
      learningAction: selecting || !menuEnabled
          ? null
          : IconButton(
              tooltip: isInLearningList ? '已在清单' : '加入清单',
              icon: Icon(
                isInLearningList
                    ? Icons.playlist_add_check_rounded
                    : Icons.playlist_add_rounded,
                size: 19,
                color: V7ThemeTokens.of(context).accentText,
              ),
              onPressed: () =>
                  handleMenuAction(_SearchResultMenuAction.toggleLearningList),
            ),
      onLongPress: canSelect ? () => _startVideoBatch(result.bvid) : null,
      thumbnailBuilder: (width) => _buildSearchThumbnail(
        result,
        episodeCountText: episodeCountText,
        width: width,
      ),
      // 直达结果直接打开；轻量结果先补全 cid 与分P 再进入播放器。
      onTap: selecting
          ? _batchBusy || handleKey == null
                ? null
                : () => setState(() => _batchSelection.toggle(result.bvid))
          : opening || changingLearningState || _batchBusy
          ? null
          : () => _openSearchResult(result, direct: directVideo),
      menu: selecting
          ? handleKey == null
                ? const SizedBox.shrink()
                : Checkbox(
                    key: handleKey,
                    value: selected,
                    semanticLabel: result.title,
                    onChanged: _batchBusy
                        ? null
                        : (_) => setState(
                            () => _batchSelection.toggle(result.bvid),
                          ),
                  )
          : PopupMenuButton<_SearchResultMenuAction>(
              key: Key(
                '${isDirectResult ? 'more-direct' : 'more-search'}-'
                '${result.bvid}',
              ),
              enabled: menuEnabled,
              tooltip: '更多选项',
              padding: EdgeInsets.zero,
              // 使用标准图标按钮，圆形悬停与水波纹围绕居中的图标绘制。
              style: IconButton.styleFrom(shape: const CircleBorder()),
              icon: changingLearningState
                  ? const SizedBox.square(
                      dimension: 17,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      Icons.more_vert_rounded,
                      size: 18,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              itemBuilder: (BuildContext context) =>
                  <PopupMenuEntry<_SearchResultMenuAction>>[
                    if (isInLearningList)
                      const PopupMenuItem(
                        value: _SearchResultMenuAction.selectParts,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.playlist_add),
                          title: Text('选择更多分 P'),
                        ),
                      ),
                    PopupMenuItem<_SearchResultMenuAction>(
                      key: Key(
                        '${isDirectResult ? 'add-learning-direct' : 'add-learning-search'}-'
                        '${result.bvid}',
                      ),
                      value: _SearchResultMenuAction.toggleLearningList,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          isInLearningList
                              ? Icons.playlist_remove_rounded
                              : Icons.playlist_add_rounded,
                        ),
                        title: Text(isInLearningList ? '取消加入学习清单' : '加入学习清单'),
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: _SearchResultMenuAction.blockVideo,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.block),
                        title: Text('屏蔽该视频'),
                      ),
                    ),
                    PopupMenuItem(
                      value: _SearchResultMenuAction.blockCreator,
                      enabled: !isDirectResult || directVideo.ownerMid > 0,
                      child: const ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.person_off_outlined),
                        title: Text('屏蔽该 UP 主'),
                      ),
                    ),
                  ],
              // 更多菜单函数执行加入或取消加入，并阻止卡片同时跳转。
              onSelected: handleMenuAction,
            ),
    );
    if (isDirectResult || episodeCountText.isNotEmpty) return row;
    return Builder(
      builder: (rowContext) {
        _episodeRows[result.bvid] = (result, rowContext, _requestGeneration);
        _scheduleEpisodeVisibilityCheck();
        return row;
      },
    );
  }

  /// 按视频行分配的宽度显示 16:9 封面，保留时长及分集角标。
  Widget _buildSearchThumbnail(
    VideoSearchResult result, {
    required String episodeCountText,
    required double width,
  }) {
    return SizedBox(
      width: width,
      height: width * 9 / 16,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            if (result.thumbnailUrl.isEmpty)
              _buildThumbnailPlaceholder(context, '')
            else
              AppNetworkImage(
                imageUrl: result.thumbnailUrl,
                imageVariant: BilibiliImageVariant.cover16x10,
                httpHeaders: const <String, String>{
                  'Referer': 'https://www.bilibili.com/',
                },
                fit: BoxFit.cover,
                memCacheWidth: 320,
                placeholder: _buildThumbnailPlaceholder,
                errorWidget: _buildThumbnailError,
              ),
            Positioned(
              right: 5,
              bottom: 5,
              child: _buildThumbnailBadge(_formatDuration(result.duration)),
            ),
            if (episodeCountText.isNotEmpty)
              Positioned(
                left: 5,
                top: 5,
                child: _buildThumbnailBadge(episodeCountText),
              ),
          ],
        ),
      ),
    );
  }

  /// 创建封面加载过程中的低流量本地占位底图。
  Widget _buildThumbnailPlaceholder(BuildContext context, String url) {
    final tokens = V7ThemeTokens.of(context);
    return ColoredBox(
      color: tokens.surfaceSubtle,
      child: Center(child: Icon(Icons.image_outlined, color: tokens.textMuted)),
    );
  }

  /// 创建封面加载失败时使用的本地播放图标。
  Widget _buildThumbnailError(BuildContext context, String url, Object error) {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Center(child: Icon(Icons.play_arrow_rounded)),
    );
  }

  /// 创建封面上的半透明时长或分集文字角标。
  Widget _buildThumbnailBadge(String text) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xD10A0E16),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        child: Text(
          text,
          style: v7TabularFiguresStyle(
            const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCategorySummary(MultiCategoryVideoSearch search) {
    final selectedLabels = _categories
        .where((category) => _categoryIds.contains(category.id))
        .map((category) => category.label)
        .join('、');
    final failed = search.failedCategoryIds;
    final failedLabels = _categories
        .where((category) => failed.contains(category.id))
        .map((category) => category.label)
        .join('、');
    final orderDescription = switch (_filter.order) {
      VideoSearchOrder.relevance => '按各区名次交替排列',
      VideoSearchOrder.mostFavorited => '按收藏数排序',
      _ => '按已加载结果排序',
    };
    return Padding(
      key: const Key('search-category-summary'),
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 6,
        children: [
          Text(
            '合并 $selectedLabels · $orderDescription',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (failed.isNotEmpty)
            TextButton(
              key: const Key('search-retry-failed-categories'),
              onPressed: _loadingMore
                  ? null
                  : () => unawaited(_loadCategoryPages(search, retry: true)),
              child: Text('$failedLabels未加载完 · 重试'),
            ),
        ],
      ),
    );
  }

  /// 创建分页列表底部的加载状态或“已经到底”说明。
  Widget _buildLoadMoreFooter() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_searchMode == _SearchMode.users &&
            _visibleUserResults.length < _userResults.length)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              '黑名单已隐藏 ${_userResults.length - _visibleUserResults.length} 位 UP 主',
            ),
          ),
        if (_searchMode == _SearchMode.users &&
            _visibleUserResults.length < _userResults.length)
          TextButton(onPressed: _openBlocklist, child: const Text('管理黑名单')),
        if (_searchMode == _SearchMode.videos)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Text(
              '已隐藏 ${_searchResults.length - _visibleSearchResults.length} 条 · '
              '已过滤 $_filteredLearningCount 条娱乐内容'
              ' · 黑名单 ${_searchResults.where((result) => !_blocklistIncludes(result)).length} 条',
              key: const Key('search-filtered-count'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        _buildPaginationControl(),
      ],
    );
  }

  /// Keeps an explicit retry button available when automatic pagination fails.
  Widget _buildPaginationControl() {
    if (_loadingMore) {
      return const Padding(
        padding: EdgeInsets.all(18),
        child: Center(
          child: SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    final categories = _categorySearch;
    final atEnd = categories == null
        ? _currentPage > 0 && _currentPage >= _totalPages
        : !categories.hasNext;
    if (atEnd) {
      if (categories?.hasLoadedCategory == false) {
        return const SizedBox.shrink();
      }
      return Padding(
        padding: const EdgeInsets.all(14),
        child: Center(
          child: Text(
            categories?.failedCategoryIds.isNotEmpty == true
                ? '已显示其他已加载分区的结果'
                : '已经到底了',
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Center(
        child: TextButton.icon(
          key: const Key('search-load-more'),
          onPressed: () => unawaited(_loadMoreResults()),
          icon: const Icon(Icons.expand_more),
          label: Text(_autoLoadFailed ? '重试加载' : '继续加载'),
        ),
      ),
    );
  }
}

/// 显示搜索失败或无结果的居中状态信息。
class _SearchMessage extends StatelessWidget {
  /// 创建带图标和说明文字的搜索状态。
  const _SearchMessage({required this.icon, required this.text});

  final IconData icon;
  final String text;

  /// 创建居中的图标和说明文字。
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(icon, size: 64),
                    const SizedBox(height: 16),
                    Text(text, textAlign: TextAlign.center),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 搜索前的空状态，说明候选词、筛选和 BV 直达都由用户主动触发。
class _SearchEmptyState extends StatelessWidget {
  /// 创建没有结果时的专注搜索说明。
  const _SearchEmptyState();

  /// 创建居中的输入格式说明，不展示任何推荐视频。
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: const Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.manage_search_rounded, size: 72),
                    SizedBox(height: 16),
                    Text('搜索你真正想看的内容'),
                    SizedBox(height: 6),
                    Text('支持关键词候选、筛选、分页和 BV 直达'),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
