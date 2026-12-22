import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/vault_document.dart';
import '../../state/vault_controller.dart';
import '../messages.dart';
import '../theme.dart';
import '../widgets/controls.dart';
import 'media_screen.dart';
import 'video_view.dart';

/// Photos and videos, full screen, one swipe apart.
class ViewerScreen extends StatefulWidget {
  const ViewerScreen({super.key, required this.items, required this.first});
  final List<MediaItem> items;
  final int first;

  static Route<void> route(List<MediaItem> items, int first) =>
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 140),
        pageBuilder: (_, _, _) => ViewerScreen(items: items, first: first),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      );

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> {
  late final _pages = PageController(initialPage: widget.first);
  late final List<MediaItem> _items = [...widget.items];
  late int _at = widget.first;
  bool _bars = true;
  bool _zoomed = false;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _export() async {
    final vault = context.read<VaultController>();
    final sure = await askToConfirm(
      context,
      title: 'Save a readable copy?',
      text:
          'The copy is not encrypted. Any app that can read the folder you '
          'pick can open it.',
      confirm: 'Save copy',
    );
    if (!sure || !mounted) return;
    try {
      final saved = await vault.exportMedia(_items[_at]);
      if (saved && mounted) showNotice(context, 'Copy saved');
    } on Exception catch (e) {
      if (mounted) showNotice(context, explain(e));
    }
  }

  Future<void> _delete() async {
    final vault = context.read<VaultController>();
    final sure = await askToConfirm(
      context,
      title: 'Delete this ${_items[_at].kind.name}?',
      text: 'It is erased from the vault and cannot be brought back.',
      confirm: 'Delete',
      destructive: true,
    );
    if (!sure || !mounted) return;
    final item = _items[_at];
    if (_items.length == 1) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _items.removeAt(_at);
        if (_at == _items.length) _at--;
      });
    }
    await vault.deleteMedia({item.id});
  }

  @override
  Widget build(BuildContext context) {
    final item = _items[_at];
    return Theme(
      data: buildTheme(Palette.dark, Brightness.dark),
      child: Scaffold(
        backgroundColor: Colors.black,
        extendBodyBehindAppBar: true,
        appBar: _bars
            ? AppBar(
                backgroundColor: const Color(0x99000000),
                foregroundColor: Colors.white,
                title: Text(
                  '${day(item.addedAt)}, ${size(item.size)}',
                  style: Face.body.copyWith(color: Colors.white),
                ),
                actions: [
                  IconButton(
                    tooltip: 'Save a readable copy',
                    icon: const Icon(Icons.save_alt_sharp),
                    onPressed: _export,
                  ),
                  IconButton(
                    tooltip: 'Delete',
                    icon: const Icon(Icons.delete_sharp),
                    onPressed: _delete,
                  ),
                  const SizedBox(width: 4),
                ],
              )
            : null,
        body: PageView.builder(
          controller: _pages,
          physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
          itemCount: _items.length,
          onPageChanged: (at) => setState(() {
            _at = at;
            _zoomed = false;
          }),
          itemBuilder: (context, index) {
            final item = _items[index];
            return item.kind == MediaKind.video
                ? VideoView(
                    key: ValueKey(item.id),
                    item: item,
                    active: index == _at,
                    controls: _bars,
                    onTap: () => setState(() => _bars = !_bars),
                  )
                : _PhotoView(
                    key: ValueKey(item.id),
                    item: item,
                    onTap: () => setState(() => _bars = !_bars),
                    onZoomed: (zoomed) {
                      if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
                    },
                  );
          },
        ),
      ),
    );
  }
}

class _PhotoView extends StatefulWidget {
  const _PhotoView({
    super.key,
    required this.item,
    required this.onTap,
    required this.onZoomed,
  });

  final MediaItem item;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomed;

  @override
  State<_PhotoView> createState() => _PhotoViewState();
}

class _PhotoViewState extends State<_PhotoView>
    with SingleTickerProviderStateMixin {
  final _view = TransformationController();
  late final AnimationController _glide;
  Animation<Matrix4>? _path;
  late final Future<Uint8List> _bytes = context.read<VaultController>().photo(
    widget.item,
  );
  Offset _tapped = Offset.zero;

  @override
  void initState() {
    super.initState();
    _glide = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(_step);
  }

  @override
  void dispose() {
    _glide.dispose();
    _view.dispose();
    super.dispose();
  }

  void _step() {
    if (_path case final path?) _view.value = path.value;
  }

  bool get _zoomed => _view.value.getMaxScaleOnAxis() > 1.01;

  void _toggleZoom() {
    const scale = 2.6;
    final target = _zoomed
        ? Matrix4.identity()
        : (Matrix4.identity()
            ..translateByDouble(
              -_tapped.dx * (scale - 1),
              -_tapped.dy * (scale - 1),
              0,
              1,
            )
            ..scaleByDouble(scale, scale, 1, 1));
    _path = Matrix4Tween(
      begin: _view.value,
      end: target,
    ).animate(CurvedAnimation(parent: _glide, curve: Curves.easeOutCubic));
    widget.onZoomed(!_zoomed);
    _glide.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: widget.onTap,
    onDoubleTapDown: (details) => _tapped = details.localPosition,
    onDoubleTap: _toggleZoom,
    child: InteractiveViewer(
      transformationController: _view,
      maxScale: 6,
      onInteractionEnd: (_) => widget.onZoomed(_zoomed),
      child: SizedBox.expand(
        child: FutureBuilder(
          future: _bytes,
          builder: (context, snapshot) {
            if (snapshot.hasError) return const _Unreadable();
            final bytes = snapshot.data;
            // The thumbnail stands in until the photo is decrypted.
            final waiting = widget.item.hasThumbnail
                ? SealedThumbnail(item: widget.item, fit: BoxFit.contain)
                : const SizedBox.shrink();
            if (bytes == null) return waiting;
            return Image.memory(
              bytes,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              // Enough pixels for a close look without decoding a 50-megapixel
              // photo at full size.
              cacheWidth: 3000,
              frameBuilder: (_, child, frame, _) =>
                  frame == null ? waiting : child,
              errorBuilder: (_, _, _) => const _Unreadable(),
            );
          },
        ),
      ),
    ),
  );
}

class _Unreadable extends StatelessWidget {
  const _Unreadable();

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Text(
        'This phone cannot show this file. You can still save a copy of it.',
        textAlign: TextAlign.center,
        style: Face.body.copyWith(color: Colors.white),
      ),
    ),
  );
}
