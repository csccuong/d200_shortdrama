import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../ads/placement/show_placement_ad.dart';
import '../../core/di/injection.dart';
import '../../core/startup/app_startup_coordinator.dart';
import '../../core/utils/screen_utils.dart';
import '../../models/drama_card.dart';
import '../../models/feed_response.dart';
import '../../models/taxonomy_models.dart';
import '../../providers/app_providers.dart';
import '../../services/api/home_api_service.dart';
import '../../widgets/drama_network_image.dart';
import '../../widgets/episode_selector_sheet.dart';
import '../../widgets/short_video_item.dart';
import '../player/drama_player_screen.dart';

class ShortsFeedScreen extends ConsumerStatefulWidget {
  final bool isTabActive;

  const ShortsFeedScreen({
    super.key,
    required this.isTabActive,
  });

  @override
  ConsumerState<ShortsFeedScreen> createState() => _ShortsFeedScreenState();
}

class _ShortsFeedScreenState extends ConsumerState<ShortsFeedScreen>
    with WidgetsBindingObserver {
  final PageController _pageController = PageController();
  final ScrollController _allDramasScrollCtrl = ScrollController();
  final Dio _prefetchDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
    ),
  );
  final Set<String> _prefetchedUrls = {};
  CancelToken _prefetchCancelToken = CancelToken();

  int _topTab = 0; // 0: For you (Vertical Feed) | 1: All Dramas
  int _currentIndex = 0;
  bool _isPushedRouteActive = false;
  bool _isRefreshingExpiredFeed = false;
  bool _forYouControlsVisible = true;

  static const int _minHistoryWatchSec = 5;

  // Per-slide preview telemetry tracking
  int _activePosSec = 0;
  int _activeDurSec = 0;
  int _activeWatchedSec = 0;
  int _lastObservedPosSec = -1;
  bool _didTrackStart = false;
  bool _didTrackWatch3s = false;
  bool _didTrackFinish = false;
  bool _didSaveHistory = false;
  int _lastSavedHistoryPosSec = 0;

  // All Dramas filter & pagination state
  String _selectedCategory = 'all';
  String _selectedCountry = 'all';
  String _selectedRegion = 'all';
  String _selectedAudioMode = 'all';
  String _selectedTag = '';
  String _sortBy = 'popular';
  List<DramaCard> _allDramas = [];
  int _allPage = 1;
  bool _allHasMore = true;
  bool _isLoadingAll = false;
  String? _allError;
  String? _allDramasLang;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _allDramasScrollCtrl.addListener(_onAllDramasScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.isTabActive) {
        _ensureFeedLoaded();
      }
    });
  }

  void _resetSlideTracking() {
    _activePosSec = 0;
    _activeDurSec = 0;
    _activeWatchedSec = 0;
    _lastObservedPosSec = -1;
    _didTrackStart = false;
    _didTrackWatch3s = false;
    _didTrackFinish = false;
    _didSaveHistory = false;
    _lastSavedHistoryPosSec = 0;
  }

  void _flushCurrentSlideHistoryIfNeeded() {
    if (!_didSaveHistory || _activePosSec <= _lastSavedHistoryPosSec) return;
    final feedItems = ref.read(feedProvider).items;
    if (_currentIndex < 0 || _currentIndex >= feedItems.length) return;
    final item = feedItems[_currentIndex];
    final previewEp = item.preview?.episodeNumber ?? 1;
    final delta = _activePosSec - _lastSavedHistoryPosSec;
    _lastSavedHistoryPosSec = _activePosSec;
    unawaited(
      ref.read(mylistProvider.notifier).saveHistory(
            dramaId: item.dramaId,
            episodeNumber: previewEp,
            positionSec: _activePosSec,
            durationSec: _activeDurSec,
            watchedDeltaSec: delta > 0 ? delta : 0,
            drama: item,
          ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (widget.isTabActive && _topTab == 0 && !_isPushedRouteActive) {
        _flushCurrentSlideHistoryIfNeeded();
      }
    } else if (state == AppLifecycleState.resumed &&
        widget.isTabActive &&
        _topTab == 0 &&
        !_isPushedRouteActive) {
      unawaited(_refreshForYouIfExpired());
    }
  }

  @override
  void didUpdateWidget(covariant ShortsFeedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isTabActive && !widget.isTabActive) {
      _flushCurrentSlideHistoryIfNeeded();
    } else if (!oldWidget.isTabActive && widget.isTabActive) {
      _ensureFeedLoaded();
      unawaited(_refreshForYouIfExpired());
      final lang = ref.read(localeProvider).appLanguage;
      if (_topTab == 1 && (_allDramas.isEmpty || _allDramasLang != lang)) {
        unawaited(_loadAllDramas(reset: true));
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    _allDramasScrollCtrl.dispose();
    _prefetchCancelToken.cancel('disposed');
    _prefetchDio.close(force: true);
    super.dispose();
  }

  Future<void> _refreshForYouIfExpired() async {
    if (_isRefreshingExpiredFeed) return;
    final feed = ref.read(feedProvider);
    if (feed.items.isEmpty || feed.isLoadingMore) return;

    final idx = _currentIndex < feed.items.length ? _currentIndex : 0;
    if (!feed.items[idx].isStreamExpired) return;

    _isRefreshingExpiredFeed = true;
    try {
      _prefetchedUrls.clear();
      if (mounted) {
        setState(() {
          _currentIndex = 0;
          _resetSlideTracking();
        });
      }
      await ref
          .read(feedProvider.notifier)
          .refresh(ref.read(localeProvider).appLanguage);
      if (mounted && _pageController.hasClients) {
        _pageController.jumpToPage(0);
      }
    } finally {
      _isRefreshingExpiredFeed = false;
    }
  }

  void _ensureFeedLoaded() {
    final sessionReady = ref.read(sessionProvider).isReady;
    final feed = ref.read(feedProvider);
    final lang = ref.read(localeProvider).appLanguage;
    if (sessionReady &&
        !feed.isLoadingMore &&
        (feed.items.isEmpty || feed.loadedLang != lang)) {
      unawaited(
        ref.read(feedProvider.notifier).fetchInitialFeed(lang),
      );
    }
  }

  Future<void> _retryForYou() async {
    final ready = await ensureSessionForUserAction(ref);
    if (!ready || !mounted) return;
    await ref
        .read(feedProvider.notifier)
        .refresh(ref.read(localeProvider).appLanguage);
  }

  void _onAllDramasScroll() {
    if (!_allDramasScrollCtrl.hasClients) return;
    if (_allDramasScrollCtrl.position.pixels >=
            _allDramasScrollCtrl.position.maxScrollExtent - 300 &&
        _allHasMore &&
        !_isLoadingAll) {
      unawaited(_loadAllDramas(reset: false));
    }
  }

  Future<void> _loadAllDramas({required bool reset}) async {
    if (_isLoadingAll && !reset) return;
    final nextPage = reset ? 1 : (_allPage + 1);
    setState(() {
      _isLoadingAll = true;
      if (reset) _allError = null;
    });

    final ready = await ensureSessionForUserAction(ref);
    if (!ready) {
      if (!mounted) return;
      setState(() {
        _isLoadingAll = false;
        _allError = ref.read(sessionProvider).failureText;
      });
      return;
    }

    try {
      final lang = ref.read(localeProvider).appLanguage;
      final res = await ref.read(homeApiServiceProvider).browseDramas(
            page: nextPage,
            pageSize: 21,
            country: _selectedCountry,
            region: _selectedRegion,
            audioMode: _selectedAudioMode,
            category: _selectedCategory,
            tags: _selectedTag,
            sort: _sortBy,
            lang: lang,
          );
      if (!mounted) return;
      setState(() {
        _allDramas = reset ? res.items : [..._allDramas, ...res.items];
        _allPage = res.pagination.page;
        _allHasMore = res.pagination.hasMore;
        _allDramasLang = lang;
        _isLoadingAll = false;
      });
    } catch (e) {
      debugPrint('ShortsFeedScreen._loadAllDramas error: $e');
      if (!mounted) return;
      setState(() {
        _isLoadingAll = false;
        _allError = ref.read(localeProvider).tr('generic_error_toast');
      });
    }
  }

  void _prefetchAhead(List<ForYouItem> items, int currentIdx) {
    if (!_prefetchCancelToken.isCancelled) {
      _prefetchCancelToken.cancel('scroll');
    }
    _prefetchCancelToken = CancelToken();
    final token = _prefetchCancelToken;

    final coord = inject<AppStartupCoordinator>();
    for (int offset = 1; offset <= 2; offset++) {
      final targetIdx = currentIdx + offset;
      if (targetIdx >= items.length) continue;
      if (items[targetIdx].isStreamExpired) continue;
      final rawUrl = items[targetIdx].preview?.videoUrl ?? '';
      if (rawUrl.isEmpty) continue;
      final resolved = coord.resolveMediaUrl(rawUrl);
      if (resolved.isEmpty || _prefetchedUrls.contains(resolved)) continue;

      unawaited(
        _prefetchDio
            .get<ResponseBody>(
              resolved,
              cancelToken: token,
              options: Options(
                headers: const {'Range': 'bytes=0-1572863'},
                responseType: ResponseType.stream,
              ),
            )
            .then<void>((resp) async {
              while (_prefetchedUrls.length >= 60) {
                _prefetchedUrls.remove(_prefetchedUrls.first);
              }
              _prefetchedUrls.add(resolved);
              await resp.data?.stream.drain<void>();
            })
            .catchError((_) {}),
      );
    }
  }

  Future<void> _openFullDrama(
    DramaCard drama, {
    int? startEpisode,
    int positionSec = 0,
    bool fromForYouButton = false,
  }) async {
    final ep = startEpisode ??
        ((drama.continueWatching?.episodeNumber ?? 0) > 0
            ? drama.continueWatching!.episodeNumber
            : 1);

    if (fromForYouButton) {
      ref.read(feedProvider.notifier).trackEvent(
            drama.dramaId,
            'click_full_drama',
          );
    }
    ref.read(eventTrackerProvider).track(
      fromForYouButton ? 'click_full_drama' : 'drama_click',
      dramaId: drama.dramaId,
      episodeNumber: ep,
      positionSec: positionSec,
      sourceScreen: _topTab == 0 ? 'for_you' : 'all_dramas',
    );

    setState(() => _isPushedRouteActive = true);
    showInterAllThen(context, ref, () async {
      await _pushFullDrama(
        drama,
        ep,
        positionSec: positionSec,
      );
    });
  }

  Future<void> _pushFullDrama(
    DramaCard drama,
    int startEp, {
    int positionSec = 0,
  }) async {
    try {
      await ref.read(navigationServiceProvider).push(
            context,
            DramaPlayerScreen(
              dramaCard: drama,
              dramaId: drama.dramaId,
              initialEpisode: startEp,
              initialPositionSec: positionSec,
              sourceScreen: _topTab == 0 ? 'for_you' : 'all_dramas',
            ),
          );
    } finally {
      if (mounted) {
        setState(() => _isPushedRouteActive = false);
      }
    }
  }

  Future<void> _openEpisodeSheet(
    DramaCard drama,
    int currentEp, {
    int initialTab = 1,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.transparent,
      builder: (_) => EpisodeSelectorSheet(
        drama: drama,
        currentEpisode: currentEp,
        initialTab: initialTab,
        onSelectEpisode: (epNo) => _openFullDrama(drama, startEpisode: epNo),
        onSelectRelatedDrama: (selected) => _openFullDrama(selected),
      ),
    );
  }

  void _openFilterSheet(Taxonomy? taxonomy, LocaleState locale) {
    final categories = <({String slug, String name})>[
      if (taxonomy != null && taxonomy.categories.isNotEmpty) ...[
        (slug: 'all', name: locale.tr('all_categories')),
        ...taxonomy.categories.map((c) => (slug: c.slug, name: c.name)),
      ],
    ];
    final countries = taxonomy?.facets.countries ?? const <FacetCountry>[];
    final regions = taxonomy?.facets.regions ?? const <FacetRegion>[];
    final audioModes = taxonomy?.facets.audioModes ?? const <FacetAudioMode>[];
    final sorts = taxonomy?.facets.sorts ?? const <FacetSort>[];

    final bottomInset = AppScreenUtils.bottomSafeInset(context);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Container(
              constraints: BoxConstraints(maxHeight: 0.82.sh),
              padding: EdgeInsets.fromLTRB(
                16.w,
                12.h,
                16.w,
                20.h + bottomInset,
              ),
              decoration: BoxDecoration(
                color: AppColors.surfaceSheet,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20.r)),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40.w,
                        height: 4.h,
                        margin: EdgeInsets.only(bottom: 14.h),
                        decoration: BoxDecoration(
                          color: AppColors.textWhite24,
                          borderRadius: BorderRadius.circular(2.r),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Icon(
                          Icons.tune_rounded,
                          color: AppColors.primary,
                          size: 20.sp,
                        ),
                        SizedBox(width: 8.w),
                        Expanded(
                          child: Text(
                            locale.tr('tab_filter'),
                            style: AppTextStyles.h3,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _selectedCategory = 'all';
                              _selectedCountry = 'all';
                              _selectedRegion = 'all';
                              _selectedAudioMode = 'all';
                              _selectedTag = '';
                              _sortBy = 'popular';
                            });
                            setSheetState(() {});
                            unawaited(_loadAllDramas(reset: true));
                          },
                          child: Text(
                            locale.tr('cat_all'),
                            style: AppTextStyles.caption.copyWith(
                              color: AppColors.primaryBright,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(sheetCtx),
                          icon: Icon(
                            Icons.close_rounded,
                            color: AppColors.textWhite60,
                            size: 20.sp,
                          ),
                        ),
                      ],
                    ),
                    if (categories.isNotEmpty) ...[
                      SizedBox(height: 8.h),
                      Text(
                        locale.tr('tab_categories'),
                        style: AppTextStyles.caption,
                      ),
                      SizedBox(height: 8.h),
                      Wrap(
                        spacing: 8.w,
                        runSpacing: 8.h,
                        children: categories.map((c) {
                          final active = c.slug == _selectedCategory;
                          return _FilterSheetChip(
                            label: c.name,
                            active: active,
                            onTap: () {
                              setState(() => _selectedCategory = c.slug);
                              setSheetState(() {});
                              unawaited(_loadAllDramas(reset: true));
                            },
                          );
                        }).toList(),
                      ),
                    ],
                    if (countries.isNotEmpty) ...[
                      SizedBox(height: 14.h),
                      Text(
                        locale.tr('filter_country'),
                        style: AppTextStyles.caption,
                      ),
                      SizedBox(height: 8.h),
                      Wrap(
                        spacing: 8.w,
                        runSpacing: 8.h,
                        children: [
                          _FilterSheetChip(
                            label: locale.tr('cat_all'),
                            active: _selectedCountry == 'all',
                            onTap: () {
                              setState(() => _selectedCountry = 'all');
                              setSheetState(() {});
                              unawaited(_loadAllDramas(reset: true));
                            },
                          ),
                          ...countries.map(
                            (c) => _FilterSheetChip(
                              label: '${c.flag} ${c.name}'.trim(),
                              active: _selectedCountry == c.code,
                              onTap: () {
                                setState(() => _selectedCountry = c.code);
                                setSheetState(() {});
                                unawaited(_loadAllDramas(reset: true));
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (regions.isNotEmpty) ...[
                      SizedBox(height: 14.h),
                      Text(
                        locale.tr('filter_region'),
                        style: AppTextStyles.caption,
                      ),
                      SizedBox(height: 8.h),
                      Wrap(
                        spacing: 8.w,
                        runSpacing: 8.h,
                        children: [
                          _FilterSheetChip(
                            label: locale.tr('cat_all'),
                            active: _selectedRegion == 'all',
                            onTap: () {
                              setState(() => _selectedRegion = 'all');
                              setSheetState(() {});
                              unawaited(_loadAllDramas(reset: true));
                            },
                          ),
                          ...regions.map(
                            (r) => _FilterSheetChip(
                              label: r.name,
                              active: _selectedRegion == r.code,
                              onTap: () {
                                setState(() => _selectedRegion = r.code);
                                setSheetState(() {});
                                unawaited(_loadAllDramas(reset: true));
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (audioModes.isNotEmpty) ...[
                      SizedBox(height: 14.h),
                      Text(locale.tr('sub_label'), style: AppTextStyles.caption),
                      SizedBox(height: 8.h),
                      Wrap(
                        spacing: 8.w,
                        runSpacing: 8.h,
                        children: [
                          _FilterSheetChip(
                            label: locale.tr('cat_all'),
                            active: _selectedAudioMode == 'all',
                            onTap: () {
                              setState(() => _selectedAudioMode = 'all');
                              setSheetState(() {});
                              unawaited(_loadAllDramas(reset: true));
                            },
                          ),
                          ...audioModes.map(
                            (a) => _FilterSheetChip(
                              label: a.name,
                              active: _selectedAudioMode == a.code,
                              onTap: () {
                                setState(() => _selectedAudioMode = a.code);
                                setSheetState(() {});
                                unawaited(_loadAllDramas(reset: true));
                              },
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (sorts.isNotEmpty) ...[
                      SizedBox(height: 14.h),
                      Text(locale.tr('filter_sort'), style: AppTextStyles.caption),
                      SizedBox(height: 8.h),
                      Wrap(
                        spacing: 8.w,
                        runSpacing: 8.h,
                        children: sorts.map((opt) {
                          return _FilterSheetChip(
                            label: opt.name,
                            active: _sortBy == opt.code,
                            onTap: () {
                              setState(() => _sortBy = opt.code);
                              setSheetState(() {});
                              unawaited(_loadAllDramas(reset: true));
                            },
                          );
                        }).toList(),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openSearchSheet() async {
    setState(() => _isPushedRouteActive = true);
    final selectedDrama = await showModalBottomSheet<DramaCard>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: AppColors.transparent,
      builder: (_) => const _ForYouSearchSheet(),
    );
    if (!mounted) return;
    if (selectedDrama != null) {
      await _openFullDrama(selectedDrama);
    } else {
      setState(() => _isPushedRouteActive = false);
    }
  }

  bool get _hasActiveBrowseFilter =>
      _selectedCategory != 'all' ||
      _selectedCountry != 'all' ||
      _selectedRegion != 'all' ||
      _selectedAudioMode != 'all' ||
      _selectedTag.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    if (!widget.isTabActive) {
      return const ColoredBox(color: AppColors.background);
    }

    final feedState = ref.watch(feedProvider);
    final locale = ref.watch(localeProvider);
    final sessionAsync = ref.watch(sessionProvider);
    final taxonomy = sessionAsync.asData?.value.initData?.taxonomy;
    final autoPlayNext =
        ref.watch(userWalletProvider.select((s) => s.autoPlayNext));

    ref.listen<AsyncValue<SessionState>>(sessionProvider, (prev, next) {
      if (!(prev?.isReady ?? false) && next.isReady) {
        _ensureFeedLoaded();
        if (_topTab == 1 && _allDramas.isEmpty && !_isLoadingAll) {
          unawaited(_loadAllDramas(reset: true));
        }
      }
    });

    ref.listen<LocaleState>(localeProvider, (prev, next) {
      if (prev?.appLanguage != next.appLanguage && sessionAsync.isReady) {
        unawaited(ref.read(feedProvider.notifier).fetchInitialFeed(next.appLanguage));
        if (_topTab == 1 || _allDramas.isNotEmpty) {
          unawaited(_loadAllDramas(reset: true));
        }
      }
    });

    final feedItems = feedState.items;
    final showTopChrome =
        _topTab != 0 || feedItems.isEmpty || _forYouControlsVisible;

    return Stack(
      children: [
        // Sub-tab 0: Vertical Short Video Feed ("For you")
        if (_topTab == 0)
          _buildForYouFeed(
            feedItems: feedItems,
            feedState: feedState,
            sessionAsync: sessionAsync,
            locale: locale,
            autoPlayNext: autoPlayNext,
          )
        // Sub-tab 1: "All Dramas" Browser (3 Columns + Multi-Facet Filter)
        else
          _buildAllDramasBrowser(taxonomy: taxonomy, locale: locale),

        // Subtle Top Scrim over Video Feed
        if (_topTab == 0)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: AppScreenUtils.topSafeInset(context) + 64.h,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: showTopChrome ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 220),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: AppColors.topHeaderScrimGradient,
                  ),
                ),
              ),
            ),
          ),

        // Floating Top Header: "For you" | "All Dramas" + Search Icon
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: !showTopChrome,
            child: AnimatedOpacity(
              opacity: showTopChrome ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 220),
              child: SafeArea(
                bottom: false,
                child: SizedBox(
                  height: 48.h,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16.w),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.center,
                            child: _MinimalTopTabText(
                              label: locale.tr('for_you_tab'),
                              active: _topTab == 0,
                              onTap: () => setState(() {
                                _topTab = 0;
                                _forYouControlsVisible = true;
                              }),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Align(
                            alignment: Alignment.center,
                            child: _MinimalTopTabText(
                              label: locale.tr('all_dramas_title'),
                              active: _topTab == 1,
                              onTap: () {
                                setState(() {
                                  _topTab = 1;
                                  _forYouControlsVisible = true;
                                });
                                if (_allDramas.isEmpty && !_isLoadingAll) {
                                  unawaited(_loadAllDramas(reset: true));
                                }
                              },
                            ),
                          ),
                        ),
                        GestureDetector(
                          onTap: _openSearchSheet,
                          behavior: HitTestBehavior.opaque,
                          child: Padding(
                            padding: EdgeInsets.all(6.w),
                            child: Icon(
                              Icons.search_rounded,
                              color: AppColors.textPrimary,
                              size: 24.sp,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildForYouFeed({
    required List<ForYouItem> feedItems,
    required FeedState feedState,
    required AsyncValue<SessionState> sessionAsync,
    required LocaleState locale,
    required bool autoPlayNext,
  }) {
    if (feedItems.isEmpty &&
        (feedState.isLoadingMore || sessionAsync.isLoading)) {
      return const Center(
        child: CircularProgressIndicator.adaptive(
          valueColor: AlwaysStoppedAnimation<Color>(AppColors.primaryBright),
        ),
      );
    }

    if (feedItems.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(24.w),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.movie_filter_outlined,
                color: AppColors.textWhite38,
                size: 46.sp,
              ),
              SizedBox(height: 12.h),
              Text(
                feedState.error ??
                    sessionAsync.failureText ??
                    locale.tr('empty_following'),
                style: AppTextStyles.caption,
                textAlign: TextAlign.center,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
              SizedBox(height: 14.h),
              ElevatedButton.icon(
                onPressed: () => unawaited(_retryForYou()),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textPrimary,
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(locale.tr('retry_btn')),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: AppColors.primary,
      backgroundColor: AppColors.surfaceCard,
      onRefresh: _retryForYou,
      child: PageView.builder(
        controller: _pageController,
        scrollDirection: Axis.vertical,
        physics: AppScreenUtils.adaptiveScrollPhysics,
        itemCount: feedItems.length,
        onPageChanged: (idx) {
          _flushCurrentSlideHistoryIfNeeded();
          if (_currentIndex < feedItems.length && _activePosSec < 3) {
            final prev = feedItems[_currentIndex];
            ref.read(feedProvider.notifier).trackEvent(
                  prev.dramaId,
                  'skip_fast',
                );
            ref.read(eventTrackerProvider).track(
              'skip_fast',
              dramaId: prev.dramaId,
              watchedSec: _activePosSec,
              sourceScreen: 'for_you',
            );
          }

          setState(() {
            _currentIndex = idx;
            _resetSlideTracking();
            _forYouControlsVisible = true;
          });

          // Prefetch next cursor when reaching last 5 items (doc §6.1)
          if (idx >= feedItems.length - 5 && feedState.hasMore) {
            unawaited(
              ref.read(feedProvider.notifier).loadMore(locale.appLanguage),
            );
          }

          if (idx < feedItems.length && feedItems[idx].isStreamExpired) {
            unawaited(_refreshForYouIfExpired());
          } else {
            // Prefetch bytes 0-1.5MB for upcoming 2 slides
            _prefetchAhead(feedItems, idx);
          }
        },
        itemBuilder: (context, index) {
          final item = feedItems[index];
          final previewEp = item.preview?.episodeNumber ?? 1;
          final targetEp = (item.preview?.watchFullDramaTargetEpisode ?? 0) > 0
              ? item.preview!.watchFullDramaTargetEpisode
              : previewEp;
          final active = widget.isTabActive &&
              _topTab == 0 &&
              !_isPushedRouteActive &&
              _currentIndex == index;

          return ShortVideoItem(
            drama: item,
            episodeNo: previewEp,
            previewInfo: item.preview,
            sourceScreen: 'for_you',
            isActive: active,
            showFullDramaButton: true,
            onControlsVisibilityChanged: (visible) {
              if (!mounted ||
                  index != _currentIndex ||
                  _forYouControlsVisible == visible) {
                return;
              }
              if (SchedulerBinding.instance.schedulerPhase ==
                  SchedulerPhase.persistentCallbacks) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && index == _currentIndex) {
                    setState(() => _forYouControlsVisible = visible);
                  }
                });
              } else {
                setState(() => _forYouControlsVisible = visible);
              }
            },
            onPreviewExpired: () => unawaited(_refreshForYouIfExpired()),
            onOpenFullDrama: () => _openFullDrama(
              item,
              startEpisode: targetEp,
              positionSec: _activePosSec,
              fromForYouButton: true,
            ),
            onOpenEpisodeList: () => _openEpisodeSheet(item, previewEp),
            onOpenDramaInfo: () =>
                _openEpisodeSheet(item, previewEp, initialTab: 0),
            onPlaybackUpdate: (posSec, durSec, isPlaying) {
              if (!active || !isPlaying) return;
              _activePosSec = posSec;
              _activeDurSec = durSec;
              if (posSec != _lastObservedPosSec) {
                _lastObservedPosSec = posSec;
                _activeWatchedSec++;
              }
              if (!_didTrackStart) {
                _didTrackStart = true;
                ref.read(eventTrackerProvider).track(
                  'preview_start',
                  dramaId: item.dramaId,
                  episodeNumber: previewEp,
                  sourceScreen: 'for_you',
                );
              }
              if (!_didTrackWatch3s && posSec >= 3) {
                _didTrackWatch3s = true;
                ref
                    .read(feedProvider.notifier)
                    .trackEvent(item.dramaId, 'watch_3s');
                ref.read(eventTrackerProvider).track(
                  'watch_3s',
                  dramaId: item.dramaId,
                  episodeNumber: previewEp,
                  watchedSec: posSec,
                  sourceScreen: 'for_you',
                );
              }
              if (!_didSaveHistory &&
                  _activeWatchedSec >= _minHistoryWatchSec) {
                _didSaveHistory = true;
                _lastSavedHistoryPosSec = posSec;
                unawaited(
                  ref.read(mylistProvider.notifier).saveHistory(
                        dramaId: item.dramaId,
                        episodeNumber: previewEp,
                        positionSec: posSec,
                        durationSec: durSec,
                        watchedDeltaSec: _activeWatchedSec,
                        drama: item,
                      ),
                );
              }
            },
            onVideoEnded: () {
              if (!_didTrackFinish) {
                _didTrackFinish = true;
                ref
                    .read(feedProvider.notifier)
                    .trackEvent(item.dramaId, 'finish_preview');
                ref.read(eventTrackerProvider).track(
                  'finish_preview',
                  dramaId: item.dramaId,
                  episodeNumber: previewEp,
                  sourceScreen: 'for_you',
                );
              }
              if (autoPlayNext && _currentIndex < feedItems.length - 1) {
                _pageController.nextPage(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeOutCubic,
                );
              }
            },
          );
        },
      ),
    );
  }

  Widget _buildAllDramasBrowser({
    required Taxonomy? taxonomy,
    required LocaleState locale,
  }) {
    return Container(
      color: AppColors.background,
      padding: EdgeInsets.only(
        top: AppScreenUtils.topSafeInset(context) + 48.h,
      ),
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16.w, 4.h, 16.w, 6.h),
            child: Align(
              alignment: Alignment.centerRight,
              child: GestureDetector(
                onTap: () => _openFilterSheet(taxonomy, locale),
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 4.h),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _selectedCategory == 'all'
                            ? locale.tr('tab_filter')
                            : '${locale.tr('tab_filter')} • $_selectedCategory',
                        style: AppTextStyles.filterButtonLabel,
                      ),
                      SizedBox(width: 6.w),
                      Icon(
                        Icons.tune_rounded,
                        color: _hasActiveBrowseFilter
                            ? AppColors.primary
                            : AppColors.profileIdText,
                        size: 18.sp,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              color: AppColors.primary,
              backgroundColor: AppColors.surfaceCard,
              onRefresh: () => _loadAllDramas(reset: true),
              child: _allDramas.isEmpty && _isLoadingAll
                  ? const Center(
                      child: CircularProgressIndicator.adaptive(
                        valueColor: AlwaysStoppedAnimation<Color>(
                          AppColors.primaryBright,
                        ),
                      ),
                    )
                  : _allDramas.isEmpty && _allError != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _allError!,
                                style: AppTextStyles.caption,
                                textAlign: TextAlign.center,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                              ),
                              SizedBox(height: 12.h),
                              ElevatedButton(
                                onPressed: () =>
                                    unawaited(_loadAllDramas(reset: true)),
                                child: Text(locale.tr('retry_btn')),
                              ),
                            ],
                          ),
                        )
                      : GridView.builder(
                          controller: _allDramasScrollCtrl,
                          padding: EdgeInsets.fromLTRB(16.w, 6.h, 16.w, 24.h),
                          physics: AlwaysScrollableScrollPhysics(
                            parent: AppScreenUtils.adaptiveScrollPhysics,
                          ),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount:
                                AppScreenUtils.posterGridColumns(context),
                            mainAxisSpacing: 14.h,
                            crossAxisSpacing: 10.w,
                            childAspectRatio: 0.61,
                          ),
                          itemCount: _allDramas.length,
                          itemBuilder: (context, idx) {
                            final d = _allDramas[idx];
                            return _AllDramasPosterCard(
                              drama: d,
                              locale: locale,
                              onTap: () => _openFullDrama(
                                d,
                                positionSec:
                                    d.continueWatching?.positionSec ?? 0,
                              ),
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterSheetChip extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _FilterSheetChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 13.w, vertical: 7.h),
        decoration: BoxDecoration(
          color: active ? null : AppColors.searchBarBg,
          gradient: active ? AppColors.primaryGradient : null,
          borderRadius: BorderRadius.circular(18.r),
          border: Border.all(
            color: active ? AppColors.transparent : AppColors.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: AppTextStyles.chipLabel(isSelected: active),
        ),
      ),
    );
  }
}

class _MinimalTopTabText extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _MinimalTopTabText({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 10.w, vertical: 6.h),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: active
              ? AppTextStyles.forYouHeaderTabActive
              : AppTextStyles.forYouHeaderTabInactive,
        ),
      ),
    );
  }
}

class _ForYouSearchSheet extends ConsumerStatefulWidget {
  const _ForYouSearchSheet();

  @override
  ConsumerState<_ForYouSearchSheet> createState() => _ForYouSearchSheetState();
}

class _ForYouSearchSheetState extends ConsumerState<_ForYouSearchSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;
  String _query = '';
  List<HotKeywordItem> _hotKeywords = [];
  List<DramaCard> _hotDramas = [];
  List<DramaCard> _searchResults = [];
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadHot());
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadHot() async {
    try {
      final lang = ref.read(localeProvider).appLanguage;
      final data = await ref.read(homeApiServiceProvider).searchHot(lang: lang);
      final parsedKws = HomeApiService.parseHotKeywords(data, limit: 8);
      final rawDramas = data['hot_dramas'] ?? data['trending'] ?? data['dramas'];
      if (!mounted) return;
      setState(() {
        _hotKeywords = parsedKws;
        if (rawDramas is List) {
          _hotDramas = rawDramas
              .whereType<Map<String, dynamic>>()
              .map(DramaCard.fromJson)
              .toList();
        }
      });
    } catch (_) {
      final rec = ref.read(homeProvider).asData?.value.recommendedDramas ?? const [];
      if (mounted && rec.isNotEmpty) {
        setState(() => _hotDramas = rec.take(9).toList());
      }
    }
  }

  void _onChanged(String val) {
    setState(() => _query = val);
    _debounce?.cancel();
    final q = val.trim();
    if (q.isEmpty) {
      setState(() {
        _searchResults = [];
        _isLoading = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () {
      unawaited(_runSearch(q));
    });
  }

  void _selectHotKeyword(HotKeywordItem item) {
    _debounce?.cancel();
    _searchCtrl.value = TextEditingValue(
      text: item.keyword,
      selection: TextSelection.collapsed(offset: item.keyword.length),
    );
    setState(() => _query = item.keyword);
    unawaited(_runSearch(item.keyword, apiQuery: item.searchQuery));
  }

  Future<void> _runSearch(String displayQuery, {String? apiQuery}) async {
    final effectiveQuery = (apiQuery ?? displayQuery).trim();
    if (effectiveQuery.isEmpty) return;

    setState(() => _isLoading = true);
    try {
      final lang = ref.read(localeProvider).appLanguage;
      final res = await ref
          .read(homeApiServiceProvider)
          .search(query: effectiveQuery, lang: lang);
      if (!mounted || _query.trim() != displayQuery) return;
      setState(() {
        _searchResults = res.items;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = ref.watch(localeProvider);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom +
        AppScreenUtils.bottomSafeInset(context);
    final q = _query.trim();
    final results = q.isEmpty ? _hotDramas : _searchResults;

    return Container(
      height: 0.85.sh,
      padding: EdgeInsets.fromLTRB(16.w, 12.h, 16.w, 12.h + bottomInset),
      decoration: BoxDecoration(
        color: AppColors.surfaceSheet,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20.r)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40.w,
              height: 4.h,
              margin: EdgeInsets.only(bottom: 12.h),
              decoration: BoxDecoration(
                color: AppColors.textWhite24,
                borderRadius: BorderRadius.circular(2.r),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 40.h,
                  padding: EdgeInsets.symmetric(horizontal: 12.w),
                  decoration: BoxDecoration(
                    color: AppColors.searchBarBg,
                    borderRadius: BorderRadius.circular(20.r),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.search_rounded,
                        color: AppColors.textWhite60,
                        size: 19.sp,
                      ),
                      SizedBox(width: 8.w),
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          autofocus: true,
                          style: AppTextStyles.bodyRegular,
                          onChanged: _onChanged,
                          decoration: InputDecoration(
                            isDense: true,
                            border: InputBorder.none,
                            hintText: locale.tr('search_hint'),
                            hintStyle: AppTextStyles.searchHint,
                          ),
                        ),
                      ),
                      if (_query.isNotEmpty)
                        GestureDetector(
                          onTap: () {
                            _searchCtrl.clear();
                            _onChanged('');
                          },
                          child: Icon(
                            Icons.cancel_rounded,
                            color: AppColors.textWhite54,
                            size: 18.sp,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(width: 6.w),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: Icon(
                  Icons.close_rounded,
                  color: AppColors.textWhite60,
                  size: 21.sp,
                ),
              ),
            ],
          ),
          if (q.isEmpty && _hotKeywords.isNotEmpty) ...[
            SizedBox(height: 12.h),
            Wrap(
              spacing: 8.w,
              runSpacing: 6.h,
              children: _hotKeywords.map((item) {
                return GestureDetector(
                  onTap: () => _selectHotKeyword(item),
                  child: Container(
                    padding:
                        EdgeInsets.symmetric(horizontal: 10.w, vertical: 5.h),
                    decoration: BoxDecoration(
                      color: AppColors.searchBarBg,
                      borderRadius: BorderRadius.circular(14.r),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Text(item.keyword, style: AppTextStyles.caption),
                  ),
                );
              }).toList(),
            ),
          ],
          SizedBox(height: 14.h),
          Text(
            q.isEmpty
                ? locale.tr('trending_now')
                : '${locale.tr('search_results')} (${results.length})',
            style: AppTextStyles.sectionTitle,
          ),
          SizedBox(height: 10.h),
          Expanded(
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator.adaptive(
                      valueColor: AlwaysStoppedAnimation<Color>(
                        AppColors.primaryBright,
                      ),
                    ),
                  )
                : GridView.builder(
                    physics: AppScreenUtils.adaptiveScrollPhysics,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: AppScreenUtils.posterGridColumns(context),
                      crossAxisSpacing: 10.w,
                      mainAxisSpacing: 14.h,
                      childAspectRatio: 0.61,
                    ),
                    itemCount: results.length,
                    itemBuilder: (ctx, idx) {
                      final drama = results[idx];
                      return _AllDramasPosterCard(
                        drama: drama,
                        locale: locale,
                        onTap: () => Navigator.pop(context, drama),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _AllDramasPosterCard extends StatelessWidget {
  final DramaCard drama;
  final LocaleState locale;
  final VoidCallback onTap;

  const _AllDramasPosterCard({
    required this.drama,
    required this.locale,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.rewardPlanCardBg,
                borderRadius: BorderRadius.circular(10.r),
                border: Border.all(color: AppColors.borderSubtle),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  DramaNetworkImage(
                    imageUrl: drama.coverUrl,
                    fit: BoxFit.cover,
                  ),
                  Positioned(
                    top: 6.h,
                    right: 6.w,
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: 9.w,
                        vertical: 3.5.h,
                      ),
                      decoration: BoxDecoration(
                        gradient: AppColors.badgePrimaryGradient,
                        borderRadius: BorderRadius.circular(5.r),
                      ),
                      child: Text(
                        drama.isVip
                            ? locale.tr('tab_vip')
                            : locale.tr('badge_hot'),
                        style: AppTextStyles.hotBadgeText,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: 6.h),
          SizedBox(
            height: 31.h,
            child: Text(
              drama.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.posterTitle,
            ),
          ),
        ],
      ),
    );
  }
}
