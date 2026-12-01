import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/file_entry.dart';
import '../../services/files_service.dart';
import '../../services/prefs_sync_service.dart';
import '../../services/wallpaper_service.dart';
import '../components/ax_button.dart';
import '../theme.dart';

/// Lets the person browse their server and pick a picture for the desktop.
/// Resolves with the picture's path on the server, or null if they cancel.
///
/// The picture is fetched and checked before the dialog closes, so a pick
/// that cannot work (gone, not a picture, too big, no connection) is told
/// about here, in plain words, and never reaches the saved wallpaper.
Future<String?> showWallpaperPicker(BuildContext context) {
  return showDialog<String>(context: context, builder: (_) => const WallpaperPickerDialog());
}

class WallpaperPickerDialog extends StatefulWidget {
  const WallpaperPickerDialog({super.key});

  @override
  State<WallpaperPickerDialog> createState() => _WallpaperPickerDialogState();
}

class _WallpaperPickerDialogState extends State<WallpaperPickerDialog> {
  late final WallpaperService _service;
  String? _serverKey;
  DirectoryListingModel? _listing;
  FileAccess? _failure;
  String _asked = '';
  bool _loading = true;
  String? _checking;
  String? _problem;

  @override
  void initState() {
    super.initState();
    _service = context.read<WallpaperService>();
    try {
      _serverKey = context.read<PrefsSyncService>().serverKey;
    } catch (_) {
      _serverKey = null;
    }
    _go('');
  }

  Future<void> _go(String dir) async {
    setState(() {
      _loading = true;
      _asked = dir;
      _problem = null;
    });
    final peek = await _service.list(dir);
    if (!mounted || dir != _asked) return;
    setState(() {
      _loading = false;
      if (peek.access == FileAccess.ok) {
        _listing = peek.listing;
        _failure = null;
      } else {
        _failure = peek.access;
      }
    });
  }

  Future<void> _pick(FileEntryModel f) async {
    setState(() {
      _checking = f.path;
      _problem = null;
    });
    final status = await _service.prepare(f.path, serverKey: _serverKey, sizeBytes: f.sizeBytes, mtime: f.mtime);
    if (!mounted) return;
    if (status == WallpaperStatus.ready) {
      Navigator.of(context).pop(f.path);
      return;
    }
    setState(() {
      _checking = null;
      _problem = wallpaperStatusMessage(status, f.name, maxBytes: _service.maxBytes);
    });
  }

  String get _failureText => switch (_failure) {
    FileAccess.denied => "Your server wouldn't let Archangel open this folder.",
    FileAccess.notFound => "That folder isn't on your server any more.",
    _ => "Can't reach your server right now. Check your connection and try again.",
  };

  @override
  Widget build(BuildContext context) {
    final ax = context.ax;
    final c = ax.colors;
    final listing = _listing;
    final entries = <FileEntryModel>[
      if (listing != null)
        for (final e in listing.entries)
          if (e.isDir || looksLikeWallpaperName(e.name)) e,
    ]..sort((a, b) => a.isDir == b.isDir ? a.name.toLowerCase().compareTo(b.name.toLowerCase()) : (a.isDir ? -1 : 1));
    final canGoUp = listing != null && listing.path != '/' && listing.parent != listing.path;
    return Dialog(
      backgroundColor: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ax.radii.xl),
        side: BorderSide(color: c.glassBorder),
      ),
      insetPadding: EdgeInsets.all(ax.space.lg),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 600),
        child: Padding(
          padding: EdgeInsets.all(ax.space.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Choose a picture', style: ax.typo.headline.copyWith(color: c.text)),
              SizedBox(height: ax.space.xs),
              Text('From your server. PNG, JPG, WebP, GIF or BMP.', style: ax.typo.body.copyWith(color: c.textMuted)),
              SizedBox(height: ax.space.md),
              if (listing != null)
                Row(
                  children: [
                    IconButton(
                      key: const ValueKey('wallpaper-picker-up'),
                      tooltip: 'Up one folder',
                      icon: const Icon(Icons.arrow_upward),
                      onPressed: canGoUp && _checking == null ? () => _go(listing.parent) : null,
                    ),
                    Expanded(
                      child: Text(
                        listing.path,
                        key: const ValueKey('wallpaper-picker-path'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: ax.typo.caption.copyWith(color: c.textMuted),
                      ),
                    ),
                  ],
                ),
              Flexible(child: _body(context, entries)),
              if (_problem != null)
                Padding(
                  padding: EdgeInsets.only(top: ax.space.md),
                  child: Text(
                    _problem!,
                    key: const ValueKey('wallpaper-picker-problem'),
                    style: ax.typo.body.copyWith(color: c.warning),
                  ),
                ),
              SizedBox(height: ax.space.md),
              Align(
                alignment: Alignment.centerRight,
                child: AxButton.ghost(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, List<FileEntryModel> entries) {
    final ax = context.ax;
    final c = ax.colors;
    if (_loading && _listing == null) {
      return Padding(
        padding: EdgeInsets.all(ax.space.xl),
        child: const Center(child: CircularProgressIndicator(key: ValueKey('wallpaper-picker-loading'))),
      );
    }
    if (_failure != null) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: ax.space.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _failureText,
              key: const ValueKey('wallpaper-picker-failure'),
              textAlign: TextAlign.center,
              style: ax.typo.body.copyWith(color: c.textMuted),
            ),
            SizedBox(height: ax.space.md),
            AxButton.secondary(label: 'Try again', onPressed: () => _go(_asked)),
          ],
        ),
      );
    }
    if (entries.isEmpty) {
      return Padding(
        padding: EdgeInsets.symmetric(vertical: ax.space.xl),
        child: Text(
          'No pictures or folders here.',
          key: const ValueKey('wallpaper-picker-empty'),
          textAlign: TextAlign.center,
          style: ax.typo.body.copyWith(color: c.textMuted),
        ),
      );
    }
    return ListView.builder(
      shrinkWrap: true,
      itemCount: entries.length,
      itemBuilder: (context, i) {
        final e = entries[i];
        final busy = _checking == e.path;
        return ListTile(
          key: ValueKey('wallpaper-entry-${e.name}'),
          dense: true,
          enabled: _checking == null,
          contentPadding: EdgeInsets.symmetric(horizontal: ax.space.sm),
          leading: Icon(e.isDir ? Icons.folder_outlined : Icons.image_outlined, color: e.isDir ? c.textMuted : c.accent),
          title: Text(
            e.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: ax.typo.body.copyWith(color: c.text),
          ),
          subtitle: e.isDir ? null : Text(busy ? 'Checking…' : e.size, style: ax.typo.caption.copyWith(color: c.textMuted)),
          trailing: busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : null,
          onTap: e.isDir ? () => _go(e.path) : () => _pick(e),
        );
      },
    );
  }
}
