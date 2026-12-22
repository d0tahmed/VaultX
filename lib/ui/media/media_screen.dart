import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/vault_document.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../passwords/passwords_screen.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import 'media_lock.dart';
import 'viewer_screen.dart';

class MediaScreen extends StatefulWidget {
  const MediaScreen({super.key});

  @override
  State<MediaScreen> createState() => _MediaScreenState();
}

class _MediaScreenState extends State<MediaScreen> {
  MediaKind? _kind;
  final Set<String> _chosen = {};
  ({int done, int total})? _progress;

  Future<void> _import() async {
    final vault = context.read<VaultController>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final count = await vault.importMedia((done, total) {
        if (mounted) setState(() => _progress = (done: done, total: total));
      });
      if (count != null) {
        showNoticeOn(
          messenger,
          'Encrypted $count ${count == 1 ? 'file' : 'files'}. The originals '
          'are still in your gallery; delete them there.',
        );
      }
    } on Exception catch (e) {
      showNoticeOn(messenger, explain(e));
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  Future<void> _delete(VaultController vault) async {
    final count = _chosen.length;
    final sure = await askToConfirm(
      context,
      title: 'Delete $count ${count == 1 ? 'item' : 'items'}?',
      text: 'They are erased from the vault and cannot be brought back.',
      confirm: 'Delete',
      destructive: true,
    );
    if (!sure) return;
    try {
      await vault.deleteMedia({..._chosen});
      if (mounted) setState(_chosen.clear);
    } on Exception catch (e) {
      if (mounted) showNotice(context, explain(e));
    }
  }

  void _toggle(MediaItem item) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_chosen.remove(item.id)) _chosen.add(item.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    final vault = context.watch<VaultController>();
    if (!vault.mediaOpen) return const MediaLockScreen();

    final all = vault.document.media;
    _chosen.retainAll({for (final item in all) item.id});
    final items = [
      for (final item in all)
        if (_kind == null || item.kind == _kind) item,
    ]..sort((a, b) => b.addedAt.compareTo(a.addedAt));
    final choosing = _chosen.isNotEmpty;

    return PopScope(
      canPop: !choosing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_chosen.clear);
      },
      child: Stack(
        children: [
          CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: choosing
                    ? ScreenTitle(
                        '${_chosen.length} selected',
                        trailing: [
                          IconButton(
                            tooltip: 'Delete',
                            icon: const Icon(Icons.delete_sharp),
                            onPressed: () => _delete(vault),
                          ),
                          IconButton(
                            tooltip: 'Clear selection',
                            icon: const Icon(Icons.close_sharp),
                            onPressed: () => setState(_chosen.clear),
                          ),
                        ],
                      )
                    : ScreenTitle(
                        'Media',
                        trailing: [
                          if (vault.mediaHasPin)
                            IconButton(
                              tooltip: 'Lock photos and videos',
                              icon: const Icon(Icons.lock_sharp),
                              onPressed: vault.lockMedia,
                            ),
                        ],
                      ),
              ),
              if (all.isNotEmpty)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 56,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(kGutter, 0, 12, 14),
                      children: [
                        for (final (label, kind) in const [
                          ('All', null),
                          ('Photos', MediaKind.photo),
                          ('Videos', MediaKind.video),
                        ])
                          LabelTab(
                            label: label,
                            selected: kind == _kind,
                            onTap: () => setState(() => _kind = kind),
                          ),
                      ],
                    ),
                  ),
                ),
              if (items.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      kGutter,
                      12,
                      kGutter,
                      120,
                    ),
                    child: Text(
                      all.isEmpty
                          ? 'Add photos and videos to keep an encrypted copy '
                                'here. The originals stay in your gallery until '
                                'you delete them there.'
                          : 'Nothing of this kind yet.',
                      style: Face.body,
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.only(bottom: 110),
                  sliver: SliverGrid.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 140,
                          mainAxisSpacing: 2,
                          crossAxisSpacing: 2,
                        ),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return _Tile(
                        key: ValueKey(item.id),
                        item: item,
                        chosen: choosing ? _chosen.contains(item.id) : null,
                        onTap: () => choosing
                            ? _toggle(item)
                            : Navigator.of(context)
                                  .push(ViewerScreen.route(items, index)),
                        onLongPress: () => _toggle(item),
                      );
                    },
                  ),
                ),
            ],
          ),
          Positioned(
            right: kGutter,
            left: _progress == null ? null : kGutter,
            bottom: 14,
            child: switch (_progress) {
              null when !choosing => FilledButton.icon(
                onPressed: _import,
                icon: const Icon(Icons.add_sharp),
                label: const Text('Add media'),
              ),
              null => const SizedBox.shrink(),
              (:final done, :final total) => _Progress(
                text: total == 1
                    ? 'Encrypting'
                    : 'Encrypting ${done + 1} of $total',
                share: total == 1 ? null : done / total,
              ),
            },
          ),
        ],
      ),
    );
  }
}

class _Progress extends StatelessWidget {
  const _Progress({required this.text, required this.share});
  final String text;
  final double? share;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.dial,
      borderRadius: BorderRadius.circular(kRadius),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Text(text, style: Face.strong.copyWith(color: p.onDial)),
          ),
          LinearProgressIndicator(
            value: share,
            color: p.index,
            backgroundColor: p.inkSoft,
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    super.key,
    required this.item,
    required this.chosen,
    required this.onTap,
    required this.onLongPress,
  });

  final MediaItem item;

  /// Null while nothing is being selected.
  final bool? chosen;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final video = item.kind == MediaKind.video;
    return Semantics(
      button: true,
      selected: chosen,
      label: '${video ? 'Video' : 'Photo'} added ${day(item.addedAt)}',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: ColoredBox(
          color: p.plate,
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedPadding(
                duration: const Duration(milliseconds: 120),
                padding: EdgeInsets.all(chosen ?? false ? 10 : 0),
                child: item.hasThumbnail
                    ? SealedThumbnail(item: item)
                    : Icon(
                        video ? Icons.movie_sharp : Icons.image_sharp,
                        color: p.inkSoft,
                      ),
              ),
              if (video)
                Positioned(
                  right: 5,
                  bottom: 5,
                  child: ColoredBox(
                    color: const Color(0xB3000000),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 3,
                      ),
                      child: item.durationMs == null
                          ? const Icon(
                              Icons.play_arrow_sharp,
                              color: Colors.white,
                              size: 14,
                            )
                          : Text(
                              clock(Duration(milliseconds: item.durationMs!)),
                              style: Face.numeral.copyWith(color: Colors.white),
                            ),
                    ),
                  ),
                ),
              if (chosen ?? false)
                Positioned(
                  left: 4,
                  top: 4,
                  child: ColoredBox(
                    color: p.dial,
                    child: Icon(Icons.check_sharp, color: p.index, size: 20),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Decrypts a thumbnail when it scrolls into view.
class SealedThumbnail extends StatefulWidget {
  const SealedThumbnail({
    super.key,
    required this.item,
    this.fit = BoxFit.cover,
  });
  final MediaItem item;
  final BoxFit fit;

  @override
  State<SealedThumbnail> createState() => _SealedThumbnailState();
}

class _SealedThumbnailState extends State<SealedThumbnail> {
  late Uint8List? _bytes = context.read<VaultController>().heldThumbnail(
    widget.item,
  );
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (_bytes == null) _load();
  }

  Future<void> _load() async {
    try {
      final bytes = await context.read<VaultController>().thumbnail(
        widget.item,
      );
      if (mounted) setState(() => _bytes = bytes);
    } on Exception {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) => switch (_bytes) {
    null =>
      _failed
          ? Icon(Icons.broken_image_sharp, color: context.palette.inkSoft)
          : const SizedBox.expand(),
    final bytes => Image.memory(
      bytes,
      fit: widget.fit,
      cacheWidth: 360,
      gaplessPlayback: true,
      errorBuilder: (context, _, _) =>
          Icon(Icons.broken_image_sharp, color: context.palette.inkSoft),
    ),
  };
}
