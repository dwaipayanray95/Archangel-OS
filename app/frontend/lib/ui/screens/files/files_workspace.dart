import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../models/file_entry.dart';
import '../../../services/files_service.dart';
import '../../ui.dart';
import 'file_helpers.dart';
import 'files_preview.dart';
import 'files_upload.dart';

const double kFilesWideMinWidth = 560.0;
const double kFilesSideBySidePreviewMinWidth = 800.0;

class FilesWorkspace extends StatefulWidget {
  const FilesWorkspace({
    super.key,
    required this.files,
    required this.onOpenTerminal,
    required this.onBackToRoot,
    this.sort = FilesSortChoice.name,
    this.onSortChanged,
    this.pickFiles,
  });

  /// Opens the file picker; defaults to [pickFilesToUpload]. A test seam.
  final Future<List<UploadFileItem>> Function()? pickFiles;

  final FilesService files;
  final void Function(String dir) onOpenTerminal;
  final VoidCallback onBackToRoot;
  final FilesSortChoice sort;
  final ValueChanged<FilesSortChoice>? onSortChanged;

  @override
  State<FilesWorkspace> createState() => _FilesWorkspaceState();
}

class _FilesWorkspaceState extends State<FilesWorkspace> {
  final TextEditingController _filterController = TextEditingController();
  String _filter = '';
  late FilesSortChoice _sort;
  FilesViewMode _viewMode = FilesViewMode.list;
  FilesTypeFilter _typeFilter = FilesTypeFilter.all;
  FileEntryModel? _selectedFile;

  // Navigation history for Back / Forward buttons.
  final List<String> _history = [];
  int _historyIndex = -1;

  // Upload tracking: the card shows while [_uploadProgress] is set.
  UploadProgress? _uploadProgress;
  String? _uploadError;
  UploadCancelToken? _uploadCancel; // set only while a request is running
  String? _uploadFolder;
  List<UploadFileItem> _uploadQueue = const [];
  int _uploadDone = 0; // files of [_uploadQueue] already uploaded or skipped

  @override
  void initState() {
    super.initState();
    _sort = widget.sort;
    final initial = widget.files.currentPath;
    if (initial.isNotEmpty) {
      _history.add(initial);
      _historyIndex = 0;
    }
  }

  @override
  void didUpdateWidget(covariant FilesWorkspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sort != widget.sort) {
      _sort = widget.sort;
    }
  }

  @override
  void dispose() {
    _uploadCancel?.cancel();
    _filterController.dispose();
    super.dispose();
  }

  void _setSort(FilesSortChoice choice) {
    setState(() => _sort = choice);
    widget.onSortChanged?.call(choice);
  }

  void _navigateTo(String path, {bool recordHistory = true}) {
    setState(() {
      _filter = '';
      _filterController.clear();
      _typeFilter = FilesTypeFilter.all;
      _selectedFile = null;
      if (recordHistory) {
        if (_historyIndex >= 0 && _historyIndex < _history.length - 1) {
          _history.removeRange(_historyIndex + 1, _history.length);
        }
        if (_history.isEmpty || _history.last != path) {
          _history.add(path);
          _historyIndex = _history.length - 1;
        }
      }
    });
    widget.files.loadDirectory(path);
  }

  bool get _canGoBack => _historyIndex > 0;
  bool get _canGoForward => _historyIndex >= 0 && _historyIndex < _history.length - 1;

  void _goBack() {
    if (!_canGoBack) return;
    _historyIndex--;
    _navigateTo(_history[_historyIndex], recordHistory: false);
  }

  void _goForward() {
    if (!_canGoForward) return;
    _historyIndex++;
    _navigateTo(_history[_historyIndex], recordHistory: false);
  }

  void _onOpen(FileEntryModel e) {
    if (e.isDir) {
      _navigateTo(e.path);
    } else {
      setState(() => _selectedFile = e);
      widget.files.openFilePreview(e.path);
    }
  }

  Future<void> _copyText(String value, String message) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _handleCopyPrivateLink(FileEntryModel entry) async {
    final messenger = ScaffoldMessenger.of(context);
    final res = await widget.files.privateLink(entry.path);
    if (!mounted) return;
    if (res.ok && res.url != null) {
      await Clipboard.setData(ClipboardData(text: res.url!));
      if (!mounted) return;
      messenger.showSnackBar(const SnackBar(content: Text('Link copied. It opens only on your own devices.')));
    } else {
      messenger.showSnackBar(SnackBar(content: Text(res.error ?? 'Could not create link')));
    }
  }

  Future<void> _showEntryContextMenu(BuildContext context, FileEntryModel entry, Offset globalPosition) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final position = RelativeRect.fromRect(Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1), Offset.zero & overlay.size);
    final choice = await showMenu<String>(
      context: context,
      position: position,
      items: [
        PopupMenuItem(
          value: 'open',
          child: Row(
            children: [
              Icon(entry.isDir ? Icons.folder_open_rounded : Icons.visibility_outlined, size: 18),
              const SizedBox(width: 10),
              Text(entry.isDir ? 'Open folder' : 'Preview file'),
            ],
          ),
        ),
        if (entry.isDir)
          const PopupMenuItem(
            value: 'terminal',
            child: Row(children: [Icon(Icons.terminal_rounded, size: 18), SizedBox(width: 10), Text('Open terminal here')]),
          )
        else
          const PopupMenuItem(
            value: 'download',
            child: Row(children: [Icon(Icons.download_rounded, size: 18), SizedBox(width: 10), Text('Download')]),
          ),
        const PopupMenuItem(
          value: 'copy_path',
          child: Row(children: [Icon(Icons.content_copy_rounded, size: 18), SizedBox(width: 10), Text('Copy path')]),
        ),
        if (!entry.isDir && widget.files.supportsPrivateLink)
          const PopupMenuItem(
            value: 'copy_link',
            child: Row(children: [Icon(Icons.link_rounded, size: 18), SizedBox(width: 10), Text('Copy private link')]),
          ),
      ],
    );

    if (!mounted || choice == null) return;
    switch (choice) {
      case 'open':
        _onOpen(entry);
      case 'terminal':
        widget.onOpenTerminal(entry.path);
      case 'download':
        await _handleDownloadFile(entry);
      case 'copy_path':
        await _copyText(entry.path, 'Path copied');
      case 'copy_link':
        await _handleCopyPrivateLink(entry);
    }
  }

  Future<void> _handleUpload(String currentFolder) async {
    if (!widget.files.supportsUpload) return; // the buttons are hidden then
    if (_uploadCancel != null) return; // one upload at a time

    final List<UploadFileItem> picked;
    try {
      picked = await (widget.pickFiles ?? pickFilesToUpload)();
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Couldn't open the file picker. Try again.")));
      return;
    }
    if (!mounted || picked.isEmpty) return;
    await _runUpload(currentFolder, picked);
  }

  /// Uploads [queue] (from index [from]) into [folder], showing the progress
  /// card. A failure keeps the card with "Try again", which resumes after the
  /// files that are already done. The service reloads the listing.
  Future<void> _runUpload(String folder, List<UploadFileItem> queue, {int from = 0}) async {
    if (_uploadCancel != null || from >= queue.length) return;
    final token = UploadCancelToken();
    final work = queue.sublist(from);
    setState(() {
      _uploadCancel = token;
      _uploadFolder = folder;
      _uploadQueue = queue;
      _uploadDone = from;
      _uploadError = null;
      _uploadProgress = UploadProgress(
        fileIndex: 0,
        totalFiles: work.length,
        currentFileName: work.first.name,
        bytesSent: 0,
        totalBytes: work.first.sizeBytes,
      );
    });

    final res = await widget.files.upload(
      folder,
      work,
      cancel: token,
      onProgress: (p) {
        if (mounted) setState(() => _uploadProgress = p);
      },
      onConflict: (name) async {
        if (!mounted) return UploadConflictChoice.skip;
        return await showUploadConflictDialog(context, name) ?? UploadConflictChoice.skip;
      },
    );

    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _uploadCancel = null;
      _uploadDone = from + res.processedCount;
    });
    if (res.ok) {
      setState(() => _uploadProgress = null);
      final n = res.uploadedCount;
      final s = res.skippedCount;
      final text = n == 0 ? 'Nothing was uploaded' : 'Uploaded $n ${n == 1 ? 'file' : 'files'}${s > 0 ? ' ($s skipped)' : ''}';
      messenger.showSnackBar(SnackBar(content: Text(text)));
    } else if (res.cancelled) {
      setState(() => _uploadProgress = null);
      messenger.showSnackBar(
        SnackBar(content: Text(res.uploadedCount > 0 ? 'Upload cancelled. ${res.uploadedCount} uploaded.' : 'Upload cancelled')),
      );
    } else {
      setState(() => _uploadError = res.error ?? 'Upload failed');
    }
  }

  static String _folderNameOf(String path, String rootPath) {
    final clean = path.replaceFirst(RegExp(r'/+$'), '');
    final i = clean.lastIndexOf('/');
    final name = i >= 0 ? clean.substring(i + 1) : clean;
    if (name.isNotEmpty) return name;
    return rootPath.isEmpty ? '/' : rootPath;
  }

  Future<void> _handleDownloadFile(FileEntryModel entry) async {
    final messenger = ScaffoldMessenger.of(context);
    final res = await widget.files.downloadToDisk(entry.path);
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(res.ok ? 'Saved to ${res.savedPath}' : (res.error ?? 'Download failed'))));
  }

  @override
  Widget build(BuildContext context) {
    final windowChrome = DesktopWindowScope.chromeOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // When a file preview is active, side-by-side layout needs at least 800px.
        // Below that (such as in tiled windows), show the preview in full-width view.
        if (_selectedFile != null && constraints.maxWidth < kFilesSideBySidePreviewMinWidth) {
          final narrow = _buildNarrow(context);
          if (windowChrome == null) return narrow;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DesktopWindowDragBar(chrome: windowChrome),
              Expanded(child: narrow),
            ],
          );
        }
        final wide = constraints.maxWidth >= kFilesWideMinWidth;
        return wide ? _buildWide(context, windowChrome: windowChrome) : _buildNarrow(context, windowChrome: windowChrome);
      },
    );
  }

  // --------------------------------------------------------------------------
  // Wide Layout (>= 560)
  // --------------------------------------------------------------------------
  Widget _buildWide(BuildContext context, {DesktopWindowChrome? windowChrome}) {
    final ax = context.ax;
    final c = ax.colors;
    final files = widget.files;
    final listing = files.listing;
    final currentPath = (listing != null && listing.path.isNotEmpty) ? listing.path : files.currentPath;
    final rootPath = files.rootPath ?? '/';
    final effectivePath = currentPath.isEmpty ? rootPath : currentPath;

    final all = listing?.entries ?? const <FileEntryModel>[];
    final hiddenCount = all.where((e) => e.name.startsWith('.')).length;
    final shown = sortEntries(all.where((e) => files.showHidden || !e.name.startsWith('.')), sort: _sort);
    final typeFiltered = _typeFilter == FilesTypeFilter.all ? shown : shown.where((e) => matchesTypeFilter(e, _typeFilter)).toList();
    final filtered = _filter.isEmpty
        ? typeFiltered
        : typeFiltered.where((e) => e.name.toLowerCase().contains(_filter.toLowerCase())).toList();

    final crumbs = buildCrumbs(effectivePath, rootPath: rootPath, collapseNarrow: false);
    final parentCrumb = crumbs.length >= 2 ? crumbs[crumbs.length - 2] : null;

    final topRow = Row(
      children: [
        if (windowChrome != null) ...[windowChrome.trafficLights, SizedBox(width: ax.space.md)],
        _NavButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onPressed: _canGoBack ? _goBack : null),
        SizedBox(width: ax.space.xs),
        _NavButton(icon: Icons.arrow_forward_rounded, tooltip: 'Forward', onPressed: _canGoForward ? _goForward : null),
        SizedBox(width: ax.space.xs),
        _NavButton(
          icon: Icons.arrow_upward_rounded,
          tooltip: 'Up to parent folder',
          onPressed: parentCrumb != null ? () => _navigateTo(parentCrumb.path) : null,
        ),
        SizedBox(width: ax.space.sm),
        Expanded(
          child: _AddressBar(
            path: effectivePath,
            rootPath: rootPath,
            collapseNarrow: false,
            onTapCrumb: _navigateTo,
            onCopyPath: () => _copyText(effectivePath, 'Folder path copied'),
            onRefresh: () => files.loadDirectory(effectivePath, forceRefresh: true),
          ),
        ),
        SizedBox(width: ax.space.sm),
        AxIconButton(icon: Icons.terminal_rounded, tooltip: 'Open terminal here', onPressed: () => widget.onOpenTerminal(effectivePath)),
        if (files.supportsUpload) ...[
          SizedBox(width: ax.space.xs),
          AxIconButton(icon: Icons.upload_rounded, tooltip: 'Upload', color: c.accent, onPressed: () => _handleUpload(effectivePath)),
        ],
      ],
    );

    final header = windowChrome == null
        ? Padding(padding: EdgeInsets.fromLTRB(ax.space.xl, ax.space.lg, ax.space.xl, 0), child: topRow)
        : GestureDetector(
            onPanStart: windowChrome.onDragStart,
            onPanUpdate: windowChrome.onDragUpdate,
            onPanEnd: (_) => windowChrome.onDragEnd(),
            onPanCancel: windowChrome.onDragEnd,
            onDoubleTap: windowChrome.onDoubleTap,
            behavior: HitTestBehavior.translucent,
            child: MouseRegion(
              cursor: SystemMouseCursors.move,
              child: Container(
                padding: EdgeInsets.fromLTRB(ax.space.md, ax.space.xs, ax.space.sm, ax.space.xs),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: c.glassBorder)),
                ),
                child: topRow,
              ),
            ),
          );

    final hPad = windowChrome != null ? ax.space.md : ax.space.xl;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        SizedBox(height: ax.space.sm),

        // Toolbar + Category chips
        Padding(
          padding: EdgeInsets.symmetric(horizontal: hPad),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildToolbar(context, wide: true, filteredCount: filtered.length, hiddenCount: hiddenCount),
              SizedBox(height: ax.space.sm),
              _TypeFilterBar(selected: _typeFilter, onSelected: (f) => setState(() => _typeFilter = f)),
            ],
          ),
        ),
        SizedBox(height: ax.space.sm),

        // Upload card if uploading
        if (_uploadProgress != null) ...[
          Padding(
            padding: EdgeInsets.symmetric(horizontal: hPad),
            child: UploadProgressCard(
              folderName: _folderNameOf(_uploadFolder ?? effectivePath, rootPath),
              progress: _uploadProgress!,
              errorMessage: _uploadError,
              onCancel: () => _uploadCancel?.cancel(),
              onRetry: () => _runUpload(_uploadFolder ?? effectivePath, _uploadQueue, from: _uploadDone),
              onDismiss: () => setState(() => _uploadProgress = null),
            ),
          ),
          SizedBox(height: ax.space.sm),
        ],

        // Main list/grid + optional preview card
        Expanded(
          child: Padding(
            padding: windowChrome != null ? EdgeInsets.zero : EdgeInsets.fromLTRB(hPad, 0, hPad, ax.space.xl),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: DecoratedBox(
                    decoration: windowChrome != null
                        ? BoxDecoration(
                            color: c.surface,
                            border: Border(top: BorderSide(color: c.glassBorder)),
                          )
                        : BoxDecoration(
                            color: c.surface,
                            borderRadius: BorderRadius.circular(ax.radii.md),
                            border: Border.all(color: c.glassBorder),
                          ),
                    child: Column(
                      children: [
                        Expanded(
                          child: _buildListOrState(
                            context,
                            wide: true,
                            allEntries: all,
                            filteredEntries: filtered,
                            rootPath: rootPath,
                            effectivePath: effectivePath,
                          ),
                        ),
                        if (files.error == null && !(files.loading && files.listing == null))
                          _FilesStatusFooter(entries: filtered, hiddenCount: hiddenCount, selected: _selectedFile),
                      ],
                    ),
                  ),
                ),
                if (_selectedFile != null) ...[
                  SizedBox(width: windowChrome != null ? 0 : ax.space.lg),
                  WidePreviewCard(
                    entry: _selectedFile!,
                    files: files,
                    onClose: () {
                      setState(() => _selectedFile = null);
                      files.closePreview();
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // Narrow Layout (< 560)
  // --------------------------------------------------------------------------
  Widget _buildNarrow(BuildContext context, {DesktopWindowChrome? windowChrome}) {
    final ax = context.ax;
    final c = ax.colors;
    final files = widget.files;
    final listing = files.listing;
    final currentPath = (listing != null && listing.path.isNotEmpty) ? listing.path : files.currentPath;
    final rootPath = files.rootPath ?? '/';
    final effectivePath = currentPath.isEmpty ? rootPath : currentPath;

    // Full-screen preview on narrow if a file is selected
    if (_selectedFile != null) {
      return NarrowPreviewView(
        entry: _selectedFile!,
        files: files,
        onClose: () {
          setState(() => _selectedFile = null);
          files.closePreview();
        },
      );
    }

    final all = listing?.entries ?? const <FileEntryModel>[];
    final shown = sortEntries(all.where((e) => files.showHidden || !e.name.startsWith('.')), sort: _sort);
    final typeFiltered = _typeFilter == FilesTypeFilter.all ? shown : shown.where((e) => matchesTypeFilter(e, _typeFilter)).toList();
    final filtered = _filter.isEmpty
        ? typeFiltered
        : typeFiltered.where((e) => e.name.toLowerCase().contains(_filter.toLowerCase())).toList();

    final topRow = Row(
      children: [
        if (windowChrome != null) ...[windowChrome.trafficLights, SizedBox(width: ax.space.sm)],
        Expanded(
          child: _AddressBar(path: effectivePath, rootPath: rootPath, collapseNarrow: true, onTapCrumb: _navigateTo),
        ),
        SizedBox(width: ax.space.xs),
        AxIconButton(icon: Icons.terminal_rounded, tooltip: 'Open terminal here', onPressed: () => widget.onOpenTerminal(effectivePath)),
        if (files.supportsUpload) ...[
          SizedBox(width: ax.space.xs),
          AxIconButton(icon: Icons.upload_rounded, tooltip: 'Upload', color: c.accent, onPressed: () => _handleUpload(effectivePath)),
        ],
      ],
    );

    return SingleChildScrollView(
      padding: EdgeInsets.all(ax.space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top row: Traffic lights (in window) + Address bar + action icons
          if (windowChrome != null)
            GestureDetector(
              onPanStart: windowChrome.onDragStart,
              onPanUpdate: windowChrome.onDragUpdate,
              onPanEnd: (_) => windowChrome.onDragEnd(),
              onPanCancel: windowChrome.onDragEnd,
              onDoubleTap: windowChrome.onDoubleTap,
              behavior: HitTestBehavior.translucent,
              child: MouseRegion(cursor: SystemMouseCursors.move, child: topRow),
            )
          else
            topRow,
          SizedBox(height: ax.space.md),

          // Toolbar
          _buildToolbar(context, wide: false, filteredCount: filtered.length, hiddenCount: 0),
          SizedBox(height: ax.space.md),

          // Upload card if uploading
          if (_uploadProgress != null) ...[
            UploadProgressCard(
              folderName: _folderNameOf(_uploadFolder ?? effectivePath, rootPath),
              progress: _uploadProgress!,
              errorMessage: _uploadError,
              onCancel: () => _uploadCancel?.cancel(),
              onRetry: () => _runUpload(_uploadFolder ?? effectivePath, _uploadQueue, from: _uploadDone),
              onDismiss: () => setState(() => _uploadProgress = null),
            ),
            SizedBox(height: ax.space.md),
          ],

          // List or state
          AxCard(
            padding: EdgeInsets.zero,
            child: _buildListOrState(
              context,
              wide: false,
              allEntries: all,
              filteredEntries: filtered,
              rootPath: rootPath,
              effectivePath: effectivePath,
            ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Toolbar
  // --------------------------------------------------------------------------
  Widget _buildToolbar(BuildContext context, {required bool wide, required int filteredCount, required int hiddenCount}) {
    final ax = context.ax;
    final c = ax.colors;
    final files = widget.files;

    final controls = Wrap(
      spacing: ax.space.sm,
      runSpacing: ax.space.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        // Filter field
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: wide ? 280 : 200, minWidth: 150),
          child: TextField(
            controller: _filterController,
            decoration: InputDecoration(
              isDense: true,
              labelText: 'Filter this folder',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _filter.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 16),
                      onPressed: () {
                        setState(() {
                          _filter = '';
                          _filterController.clear();
                        });
                      },
                    )
                  : null,
            ),
            onChanged: (v) => setState(() => _filter = v),
          ),
        ),

        // Sort menu button
        PopupMenuButton<FilesSortChoice>(
          tooltip: 'Sort order',
          initialValue: _sort,
          onSelected: _setSort,
          itemBuilder: (context) => [
            for (final choice in FilesSortChoice.values) PopupMenuItem(value: choice, child: Text(choice.menuLabel)),
          ],
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: ax.space.md, vertical: ax.space.sm),
              decoration: BoxDecoration(
                color: c.surfaceAlt,
                borderRadius: BorderRadius.circular(ax.radii.pill),
                border: Border.all(color: c.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Sort: ${_sort.buttonLabel}', style: ax.typo.label.copyWith(color: c.text)),
                  SizedBox(width: ax.space.xs),
                  Icon(Icons.arrow_drop_down_rounded, size: 18, color: c.textMuted),
                ],
              ),
            ),
          ),
        ),

        // View mode switcher (List / Grid)
        if (wide) _ViewModeToggle(mode: _viewMode, onChanged: (m) => setState(() => _viewMode = m)),

        // Show hidden files icon button
        Semantics(
          button: true,
          label: 'Show hidden files',
          toggled: files.showHidden,
          child: AxIconButton(
            icon: files.showHidden ? Icons.visibility_rounded : Icons.visibility_off_outlined,
            tooltip: 'Show hidden files',
            selected: files.showHidden,
            onPressed: files.toggleShowHidden,
          ),
        ),
      ],
    );

    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: controls),
          SizedBox(width: ax.space.md),
          Text(
            '$filteredCount ${filteredCount == 1 ? 'item' : 'items'} · $hiddenCount hidden',
            style: ax.typo.caption.copyWith(color: c.textMuted),
          ),
        ],
      );
    }

    return controls;
  }

  // --------------------------------------------------------------------------
  // List / Grid or State View
  // --------------------------------------------------------------------------
  Widget _buildListOrState(
    BuildContext context, {
    required bool wide,
    required List<FileEntryModel> allEntries,
    required List<FileEntryModel> filteredEntries,
    required String rootPath,
    required String effectivePath,
  }) {
    final files = widget.files;

    // 1. Loading state
    if (files.loading && files.listing == null) {
      return const _FilesLoadingState();
    }

    // 2. Error states
    if (files.error != null) {
      if (isOutsideRootError(files.error)) {
        // 403 not allowed
        return _NotAllowedState(
          rootPath: rootPath,
          onBackToRoot: widget.onBackToRoot,
          onOpenTerminal: () => widget.onOpenTerminal(rootPath),
        );
      }
      return ErrorState(
        title: 'Couldn\'t open this folder',
        message: files.error!.contains('Exception') || files.error!.contains('Socket')
            ? 'Your server didn\'t answer. Check that it\'s online, then try again.'
            : files.error!,
        onRetry: files.retry,
      );
    }

    // 3. Empty states
    if (filteredEntries.isEmpty) {
      if (_filter.isNotEmpty) {
        return EmptyState(
          icon: Icons.search_off_rounded,
          title: 'Nothing matches "$_filter"',
          message: 'Try a shorter word. The filter only looks in this folder.',
          actionLabel: 'Clear filter',
          onAction: () {
            setState(() {
              _filter = '';
              _filterController.clear();
            });
          },
        );
      }
      if (_typeFilter != FilesTypeFilter.all) {
        return EmptyState(
          icon: Icons.filter_alt_off_outlined,
          title: 'No ${_typeFilter.label.toLowerCase()} here',
          message: 'Switch back to All to see everything in this folder.',
          actionLabel: 'Show all',
          onAction: () => setState(() => _typeFilter = FilesTypeFilter.all),
        );
      }
      if (!files.showHidden && allEntries.any((e) => e.name.startsWith('.'))) {
        return EmptyState(
          icon: Icons.visibility_off_outlined,
          title: 'Only hidden files here',
          actionLabel: 'Show hidden files',
          onAction: files.toggleShowHidden,
        );
      }
      return const EmptyState(icon: Icons.folder_open_outlined, title: 'This folder is empty', message: 'Nothing has been saved here yet.');
    }

    // 4. File list or grid
    final c = context.ax.colors;
    if (wide && _viewMode == FilesViewMode.grid) {
      return GridView.builder(
        padding: EdgeInsets.all(context.ax.space.md),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 196,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.08,
        ),
        itemCount: filteredEntries.length,
        itemBuilder: (context, i) {
          final e = filteredEntries[i];
          final selected = _selectedFile?.path == e.path;
          return _GridFileCard(
            entry: e,
            selected: selected,
            onTap: () => _onOpen(e),
            onSecondaryTap: (pos) => _showEntryContextMenu(context, e, pos),
            onDownload: e.isDir ? null : () => _handleDownloadFile(e),
            onCopyPath: () => _copyText(e.path, 'Path copied'),
          );
        },
      );
    }

    if (wide) {
      return Column(
        children: [
          _WideTableHeader(currentSort: _sort, onSortChanged: _setSort),
          Divider(height: 1, color: c.border),
          Expanded(
            child: ListView.separated(
              itemCount: filteredEntries.length,
              separatorBuilder: (_, _) => Divider(height: 1, color: c.border.withValues(alpha: 0.6)),
              itemBuilder: (context, i) {
                final e = filteredEntries[i];
                final selected = _selectedFile?.path == e.path;
                return _WideTableRow(
                  entry: e,
                  selected: selected,
                  onTap: () => _onOpen(e),
                  onSecondaryTap: (pos) => _showEntryContextMenu(context, e, pos),
                  onDownload: e.isDir ? null : () => _handleDownloadFile(e),
                  onCopyPath: () => _copyText(e.path, 'Path copied'),
                  onCopyLink: (!e.isDir && files.supportsPrivateLink) ? () => _handleCopyPrivateLink(e) : null,
                );
              },
            ),
          ),
        ],
      );
    } else {
      return ListView.separated(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: filteredEntries.length,
        separatorBuilder: (_, _) => Divider(height: 1, color: c.border),
        itemBuilder: (context, i) {
          final e = filteredEntries[i];
          final selected = _selectedFile?.path == e.path;
          return _NarrowTableRow(
            entry: e,
            selected: selected,
            onTap: () => _onOpen(e),
            onDownload: e.isDir ? null : () => _handleDownloadFile(e),
          );
        },
      );
    }
  }
}

// ----------------------------------------------------------------------------
// Navigation & Address Bar
// ----------------------------------------------------------------------------
class _NavButton extends StatelessWidget {
  const _NavButton({required this.icon, required this.tooltip, this.onPressed});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final enabled = onPressed != null;

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(ax.radii.md),
        mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: c.surfaceAlt,
            borderRadius: BorderRadius.circular(ax.radii.md),
            border: Border.all(color: c.border),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 18, color: enabled ? c.text : c.textSubtle.withValues(alpha: 0.45)),
        ),
      ),
    );
  }
}

class _AddressBar extends StatelessWidget {
  const _AddressBar({
    required this.path,
    required this.rootPath,
    required this.collapseNarrow,
    required this.onTapCrumb,
    this.onCopyPath,
    this.onRefresh,
  });

  final String path;
  final String rootPath;
  final bool collapseNarrow;
  final void Function(String path) onTapCrumb;
  final VoidCallback? onCopyPath;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final crumbs = buildCrumbs(path, rootPath: rootPath, collapseNarrow: collapseNarrow);

    return Container(
      height: 36,
      padding: EdgeInsets.symmetric(horizontal: ax.space.sm),
      decoration: BoxDecoration(
        color: c.surfaceAlt,
        borderRadius: BorderRadius.circular(ax.radii.md),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          Icon(Icons.folder_special_rounded, size: 16, color: c.accent),
          SizedBox(width: ax.space.xs),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < crumbs.length; i++) ...[
                    if (i > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Icon(Icons.chevron_right_rounded, size: 15, color: c.textSubtle),
                      ),
                    _CrumbChip(crumb: crumbs[i], onTap: () => onTapCrumb(crumbs[i].path)),
                  ],
                ],
              ),
            ),
          ),
          if (onCopyPath != null)
            Tooltip(
              message: 'Copy folder path',
              child: InkWell(
                onTap: onCopyPath,
                borderRadius: BorderRadius.circular(ax.radii.sm),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.content_copy_rounded, size: 14, color: c.textMuted),
                ),
              ),
            ),
          if (onRefresh != null)
            Tooltip(
              message: 'Refresh folder',
              child: InkWell(
                onTap: onRefresh,
                borderRadius: BorderRadius.circular(ax.radii.sm),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(Icons.refresh_rounded, size: 15, color: c.textMuted),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CrumbChip extends StatelessWidget {
  const _CrumbChip({required this.crumb, required this.onTap});

  final Crumb crumb;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final isLast = crumb.isCurrent;

    return Semantics(
      button: true,
      selected: isLast,
      label: isLast ? 'Current folder: ${crumb.label}' : 'Go to ${crumb.label}',
      child: InkWell(
        mouseCursor: isLast ? SystemMouseCursors.basic : SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(ax.radii.sm),
        onTap: isLast ? null : onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: ax.space.xs, vertical: 4),
          child: Text(
            crumb.label,
            style: ax.typo.mono.copyWith(fontWeight: isLast ? FontWeight.w700 : FontWeight.w500, color: isLast ? c.text : c.accent),
          ),
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// View Mode Toggle & Category Filter Chips
// ----------------------------------------------------------------------------
class _ViewModeToggle extends StatelessWidget {
  const _ViewModeToggle({required this.mode, required this.onChanged});

  final FilesViewMode mode;
  final ValueChanged<FilesViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;

    Widget btn(Key key, IconData icon, String tooltip, FilesViewMode target) {
      final active = mode == target;
      return Tooltip(
        message: tooltip,
        child: InkWell(
          key: key,
          onTap: () => onChanged(target),
          borderRadius: BorderRadius.circular(ax.radii.pill),
          mouseCursor: SystemMouseCursors.click,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: active ? c.accentWash : Colors.transparent,
              borderRadius: BorderRadius.circular(ax.radii.pill),
            ),
            child: Icon(icon, size: 17, color: active ? c.accent : c.textMuted),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: c.surfaceAlt,
        borderRadius: BorderRadius.circular(ax.radii.pill),
        border: Border.all(color: c.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          btn(const ValueKey('files-view-list'), Icons.view_list_rounded, 'List view', FilesViewMode.list),
          btn(const ValueKey('files-view-grid'), Icons.grid_view_rounded, 'Grid view', FilesViewMode.grid),
        ],
      ),
    );
  }
}

class _TypeFilterBar extends StatelessWidget {
  const _TypeFilterBar({required this.selected, required this.onSelected});

  final FilesTypeFilter selected;
  final ValueChanged<FilesTypeFilter> onSelected;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final filter in FilesTypeFilter.values) ...[
            InkWell(
              onTap: () => onSelected(filter),
              borderRadius: BorderRadius.circular(ax.radii.pill),
              mouseCursor: SystemMouseCursors.click,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                padding: EdgeInsets.symmetric(horizontal: ax.space.md, vertical: 5),
                decoration: BoxDecoration(
                  color: selected == filter ? c.accentWash : c.surfaceAlt,
                  borderRadius: BorderRadius.circular(ax.radii.pill),
                  border: Border.all(color: selected == filter ? c.accent.withValues(alpha: 0.5) : c.border),
                ),
                child: Text(
                  filter.label,
                  style: ax.typo.caption.copyWith(
                    color: selected == filter ? c.accent : c.textMuted,
                    fontWeight: selected == filter ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
            SizedBox(width: ax.space.xs),
          ],
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// Wide Table Header, Row & Grid Card
// ----------------------------------------------------------------------------
class _WideTableHeader extends StatelessWidget {
  const _WideTableHeader({required this.currentSort, required this.onSortChanged});

  final FilesSortChoice currentSort;
  final void Function(FilesSortChoice) onSortChanged;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;

    return Container(
      height: 40,
      padding: EdgeInsets.symmetric(horizontal: ax.space.lg),
      color: c.surfaceAlt,
      child: Row(
        children: [
          const SizedBox(width: 44), // tile spacer
          Expanded(
            child: _HeaderColumn(
              title: 'Name',
              active: currentSort == FilesSortChoice.name,
              onTap: () => onSortChanged(FilesSortChoice.name),
            ),
          ),
          SizedBox(
            width: 90,
            child: _HeaderColumn(
              title: 'Size',
              alignment: Alignment.centerRight,
              active: currentSort == FilesSortChoice.largest,
              onTap: () => onSortChanged(FilesSortChoice.largest),
            ),
          ),
          SizedBox(
            width: 126,
            child: _HeaderColumn(
              title: 'Modified',
              alignment: Alignment.centerRight,
              active: currentSort == FilesSortChoice.newest,
              onTap: () => onSortChanged(FilesSortChoice.newest),
            ),
          ),
          const SizedBox(width: 64), // Actions column spacer
        ],
      ),
    );
  }
}

class _HeaderColumn extends StatelessWidget {
  const _HeaderColumn({required this.title, this.alignment = Alignment.centerLeft, this.active = false, this.onTap});

  final String title;
  final Alignment alignment;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;

    return Align(
      alignment: alignment,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                title,
                overflow: TextOverflow.ellipsis,
                style: ax.typo.label.copyWith(fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: active ? c.text : c.textMuted),
              ),
            ),
            if (active) ...[const SizedBox(width: 4), Icon(Icons.arrow_downward_rounded, size: 14, color: c.accent)],
          ],
        ),
      ),
    );
  }
}

class _WideTableRow extends StatefulWidget {
  const _WideTableRow({
    required this.entry,
    required this.selected,
    required this.onTap,
    this.onSecondaryTap,
    this.onDownload,
    this.onCopyPath,
    this.onCopyLink,
  });

  final FileEntryModel entry;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onSecondaryTap;
  final VoidCallback? onDownload;
  final VoidCallback? onCopyPath;
  final VoidCallback? onCopyLink;

  @override
  State<_WideTableRow> createState() => _WideTableRowState();
}

class _WideTableRowState extends State<_WideTableRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final entry = widget.entry;
    final icon = fileIconFor(entry);
    final (fgColor, bgColor) = fileTypeColors(entry, c);
    final isHidden = entry.name.startsWith('.');
    final formattedDate = formatFileDate(entry.mtime);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onSecondaryTapUp: widget.onSecondaryTap != null ? (d) => widget.onSecondaryTap!(d.globalPosition) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 46,
          padding: EdgeInsets.symmetric(horizontal: ax.space.lg),
          decoration: BoxDecoration(
            color: widget.selected ? c.accentWash : (_hovered ? c.surfaceHigh.withValues(alpha: 0.45) : Colors.transparent),
            border: widget.selected ? Border(left: BorderSide(color: c.accent, width: 3)) : null,
          ),
          child: Row(
            children: [
              // Semantic icon badge
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(ax.radii.sm)),
                child: Icon(icon, size: 16, color: fgColor),
              ),
              SizedBox(width: ax.space.md),

              // Name + extension pill on hover
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        entry.name,
                        overflow: TextOverflow.ellipsis,
                        style: ax.typo.body.copyWith(fontWeight: FontWeight.w500, color: isHidden ? c.textMuted : c.text),
                      ),
                    ),
                    if (_hovered || widget.selected) ...[
                      SizedBox(width: ax.space.sm),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(ax.radii.sm)),
                        child: Text(
                          fileExtensionLabel(entry),
                          style: ax.typo.caption.copyWith(fontSize: 10, fontWeight: FontWeight.w700, color: fgColor),
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              // Size (folders show "—")
              SizedBox(
                width: 90,
                child: Text(
                  entry.isDir ? '—' : entry.size,
                  textAlign: TextAlign.end,
                  style: ax.typo.mono.copyWith(color: c.textMuted),
                ),
              ),

              // Modified
              SizedBox(
                width: 126,
                child: Text(
                  formattedDate.isEmpty ? '—' : formattedDate,
                  textAlign: TextAlign.end,
                  style: ax.typo.mono.copyWith(color: c.textMuted),
                ),
              ),

              // Quick actions
              SizedBox(
                width: 64,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (_hovered && widget.onCopyPath != null)
                      _RowActionIcon(icon: Icons.content_copy_rounded, tooltip: 'Copy path', onTap: widget.onCopyPath!),
                    if (_hovered && widget.onCopyLink != null)
                      _RowActionIcon(icon: Icons.link_rounded, tooltip: 'Copy private link', onTap: widget.onCopyLink!),
                    if (!entry.isDir && widget.onDownload != null)
                      _RowActionIcon(icon: Icons.download_rounded, tooltip: 'Download ${entry.name}', onTap: widget.onDownload!),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RowActionIcon extends StatelessWidget {
  const _RowActionIcon({required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        mouseCursor: SystemMouseCursors.click,
        borderRadius: BorderRadius.circular(ax.radii.sm),
        onTap: onTap,
        child: SizedBox(width: 24, height: 24, child: Icon(icon, size: 16, color: c.textMuted)),
      ),
    );
  }
}

class _GridFileCard extends StatefulWidget {
  const _GridFileCard({
    required this.entry,
    required this.selected,
    required this.onTap,
    this.onSecondaryTap,
    this.onDownload,
    this.onCopyPath,
  });

  final FileEntryModel entry;
  final bool selected;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onSecondaryTap;
  final VoidCallback? onDownload;
  final VoidCallback? onCopyPath;

  @override
  State<_GridFileCard> createState() => _GridFileCardState();
}

class _GridFileCardState extends State<_GridFileCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final entry = widget.entry;
    final icon = fileIconFor(entry);
    final (fgColor, bgColor) = fileTypeColors(entry, c);
    final isHidden = entry.name.startsWith('.');

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        onSecondaryTapUp: widget.onSecondaryTap != null ? (d) => widget.onSecondaryTap!(d.globalPosition) : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: EdgeInsets.all(ax.space.md),
          decoration: BoxDecoration(
            color: widget.selected ? c.accentWash : (_hovered ? c.surfaceHigh.withValues(alpha: 0.6) : c.surfaceAlt),
            borderRadius: BorderRadius.circular(ax.radii.md),
            border: Border.all(color: widget.selected ? c.accent : (_hovered ? c.outline : c.border), width: widget.selected ? 1.5 : 1),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(ax.radii.md)),
                    child: Icon(icon, size: 22, color: fgColor),
                  ),
                  const Spacer(),
                  if (_hovered && widget.onDownload != null)
                    _RowActionIcon(icon: Icons.download_rounded, tooltip: 'Download ${entry.name}', onTap: widget.onDownload!)
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(ax.radii.sm)),
                      child: Text(
                        fileExtensionLabel(entry),
                        style: ax.typo.caption.copyWith(fontSize: 10, fontWeight: FontWeight.w700, color: fgColor),
                      ),
                    ),
                ],
              ),
              const Spacer(),
              Text(
                entry.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: ax.typo.body.copyWith(fontWeight: FontWeight.w600, color: isHidden ? c.textMuted : c.text),
              ),
              SizedBox(height: ax.space.xs),
              Text(
                entrySubtitle(entry),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ax.typo.caption.copyWith(color: c.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilesStatusFooter extends StatelessWidget {
  const _FilesStatusFooter({required this.entries, required this.hiddenCount, this.selected});

  final List<FileEntryModel> entries;
  final int hiddenCount;
  final FileEntryModel? selected;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final folderCount = entries.where((e) => e.isDir).length;
    final fileCount = entries.length - folderCount;
    final totalBytes = entries.where((e) => !e.isDir).fold<int>(0, (sum, e) => sum + e.sizeBytes);

    return Container(
      height: 32,
      padding: EdgeInsets.symmetric(horizontal: ax.space.lg),
      decoration: BoxDecoration(
        color: c.surfaceAlt,
        border: Border(top: BorderSide(color: c.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$folderCount ${folderCount == 1 ? 'folder' : 'folders'}, $fileCount ${fileCount == 1 ? 'file' : 'files'}${hiddenCount > 0 ? ' · $hiddenCount hidden' : ''}',
              overflow: TextOverflow.ellipsis,
              style: ax.typo.caption.copyWith(color: c.textMuted),
            ),
          ),
          SizedBox(width: ax.space.sm),
          if (selected != null) ...[
            Flexible(
              child: Text(
                'Selected: ${selected!.name}',
                overflow: TextOverflow.ellipsis,
                style: ax.typo.caption.copyWith(color: c.accent, fontWeight: FontWeight.w600),
              ),
            ),
            SizedBox(width: ax.space.md),
          ],
          Text('Total: ${formatBytes(totalBytes)}', style: ax.typo.mono.copyWith(fontSize: 11, color: c.textMuted)),
        ],
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// Narrow Table Row (54-60 tall)
// ----------------------------------------------------------------------------
class _NarrowTableRow extends StatelessWidget {
  const _NarrowTableRow({required this.entry, required this.selected, required this.onTap, this.onDownload});

  final FileEntryModel entry;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final icon = fileIconFor(entry);
    final (fgColor, bgColor) = fileTypeColors(entry, c);
    final isHidden = entry.name.startsWith('.');
    final subtitle = entrySubtitle(entry);

    return InkWell(
      mouseCursor: SystemMouseCursors.click,
      onTap: onTap,
      child: Container(
        height: 54,
        padding: EdgeInsets.symmetric(horizontal: ax.space.md),
        color: selected ? c.accentWash : null,
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: bgColor, borderRadius: BorderRadius.circular(ax.radii.sm)),
              child: Icon(icon, size: 18, color: fgColor),
            ),
            SizedBox(width: ax.space.md),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ax.typo.body.copyWith(fontWeight: FontWeight.w600, color: isHidden ? c.textMuted : c.text),
                  ),
                  SizedBox(height: ax.space.xs),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ax.typo.caption.copyWith(color: c.textMuted),
                  ),
                ],
              ),
            ),
            if (entry.isDir)
              Icon(Icons.chevron_right_rounded, size: 20, color: c.textSubtle)
            else if (onDownload != null)
              Tooltip(
                message: 'Download ${entry.name}',
                child: InkWell(
                  mouseCursor: SystemMouseCursors.click,
                  borderRadius: BorderRadius.circular(ax.radii.sm),
                  onTap: onDownload,
                  child: Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    child: Icon(Icons.download_rounded, size: 18, color: c.textMuted),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// 403 Off limits state view
// ----------------------------------------------------------------------------
class _NotAllowedState extends StatelessWidget {
  const _NotAllowedState({required this.rootPath, required this.onBackToRoot, required this.onOpenTerminal});

  final String rootPath;
  final VoidCallback onBackToRoot;
  final VoidCallback onOpenTerminal;

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;

    return Center(
      child: Padding(
        padding: EdgeInsets.all(ax.space.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(color: c.warningWash, shape: BoxShape.circle),
              child: Icon(Icons.lock_outline_rounded, size: 28, color: c.warning),
            ),
            SizedBox(height: ax.space.md),
            Text(
              'This folder is off limits',
              style: ax.typo.title.copyWith(color: c.text),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: ax.space.sm),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Text(
                'Files only shows what\'s inside $rootPath, to keep system files safe. Use the terminal to look elsewhere.',
                style: ax.typo.body.copyWith(color: c.textMuted),
                textAlign: TextAlign.center,
              ),
            ),
            SizedBox(height: ax.space.lg),
            Wrap(
              spacing: ax.space.sm,
              runSpacing: ax.space.sm,
              alignment: WrapAlignment.center,
              children: [
                AxButton(label: 'Back to $rootPath', onPressed: onBackToRoot),
                AxButton.secondary(label: 'Open terminal', onPressed: onOpenTerminal),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------------------
// Loading state with skeleton rows + chip
// ----------------------------------------------------------------------------
class _FilesLoadingState extends StatelessWidget {
  const _FilesLoadingState();

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;

    return Padding(
      padding: EdgeInsets.all(ax.space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: EdgeInsets.symmetric(horizontal: ax.space.md, vertical: ax.space.xs),
            decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: BorderRadius.circular(ax.radii.pill)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: c.accent)),
                SizedBox(width: ax.space.sm),
                Text('Opening folder…', style: ax.typo.caption.copyWith(color: c.text)),
              ],
            ),
          ),
          SizedBox(height: ax.space.lg),
          for (var i = 0; i < 4; i++) ...[
            Padding(
              padding: EdgeInsets.symmetric(vertical: ax.space.sm),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: BorderRadius.circular(ax.radii.sm)),
                  ),
                  SizedBox(width: ax.space.md),
                  Container(
                    width: 120 + (i * 30.0),
                    height: 16,
                    decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: BorderRadius.circular(ax.radii.sm)),
                  ),
                  const Spacer(),
                  Container(
                    width: 50,
                    height: 14,
                    decoration: BoxDecoration(color: c.surfaceAlt, borderRadius: BorderRadius.circular(ax.radii.sm)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
