import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/focus_claim.dart';
import '../export/pdf_vector_export.dart';
import '../export/print_page.dart';
import '../model/issues.dart';
import '../model/models.dart';
import '../planner/agenda.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import '../study/study_stats.dart';
import '../theme/onote_theme.dart';
import 'exam_date.dart';
import 'notebook_manager.dart';
import 'page_history_dialog.dart';
import 'protect_dialog.dart';
import 'sync_dot.dart';
import 'planner_format.dart';
import '../theme/tokens.dart';
import 'onote_dialog.dart';

Color _sectionColor(String? token, bool dark) => switch (token) {
      'brass-400' => OnoteColors.brass400,
      'green' => OnoteColors.success,
      'blue' => const Color(0xFF2F6FB3),
      'violet' => const Color(0xFF6A4BC0),
      'red' => OnoteColors.danger,
      _ => dark ? OnoteColors.ink400 : OnoteColors.ink500,
    };

/// The page rows for a section, honouring subpage collapse. Children are
/// NESTED under a [_Reveal] rather than skipped from a flat list, so
/// collapsing a page animates its subpages closed instead of them blinking
/// out of existence.
List<Widget> _pageEntriesFor(AppState app, TreeNode section) {
  final pages = app.pagesOf(section.id); // already ordered by position
  List<Widget> range(int start, int end) {
    final out = <Widget>[];
    var i = start;
    while (i < end) {
      final p = pages[i];
      var j = i + 1;
      while (j < end && pages[j].level > p.level) {
        j++;
      }
      final hasKids = j > i + 1;
      final collapsed = app.collapsedPages.contains(p.id);
      out.add(_PageTile(
          app: app, page: p, hasChildren: hasKids, collapsed: collapsed));
      if (hasKids) {
        out.add(_Reveal(
          open: !collapsed,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: range(i + 1, j),
          ),
        ));
      }
      i = j;
    }
    return out;
  }

  return range(0, pages.length);
}

/// The current section's page list beside the canvas.
class PageSidebar extends StatelessWidget {
  const PageSidebar({super.key, required this.app});

  final AppState app;

  @override
  Widget build(BuildContext context) {
    final section = app.activeSection;
    if (section == null) return const SizedBox.shrink();
    return SizedBox(
      width: app.navPagesW.clamp(0.0, MediaQuery.sizeOf(context).width * .35),
      child: Material(
        color: context.surfaces.chrome,
        child: _NavPaneKeys(
          app: app,
          child: _PageList(app: app, section: section),
        ),
      ),
    );
  }
}

class _PageList extends StatelessWidget {
  const _PageList({required this.app, required this.section});

  final AppState app;
  final TreeNode section;

  @override
  Widget build(BuildContext context) {
    final l = L.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = _sectionColor(section.color, dark);
    final pages = _pageEntriesFor(app, section);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 4, 2),
          child: Row(
            children: [
              Container(
                width: 3.5,
                height: 14,
                decoration: BoxDecoration(
                    color: color, borderRadius: BorderRadius.circular(4)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  section.title.toUpperCase(),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .6,
                    color: dark
                        ? OnoteColors.moon300
                        : OnoteColors.graphite500,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.add, size: 16),
                visualDensity: VisualDensity.compact,
                tooltip: l.navNewPageIn(section.title),
                onPressed: () => app.addPage(sectionId: section.id),
              ),
            ],
          ),
        ),
        Expanded(
          child: _DropAtEnd(
            app: app,
            kind: NodeKind.page,
            child: pages.isEmpty
                ? Center(
                    child: Text(l.navNoPages,
                        style: TextStyle(
                            fontSize: 12,
                            color: context.surfaces.textSecondary)),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 12),
                    children: pages,
                  ),
          ),
        ),
      ],
    );
  }
}

/// Detects a double-click WITHOUT a DoubleTap recognizer. An InkWell that
/// binds `onDoubleTap` defers EVERY single tap by the double-tap window
/// (~300 ms) while the gesture arena waits to see whether a second tap
/// follows — which was the "very consistent" delay on every sidebar click
/// (pages, sections, groups all bound it for rename; hotkeys were instant
/// because they skip the pointer pipeline entirely). With this gate the
/// first click ACTS immediately and a second within the window renames —
/// the file-explorer behaviour, and the whole delay gone.
class _DoubleTapGate {
  DateTime? _last;

  /// True when this tap is the second of a double-click.
  bool tap() {
    final now = sidebarNow();
    final isDouble = _last != null &&
        now.difference(_last!) < const Duration(milliseconds: 300);
    _last = isDouble ? null : now;
    return isDouble;
  }
}

/// The clock [_DoubleTapGate] measures the double-click window against.
///
/// A seam, because the window is **wall-clock** and a widget test's clock is
/// not. `tester.pump(Duration)` advances the fake clock; it does not advance
/// `DateTime.now()`. So the probe that guards this affordance was really
/// measuring how fast the machine could rebuild the sidebar between two taps —
/// it passed where that took under 300 ms and failed where it did not, which is
/// a test that reports the hardware rather than the code.
///
/// Production keeps real time, because a double-click IS a real-time gesture
/// and the 300 ms window has to match the one the user's hand is aiming at.
@visibleForTesting
DateTime Function() sidebarNow = DateTime.now;

/// Animated expand/collapse for tree groups (Eric: "an animation when
/// opening and closing groups (both page and section)"). The child stays
/// in the tree; its height animates between natural and zero in the app's
/// one motion register (150 ms, ease-out).
class _Reveal extends StatelessWidget {
  const _Reveal({required this.open, required this.child});
  final bool open;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedSize(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: open
            ? child
            : const SizedBox(width: double.infinity, height: 0),
      ),
    );
  }
}

/// Navigator (style guide §7b): a notebook bar, a search/jump box, then TWO
/// COLUMNS — sections on the left, the active section's pages on the right —
/// each independently scrollable and resizable, collapsible to a 44px rail.
///
/// The OneNote shape, adopted because the previous stacked layout made
/// sections and pages fight over one column's height: with a real notebook
/// both zones scrolled, and you could never see the section list and a page
/// list at once. Beyond the shape itself, three things OneNote doesn't do:
/// a Home pane (favourites + recents), a remembered per-section page so
/// browsing never loses your place, and the rail.
class Sidebar extends StatefulWidget {
  const Sidebar({
    super.key,
    required this.app,
    this.top = false,
    this.organizer = false,
  });
  final AppState app;
  final bool top;
  final bool organizer;

  @override
  State<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<Sidebar> {
  final _searchCtl = TextEditingController();
  final _searchFocus = FocusNode();
  final _searchOverlay = OverlayPortalController();
  final _searchAnchor = LayerLink();
  final _selectedSearchRow = GlobalKey();
  final _tabKeys = <String, GlobalKey>{};
  final _tabScroll = ScrollController();
  final _sectionTabScroll = ScrollController();
  final _sectionTabKeys = <String, GlobalKey>{};
  String? _visibleSection;
  String _query = '';
  String? _searchOrigin;
  String? _visiblePage;
  NotebookSearchHit? _selectedHit;
  (int, NotebookSearchHit)? _lastSearchTap;
  _DoubleTapGate _searchTaps = _DoubleTapGate();
  NotebookSearchHit? _openingMatch;
  NotebookSearchHit? _queuedMatch;

  AppState get app => widget.app;

  @override
  void initState() {
    super.initState();
    if (widget.top) app.dismissNotebookSearch = _dismissSearch;
  }

  bool _dismissSearch() {
    if (_query.isEmpty && !_searchFocus.hasFocus) return false;
    _clearSearch();
    _searchFocus.unfocus();
    return true;
  }

  @override
  void dispose() {
    if (app.dismissNotebookSearch == _dismissSearch) {
      app.dismissNotebookSearch = null;
    }
    _searchCtl.dispose();
    _searchFocus.dispose();
    _tabScroll.dispose();
    _sectionTabScroll.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchCtl.clear();
    _changeSearch('');
  }

  void _changeSearch(String value) {
    setState(() {
      _query = value;
      _searchKey = null;
      _searchOrigin = app.notebookId;
      _selectedHit = null;
      _lastSearchTap = null;
      _searchTaps = _DoubleTapGate();
    });
    if (widget.top) {
      if (value.trim().isEmpty) {
        _searchOverlay.hide();
      } else if (!_searchOverlay.isShowing) {
        _searchOverlay.show();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final searching = _query.trim().isNotEmpty;

    if (widget.top) return _topNavigation(context);
    if (app.navCollapsed && !widget.organizer) {
      return _NavRail(app: app, dark: dark);
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          // The sections column folded away is width the navigator stops
          // spending, which is the whole point of folding it — see
          // [AppState.navSectionsCollapsed].
          width: app.navSectionsCollapsed
              ? app.navPagesW
              : app.navSectionsW + app.navPagesW,
          color: context.surfaces.chrome2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _NotebookHeader(app: app, showCollapse: !widget.organizer),
              if (!widget.organizer) _searchRow(context),
              const Divider(height: 1),
              Expanded(
                child: _NavPaneKeys(
                  app: app,
                  child: searching
                      ? _searchResults(context)
                      : _twoColumnBody(context),
                ),
              ),
              const Divider(height: 1),
              _footer(context),
            ],
          ),
        ),
        // The navigator's own right edge resizes the pages column, so the
        // whole thing grows and shrinks from where your cursor already is.
        _VDragHandle(
          onDrag: (dx) {
            app.navPagesW = (app.navPagesW + dx).clamp(140.0, 320.0);
            app.refresh();
          },
          onEnd: () => app.setNavPagesW(app.navPagesW),
        ),
      ],
    );
  }

  Widget _topNavigation(BuildContext context) {
    final l = L.of(context);
    final current = app.notebooks.where((n) => n.id == app.notebookId).firstOrNull;
    final section = app.activeSection;
    final sections = app.nodes.where((n) => n.kind == NodeKind.section).toList();
    final sectionTabs =
        app.sectionNavigationLayout == SectionNavigationLayout.topTabs &&
        !app.navCollapsed;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final searchWidth = (MediaQuery.sizeOf(context).width * .25).clamp(140.0, 270.0);
    return Material(
      color: context.surfaces.chrome2,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth:
                            (MediaQuery.sizeOf(context).width * .22).clamp(90.0, 230.0)),
                        child: Tooltip(
                          message: l.navNotebooksTip,
                          child: TextButton(
                            key: const ValueKey('notebook-picker'),
                            onPressed: () => showNotebookManager(context, app),
                            child: _pickerLabel(
                              current?.title ?? l.navNotebooksTip,
                              Icons.menu_book_outlined,
                            ),
                          ),
                        ),
                      ),
                      if (sectionTabs)
                        Expanded(child: _sectionTabs(context, sections)),
                      if (!sectionTabs && !app.navCollapsed) ...[
                        const Icon(Icons.chevron_right, size: 16),
                        Flexible(
                          child: PopupMenuButton<TreeNode>(
                            key: const ValueKey('section-picker'),
                            tooltip: l.navShowSections,
                            initialValue: section,
                            onSelected: (node) => app.activateSection(node.id),
                            itemBuilder: (context) => [
                              for (final node in sections)
                                PopupMenuItem(
                                  value: node,
                                  child: Text(_sectionLabel(node),
                                      style: TextStyle(color: node.color == null
                                          ? null : _sectionColor(node.color, dark))),
                                ),
                              if (sections.isNotEmpty) const PopupMenuDivider(),
                              PopupMenuItem<TreeNode>(
                                onTap: app.addSection,
                                enabled: app.notebookId != null,
                                child: Text(l.navNewSection),
                              ),
                            ],
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                              child: _pickerLabel(section?.title ?? l.navSection,
                                  Icons.folder_outlined, color: section?.color == null
                                      ? null : _sectionColor(section!.color, dark)),
                            ),
                          ),
                        ),
                        if (section != null)
                          Builder(builder: (context) => IconButton(
                            tooltip: l.navColour,
                            icon: const Icon(Icons.palette_outlined, size: 17),
                            onPressed: () => _showSectionColours(context, section),
                          )),
                      ],
                      IconButton(
                        key: const ValueKey('open-notebook-organizer'),
                        icon: const Icon(Icons.account_tree_outlined, size: 17),
                        tooltip: l.navShowSections,
                        onPressed: app.notebookId == null ? null : _openOrganizer,
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: searchWidth,
                  child: CompositedTransformTarget(
                    link: _searchAnchor,
                    child: OverlayPortal(
                      controller: _searchOverlay,
                      overlayChildBuilder: _topSearchResults,
                      child: _searchRow(context),
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(app.navCollapsed ? Icons.expand_more : Icons.expand_less),
                  tooltip: app.navCollapsed ? l.navExpand : l.navCollapse,
                  onPressed: app.toggleNavCollapsed,
                ),
              ],
            ),
          ),
          if (section != null)
            SizedBox(height: 3, child: ColoredBox(
              color: section.color == null
                  ? Theme.of(context).colorScheme.primary
                  : _sectionColor(section.color, dark),
            )),
          if (!app.navCollapsed &&
              app.pageNavigationLayout == PageNavigationLayout.topTabs &&
              section != null)
            _pageTabs(context, section),
          const Divider(height: 1),
        ],
      ),
    );
  }

  String _sectionLabel(TreeNode section) => [
        if (app.node(section.parentId) case final group?) group.title,
        section.title,
      ].join(' › ');

  void _showSectionColours(BuildContext context, TreeNode section,
      [Offset? pointer]) {
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final button = context.findRenderObject()! as RenderBox;
    final anchor = pointer == null
        ? button.localToGlobal(Offset(0, button.size.height), ancestor: overlay)
        : overlay.globalToLocal(pointer);
    showMenu<String>(
      context: context,
      position: RelativeRect.fromSize(anchor & Size.zero, overlay.size),
      items: [PopupMenuItem<String>(enabled: false, height: 36,
          child: _SectionColorRow(app: app, section: section))],
    );
  }

  Widget _sectionTabs(BuildContext context, List<TreeNode> sections) {
    final l = L.of(context);
    final ids = sections.map((section) => section.id).toSet();
    _sectionTabKeys.removeWhere((id, _) => !ids.contains(id));
    if (_visibleSection != app.activeSectionId) {
      _visibleSection = app.activeSectionId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _sectionTabKeys[_visibleSection]?.currentContext;
        if (mounted && target != null) {
          Scrollable.ensureVisible(target, alignmentPolicy:
              ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
          Scrollable.ensureVisible(target, alignmentPolicy:
              ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        }
      });
    }
    return SizedBox(
      key: const ValueKey('section-tabs'),
      height: 40,
      child: Scrollbar(
        thickness: 3,
        controller: _sectionTabScroll,
        child: SingleChildScrollView(
          key: PageStorageKey('sections-${app.notebookId}'),
          controller: _sectionTabScroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(children: [
            for (final section in sections) _sectionTab(context, section),
            IconButton(
              tooltip: l.navNewSection,
              icon: const Icon(Icons.add, size: 18),
              onPressed: app.notebookId == null ? null : app.addSection,
            ),
          ]),
        ),
      ),
    );
  }

  Widget _sectionTab(BuildContext context, TreeNode section) {
    final theme = Theme.of(context);
    final selected = section.id == app.activeSectionId;
    final colour = section.color == null
        ? theme.colorScheme.primary
        : _sectionColor(section.color, theme.brightness == Brightness.dark);
    final accented = selected || section.color != null;
    final label = _sectionLabel(section);
    return Padding(
      key: _sectionTabKeys.putIfAbsent(section.id, () => GlobalKey()),
      padding: const EdgeInsets.only(right: 5, bottom: 3),
      child: Semantics(
        selected: selected,
        child: Tooltip(
          message: label,
          child: Material(
            color: accented
                ? colour.withValues(alpha: selected ? .22 : .09)
                : Colors.transparent,
            child: Builder(
              builder: (context) => InkWell(
                onTap: () => app.activateSection(section.id),
                onSecondaryTapUp: (event) =>
                    _showSectionColours(context, section, event.globalPosition),
                onLongPress: () => _showSectionColours(context, section),
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 230),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(
                      width: 2,
                      color: accented ? colour : Colors.transparent,
                    )),
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : null,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pickerLabel(String label, IconData icon, {Color? color}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: color),
          const SizedBox(width: 6),
          Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
          const Icon(Icons.arrow_drop_down, size: 16),
        ],
      );

  void _openOrganizer() {
    showDialog<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: app,
        builder: (context, _) => Dialog(
          constraints: const BoxConstraints(),
          child: SizedBox(
            width: app.navPagesW + (app.navSectionsCollapsed ? 0 : app.navSectionsW) + 6,
            height: 540,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: IconButton(
                    tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ),
                Expanded(
                  child: Sidebar(
                    key: const ValueKey('notebook-organizer'),
                    app: app,
                    organizer: true,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pageTabs(BuildContext context, TreeNode section) {
    final pages = app.pagesOf(section.id);
    final ids = pages.map((page) => page.id).toSet();
    _tabKeys.removeWhere((id, _) => !ids.contains(id));
    final tabs = <Widget>[];
    int? hiddenLevel;
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      if (hiddenLevel != null && page.level <= hiddenLevel) hiddenLevel = null;
      if (hiddenLevel != null && page.id != app.pageId) continue;
      final hasChildren = i + 1 < pages.length && pages[i + 1].level > page.level;
      final collapsed = app.collapsedPages.contains(page.id);
      tabs.add(_PageTile(
        key: _tabKeys.putIfAbsent(page.id, () => GlobalKey()),
        app: app,
        page: page,
        hasChildren: hasChildren,
        collapsed: collapsed,
        horizontal: true,
      ));
      if (hasChildren && collapsed) hiddenLevel = page.level;
    }
    if (_visiblePage != app.pageId) {
      _visiblePage = app.pageId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _tabKeys[_visiblePage]?.currentContext;
        if (mounted && target != null) {
          Scrollable.ensureVisible(target, alignmentPolicy:
              ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
          Scrollable.ensureVisible(target, alignmentPolicy:
              ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        }
      });
    }
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          Expanded(
            child: _NavPaneKeys(
              app: app,
              child: Scrollbar(
                controller: _tabScroll,
                thickness: 3,
                child: SingleChildScrollView(
                  key: PageStorageKey(section.id),
                  controller: _tabScroll,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(left: 8),
                  child: Row(children: tabs),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: L.of(context).navNewPageIn(section.title),
            onPressed: () => app.addPage(sectionId: section.id),
            icon: const Icon(Icons.add, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _topSearchResults(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    return CompositedTransformFollower(
      link: _searchAnchor,
      showWhenUnlinked: false,
      targetAnchor: Alignment.bottomRight,
      followerAnchor: Alignment.topRight,
      child: Align(
        alignment: Alignment.topRight,
        child: Material(
          key: const ValueKey('notebook-search-results'),
          elevation: 12,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          color: context.surfaces.chrome,
          child: SizedBox(
            width: (screen.width - 72).clamp(0.0, 450.0),
            height: (screen.height * .46).clamp(0.0, 360.0),
            child: _searchResults(context),
          ),
        ),
      ),
    );
  }

  // ── Search / quick-jump ───────────────────────────────────────────────

  Widget _searchRow(BuildContext context) {
    final l = L.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 4, 6),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 32,
              child: Focus(
                onKeyEvent: (_, event) => _onSearchKey(event),
                child: TextField(
                  key: const ValueKey('notebook-search'),
                  focusNode: _searchFocus,
                  controller: _searchCtl,
                  onChanged: _changeSearch,
                  onSubmitted: (_) => _submitSearch(),
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    hintText: l.navSearchHint,
                    hintStyle: const TextStyle(fontSize: 13),
                    prefixIcon: const Icon(Icons.search, size: 16),
                    prefixIconConstraints:
                        const BoxConstraints(minWidth: 32, minHeight: 32),
                    suffixIcon: _query.isEmpty
                        ? null
                        : InkWell(
                            mouseCursor: WidgetStateMouseCursor.clickable,
                            onTap: _clearSearch,
                            child: const Icon(Icons.close, size: 16),
                          ),
                    suffixIconConstraints:
                        const BoxConstraints(minWidth: 30, minHeight: 30),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: scheme.outline),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide(color: scheme.outline.withValues(alpha: .6)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  (String, String?, int)? _searchKey;
  List<NotebookSearchHit> _currentMatches = const [];
  List<NotebookSearchHit> _loadedOtherMatches = const [];
  Future<List<NotebookSearchHit>>? _otherMatches;

  List<NotebookSearchHit> get _visibleHits => _searchKey == null
      ? const [] : [..._currentMatches, ..._loadedOtherMatches];

  KeyEventResult _onSearchKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape) {
      return _dismissSearch() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed || keyboard.isShiftPressed ||
        keyboard.isAltPressed || keyboard.isMetaPressed) return KeyEventResult.ignored;
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      return _submitSearch() ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (key != LogicalKeyboardKey.arrowDown && key != LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.ignored;
    }
    final hits = _visibleHits;
    if (hits.isEmpty) return KeyEventResult.ignored;
    final current = _selectedHit;
    final selected = current == null ? -1 : hits.indexOf(current);
    final next = selected < 0 ? 0
        : (selected + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)).clamp(0, hits.length - 1);
    setState(() => _selectedHit = hits[next]);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final row = _selectedSearchRow.currentContext;
      if (mounted && row != null) {
        Scrollable.ensureVisible(row, alignmentPolicy: key == LogicalKeyboardKey.arrowDown
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
      }
    });
    return KeyEventResult.handled;
  }

  bool _submitSearch() {
    final hits = _visibleHits;
    if (hits.isEmpty) return false;
    final current = _selectedHit;
    final selected = current == null ? -1 : hits.indexOf(current);
    _openMatch(selected < 0 ? hits.first : hits[selected]);
    _dismissSearch();
    return true;
  }

  void _prepareSearch(String q) {
    final notebook = app.notebookId;
    final protected = notebook != null && app.protectedNodeIdsOf(notebook).isNotEmpty;
    // A notebook switch reloads the protection cache even when both books
    // are unlocked. Keep the current results and scroll position in that case.
    final key = (q, _searchOrigin, protected ? app.gateRevision : 0);
    if (_searchKey == key) return;
    _searchKey = key;
    final active = app.notebooks.where((nb) => nb.id == _searchOrigin).firstOrNull;
    _currentMatches = active == null ? const [] : app.searchNotebook(active, q);
    _loadedOtherMatches = const [];
    final scan = _scanOtherNotebooks(q, key);
    late final Future<List<NotebookSearchHit>> result;
    result = scan.then((matches) {
      if (mounted && identical(_otherMatches, result)) _loadedOtherMatches = matches;
      return matches;
    });
    _otherMatches = result;
  }

  Future<List<NotebookSearchHit>> _scanOtherNotebooks(
      String q, (String, String?, int) key) async {
    final others = app.notebooks.where((nb) => nb.id != key.$2).toList();
    final matches = <NotebookSearchHit>[];
    for (final notebook in others) {
      await Future<void>.delayed(Duration.zero);
      if (!mounted || _searchKey != key || _query.trim().toLowerCase() != q) {
        return const [];
      }
      try {
        matches.addAll(app.searchNotebook(notebook, q));
      } catch (error) {
        debugPrint('[openote/search] notebook unavailable: ${notebook.id}: $error');
      }
    }
    return matches;
  }

  Future<void> _openMatch(NotebookSearchHit hit) async {
    if (_openingMatch != null) {
      if (hit != _openingMatch) _queuedMatch = hit;
      return;
    }
    _openingMatch = hit;
    setState(() => _selectedHit = hit);
    try {
      if (app.notebookId != hit.notebookId) {
        await app.selectNotebook(hit.notebookId);
      }
      if (!mounted || app.node(hit.nodeId) == null) return;
      if (hit.kind == NodeKind.page) {
        if (app.pageId != hit.nodeId) await app.selectPage(hit.nodeId);
      } else {
        await app.activateSection(hit.nodeId);
      }
    } finally {
      _openingMatch = null;
      final next = _queuedMatch;
      _queuedMatch = null;
      if (mounted && next != null) await _openMatch(next);
    }
  }

  void _tapMatch(int index, NotebookSearchHit hit) {
    final row = (index, hit);
    if (row != _lastSearchTap) _searchTaps = _DoubleTapGate();
    _lastSearchTap = row;
    final close = _searchTaps.tap();
    _openMatch(hit);
    // The first tap may still be loading another notebook. Its navigation
    // continues independently of closing the results on the second tap.
    if (close) _clearSearch();
  }

  Widget _searchResults(BuildContext context) {
    final l = L.of(context);
    final q = _query.trim().toLowerCase();
    _prepareSearch(q);
    return FutureBuilder<List<NotebookSearchHit>>(
      key: ValueKey(_searchKey),
      future: _otherMatches,
      builder: (context, snapshot) {
        final current = _currentMatches;
        final others = snapshot.data ?? const <NotebookSearchHit>[];
        final loading = snapshot.connectionState != ConnectionState.done;
        if (current.isEmpty && others.isEmpty && !loading) {
          return Center(
            child: Text(l.navNoMatches(_query.trim()),
              style: TextStyle(fontSize: 12, color: context.surfaces.textSecondary)),
          );
        }
        final hits = [...current, ...others];
        return ListView.builder(
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: hits.length + (loading ? 1 : 0),
          itemBuilder: (context, index) => index < hits.length
              ? _matchTile(index, hits[index], q)
              : const Padding(
                  padding: EdgeInsets.all(12),
                  child: LinearProgressIndicator(),
                ),
        );
      },
    );
  }

  Widget _matchTile(int index, NotebookSearchHit hit, String query) {
    final snippet = hit.subtitle;
    final start = snippet.toLowerCase().indexOf(query);
    final end = (start + query.length).clamp(0, snippet.length);
    final emphasis = TextStyle(
      fontWeight: FontWeight.w700,
      color: Theme.of(context).colorScheme.primary,
    );
    return ListTile(
      key: identical(hit, _selectedHit) ? _selectedSearchRow : null,
      selected: identical(hit, _selectedHit),
      selectedTileColor: Theme.of(context).colorScheme.primary.withValues(alpha: .09),
      dense: true,
      visualDensity: VisualDensity.compact,
      leading: Icon(hit.content
          ? Icons.search
          : hit.kind == NodeKind.section
              ? Icons.folder_outlined
              : hit.level == 0
                  ? Icons.description_outlined
                  : Icons.subdirectory_arrow_right, size: 16),
      title: Tooltip(
        message: hit.breadcrumb,
        child: Text(hit.breadcrumb, maxLines: 2, overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13)),
      ),
      subtitle: snippet.isEmpty ? null : Text.rich(
        TextSpan(children: start < 0 || start >= end
            ? [TextSpan(text: snippet)]
            : [
                TextSpan(text: snippet.substring(0, start)),
                TextSpan(text: snippet.substring(start, end), style: emphasis),
                TextSpan(text: snippet.substring(end)),
              ]),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 11),
      ),
      onTap: () => _tapMatch(index, hit),
    );
  }

  // ── Two columns: sections | pages (the OneNote shape) ──────────────────
  //
  // Side by side rather than stacked, because the old stack made sections and
  // pages fight over one column's HEIGHT: with a real notebook both zones
  // scrolled, the split handle needed constant fiddling, and you could never
  // see the section list and a page list at the same time — which is the
  // thing that makes OneNote's navigator effortless to scan.

  Widget _twoColumnBody(BuildContext context) {
    final l = L.of(context);
    final sections =
        app.nodes.where((n) => n.kind == NodeKind.section).toList();
    if (sections.isEmpty) {
      return _EmptyHint(
        icon: Icons.folder_outlined,
        text: l.navNoSections,
        actionLabel: l.navNewSection,
        onAction: app.addSection,
      );
    }
    final active = app.activeSection ?? sections.first;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Both of these go together: a drag handle for a column that is not
        // there resizes nothing and sits in the way of the pages.
        if (!app.navSectionsCollapsed) ...[
          SizedBox(
            width: app.navSectionsW,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _HomeTile(app: app),
                Expanded(child: _sectionsColumn(context)),
              ],
            ),
          ),
          _VDragHandle(
            onDrag: (dx) {
              app.navSectionsW = (app.navSectionsW + dx).clamp(96.0, 220.0);
              app.refresh();
            },
            onEnd: () => app.setNavSectionsW(app.navSectionsW),
          ),
        ],
        // The pages pane sits on the lighter surface colour — the same
        // two-tone depth cue the canvas already uses, no new tokens.
        Expanded(
          child: Container(
            color: context.surfaces.chrome,
            child: app.navHome
                ? _HomePane(app: app)
                : _PageList(app: app, section: active),
          ),
        ),
      ],
    );
  }

  // ── Section list (groups → sections) ──────────────────────────────────

  Widget _sectionsColumn(BuildContext context) {
    final l = L.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final groups = app.nodes
        .where((n) => n.kind == NodeKind.sectionGroup && n.parentId == null)
        .toList();
    final looseSections = app.nodes
        .where((n) => n.kind == NodeKind.section && n.parentId == null)
        .toList();

    if (groups.isEmpty && looseSections.isEmpty) {
      return _EmptyHint(
        icon: Icons.folder_outlined,
        text: l.navNoSections,
        actionLabel: l.navNewSection,
        onAction: app.addSection,
      );
    }

    Widget row(TreeNode s) => _SectionHeader(
        app: app,
        section: s,
        dark: dark,
        active: app.activeSectionId == s.id);

    return _DropAtEnd(
      app: app,
      kind: NodeKind.section,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 8),
        children: [
        for (final g in groups) ...[
          _GroupHeader(app: app, group: g),
          // Indented AND railed. Indentation alone says "these are children";
          // the rail is what says where the group ENDS — with several groups
          // in a column, an indent that just stops is ambiguous, because the
          // next group's header looks like an outdented sibling either way.
          _Reveal(
            open: !app.collapsedGroups.contains(g.id),
            child: Padding(
              padding: const EdgeInsets.only(left: 13),
              child: Container(
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                        color: dark
                            ? OnoteColors.night300
                            : OnoteColors.paper300),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final s in app.nodes.where((n) =>
                        n.kind == NodeKind.section && n.parentId == g.id))
                      row(s),
                  ],
                ),
              ),
            ),
          ),
        ],
        for (final s in looseSections) row(s),
        ],
      ),
    );
  }

  // ── Footer toolbar ────────────────────────────────────────────────────

  Widget _footer(BuildContext context) {
    final l = L.of(context);
    return Padding(
        padding: const EdgeInsets.all(6),
        child: Row(
          children: [
            Expanded(
              child: TextButton.icon(
                icon: const Icon(Icons.create_new_folder_outlined, size: 16),
                label: Text(l.navSection, style: const TextStyle(fontSize: 12)),
                onPressed: app.addSection,
              ),
            ),
            IconButton(
              icon: const Icon(Icons.topic_outlined, size: 16),
              tooltip: l.navNewSectionGroup,
              onPressed: app.addSectionGroup,
            ),
            // **Restore-from-bin, not a bin.** A plain `delete_outline` next
            // to two "make a new thing" buttons reads as the button that
            // deletes the thing you are on — the owner's words: "it looks
            // like a delete button at the moment rather than a place to
            // restore things from". The arrow coming back out of the bin is
            // the whole difference, and it is the icon every desktop uses for
            // exactly this.
            IconButton(
              icon: const Icon(Icons.restore_from_trash_outlined, size: 16),
              tooltip: l.navRecycleBin,
              onPressed: () => showRecycleBin(context, app),
            ),
          ],
        ),
      );
  }
}

class _GroupHeader extends StatefulWidget {
  const _GroupHeader({required this.app, required this.group});
  final AppState app;
  final TreeNode group;

  @override
  State<_GroupHeader> createState() => _GroupHeaderState();
}

class _GroupHeaderState extends State<_GroupHeader> {
  bool _renaming = false;

  /// Turn this row into a field. The menu's Rename and the double-click are
  /// the same gesture as far as the row is concerned.
  void _startRename() {
    if (mounted) setState(() => _renaming = true);
  }
  final _taps = _DoubleTapGate();
  Offset _downPos = Offset.zero; // last pointer-down, for long-press menus

  /// This row's place in the keyboard, handed to its `InkWell` so there is one
  /// focus node rather than two — see [_nodeDeleteKey].
  late final NavRowFocus _rowFocus = NavRowFocus(
      debugLabel: 'nav-group',
      onKeyEvent: (n, e) => _nodeDeleteKey(context, app, group, n, e));

  AppState get app => widget.app;
  TreeNode get group => widget.group;

  @override
  void dispose() {
    _rowFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final collapsed = app.collapsedGroups.contains(group.id);
    final scheme = Theme.of(context).colorScheme;
    // Drop a section ONTO a group → move it into the group (ORG-1).
    return DragTarget<String>(
      onWillAcceptWithDetails: (d) =>
          app.node(d.data)?.kind == NodeKind.section,
      onAcceptWithDetails: (d) => app.moveSectionToGroup(d.data, group.id),
      builder: (ctx, cand, rej) {
        final target = cand.isNotEmpty;
        final labelStyle = TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            fontStyle: target ? FontStyle.italic : FontStyle.normal,
            color: target ? scheme.primary : null);
        return InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          focusNode: _rowFocus,
          onFocusChange: (has) {
            if (has) _keyboardEnteredRow(app);
          },
          // No onDoubleTap — it deferred every click (see _DoubleTapGate).
          onTap: _renaming
              ? null
              : () {
                  if (_taps.tap()) {
                    setState(() => _renaming = true);
                    return;
                  }
                  // The click is what aims the keyboard at this row; an InkWell
                  // does not take focus on tap of its own accord.
                  _rowFocus.requestFocus();
                  app.toggleGroupCollapsed(group.id);
                },
          onTapDown: (d) => _downPos = d.globalPosition,
          onSecondaryTapUp: (d) => showNodeMenu(context, app, group,
              canIndent: false,
              position: d.globalPosition,
              onRename: _startRename),
          onLongPress: () => showNodeMenu(context, app, group,
              canIndent: false, position: _downPos, onRename: _startRename),
          child: Container(
            decoration: target
                ? BoxDecoration(
                    border: Border.all(color: scheme.primary, width: 1.5),
                    borderRadius: BorderRadius.circular(6),
                    color: scheme.primary.withValues(alpha: .06))
                : null,
            padding: const EdgeInsets.fromLTRB(8, 10, 8, 2),
            child: Row(
              children: [
                Icon(collapsed ? Icons.chevron_right : Icons.expand_more,
                    size: 16, color: context.surfaces.textSecondary),
                const SizedBox(width: 4),
                const Icon(Icons.topic_outlined,
                    size: 16, color: OnoteColors.graphite500),
                const SizedBox(width: 6),
                Expanded(
                  child: _renaming
                      ? _InlineRename(
                          initial: group.title,
                          style: labelStyle,
                          onSubmit: (v) {
                            app.renameNode(group.id, v);
                            if (mounted) setState(() => _renaming = false);
                          },
                          onCancel: () {
                            if (mounted) setState(() => _renaming = false);
                          },
                        )
                      : Text(target ? 'move section here' : group.title,
                          overflow: TextOverflow.ellipsis, style: labelStyle),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A vertical grab strip for resizing a navigator column.
///
/// 5px wide and visually just the divider line — the affordance is the cursor
/// change, which is how every two-pane app on the desktop does it.
/// **The empty space under a list is "put it at the end".**
///
/// The owner: *"if i drop it anywhere in the column below the existing pages,
/// it should move it to the bottom."* Dragging in this navigator only ever
/// aimed at a ROW — one to go above, below, or inside — so a drop into the
/// space past the last row hit nothing at all and the drag was abandoned.
/// That space is the most obvious place to aim for "last", and it is exactly
/// where a hand overshooting a short list ends up.
///
/// It WRAPS the list rather than sitting under it, because a list that fills
/// its column leaves nothing to sit under. Flutter resolves a drop to the
/// innermost target beneath the pointer, so a row still answers for itself
/// and this only hears about the drops no row wanted.
class _DropAtEnd extends StatefulWidget {
  const _DropAtEnd(
      {required this.app, required this.kind, required this.child});

  final AppState app;

  /// What this list holds, and therefore what it will take. A page dropped on
  /// the sections column is not "the last section".
  final NodeKind kind;

  final Widget child;

  @override
  State<_DropAtEnd> createState() => _DropAtEndState();
}

class _DropAtEndState extends State<_DropAtEnd> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DragTarget<String>(
      onWillAcceptWithDetails: (d) =>
          widget.app.node(d.data)?.kind == widget.kind,
      onMove: (_) {
        if (!_over) setState(() => _over = true);
      },
      onLeave: (_) => setState(() => _over = false),
      onAcceptWithDetails: (d) {
        setState(() => _over = false);
        // A section dropped below every group belongs to the notebook now,
        // not to whichever group it was dragged out of. A page's section is
        // decided by the column it was dropped in, which has not changed.
        widget.app.moveNodeToEnd(d.data,
            reparent: widget.kind == NodeKind.section);
      },
      builder: (ctx, cand, rej) => Stack(children: [
        Positioned.fill(child: widget.child),
        // The same insertion line a row draws, at the end of the list, so the
        // affordance says the same thing in both places.
        if (_over && cand.isNotEmpty)
          Positioned(
            left: 8,
            right: 8,
            bottom: 6,
            child: Container(height: 2, color: scheme.primary),
          ),
      ]),
    );
  }
}

class _VDragHandle extends StatelessWidget {
  const _VDragHandle({required this.onDrag, required this.onEnd});
  final void Function(double dx) onDrag;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
        onHorizontalDragEnd: (_) => onEnd(),
        child: Container(
          width: 5,
          alignment: Alignment.center,
          child: Container(width: 1, color: Theme.of(context).dividerColor),
        ),
      ),
    );
  }
}

/// The Home entry above the section list: favourites and recents, which were
/// persisted state with no surface at all until this pane existed.
class _HomeTile extends StatelessWidget {
  const _HomeTile({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final l = L.of(context);
    final scheme = Theme.of(context).colorScheme;
    final active = app.navHome;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
      child: InkWell(
        mouseCursor: WidgetStateMouseCursor.clickable,
        borderRadius: BorderRadius.circular(6),
        onTap: app.openHome,
        child: Container(
          decoration: active
              ? BoxDecoration(
                  color: scheme.primary.withValues(alpha: .09),
                  borderRadius: BorderRadius.circular(6))
              : null,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Row(children: [
            Icon(Icons.star_outline,
                size: 16,
                color: active ? scheme.primary : OnoteColors.brass400),
            const SizedBox(width: 8),
            Expanded(
              child: Text(l.navHome,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: active ? scheme.primary : null)),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The Home pane: favourites, then recents. A springboard, not a place — any
/// page tap returns the pane to that page's section.
class _HomePane extends StatelessWidget {
  const _HomePane({required this.app});
  final AppState app;

  @override
  Widget build(BuildContext context) {
    final l = L.of(context);
    final favourites = app.favouritePages();
    final recents = app.recentPages(max: 8);

    Widget label(String s) => Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Text(s,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .6,
                  color: context.surfaces.textSecondary)),
        );

    Widget row(TreeNode page, IconData icon, {Color? iconColor}) => InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          onTap: () => app.selectPage(page.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(children: [
              Icon(icon, size: 16, color: iconColor ?? context.surfaces.textSecondary),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(page.title.isEmpty ? l.navUntitled : page.title,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13)),
                    Text(app.node(page.parentId)?.title ?? '',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11, color: context.surfaces.textSecondary)),
                  ],
                ),
              ),
            ]),
          ),
        );

    if (favourites.isEmpty && recents.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(14),
        child: Text(
          'Nothing here yet.\n\nRight-click a page and choose Favourite to '
          'pin it; pages you visit show up under Recent.',
          style: TextStyle(fontSize: 12, height: 1.45),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        _ComingUp(app: app),
        if (favourites.isNotEmpty) ...[
          label('FAVOURITES'),
          for (final p in favourites)
            row(p, Icons.star, iconColor: OnoteColors.brass400),
        ],
        if (recents.isNotEmpty) ...[
          label('RECENT'),
          for (final p in recents) row(p, Icons.history),
        ],
      ],
    );
  }
}

/// The planner, in the Home pane (v0.5 §3).
///
/// **A summary, not the planner.** The navigator is 96–320px wide and is a
/// place you pass through; the planner is a working surface where dates get
/// re-dated. So Home answers "have I got anything on" in three rows and hands
/// off. That split is also what let the exam countdown stop hiding: this is the
/// first surface in the app where a date is visible without having navigated to
/// the thing it belongs to.
///
/// Hidden entirely when there is nothing dated — an empty heading over an empty
/// list is the "row of zeroes" the study stats deliberately avoid.
class _ComingUp extends StatelessWidget {
  const _ComingUp({required this.app});
  final AppState app;

  /// Rows before it defers to the panel. Three fits above the fold beside
  /// favourites and recents, and "what's next" is a shorter question than
  /// "what have I got".
  static const _max = 3;

  @override
  Widget build(BuildContext context) {
    final l = L.of(context);
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final sections = app.planner.sections(now: now);
    // Overdue and today first, then whatever is next — the same order the
    // panel shows, truncated rather than re-sorted so the two never disagree.
    final rows = <DatedItem>[];
    var total = 0;
    for (final s in sections) {
      if (s.bucket == AgendaBucket.done) continue;
      total += s.items.length;
      for (final it in s.items) {
        if (rows.length < _max) rows.add(it);
      }
    }
    final alerts = app.planner.pendingAlerts.length;
    if (rows.isEmpty && alerts == 0) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 6, 4),
          child: Row(children: [
            Text(l.navComingUp,
                style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .6,
                    color: context.surfaces.textSecondary)),
            const Spacer(),
            InkWell(
              mouseCursor: WidgetStateMouseCursor.clickable,
              onTap: app.openPlanner,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text(total > _max ? l.navAllCount(total) : l.navOpen,
                    style: TextStyle(fontSize: 11, color: scheme.primary)),
              ),
            ),
          ]),
        ),
        if (alerts > 0)
          InkWell(
            mouseCursor: WidgetStateMouseCursor.clickable,
            onTap: app.openPlanner,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 3, 12, 3),
              child: Row(children: [
                Icon(Icons.notifications_active_outlined,
                    size: 16, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                      '$alerts reminder${alerts == 1 ? '' : 's'} waiting',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary)),
                ),
              ]),
            ),
          ),
        for (final it in rows)
          InkWell(
            mouseCursor: WidgetStateMouseCursor.clickable,
            onTap: () {
              if (it.pageId != null) {
                app.selectPage(it.pageId!);
              } else {
                app.openPlanner();
              }
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 3, 12, 3),
              child: Row(children: [
                Icon(_icon(it.kind),
                    size: OnoteIcon.sm,
                    color: _colour(it.kind, scheme, context.surfaces)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(it.title,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          decoration:
                              it.done ? TextDecoration.lineThrough : null)),
                ),
                const SizedBox(width: 6),
                Text(plannerWhen(it, now),
                    style: TextStyle(
                        fontSize: 11,
                        color: bucketFor(it, now) == AgendaBucket.overdue
                            ? OnoteColors.danger
                            : context.surfaces.textSecondary)),
              ]),
            ),
          ),
      ],
    );
  }

  static IconData _icon(DatedKind k) => switch (k) {
        DatedKind.exam => Icons.flag_outlined,
        DatedKind.task => Icons.check_box_outline_blank,
        DatedKind.reminder => Icons.notifications_none,
        DatedKind.event => Icons.schedule,
      };

  static Color _colour(
          DatedKind k, ColorScheme scheme, OnoteSurfaces s) =>
      switch (k) {
        DatedKind.exam => OnoteColors.brass500,
        DatedKind.task => scheme.primary,
        DatedKind.reminder => OnoteColors.ink400,
        DatedKind.event => s.textSecondary,
      };
}

/// The collapsed navigator: a 44px rail that keeps every destination one
/// click away — expand, notebooks, Home, and a chip per section.
class _NavRail extends StatelessWidget {
  const _NavRail({required this.app, required this.dark});
  final AppState app;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final l = L.of(context);
    final scheme = Theme.of(context).colorScheme;
    final current = app.notebooks.firstWhere((n) => n.id == app.notebookId);
    final sections =
        app.nodes.where((n) => n.kind == NodeKind.section).toList();
    return Container(
      width: 44,
      color: context.surfaces.chrome2,
      child: Column(
        children: [
          const SizedBox(height: 6),
          IconButton(
            icon: const Icon(Icons.keyboard_double_arrow_right, size: 18),
            tooltip: l.navExpand,
            visualDensity: VisualDensity.compact,
            onPressed: app.toggleNavCollapsed,
          ),
          Tooltip(
            message: current.title,
            child: InkWell(
              mouseCursor: WidgetStateMouseCursor.clickable,
              borderRadius: BorderRadius.circular(12),
              onTap: () => showNotebookManager(context, app),
              child: Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: .14),
                  shape: BoxShape.circle,
                ),
                child: Text(
                  current.title.isEmpty
                      ? '?'
                      : current.title.characters.first.toUpperCase(),
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: scheme.primary),
                ),
              ),
            ),
          ),
          const SizedBox(height: 2),
          IconButton(
            icon: const Icon(Icons.star_outline, size: 16),
            color: OnoteColors.brass400,
            tooltip: l.navHomeTip,
            visualDensity: VisualDensity.compact,
            onPressed: () {
              app.toggleNavCollapsed();
              app.openHome();
            },
          ),
          const Divider(height: 10, indent: 10, endIndent: 10),
          // Initial chips, not bare colour dots: section colours only exist on
          // imported notebooks, so dots alone would be fifteen identical grey
          // circles. A letter is scannable either way; the colour tints it
          // when there is one.
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 8),
              children: [
                for (final s in sections)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Center(
                      child: Tooltip(
                        message: s.title,
                        child: InkWell(
                          mouseCursor: WidgetStateMouseCursor.clickable,
                          borderRadius: BorderRadius.circular(6),
                          onTap: () {
                            app.toggleNavCollapsed();
                            app.activateSection(s.id);
                          },
                          child: Container(
                            width: 24,
                            height: 24,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _sectionColor(s.color, dark)
                                  .withValues(alpha: .18),
                              borderRadius: BorderRadius.circular(6),
                              border: app.activeSectionId == s.id
                                  ? Border.all(color: scheme.primary)
                                  : null,
                            ),
                            child: Text(
                              s.title.isEmpty
                                  ? '·'
                                  : s.title.characters.first.toUpperCase(),
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: dark
                                      ? OnoteColors.moon100
                                      : OnoteColors.graphite700),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The notebook bar: shows the current notebook and opens the notebook manager.
///
/// **One surface, not two.** This used to be a dropdown for switching plus a
/// manager panel for everything else, which read as two different menus for one
/// job. The manager now does both — its rows switch notebooks *and* carry the
/// per-notebook actions — so there is a single place notebooks are dealt with,
/// and switching still takes the same two clicks it did through the dropdown.
class _NotebookHeader extends StatelessWidget {
  const _NotebookHeader({required this.app, required this.showCollapse});
  final AppState app;
  final bool showCollapse;

  @override
  Widget build(BuildContext context) {
    final l = L.of(context);
    final scheme = Theme.of(context).colorScheme;
    final current =
        app.notebooks.firstWhere((n) => n.id == app.notebookId,
            // **Never throws.** This ran `firstWhere` with no `orElse`, so a
            // `notebookId` naming a notebook that had just been deleted took
            // the entire sidebar down with `Bad state: No element` — and an
            // error widget inside a stretched Column then reported an
            // overflow of ninety-odd thousand pixels, which is what somebody
            // actually sees.
            //
            // The cause is fixed where it belongs, in
            // `discardImportedNotebook`. This stays because a header is not
            // a place worth crashing from: whatever goes wrong upstream, the
            // chrome should still draw.
            orElse: () => NotebookRef(
                  id: app.notebookId ?? '',
                  title: '',
                  file: '',
                ));
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 10, 6, 4),
      child: Tooltip(
        message: l.navNotebooksTip,
        waitDuration: const Duration(milliseconds: 600),
        child: InkWell(
          mouseCursor: WidgetStateMouseCursor.clickable,
          borderRadius: BorderRadius.circular(8),
          onTap: () => showNotebookManager(context, app),
          onSecondaryTapUp: (_) =>
              showNotebookManager(context, app, focusId: current.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              children: [
                Icon(Icons.menu_book_outlined, size: 18, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(current.title,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis),
                      // Where the open notebook lives, said once where the
                      // notebook is named. The status bar's chip answers the
                      // same question but is easy to never look at.
                      SyncDotWithLabel(app: app, notebookId: current.id),
                    ],
                  ),
                ),
                const Icon(Icons.unfold_more, size: 16),
                // **Beside the one that folds the whole navigator**, because
                // it is the same question asked about a smaller part of it.
                // Not in the pages pane's own header, which would read better
                // and is not drawn on Home — and a button you can fold the
                // sections away with but then cannot find again is worse than
                // no button at all.
                IconButton(
                  icon: Icon(
                      app.navSectionsCollapsed
                          ? Icons.chevron_right
                          : Icons.chevron_left,
                      size: 16),
                  tooltip: app.navSectionsCollapsed
                      ? l.navShowSections
                      : l.navHideSections,
                  isSelected: app.navSectionsCollapsed,
                  visualDensity: VisualDensity.compact,
                  onPressed: app.toggleNavSectionsCollapsed,
                ),
                if (showCollapse) IconButton(
                  icon: const Icon(Icons.keyboard_double_arrow_left, size: 16),
                  tooltip: l.navCollapse,
                  visualDensity: VisualDensity.compact,
                  onPressed: app.toggleNavCollapsed,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionHeader extends StatefulWidget {
  const _SectionHeader({
    required this.app,
    required this.section,
    required this.dark,
    required this.active,
  });
  final AppState app;
  final TreeNode section;
  final bool dark;
  final bool active;

  @override
  State<_SectionHeader> createState() => _SectionHeaderState();
}

class _SectionHeaderState extends State<_SectionHeader> {
  bool _renaming = false;

  /// Turn this row into a field. The menu's Rename and the double-click are
  /// the same gesture as far as the row is concerned.
  void _startRename() {
    if (mounted) setState(() => _renaming = true);
  }
  final _taps = _DoubleTapGate();
  Offset _downPos = Offset.zero; // last pointer-down, for long-press menus

  /// This row's place in the keyboard, handed to its `InkWell` so there is one
  /// focus node rather than two — see [_nodeDeleteKey].
  late final NavRowFocus _rowFocus = NavRowFocus(
      debugLabel: 'nav-section',
      onKeyEvent: (n, e) => _nodeDeleteKey(context, app, section, n, e));

  AppState get app => widget.app;
  TreeNode get section => widget.section;
  bool get dark => widget.dark;

  @override
  void dispose() {
    _rowFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Drop a page ONTO a section header → move it into that section (ORG-2).
    return DragTarget<String>(
      onWillAcceptWithDetails: (d) => app.node(d.data)?.kind == NodeKind.page,
      onAcceptWithDetails: (d) => app.movePageToSection(d.data, section.id),
      builder: (ctx, cand, rej) {
        final header = _header(context, pageTarget: cand.isNotEmpty);
        if (_renaming) return header;
        // Section itself is draggable into groups.
        return Draggable<String>(
          data: section.id,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: dragChip(context, section.title, Icons.folder_outlined),
          childWhenDragging: Opacity(opacity: .4, child: _header(context)),
          child: header,
        );
      },
    );
  }

  Widget _header(BuildContext context, {bool pageTarget = false}) {
    final color = _sectionColor(section.color, dark);
    final scheme = Theme.of(context).colorScheme;
    final active = widget.active;
    final emphasised = pageTarget || active;
    // Plain 12px rows, not tracked small-caps: a narrow sections column has
    // to fit real course names, and the caps identity now lives on the pages
    // pane's header where there is room for it.
    final labelStyle = TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        fontStyle: pageTarget ? FontStyle.italic : FontStyle.normal,
        color: emphasised
            ? scheme.primary
            : dark
                ? OnoteColors.moon100
                : OnoteColors.graphite700);
    return InkWell(
      mouseCursor: WidgetStateMouseCursor.clickable,
      focusNode: _rowFocus,
      onFocusChange: (has) {
        if (has) _keyboardEnteredRow(app);
      },
      // No onDoubleTap — it deferred every click (see _DoubleTapGate).
      onTap: _renaming
          ? null
          : () {
              if (_taps.tap()) {
                setState(() => _renaming = true);
                return;
              }
              // The click is what aims the keyboard at this row; an InkWell
              // does not take focus on tap of its own accord.
              _rowFocus.requestFocus();
              app.activateSection(section.id);
            },
      onTapDown: (d) => _downPos = d.globalPosition,
      onSecondaryTapUp: (d) => showNodeMenu(context, app, section,
          canIndent: false,
          position: d.globalPosition,
          onRename: _startRename),
      onLongPress: () => showNodeMenu(context, app, section,
          canIndent: false, position: _downPos, onRename: _startRename),
      child: Container(
        decoration: pageTarget
            ? BoxDecoration(
                border: Border.all(color: scheme.primary, width: 1.5),
                borderRadius: BorderRadius.circular(6),
                color: scheme.primary.withValues(alpha: .06))
            : active
                ? BoxDecoration(
                    color: scheme.primary.withValues(alpha: .09),
                    borderRadius: BorderRadius.circular(6))
                : null,
        padding: const EdgeInsets.fromLTRB(6, 7, 6, 7),
        child: Row(
          children: [
            const SizedBox(width: 4),
            Container(
              width: 3.5,
              height: 16,
              decoration: BoxDecoration(
                  color: color, borderRadius: BorderRadius.circular(4)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _renaming
                  ? _InlineRename(
                      initial: section.title,
                      style: labelStyle.copyWith(letterSpacing: 0),
                      onSubmit: (v) {
                        app.renameNode(section.id, v);
                        if (mounted) setState(() => _renaming = false);
                      },
                      onCancel: () {
                        if (mounted) setState(() => _renaming = false);
                      },
                    )
                  : Text(
                      pageTarget ? 'move here' : section.title,
                      overflow: TextOverflow.ellipsis,
                      style: labelStyle,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How long until a trashed item (deleted at [deletedAt]) is auto-purged.
String _retentionSubtitle(int deletedAt, int retentionDays) {
  final expireMs =
      deletedAt + Duration(days: retentionDays).inMilliseconds;
  final remaining = expireMs - DateTime.now().millisecondsSinceEpoch;
  final days = (remaining / const Duration(days: 1).inMilliseconds).ceil();
  if (days <= 0) return 'Deletes soon';
  return 'Deletes in $days day${days == 1 ? '' : 's'}';
}

/// Recycle bin (ORG-7): restore or permanently delete soft-deleted notebooks
/// and, within the current notebook, sections/pages/groups. Items are
/// auto-purged after the retention window (swept on open).
Future<void> showRecycleBin(BuildContext context, AppState app) async {
  final l = L.of(context);
  await app.purgeExpiredTrash();
  if (!context.mounted) return;
  final retention = app.recycleRetentionDays;
  await showOnoteDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final notebooks = app.trashedNotebooks;
        final items = app.deletedNodes();
        return AlertDialog(
          title: Text(l.navRecycleBin),
          content: SizedBox(
            width: 400,
            child: (notebooks.isEmpty && items.isEmpty)
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(l.navBinEmpty))
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 400),
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                          child: Text(
                              l.navBinRetention(retention),
                              style: TextStyle(
                                  fontSize: 11,
                                  color: context.surfaces.textSecondary)),
                        ),
                        if (notebooks.isNotEmpty) ...[
                          _BinSectionLabel(l.navBinNotebooks),
                          for (final nb in notebooks)
                            ListTile(
                              dense: true,
                              leading: const Icon(Icons.menu_book_outlined,
                                  size: 16),
                              title: Text(nb.title,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13)),
                              subtitle: Text(
                                  _retentionSubtitle(
                                      nb.deletedAt ?? 0, retention),
                                  style: const TextStyle(fontSize: 11)),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  TextButton(
                                    onPressed: () async {
                                      await app.restoreNotebook(nb.id);
                                      setLocal(() {});
                                    },
                                    child: Text(l.navRestore),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_forever,
                                        size: 16, color: OnoteColors.danger),
                                    tooltip: l.navDeletePermanently,
                                    onPressed: () async {
                                      final ok = await _confirmPurgeNotebook(
                                          ctx, nb,
                                          caveat: app.purgeCaveat(nb.id));
                                      if (ok) {
                                        await app.purgeNotebook(nb.id);
                                        setLocal(() {});
                                      }
                                    },
                                  ),
                                ],
                              ),
                            ),
                          if (items.isNotEmpty) _BinSectionLabel(l.navBinItems),
                        ],
                        for (final it in items)
                          ListTile(
                            dense: true,
                            leading: Icon(
                                it.kind == 'page'
                                    ? Icons.description_outlined
                                    : it.kind == 'section'
                                        ? Icons.folder_outlined
                                        : Icons.topic_outlined,
                                size: 16),
                            title: Text(it.title,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13)),
                            subtitle: Text(
                                _retentionSubtitle(it.deletedAt, retention),
                                style: const TextStyle(fontSize: 11)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TextButton(
                                  onPressed: () async {
                                    await app.restoreDeleted(it.id);
                                    setLocal(() {});
                                  },
                                  child: Text(l.navRestore),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_forever,
                                      size: 16, color: OnoteColors.danger),
                                  tooltip: l.navDeletePermanently,
                                  onPressed: () {
                                    app.purgeDeleted(it.id);
                                    setLocal(() {});
                                  },
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: Text(l.navClose)),
          ],
        );
      },
    ),
  );
}

Future<bool> _confirmPurgeNotebook(BuildContext context, NotebookRef nb,
    {String? caveat}) async {
  final ok = await showOnoteDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L.of(ctx).navDeleteForeverTitle),
      content: Text(
          '“${nb.title}” and all its pages will be removed for good. This can\'t '
          'be undone.${caveat == null ? '' : '\n\n$caveat'}'),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L.of(ctx).commonCancel)),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: OnoteColors.danger),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(L.of(ctx).navDeleteForever),
        ),
      ],
    ),
  );
  return ok == true;
}

class _BinSectionLabel extends StatelessWidget {
  const _BinSectionLabel(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 2),
        child: Text(text.toUpperCase(),
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: .6,
                color: context.surfaces.textSecondary)),
      );
}

/// Inline rename field (§7a: rename is a direct-manipulation action, no
/// dialog). Autofocuses, selects all, commits on Enter or blur, cancels on
/// Escape or an empty/unchanged value.
class _InlineRename extends StatefulWidget {
  const _InlineRename({
    required this.initial,
    required this.style,
    required this.onSubmit,
    required this.onCancel,
  });
  final String initial;
  final TextStyle style;
  final ValueChanged<String> onSubmit;
  final VoidCallback onCancel;

  @override
  State<_InlineRename> createState() => _InlineRenameState();
}

class _InlineRenameState extends State<_InlineRename> {
  late final TextEditingController _c =
      TextEditingController(text: widget.initial);
  late final FocusNode _focus = FocusNode(onKeyEvent: (_, e) {
    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.escape) {
      _cancel();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  });
  bool _done = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Same hazard as the page title: this field is opened by a click and
      // can only ask once it exists, so it asks through `claimKeyboard` to
      // stop a standing claim on the canvas taking the keyboard back.
      claimKeyboard(_focus);
      _c.selection =
          TextSelection(baseOffset: 0, extentOffset: _c.text.length);
    });
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  void _commit() {
    if (_done) return;
    _done = true;
    final v = _c.text.trim();
    if (v.isNotEmpty && v != widget.initial) {
      widget.onSubmit(v);
    } else {
      widget.onCancel();
    }
  }

  void _cancel() {
    if (_done) return;
    _done = true;
    widget.onCancel();
  }

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TextField(
      controller: _c,
      focusNode: _focus,
      style: widget.style,
      cursorColor: scheme.primary,
      decoration: InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: scheme.primary),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: scheme.primary, width: 1.4),
        ),
      ),
      onSubmitted: (_) => _commit(),
    );
  }
}

/// A floating label used as drag feedback in the navigator.
Widget dragChip(BuildContext context, String label, IconData icon) {
  return Material(
    color: Colors.transparent,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary,
        borderRadius: BorderRadius.circular(8),
        boxShadow: const [
          BoxShadow(color: Color(0x33000000), blurRadius: 8, offset: Offset(0, 2))
        ],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 16, color: Colors.white),
        const SizedBox(width: 6),
        Text(label,
            style: const TextStyle(color: Colors.white, fontSize: 12)),
      ]),
    ),
  );
}

/// What dropping at the current pointer position would do (ORG-2).
enum _DropZone { none, before, into, after }

class _PageTile extends StatefulWidget {
  const _PageTile({
    super.key,
    required this.app,
    required this.page,
    this.hasChildren = false,
    this.collapsed = false,
    this.horizontal = false,
  });
  final AppState app;
  final TreeNode page;
  final bool hasChildren;
  final bool collapsed;
  final bool horizontal;

  @override
  State<_PageTile> createState() => _PageTileState();
}

class _PageTileState extends State<_PageTile> {
  bool _renaming = false;

  /// Turn this row into a field. The menu's Rename and the double-click are
  /// the same gesture as far as the row is concerned.
  void _startRename() {
    if (mounted) setState(() => _renaming = true);
  }
  final _taps = _DoubleTapGate();
  Offset _downPos = Offset.zero; // last pointer-down, for long-press menus

  /// This row's place in the keyboard, handed to its `InkWell` so there is one
  /// focus node rather than two — see [_nodeDeleteKey].
  late final NavRowFocus _rowFocus = NavRowFocus(
      debugLabel: 'nav-page',
      onKeyEvent: (n, e) => _nodeDeleteKey(context, app, page, n, e));

  AppState get app => widget.app;
  TreeNode get page => widget.page;

  @override
  void dispose() {
    _rowFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Drop a page ONTO this page → make it a subpage (ORG-6).
    final target = DragTarget<String>(
      onWillAcceptWithDetails: (d) =>
          d.data != page.id && app.node(d.data)?.kind == NodeKind.page,
      onMove: (d) {
        // Which third of the tile the pointer is over decides the gesture:
        // edges reorder, middle nests. Tracked on move so the affordance can
        // show what the drop will do BEFORE the user commits (ORG-2).
        final zone = _dropZoneAt(d.offset);
        if (zone != _zone) setState(() => _zone = zone);
      },
      onLeave: (_) => setState(() => _zone = _DropZone.none),
      onAcceptWithDetails: (d) {
        final zone = _zone;
        setState(() => _zone = _DropZone.none);
        switch (zone) {
          case _DropZone.before:
            app.reorderNode(d.data, page.id, after: false);
          case _DropZone.after:
            app.reorderNode(d.data, page.id, after: true);
          case _DropZone.into:
          case _DropZone.none:
            app.makeSubpageOf(d.data, page.id);
        }
      },
      builder: (ctx, cand, rej) {
        final active = cand.isNotEmpty;
        final tile = _tile(context,
            subpageTarget: active && _zone == _DropZone.into);
        if (active && (_zone == _DropZone.before || _zone == _DropZone.after)) {
          // An insertion line, the universal "it will land here" signal.
          final line = Container(
            width: widget.horizontal ? 2 : null,
            height: widget.horizontal ? null : 2,
            color: Theme.of(context).colorScheme.primary,
          );
          final children = [
            if (_zone == _DropZone.before) line,
            if (widget.horizontal) Expanded(child: tile) else tile,
            if (_zone == _DropZone.after) line,
          ];
          return widget.horizontal
              ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)
              : Column(mainAxisSize: MainAxisSize.min, children: children);
        }
        // Don't wrap in a Draggable while renaming — the text field needs the
        // pointer for caret placement and selection.
        if (_renaming) return tile;
        return Draggable<String>(
          data: page.id,
          dragAnchorStrategy: pointerDragAnchorStrategy,
          feedback: dragChip(context, page.title, Icons.description_outlined),
          childWhenDragging: Opacity(opacity: .4, child: _tile(context)),
          child: tile,
        );
      },
    );
    if (!widget.horizontal) return target;
    return Padding(
      padding: const EdgeInsets.only(right: 3, bottom: 4),
      child: SizedBox(width: page.level == 0 ? 160 : 180, child: target),
    );
  }

  /// Where in the tile a drag currently hovers.
  _DropZone _zone = _DropZone.none;

  /// Edges reorder, middle nests. A quarter each end is enough to hit without
  /// making nesting hard to reach.
  _DropZone _dropZoneAt(Offset globalOffset) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return _DropZone.into;
    final local = box.globalToLocal(globalOffset);
    final extent = widget.horizontal ? box.size.width : box.size.height;
    final position = widget.horizontal ? local.dx : local.dy;
    if (extent <= 0) return _DropZone.into;
    if (position < extent * 0.25) return _DropZone.before;
    if (position > extent * 0.75) return _DropZone.after;
    return _DropZone.into;
  }

  Widget _tile(BuildContext context, {bool subpageTarget = false}) {
    final scheme = Theme.of(context).colorScheme;
    final selected = app.pageId == page.id;
    final labelStyle = TextStyle(
      fontSize: 13,
      fontStyle: subpageTarget ? FontStyle.italic : FontStyle.normal,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
      color: selected || subpageTarget ? scheme.primary : null,
    );
    return Material(
      shape: widget.horizontal
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(7))
          : null,
      color: selected
          ? scheme.primary.withValues(alpha: .13)
          : widget.horizontal
              ? context.surfaces.chrome
              : Colors.transparent,
      child: InkWell(
        borderRadius: widget.horizontal ? BorderRadius.circular(7) : null,
        mouseCursor: WidgetStateMouseCursor.clickable,
        focusNode: _rowFocus,
        onFocusChange: (has) {
          if (has) _keyboardEnteredRow(app);
        },
        // No onDoubleTap — it deferred every click (see _DoubleTapGate).
        onTap: _renaming
            ? null
            : () {
                if (_taps.tap()) {
                  setState(() => _renaming = true);
                  return;
                }
                // The click is what aims the keyboard at this row; an InkWell
                // does not take focus on tap of its own accord.
                _rowFocus.requestFocus();
                app.selectPage(page.id);
              },
        onTapDown: (d) => _downPos = d.globalPosition,
        onSecondaryTapUp: (d) => showNodeMenu(context, app, page,
            canIndent: true,
            position: d.globalPosition,
            onRename: _startRename),
        onLongPress: () => showNodeMenu(context, app, page,
            canIndent: true, position: _downPos, onRename: _startRename),
        child: Container(
          decoration: subpageTarget
              ? BoxDecoration(
                  border: Border.all(color: scheme.primary, width: 1.5),
                  borderRadius: BorderRadius.circular(6),
                  color: scheme.primary.withValues(alpha: .06))
              : null,
          padding: EdgeInsets.only(
              left: 8.0 + page.level * (widget.horizontal ? 5 : 15),
              right: widget.horizontal ? 8 : 4, top: 6, bottom: 6),
          child: Row(
            children: [
              // Collapse chevron (only when the page has subpages)
              if (!widget.horizontal || widget.hasChildren) SizedBox(
                width: 16,
                child: widget.hasChildren
                    ? InkWell(
                        mouseCursor: WidgetStateMouseCursor.clickable,
                        onTap: () => app.togglePageCollapsed(page.id),
                        child: Icon(
                            widget.collapsed
                                ? Icons.chevron_right
                                : Icons.expand_more,
                            size: 16,
                            color: context.surfaces.textSecondary),
                      )
                    : null,
              ),
              Icon(
                  page.level == 0
                      ? Icons.description_outlined
                      : Icons.subdirectory_arrow_right,
                  size: 16,
                  color: selected ? scheme.primary : context.surfaces.textSecondary),
              const SizedBox(width: 7),
              Expanded(
                child: _renaming
                    ? _InlineRename(
                        initial: page.title,
                        style: labelStyle,
                        onSubmit: (v) {
                          app.renameNode(page.id, v);
                          if (mounted) setState(() => _renaming = false);
                        },
                        onCancel: () {
                          if (mounted) setState(() => _renaming = false);
                        },
                      )
                    : Text(
                        subpageTarget ? '↳ make subpage' : page.title,
                        overflow: TextOverflow.ellipsis,
                        style: labelStyle,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint(
      {required this.icon,
      required this.text,
      required this.actionLabel,
      required this.onAction});
  final IconData icon;
  final String text;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: OnoteIcon.xl, color: context.surfaces.textSecondary),
          const SizedBox(height: 8),
          Text(text,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 12, color: context.surfaces.textSecondary)),
          const SizedBox(height: 10),
          FilledButton.tonal(onPressed: onAction, child: Text(actionLabel)),
        ],
      ),
    );
  }
}

/// One entry in the pop-out node menu (mirrors the canvas context menus).
PopupMenuItem<String> _nodeItem(String v, IconData icon, String label,
    {bool danger = false}) {
  final color = danger ? OnoteColors.danger : null;
  return PopupMenuItem<String>(
    value: v,
    height: 36,
    child: Row(children: [
      Icon(icon, size: 16, color: color),
      const SizedBox(width: 10),
      // **Expanded, like the canvas menu this claims to mirror.** A bare
      // `Text` here sizes to its content, and a popup menu is narrower than
      // the longest label in this menu ("Sort pages by last edited", and the
      // exam row carries a date) — so the row overflowed by up to 98px, which
      // is a layout error Flutter paints a striped banner over. It went
      // unnoticed because nothing opened this menu in a test until
      // `node_menu_rename_test.dart` did.
      Expanded(
        child: Text(label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: color)),
      ),
    ]),
  );
}

// ── Delete from the keyboard ──────────────────────────────────────────────
//
// Eric: "Pressing 'Del' when clicking on a page or group doesnt delete it -
// only way to delete is right click and press delete." Kept beside
// [showNodeMenu] on purpose: these are two routes to one soft delete, and
// they drift apart the moment they stop being read together.

/// A focus node belonging to the navigator: a row, or the pane behind the
/// rows.
///
/// The type IS the signal. The shell needs to know "is the keyboard aimed at
/// the tree right now" so that clicking the toolbar can stand a section row
/// down without standing a TEXT FIELD down — and standing text fields down is
/// not survivable, because a toolbar button that took focus from the
/// paragraph would close the editor it was about to format. Asking the type
/// answers exactly that question, where a name or a flag on AppState would be
/// a second thing to keep true.
class NavRowFocus extends FocusNode {
  NavRowFocus({super.debugLabel, super.onKeyEvent, super.skipTraversal});
}

/// The navigator's background: clicking it aims a bare Delete at THE PAGE YOU
/// ARE ON, and — the half that matters — takes the aim off whichever row had
/// it.
///
/// Reported: *"if i click a page it deletes that page, but if i click
/// elsewhere (i.e. in the bar not on a page ...) it will delete the section,
/// it should delete the page here and only delete a section if i manually
/// click on it then press delete"*. Clicking a row focuses it
/// ([_nodeDeleteKey]) and nothing ever took that focus back, so a click on
/// empty space left the keyboard still pointed at a section the user had
/// stopped thinking about — and focus is invisible here, so there was nothing
/// on screen to say which row was armed. A whole section went on one keypress.
///
/// The pointer-down is what re-aims: a row's own `InkWell` claims focus on
/// TAP, which lands after this, so clicking a row still wins and a section is
/// still deleted by clicking that section and pressing Delete. Only clicks
/// that hit no row end up here.
class _NavPaneKeys extends StatefulWidget {
  const _NavPaneKeys({required this.app, required this.child});
  final AppState app;
  final Widget child;

  @override
  State<_NavPaneKeys> createState() => _NavPaneKeysState();
}

class _NavPaneKeysState extends State<_NavPaneKeys> {
  late final NavRowFocus _pane = NavRowFocus(
      debugLabel: 'nav-pane', skipTraversal: true, onKeyEvent: _onKey);

  AppState get app => widget.app;

  @override
  void dispose() {
    _pane.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey != LogicalKeyboardKey.delete &&
        e.logicalKey != LogicalKeyboardKey.backspace) {
      return KeyEventResult.ignored;
    }
    // The search field lives in this subtree, and a row sits above its own
    // rename field — the same trap [_textFieldHasKeyboard] was written for.
    if (_textFieldHasKeyboard()) return KeyEventResult.ignored;
    final page = app.node(app.pageId);
    if (page == null) return KeyEventResult.ignored;
    if (app.protectionFor(page.id) != null || app.isLocked(page.id)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(L.of(context).navLockedCannotDelete(page.title))));
      return KeyEventResult.handled;
    }
    _deleteFromPane(page);
    return KeyEventResult.handled;
  }

  Future<void> _deleteFromPane(TreeNode page) async {
    final messenger = ScaffoldMessenger.of(context);
    final l = L.of(context);
    await app.deleteNode(page.id);
    if (app.node(page.id) != null) return;
    showDeletedSnackBar(messenger, l, app, page);
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _pane.requestFocus(),
        child: Focus(focusNode: _pane, child: widget.child),
      );
}

/// The keyboard's answer to right-click ▸ Delete, for the row that holds focus.
///
/// **Why focus, and not a `selectedNodeId` on [AppState].** The navigator had
/// no notion of "the row you are on": a page row highlights off `app.pageId`
/// and section and group rows carried no selection state at all. A field on
/// [AppState] would be a second source of truth to invalidate on every delete,
/// notebook switch and tree reload — and it still would not say whether the
/// KEYBOARD is aimed here rather than at the canvas. Flutter's focus answers
/// both questions, every row is already an `InkWell` carrying a focus node, and
/// hanging the handler off that node is the shape [_InlineRename] already uses.
///
/// **No confirmation**, because right-click ▸ Delete does not confirm either
/// and two routes to the same recoverable action must not disagree about how
/// dangerous it is — `AppState.deleteNode` soft-deletes into the 30-day recycle
/// bin. The snackbar is the acknowledgement instead: a whole page leaving the
/// tree on one keystroke with nothing said is the failure to avoid.
KeyEventResult _nodeDeleteKey(BuildContext context, AppState app, TreeNode node,
    FocusNode row, KeyEvent e) {
  if (e is! KeyDownEvent) return KeyEventResult.ignored;
  // Both keys, because the key people reach for depends on the keyboard in
  // front of them: Del on Windows and Linux, Backspace on a Mac laptop, which
  // has no Del at all. A `KeyRepeatEvent` is not a `KeyDownEvent`, so holding
  // the key down does not walk the list deleting everything under it.
  if (e.logicalKey != LogicalKeyboardKey.delete &&
      e.logicalKey != LogicalKeyboardKey.backspace) {
    return KeyEventResult.ignored;
  }
  if (_textFieldHasKeyboard()) return KeyEventResult.ignored;
  // A passcode is a standing "not by accident" mark on this node. The menu
  // still offers Delete on a locked one — that is aimed, you opened a menu and
  // chose the red row — but a bare Del is precisely the slip a passcode exists
  // to catch, on a row that may have been clicked only to look at it. Both
  // halves matter: [AppState.protectionFor] is a passcode ON this node, and
  // [AppState.isLocked] catches a page sitting inside a section that is still
  // locked.
  if (app.protectionFor(node.id) != null || app.isLocked(node.id)) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(L.of(context).navLockedCannotDelete(node.title))));
    return KeyEventResult.handled;
  }
  _deleteNodeFromKey(context, app, node, row);
  return KeyEventResult.handled;
}

/// "Deleted section X" with an **Undo** beside it, for every route that
/// deletes a node.
///
/// Short on purpose. It used to read "Deleted “X” — restore it from the
/// recycle bin", which is a sentence asking you to go and find something at
/// the moment you have just realised you did not mean to do it. The button
/// puts it straight back, and Ctrl+Z now does the same
/// ([AppState.pushNodeUndo]), so the sentence has nothing left to explain.
void showDeletedSnackBar(
    ScaffoldMessengerState messenger, L l, AppState app, TreeNode node) {
  final title = node.title;
  final text = switch (node.kind) {
    NodeKind.page => l.navDeletedPage(title),
    NodeKind.section => l.navDeletedSection(title),
    NodeKind.sectionGroup => l.navDeletedGroup(title),
  };
  messenger.hideCurrentSnackBar();
  messenger.showSnackBar(SnackBar(
    content: Text(text),
    showCloseIcon: true,
    action: SnackBarAction(
        label: l.navUndo, onPressed: () => app.undoNodeDelete(node.id)),
  ));
}

Future<void> _deleteNodeFromKey(BuildContext context, AppState app,
    TreeNode node, FocusNode row) async {
  final messenger = ScaffoldMessenger.of(context);
  // Taken BEFORE the await below: by the time the delete returns, this row's
  // element may be gone and its context no good for a lookup.
  final deleted = L.of(context);
  // Hand the keyboard on BEFORE this row is destroyed, and before the await:
  // once the tile leaves the tree its focus node is detached and focus falls
  // back to the root scope, leaving the navigator keyboard-dead until the next
  // mouse click. Downwards, because that is where a file explorer leaves you
  // and it puts the row that slid up into this one's place under the keyboard.
  row.nextFocus();
  await app.deleteNode(node.id);
  // Ask the TREE whether it went, rather than assuming the keypress did
  // something. `deleteNode` returns without doing anything on a read-only
  // notebook (see [AppState.notebookIsReadOnly]), and "Deleted X" while X is
  // still sitting in the list is worse than saying nothing at all.
  if (app.node(node.id) != null) return;
  showDeletedSnackBar(messenger, deleted, app, node);
}

/// Is a TEXT FIELD holding the keyboard?
///
/// The gate that keeps Del and Backspace out of the inline rename. A row sits
/// ABOVE its own rename field in the focus chain and Flutter walks that chain
/// upwards from the focused node — so a row's handler runs BEFORE the text
/// editing shortcuts, which live at the `WidgetsApp` root above the whole
/// navigator. Without this, backspacing a typo out of a page's new name deleted
/// the page.
///
/// The same rule the shell stands its own bare keys down on
/// (`AppShell._editableFocused`), minus that one's `MathField` arm: no equation
/// field is ever built inside the navigator.
bool _textFieldHasKeyboard() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return false;
  if (ctx.widget is EditableText) return true;
  var found = false;
  ctx.visitAncestorElements((el) {
    if (el.widget is EditableText) {
      found = true;
      return false;
    }
    return true;
  });
  return found;
}

/// The keyboard has just landed on a navigator row.
///
/// Clearing the page's block selection is what stops ONE Del deleting TWO
/// things. The shell's global Delete handler (`app_shell.dart`) runs before
/// focus dispatch and cannot see that the navigator now owns the key, so with a
/// block still selected — click a block, click the header of the section you
/// are already in, press Del — the block AND the section both went. Clicking a
/// PAGE row never showed it, because `selectPage` clears the selection on the
/// way past; a section or group row does not go near it.
void _keyboardEnteredRow(AppState app) {
  if (app.selectedIds.isNotEmpty) app.select(null);
}

/// Pop-out node menu (§7a.1): a compact menu anchored at the pointer, focused
/// on actions that can *only* be done here — reorder and structural moves.
///
/// **Rename is here too, despite also being inline.** It used to be left out
/// on the grounds that double-clicking the title already does it, which is
/// true and was not enough: a right-click menu is where people look for "what
/// can I do to this thing", and an action missing from it reads as an action
/// that does not exist. It is first in the list because it is the one most
/// often wanted.
///
/// [onRename] turns the row itself into a field rather than opening a dialog,
/// which is the same thing the double-click does — the row owns that state, so
/// the menu asks it rather than reaching for it. Required, so a new kind of
/// row cannot quietly ship without it.
Future<void> _showPageSortMenu(BuildContext context, AppState app, TreeNode section,
    Offset position) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final local = overlay.globalToLocal(position);
  final hasIssues = section.title == issueSectionTitle ||
      app.issueTrackerData().issues.any((issue) => app.node(issue.id)?.parentId == section.id);
  final options = {
    PageSortOrder.newestCreated: 'Datum kreiranja · novije prvo',
    PageSortOrder.oldestCreated: 'Datum kreiranja · starije prvo',
    PageSortOrder.aToZ: 'A → Z',
    PageSortOrder.zToA: 'Z → A',
    if (hasIssues) ...{
      PageSortOrder.activeFirst: 'Aktivne prijave prvo',
      PageSortOrder.closedFirst: 'Završene prijave prvo',
    },
  };
  final order = await showMenu<PageSortOrder>(
    context: context,
    position: RelativeRect.fromSize(local & Size.zero, overlay.size),
    items: [for (final option in options.entries)
      PopupMenuItem(value: option.key, child: Text(option.value))],
  );
  if (context.mounted && order != null) app.sortSection(section.id, order: order);
}

Future<void> showNodeMenu(BuildContext context, AppState app, TreeNode node,
    {required bool canIndent,
    required Offset position,
    required VoidCallback onRename}) async {
  final l = L.of(context);
  final isPage = node.kind == NodeKind.page;
  final isSection = node.kind == NodeKind.section;
  final pageSection = isPage ? app.node(node.parentId) : null;
  final overlay =
      Overlay.of(context).context.findRenderObject() as RenderBox?;
  final action = await showMenu<String>(
    context: context,
    position: RelativeRect.fromLTRB(
      position.dx,
      position.dy,
      overlay == null ? position.dx : overlay.size.width - position.dx,
      position.dy,
    ),
    items: [
      _nodeItem('rename', Icons.edit_outlined, l.navMenuRename),
      // Beside Rename rather than down with print and PDF: these two are the
      // things you do to the page ITSELF, and everything below is about where
      // it sits or what comes out of it. Pages only — duplicating a section
      // would mean copying every page in it, which is a different question.
      if (isPage)
        _nodeItem('duplicate', Icons.copy_all_outlined, l.navMenuDuplicate),
      const PopupMenuDivider(),
      _nodeItem('up', Icons.keyboard_arrow_up, l.navMenuMoveUp),
      _nodeItem('down', Icons.keyboard_arrow_down, l.navMenuMoveDown),
      if (pageSection != null && app.canWriteIssues(pageSection.id))
        _nodeItem('sortpages', Icons.sort, 'Sortiraj strane…'),
      if (isSection) ...[
        const PopupMenuDivider(),
        // The colour chip is the obvious thing to right-click, so this is
        // where people look for it — a row of swatches rather than a submenu,
        // because picking a colour is one glance and one click.
        PopupMenuItem<String>(
          enabled: false,
          height: 34,
          child: _SectionColorRow(app: app, section: node),
        ),
        const PopupMenuDivider(),
        // The one-click add lived on every section row until the two-column
        // layout tightened those rows; the pages pane's [+] covers the ACTIVE
        // section, and this covers the rest.
        _nodeItem('newpage', Icons.note_add_outlined, l.navMenuNewPage),
        _nodeItem('togroup', Icons.drive_file_move_outline, l.navMenuMoveToGroup),
        _nodeItem('sortaz', Icons.sort_by_alpha, l.navMenuSortAZ),
        _nodeItem('sortdate', Icons.schedule, l.navMenuSortEdited),
        // The navigator is where a student thinks in subjects rather than in
        // decks, so it is the more natural of the two places an exam date is
        // set. The label carries the current value: a menu that says only
        // "Exam date…" makes you open a dialog to find out whether there is
        // one.
        // The unit a student shares is "my notes for week 6", which is a
        // section far more often than a page — and for an imported deck it is
        // the whole deck. Vector export made the output worth sending.
        _nodeItem('sectionpdf', Icons.picture_as_pdf_outlined,
            l.navMenuExportSectionPdf),
        _nodeItem('printsection', Icons.print_outlined, l.navMenuPrintSection),
        if (app.study.examDate(node.id) case final exam?) ...[
          _nodeItem('exam', Icons.flag_outlined,
              _examMenuLabel(context, app, node.id, exam)),
          _nodeItem('examclear', Icons.event_busy_outlined, l.navMenuRemoveExam),
        ] else
          _nodeItem('exam', Icons.event_outlined, l.navMenuSetExam),
      ],
      // A page can always indent (make subpage) or outdent (promote) at some
      // level in 0..2, so the separator is shown whenever those items are.
      if (canIndent) const PopupMenuDivider(),
      if (canIndent && node.level < 2)
        _nodeItem('indent', Icons.subdirectory_arrow_right, l.navMenuMakeSubpage),
      if (canIndent && node.level > 0)
        _nodeItem('outdent', Icons.arrow_back, l.navMenuMoveBackOut),
      if (isPage) ...[
        const PopupMenuDivider(),
        _nodeItem(
            'favourite',
            app.isFavourite(node.id) ? Icons.star : Icons.star_border,
            app.isFavourite(node.id) ? l.navMenuRemoveFavourite : l.navMenuAddFavourite),
        _nodeItem('sharepdf', Icons.picture_as_pdf_outlined, l.navMenuSharePdf),
        _nodeItem('print', Icons.print_outlined, l.navMenuPrint),
        _nodeItem('copylink', Icons.link, l.navMenuCopyLink),
        _nodeItem('history', Icons.history, l.navMenuRecentChanges),
      ],
      const PopupMenuDivider(),
      // Available on every kind, because the ask was "a page ... a section, or
      // a section group" and protection is resolved by walking up from a page
      // to whichever of those carries it.
      if (app.protectionFor(node.id) != null)
        _nodeItem('unprotect', Icons.lock_open_outlined, l.navMenuRemovePasscode)
      else
        _nodeItem('protect', Icons.lock_outline, l.navMenuLock),
      const PopupMenuDivider(),
      _nodeItem('delete', Icons.delete_outline, l.navMenuDelete, danger: true),
    ],
  );
  if (!context.mounted) return;
  switch (action) {
    case 'duplicate':
      // No snackbar: the copy opens, with its title selected, which says
      // what happened better than a message about it would.
      await app.duplicatePage(node.id);
    case 'rename':
      onRename();
    case 'protect':
      final set = await askNewPasscode(context, node.title);
      if (set == null) return;
      app.protectNode(node.id, set.passcode, set.policy);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(L.of(context).navLockedNotEncrypted(node.title))));
      }
    case 'unprotect':
      final ok = await askToUnlock(
          context, node.title, (pw) => app.unprotectNode(node.id, pw));
      if (ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(L.of(context).navPasscodeRemoved(node.title))));
      }
    case 'up':
      app.moveNode(node.id, -1);
    case 'down':
      app.moveNode(node.id, 1);
    case 'newpage':
      await app.addPage(sectionId: node.id);
    case 'sortpages':
      if (pageSection != null) await _showPageSortMenu(context, app, pageSection, position);
    case 'sortaz':
      app.sortSection(node.id, byTitle: true);
    case 'sortdate':
      app.sortSection(node.id, byTitle: false);
    case 'exam':
      await pickExamDate(context, app, node.id);
    case 'examclear':
      if (context.mounted) clearExamDate(context, app, node.id);
    case 'favourite':
      app.toggleFavourite(node.id);
    // **These five VISIT another page and come home.**
    //
    // Each of them needs the page open to work on it, and each used to leave
    // the student sitting on it afterwards — with the page they had been
    // writing on now behind them and its undo stack cleared, because
    // `selectPage` clears it. They asked to print a page, not to go there.
    case 'print':
      await _onPage(app, node.id, () => printCurrentPage(app));
    case 'printsection':
      await printSection(app, node.id);
    case 'sharepdf':
      if (app.pageId != node.id) await app.selectPage(node.id);
      if (!context.mounted) return;
      final cameFrom = app.pageId == node.id ? null : app.pageId;
      final saved = await exportPagePdfVector(app);
      if (cameFrom != null) await app.selectPage(cameFrom);
      if (saved != null && context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(l.navSavedTo(saved))));
      }
    case 'sectionpdf':
      final messenger = ScaffoldMessenger.of(context);
      final saved = await exportSectionPdfVector(app, node.id);
      if (saved != null) {
        messenger.showSnackBar(SnackBar(content: Text(l.navSavedTo(saved))));
      }
    case 'copylink':
      // The wiki-link form the editor already resolves. Copying it means
      // cross-referencing is paste, not retype-and-hope.
      await Clipboard.setData(
          ClipboardData(text: '[[${node.title}|${node.id}]]'));
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(L.of(context).navLinkCopied)));
      }
    case 'togroup':
      final groups = app.nodes
          .where((n) => n.kind == NodeKind.sectionGroup)
          .toList();
      final choice = await showOnoteDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(L.of(ctx).navMoveSectionTo),
          children: [
            SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, ''),
                child: Text(L.of(ctx).navNoGroupTopLevel)),
            for (final g in groups)
              SimpleDialogOption(
                  onPressed: () => Navigator.pop(ctx, g.id),
                  child: Text(g.title)),
          ],
        ),
      );
      if (choice != null) {
        app.moveSectionToGroup(node.id, choice.isEmpty ? null : choice);
      }
    case 'indent':
      app.indentPage(node.id, 1);
    case 'outdent':
      app.indentPage(node.id, -1);
    case 'history':
      await _onPage(app, node.id, () async {
        if (context.mounted) await showVersionHistory(context, app);
      });
    case 'delete':
      final messenger = ScaffoldMessenger.of(context);
      final l = L.of(context);
      await app.deleteNode(node.id);
      // The menu route said nothing at all before, so the ONE route with a
      // confirmation was the keyboard's. Same acknowledgement, same Undo.
      if (app.node(node.id) == null) {
        showDeletedSnackBar(messenger, l, app, node);
      }
  }
}

/// The page's change history.
///
/// **One door, three answers.** It used to be `page_versions` alone — up to
/// thirty automatic snapshots of this page, and nothing at all about who made
/// a change or what was deleted. Step 8a of the v0.17 plan adds the two things
/// the owner actually asked for (*"keeping track of who made what edits (that
/// are currently visible and maybe recent deletions, like the last 10 noteable
/// deletions)"*) and they belong behind the same button, so the whole of
/// "what happened to this page" is in one place rather than two.
Future<void> showVersionHistory(BuildContext context, AppState app) =>
    showPageHistory(context, app);

/// The colour swatches inside a section's context menu.
///
/// Lives in a disabled `PopupMenuItem` so the row itself isn't a menu action —
/// each swatch closes the menu on its own. That keeps the picker inline
/// (one glance, one click) instead of behind a submenu, which is what you
/// want from something you reached by right-clicking the colour chip.
class _SectionColorRow extends StatefulWidget {
  const _SectionColorRow({required this.app, required this.section});
  final AppState app;
  final TreeNode section;

  @override
  State<_SectionColorRow> createState() => _SectionColorRowState();
}

class _SectionColorRowState extends State<_SectionColorRow> {
  @override
  Widget build(BuildContext context) {
    final l = L.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    final current = widget.app.node(widget.section.id)?.color;
    return Row(children: [
      Text(l.navColour,
          style: TextStyle(fontSize: 13, color: OnoteColors.graphite500)),
      const SizedBox(width: 10),
      for (final token in AppState.sectionColorTokens)
        Padding(
          padding: const EdgeInsets.only(right: 5),
          child: Tooltip(
            message: token ?? l.navColourDefault,
            child: InkWell(
              mouseCursor: WidgetStateMouseCursor.clickable,
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                widget.app.setNodeColor(widget.section.id, token);
                Navigator.of(context).pop();
              },
              child: Container(
                width: 19,
                height: 19,
                decoration: BoxDecoration(
                  color: _sectionColor(token, dark),
                  shape: BoxShape.circle,
                  border: token == current
                      ? Border.all(color: scheme.onSurface, width: 2)
                      : null,
                ),
              ),
            ),
          ),
        ),
    ]);
  }
}

/// "Exam 12 Nov, 9:00 am · in 3 weeks…" — the section menu's exam row.
///
/// A function rather than an inline interpolation because the optional time
/// makes it a two-branch string, and a two-branch string inside a list literal
/// is where a `?:` chain stops being readable.
String _examMenuLabel(
    BuildContext context, AppState app, String sectionId, DateTime exam) {
  final now = DateTime.now();
  final minute = app.study.examMinuteOfDay(sectionId);
  final when = minute == null
      ? formatExamDate(exam, now)
      : '${formatExamDate(exam, now)}, ${examTimeLabel(context, minute)}';
  return 'Exam $when · ${formatCountdown(daysBetween(now, exam))}…';
}

/// Do something that needs [pageId] open, then go back to where you were.
///
/// `selectPage` also clears the undo stack, so the cost of the detour is not
/// only the view: a student who printed a neighbouring page lost the ability
/// to undo on the one they were writing.
Future<void> _onPage(AppState app, String pageId, Future<void> Function() body)
    async {
  final cameFrom = app.pageId;
  if (cameFrom != pageId) await app.selectPage(pageId);
  try {
    await body();
  } finally {
    if (cameFrom != null && cameFrom != pageId && app.pageId == pageId) {
      await app.selectPage(cameFrom);
    }
  }
}

