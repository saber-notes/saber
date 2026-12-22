import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/canvas/canvas_gesture_detector.dart';
import 'package:saber/components/canvas/canvas_preview.dart';
import 'package:saber/components/theming/adaptive_icon.dart';
import 'package:saber/components/theming/saber_theme.dart';
import 'package:saber/components/toolbar/go_to_page_dialog.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/i18n/strings.g.dart';

class EditorPageManager extends StatefulWidget {
  const new({
    super.key,
    required this.coreInfo,
    required this.currentPageIndex,
    required this.redrawAndSave,
    required this.insertPageAfter,
    required this.duplicatePage,
    required this.clearPage,
    required this.deletePage,
    required this.transformationController,
  });

  final EditorCoreInfo coreInfo;
  final int? currentPageIndex;
  final VoidCallback redrawAndSave;

  final void Function(int) insertPageAfter;
  final void Function(int) duplicatePage;
  final void Function(int) clearPage;
  final void Function(int) deletePage;

  final TransformationController transformationController;

  @override
  State<EditorPageManager> createState() => _EditorPageManagerState();
}

class _EditorPageManagerState extends State<EditorPageManager> {
  void scrollToPage(int pageIndex) => CanvasGestureDetector.scrollToPage(
    pageIndex: pageIndex,
    pages: widget.coreInfo.pages,
    screenWidth: MediaQuery.sizeOf(context).width,
    transformationController: widget.transformationController,
  );

  static const double _previewHeight = 250;
  static const double _buttonsRowHeight = 48;
  static const double _pageItemHeight = _previewHeight + _buttonsRowHeight + 16;

  late final ScrollController _scrollController;

  late int _selectedPageIndex;

  void _selectPage(int pageIndex) {
    final pageCount = widget.coreInfo.pages.length;
    if (pageCount == 0) return;
    _selectedPageIndex = pageIndex.clamp(0, pageCount - 1).toInt();
    scrollToPage(_selectedPageIndex);
  }

  @override
  void initState() {
    super.initState();
    final pageCount = widget.coreInfo.pages.length;
    _selectedPageIndex = pageCount == 0
        ? 0
        : (widget.currentPageIndex ?? 0).clamp(0, pageCount - 1).toInt();
    _scrollController = ScrollController(
      initialScrollOffset: _selectedPageIndex * _pageItemHeight,
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _goToPage() async {
    if (widget.coreInfo.pages.isEmpty) return;

    final page = await showDialog<int>(
      context: context,
      builder: (context) => GoToPageDialog(
        currentPage: _selectedPageIndex,
        totalPages: widget.coreInfo.pages.length,
      ),
    );

    if (page == null || !mounted) return;

    _selectPage(page);
    Navigator.of(context).pop(); // close the pages dialog
  }

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;
    final cupertino = platform.isCupertino;
    return SizedBox(
      width: cupertino ? null : 300,
      height: cupertino ? 600 : null,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Text(
                  '${_selectedPageIndex + 1} / ${widget.coreInfo.pages.length}',
                ),
                const Spacer(),
                IconButton(
                  icon: const AdaptiveIcon(
                    icon: Icons.find_in_page,
                    cupertinoIcon: CupertinoIcons.search,
                  ),
                  tooltip: t.editor.goToPage,
                  onPressed: _goToPage,
                ),
              ],
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              buildDefaultDragHandles: false,
              scrollController: _scrollController,
              itemExtent: _pageItemHeight,
              itemCount: widget.coreInfo.pages.length,
              itemBuilder: (context, pageIndex) {
                final isEmptyLastPage =
                    pageIndex == widget.coreInfo.pages.length - 1 &&
                    widget.coreInfo.pages[pageIndex].isEmpty;
                final isReadOnly = widget.coreInfo.readOnly;
                return InkWell(
                  key: ValueKey(pageIndex),
                  onTap: () => setState(() => _selectPage(pageIndex)),
                  child: Padding(
                    padding: const .all(8),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: .spaceAround,
                          children: [
                            Text(
                              '${pageIndex + 1} / ${widget.coreInfo.pages.length}',
                            ),
                            SizedBox(
                              width: cupertino ? 100 : 150,
                              height: _previewHeight,
                              child: FittedBox(
                                child: MediaQuery(
                                  data: MediaQuery.of(context)
                                      .copyWith(devicePixelRatio: 0.2),
                                  child: CanvasPreview(
                                    pageIndex: pageIndex,
                                    height: null,
                                    coreInfo: widget.coreInfo,
                                  ),
                                ),
                              ),
                            ),
                            IgnorePointer(
                              ignoring: isReadOnly,
                              child: MouseRegion(
                                cursor: SystemMouseCursors.resizeUpDown,
                                child: ReorderableDragStartListener(
                                  index: pageIndex,
                                  child: const Padding(
                                    padding: .all(8),
                                    child: Icon(Icons.drag_handle),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisAlignment: .center,
                          children: [
                            IconButton(
                              tooltip: t.editor.menu.insertPage,
                              icon: const AdaptiveIcon(
                                icon: Icons.insert_page_break,
                                cupertinoIcon: CupertinoIcons.add,
                              ),
                              onPressed: isReadOnly
                                  ? null
                                  : () => setState(() {
                                      widget.insertPageAfter(pageIndex);
                                      _selectPage(pageIndex + 1);
                                    }),
                            ),
                            IconButton(
                              tooltip: t.editor.menu.duplicatePage,
                              icon: const AdaptiveIcon(
                                icon: Icons.content_copy,
                                cupertinoIcon: CupertinoIcons.doc_on_clipboard,
                              ),
                              onPressed: isReadOnly
                                  ? null
                                  : () => setState(() {
                                      widget.duplicatePage(pageIndex);
                                      _selectPage(pageIndex + 1);
                                    }),
                            ),
                            IconButton(
                              tooltip: t.editor.menu.clearPage(
                                page: pageIndex + 1,
                                totalPages: widget.coreInfo.pages.length,
                              ),
                              icon: const Icon(Icons.cleaning_services),
                              onPressed: isReadOnly || isEmptyLastPage
                                  ? null
                                  : () => setState(() {
                                      widget.clearPage(pageIndex);
                                      _selectPage(pageIndex);
                                    }),
                            ),
                            IconButton(
                              tooltip: t.editor.menu.deletePage,
                              icon: const AdaptiveIcon(
                                icon: Icons.delete,
                                cupertinoIcon: CupertinoIcons.delete,
                              ),
                              onPressed: isReadOnly || isEmptyLastPage
                                  ? null
                                  : () => setState(() {
                                      widget.deletePage(pageIndex);
                                      _selectPage(pageIndex);
                                    }),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
              onReorderItem: (oldIndex, newIndex) {
                if (oldIndex == newIndex) return;
                widget.coreInfo.pages.insert(
                  newIndex,
                  widget.coreInfo.pages.removeAt(oldIndex),
                );

                for (int i = 0; i < widget.coreInfo.pages.length; i++) {
                  final page = widget.coreInfo.pages[i];
                  page.updatePageIndex(i);
                }

                widget.redrawAndSave();
              },
            ),
          ),
        ],
      ),
    );
  }
}
